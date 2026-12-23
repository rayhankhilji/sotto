//! Everything the CLI, daemon and MCP server share: config, secrets held in memory, provider resolution,
//! context gathering and the compiler. IO lives here; the commands only present it.

use super::config::{LocalConfig, apply_patch, config_path, home, load_config, save_config, write_json_atomic};
use super::device::device_id;
use super::terms::{clean_terms, load_terms, terms_path};
use super::usage::{Logged, usage_dir};
use crate::cancel::Cancel;
use crate::contracts::*;
use crate::core::compile::{
    CompileOptions, OnPartial, OnStage, RetargetOptions, Stage, SuggestRequest, compile_streaming, retarget,
};
use crate::core::lexicon::{Lexicon, LexiconEntry};
use crate::core::{builtin_lexicons, retrieve::retrieve};
use crate::error::{Error, ProviderError, ProviderErrorKind as Kind};
use crate::js;
use crate::providers::auto::{
    Endpoints, Secrets, TargetInput, list_providers, pick_auto, resolve_endpoints, resolve_secrets, resolve_target,
};
use crate::providers::catalog::spec;
use crate::providers::cloud::{CloudOptions, cloud_account, cloud_trial};
use crate::providers::discover::detect_local;
use crate::providers::fallback::with_fallback;
use crate::providers::llm::{CheckResult, ProviderTarget, check_model, create_llm};
use crate::providers::transcribe::{TRANSCRIBE_KINDS, TranscribeRequest, TranscribeTarget, Transcript, transcribe};
use crate::providers::warm::warm_target;
use serde_json::{Map, Value, json};
use std::collections::{HashMap, HashSet};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

/// Local servers come and go; re-probe at most this often unless asked.
const DETECT_TTL: Duration = Duration::from_secs(15);
/// A warmed connection stays open far longer than this; a key-down within it needn't re-check.
const WARM_TTL: Duration = Duration::from_secs(20);
/// lexicon.list paging.
const LIST_DEFAULT: u64 = 50;
const LIST_MAX: u64 = 200;

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

pub struct Runtime {
    env: HashMap<String, String>,
    path: String,
    config: Mutex<LocalConfig>,
    secret_overrides: Mutex<Secrets>,
    local_cache: Mutex<Option<(Instant, Vec<ProviderInfo>)>>,
    terms_file: String,
    user_terms: Mutex<Option<Vec<UserTerm>>>,
    /// The last provider.warm: repeated key-downs inside WARM_TTL reuse it instead of touching the network.
    warming: Mutex<Option<(String, Instant, bool)>>,
    primed: AtomicBool,
}

pub struct CompileRun<'a> {
    pub model: Option<&'a str>,
    pub cancel: Option<&'a Cancel>,
    pub on_stage: Option<OnStage<'a>>,
    /// Previews of the prompt while the model's reply streams in (the daemon's compile.partial).
    pub on_partial: Option<OnPartial<'a>>,
}

impl Runtime {
    pub fn new(env: HashMap<String, String>, path: Option<String>) -> Result<Self, Error> {
        let path = path.unwrap_or_else(|| config_path(&env));
        let config = load_config(&path)?;
        Ok(Runtime {
            terms_file: terms_path(&path),
            env,
            path,
            config: Mutex::new(config),
            secret_overrides: Mutex::default(),
            local_cache: Mutex::default(),
            user_terms: Mutex::default(),
            warming: Mutex::default(),
            primed: AtomicBool::new(false),
        })
    }

    pub fn env(&self) -> &HashMap<String, String> {
        &self.env
    }

    pub fn config_path(&self) -> &str {
        &self.path
    }

    fn lexicons(&self) -> &'static [Lexicon] {
        builtin_lexicons()
    }

    /// Read on first compile or lexicon call; the app's window writes them through set_user_terms.
    fn terms(&self) -> Result<Vec<UserTerm>, Error> {
        let mut cached = lock(&self.user_terms);
        if let Some(terms) = cached.as_ref() {
            return Ok(terms.clone());
        }
        let terms = load_terms(&self.terms_file)?;
        *cached = Some(terms.clone());
        Ok(terms)
    }

    fn secrets(&self) -> Secrets {
        resolve_secrets(&self.env, &lock(&self.secret_overrides))
    }

    fn endpoints(&self) -> Endpoints {
        resolve_endpoints(&self.env, &lock(&self.config).endpoints())
    }

    fn cloud_url(&self) -> Option<String> {
        self.endpoints()
            .get(&ProviderKind::SottoCloud)
            .cloned()
            .or(spec(ProviderKind::SottoCloud).base_url.map(String::from))
    }

    pub fn get_config(&self) -> LocalConfig {
        lock(&self.config).clone()
    }

    pub fn set_config(&self, patch: &Value) -> Result<LocalConfig, Error> {
        let mut config = lock(&self.config);
        let next = apply_patch(&config, patch, "config.set")?;
        save_config(&next, &self.path)?;
        *config = next.clone();
        *lock(&self.local_cache) = None;
        Ok(next)
    }

    /// Keys from the app's Keychain. Memory only; an empty string removes one.
    pub fn set_secrets(&self, update: &[(ProviderKind, String)]) {
        let mut overrides = lock(&self.secret_overrides);
        for (kind, value) in update {
            if value.is_empty() {
                overrides.remove(kind);
            } else {
                overrides.insert(*kind, value.clone());
            }
        }
    }

    pub fn detect(&self, fresh: bool) -> Vec<ProviderInfo> {
        if !fresh
            && let Some((at, providers)) = lock(&self.local_cache).as_ref()
            && at.elapsed() < DETECT_TTL
        {
            return providers.clone();
        }
        let providers = detect_local(&self.endpoints(), None);
        *lock(&self.local_cache) = Some((Instant::now(), providers.clone()));
        providers
    }

    pub fn providers(&self) -> Vec<ProviderInfo> {
        let local = self.detect(false);
        list_providers(&self.secrets(), &self.endpoints(), &local)
    }

    /// The model that compiles: an explicit "<provider>/<model>", else the configured one, else auto.
    pub fn resolve_llm(
        &self,
        model: Option<&str>,
    ) -> Result<(crate::providers::llm::ProviderLlm, ProviderTarget), Error> {
        let config = self.get_config();
        let compile_model =
            model.map(js::trim).filter(|m| !m.is_empty()).map(String::from).unwrap_or(config.compile_model.clone());
        // Only probe localhost when the choice depends on it.
        let needs_local = compile_model == "auto"
            || compile_model.split('/').next().and_then(ProviderKind::parse).is_some_and(|k| spec(k).local);
        let local = if needs_local { self.detect(false) } else { Vec::new() };
        let (secrets, endpoints) = (self.secrets(), self.endpoints());
        let providers = list_providers(&secrets, &endpoints, &local);
        let target = resolve_target(&TargetInput {
            compile_model: &compile_model,
            provider_order: &config.provider_order,
            secrets: &secrets,
            endpoints: &endpoints,
            providers: &providers,
        })?;
        Ok((create_llm(&target, None)?, target))
    }

    /// A model whose calls go into Sotto's usage log.
    fn logged(
        &self,
        llm: impl Llm + 'static,
        target: &ProviderTarget,
        kind: &'static str,
        request: Option<&CompileRequest>,
    ) -> Box<dyn Llm> {
        Box::new(Logged {
            inner: Box::new(llm),
            log: usage_dir(&self.path).join("sotto.jsonl"),
            kind,
            provider: target.kind,
            model: target.model.clone(),
            target: request.map(|r| r.target.agent),
            project: request.and_then(|r| r.context.repo.as_ref()).map(|repo| repo.root.clone()),
        })
    }

    /// The compile model, plus one fallback for outages when the user has set up another provider: the next
    /// ready one in the auto order, from what is already known (no extra probing on the critical path).
    fn compile_llm(&self, model: Option<&str>, request: &CompileRequest) -> Result<Box<dyn Llm>, Error> {
        let (llm, target) = self.resolve_llm(model)?;
        let llm = self.logged(llm, &target, "compile", Some(request));
        let config = self.get_config();
        let (secrets, endpoints) = (self.secrets(), self.endpoints());
        let local = lock(&self.local_cache).as_ref().map(|(_, p)| p.clone()).unwrap_or_default();
        let ready: Vec<ProviderInfo> = list_providers(&secrets, &endpoints, &local)
            .into_iter()
            .filter(|p| p.available && p.kind != target.kind)
            .collect();
        let Some(next) = pick_auto(&config.provider_order, &ready) else { return Ok(llm) };
        let fallback = resolve_target(&TargetInput {
            compile_model: next.kind.as_str(),
            provider_order: &config.provider_order,
            secrets: &secrets,
            endpoints: &endpoints,
            providers: &ready,
        })?;
        let fallback_llm = self.logged(create_llm(&fallback, None)?, &fallback, "compile", Some(request));
        Ok(Box::new(with_fallback(llm, fallback_llm)))
    }

    /// provider.warm: resolve the model the next compile will use and open its connection (or load the
    /// local model) while the user is still talking. Never spends tokens, never fails; idempotent.
    pub fn warm(&self) -> (bool, u64) {
        let started = Instant::now();
        let ms = || started.elapsed().as_millis() as u64;
        if !self.primed.swap(true, Ordering::SeqCst) {
            // Pay first-use regex compilation now, not mid-compile.
            let _ = retrieve("make the light bounce around the room", &ContextPack::default(), self.lexicons());
            // And the target catalog's parse and regexes (about 20 ms, once).
            let _ = crate::core::catalog::catalog();
        }
        let Ok((_, target)) = self.resolve_llm(None) else {
            // Nothing usable is configured: there is nothing to warm, and the compile will say what to set.
            return (false, ms());
        };
        let key = format!("{} {} {}", target.kind.as_str(), target.base_url.as_deref().unwrap_or(""), target.model);
        let mut warming = lock(&self.warming);
        if let Some((k, at, warmed)) = warming.as_ref()
            && *k == key
            && at.elapsed() <= WARM_TTL
        {
            return (*warmed, ms());
        }
        let at = Instant::now();
        let warmed = warm_target(&target, None);
        *warming = Some((key, at, warmed));
        (warmed, ms())
    }

    pub fn test_provider(&self, kind: ProviderKind, model: &str) -> CheckResult {
        let spec = if model.is_empty() { kind.as_str().to_string() } else { format!("{}/{model}", kind.as_str()) };
        match self.resolve_llm(Some(&spec)) {
            Ok((llm, target)) => check_model(&*self.logged(llm, &target, "check", None), None),
            Err(error) => {
                let message = match error.as_provider() {
                    Some(p) => format!("{} {}", p.message, p.hint),
                    None => crate::providers::llm::js_error_string(&error),
                };
                CheckResult { ok: false, ms: 0, error: Some(message) }
            }
        }
    }

    pub fn gather_context(
        &self,
        cwd: Option<String>,
        app: Option<AppContext>,
        selection: Option<String>,
    ) -> ContextPack {
        self.gather_with(crate::context::GatherOptions { cwd, app, selection, ..Default::default() })
    }

    /// Gather with everything the app saw (editor window title, browser tab, the user's project choice);
    /// the user's settings, home and environment are filled in here.
    pub fn gather_with(&self, options: crate::context::GatherOptions) -> ContextPack {
        let config = self.get_config();
        crate::context::gather(crate::context::GatherOptions {
            read_sessions: config.read_sessions,
            read_github: config.read_github,
            home: Some(home(&self.env)),
            env: Some(self.env.clone()),
            data_dir: Some(self.data_dir()),
            memory: config.memory,
            ..options
        })
    }

    /// Where the engine keeps its own state: beside config.json (user terms, usage, the project brain).
    pub fn data_dir(&self) -> String {
        crate::context::fs::dirname(&self.path)
    }

    /// The compile-time context pass: the code the ramble is about, issues it names, a browser tab's
    /// project settled by the ramble. Reads only what the key-down gather cached; v1 packs pass through.
    pub fn focus_context(&self, pack: ContextPack, utterance: &str) -> ContextPack {
        let config = self.get_config();
        crate::context::rich::focus(
            pack,
            utterance,
            &crate::context::rich::FocusOptions {
                home: Some(home(&self.env)),
                env: Some(self.env.clone()),
                read_github: config.read_github,
                read_sessions: config.read_sessions,
                data_dir: Some(self.data_dir()),
                memory: config.memory,
                ..Default::default()
            },
        )
    }

    /// Remember the request for its project (the `memory` setting). Only a compiled prompt counts; a question
    /// isn't a request yet.
    fn remember(&self, request: &CompileRequest, result: &CompileResult) {
        let (CompileResult::Prompt(p), Some(repo)) = (result, request.context.repo.as_ref()) else { return };
        if !self.get_config().memory || repo.root.is_empty() {
            return;
        }
        use crate::context::memory;
        let ask = memory::ask_of(&p.intent.outcome, &p.prompt);
        let constraints = p.intent.constraints.join("\n");
        memory::record(
            &self.data_dir(),
            &repo.root,
            memory::Asked {
                ask: &ask,
                open: memory::open_items(&[&request.utterance, &constraints, &p.prompt]),
                problem: memory::reports_problem(&request.utterance),
                now_ms: js::now_ms(),
            },
        );
    }

    /// The model the target's agent runs here, when neither the request nor the user's preferences name one.
    fn detect_model(&self, request: &mut CompileRequest) {
        let config = self.get_config();
        if config.prefs(request.target.agent).model.as_deref().is_some_and(|m| !m.is_empty()) {
            return;
        }
        let mut env = self.env.clone();
        env.entry("HOME".into()).or_insert_with(|| home(&self.env));
        crate::context::model::ensure(
            &mut request.context,
            &request.target,
            &crate::context::model::EnsureOptions {
                home: home(&self.env),
                statusline_dir: Some(crate::context::model::statusline_dir(&env)),
                env,
                read_sessions: config.read_sessions,
            },
        );
    }

    pub fn compile(&self, request: &CompileRequest, run: &CompileRun) -> Result<(CompileResult, String), Error> {
        let start = Instant::now();
        let llm = self.compile_llm(run.model, request)?;
        let config = self.get_config();
        let mut with_learn = request.clone();
        with_learn.context = self.focus_context(with_learn.context, &request.utterance);
        self.detect_model(&mut with_learn);
        if with_learn.learn.is_none() {
            with_learn.learn = Some(config.learn);
        }
        let terms = self.terms()?;
        // Each stage's start, to say where the time went.
        let core_start = Instant::now();
        let marks: Mutex<Vec<(Stage, Instant)>> = Mutex::default();
        let on_stage = |stage: Stage, detail: Option<&str>| {
            lock(&marks).push((stage, Instant::now()));
            if let Some(f) = run.on_stage {
                f(stage, detail);
            }
        };
        let (result, calls) = crate::net::trace(|| {
            compile_streaming(
                &with_learn,
                &CompileOptions {
                    llm: &*llm,
                    lexicons: self.lexicons(),
                    cancel: run.cancel,
                    prefs: config.prefs(request.target.agent),
                    user_terms: &terms,
                    on_stage: Some(&on_stage),
                },
                run.on_partial,
            )
        });
        let mut result = result?;
        self.remember(&with_learn, &result);
        let stages = stage_timings(start, core_start, &lock(&marks), &calls);
        match &mut result {
            CompileResult::Prompt(p) => p.timings.stages = Some(stages),
            CompileResult::Question(q) => q.timings.stages = Some(stages),
        }
        Ok((result, llm.id()))
    }

    /// prompt.suggest: the expert rewrite of a typed draft. A draft not worth rewriting returns before any model is
    /// resolved, so it costs nothing and needs no key.
    pub fn suggest(
        &self,
        text: &str,
        target: &Target,
        context: ContextPack,
        run: &CompileRun,
    ) -> Result<PromptSuggestion, Error> {
        if !crate::core::compile::worth_trying(text) {
            return Ok(PromptSuggestion {
                worth: false,
                prompt: String::new(),
                upgrades: Vec::new(),
                gist: String::new(),
                timings: Timings::default(),
            });
        }
        let mut request = CompileRequest {
            utterance: text.to_string(),
            target: target.clone(),
            context: self.focus_context(context, text),
            mode: Some(CompileMode::Compile),
            learn: None,
            answers: None,
        };
        let llm = self.compile_llm(run.model, &request)?;
        self.detect_model(&mut request);
        let config = self.get_config();
        let terms = self.terms()?;
        crate::core::compile::suggest(
            &SuggestRequest { text, target: &request.target, context: &request.context },
            &CompileOptions {
                llm: &*llm,
                lexicons: self.lexicons(),
                cancel: run.cancel,
                prefs: config.prefs(request.target.agent),
                user_terms: &terms,
                on_stage: run.on_stage,
            },
            run.on_partial,
        )
    }

    /// A free Sotto Cloud key for this machine. The device id lives next to the config so asking again
    /// recovers the same trial account; the key itself is only held in memory (and returned).
    pub fn cloud_trial(&self) -> Result<(String, Value), Error> {
        let dir = crate::context::fs::dirname(&self.path);
        let id = device_id(&dir)?;
        let url = self.cloud_url();
        let (key, account) = cloud_trial(&id, &CloudOptions { base_url: url.as_deref(), cancel: None, timeout: None })?;
        lock(&self.secret_overrides).insert(ProviderKind::SottoCloud, key.clone());
        Ok((key, account))
    }

    pub fn cloud_account(&self) -> Result<Value, Error> {
        let url = self.cloud_url();
        let key = self.secrets().get(&ProviderKind::SottoCloud).cloned();
        cloud_account(key.as_deref(), &CloudOptions { base_url: url.as_deref(), cancel: None, timeout: None })
    }

    /// Re-render for request.target with that agent's preferences. Zero model calls.
    pub fn retarget(&self, previous: &CompiledPrompt, request: &CompileRequest) -> Result<CompiledPrompt, Error> {
        let terms = self.terms()?;
        let mut request = request.clone();
        self.detect_model(&mut request);
        retarget(
            previous,
            &request,
            &RetargetOptions {
                lexicons: self.lexicons(),
                prefs: self.get_config().prefs(request.target.agent),
                user_terms: &terms,
            },
        )
    }

    /// account.usage: which kind of plan compiles, and this week's numbers when it's Sotto Cloud.
    pub fn account_usage(&self) -> Result<Value, Error> {
        let (_, target) = self.resolve_llm(None)?;
        if target.kind != ProviderKind::SottoCloud {
            return Ok(json!({ "kind": if spec(target.kind).local { "local" } else { "own-key" } }));
        }
        let url = self.cloud_url();
        let account = cloud_account(
            target.api_key.as_deref(),
            &CloudOptions { base_url: url.as_deref(), cancel: None, timeout: None },
        )?;
        let usage = &account["usage"];
        let mut out = Map::new();
        out.insert("kind".into(), json!("cloud"));
        out.insert("compilesUsed".into(), usage["compiles"]["used"].clone());
        if !usage["compiles"]["limit"].is_null() {
            out.insert("compilesLimit".into(), usage["compiles"]["limit"].clone());
        }
        out.insert("transcriptionsUsed".into(), usage["transcriptions"]["used"].clone());
        if !usage["transcriptions"]["limit"].is_null() {
            out.insert("transcriptionsLimit".into(), usage["transcriptions"]["limit"].clone());
        }
        out.insert("resetsAt".into(), usage["resetsAt"].clone());
        Ok(Value::Object(out))
    }

    /// lexicon.list: the built-in fields, one page of matching entries, and the user's own terms whole.
    pub fn lexicon_list(
        &self,
        field: Option<&str>,
        query: Option<&str>,
        offset: Option<u64>,
        limit: Option<u64>,
        cwd: Option<&str>,
    ) -> Result<Value, Error> {
        let all = self.lexicons();
        let user = self.terms()?;
        let pool: Vec<&LexiconEntry> = match query.filter(|q| !js::trim(q).is_empty()) {
            Some(q) => lookup(all, q, usize::MAX),
            None => all.iter().flat_map(|l| &l.entries).collect(),
        };
        let matching: Vec<&LexiconEntry> = pool.into_iter().filter(|e| field.is_none_or(|f| e.field == f)).collect();
        let offset = offset.unwrap_or(0) as usize;
        let limit = limit.unwrap_or(LIST_DEFAULT).clamp(1, LIST_MAX) as usize;
        let fields: Vec<Value> =
            all.iter().map(|l| json!({ "field": l.field, "title": l.title, "count": l.entries.len() })).collect();
        let entries: Vec<Value> = matching
            .iter()
            .skip(offset)
            .take(limit)
            .map(|e| json!({ "id": e.id, "term": e.term, "field": e.field, "definition": e.definition, "settles": e.settles }))
            .collect();
        let mut result = Map::new();
        result.insert("fields".into(), Value::Array(fields));
        result.insert("entries".into(), Value::Array(entries));
        result.insert("total".into(), json!(matching.len()));
        result.insert("user".into(), serde_json::to_value(&user).unwrap_or_default());
        if let Some(cwd) = cwd.filter(|c| !c.is_empty()) {
            let have: HashSet<String> = user.iter().map(|t| t.term.to_lowercase()).collect();
            let suggestions: Vec<String> = crate::context::names::project_names(cwd, &home(&self.env))
                .into_iter()
                .filter(|n| !have.contains(&n.to_lowercase()))
                .collect();
            result.insert("suggestions".into(), json!(suggestions));
        }
        Ok(Value::Object(result))
    }

    /// lexicon.setUserTerms: replace the list, tidied; saved atomically before it takes effect.
    pub fn set_user_terms(&self, raw: &Value) -> Result<Vec<UserTerm>, Error> {
        let next = clean_terms(raw, "lexicon.setUserTerms")?;
        write_json_atomic(&self.terms_file, &next)?;
        *lock(&self.user_terms) = Some(next.clone());
        Ok(next)
    }

    /// Provider speech-to-text: the named provider, else the first of Sotto Cloud / Groq / OpenAI that is
    /// set up, in the user's order.
    pub fn transcribe(
        &self,
        audio: &[u8],
        mime_type: &str,
        provider: Option<ProviderKind>,
        prompt: Option<&str>,
        language: Option<&str>,
    ) -> Result<Transcript, Error> {
        let keys = self.secrets();
        let urls = self.endpoints();
        let config = self.get_config();
        let ready = |k: &ProviderKind| {
            TRANSCRIBE_KINDS.contains(k)
                && keys.contains_key(k)
                && (urls.contains_key(k) || spec(*k).base_url.is_some())
        };
        let kind = provider
            .or_else(|| config.provider_order.iter().chain(TRANSCRIBE_KINDS.iter()).find(|k| ready(k)).copied());
        let Some(kind) = kind.filter(|k| TRANSCRIBE_KINDS.contains(k)) else {
            return Err(Error::Provider(ProviderError {
                kind: Kind::Config,
                provider: Some(provider.unwrap_or(ProviderKind::Groq)),
                message: match provider {
                    Some(p) => format!("{} doesn't do speech-to-text in Sotto.", spec(p).label),
                    None => "No speech-to-text provider has a key.".into(),
                },
                hint: "Set up Sotto Cloud (sotto cloud trial), add a Groq or OpenAI key, or use on-device dictation."
                    .into(),
                status: None,
            }));
        };
        transcribe(
            &TranscribeTarget {
                kind,
                api_key: keys.get(&kind).map(String::as_str),
                base_url: urls.get(&kind).map(String::as_str),
            },
            &TranscribeRequest {
                audio,
                mime_type,
                prompt: prompt.filter(|p| !p.is_empty()),
                language: language.filter(|l| !l.is_empty()),
            },
            None,
            None,
        )
    }

    pub fn lookup_term(&self, query: &str, limit: usize) -> Vec<&'static LexiconEntry> {
        lookup(self.lexicons(), query, limit)
    }
}

/// Exact term or alias first, then entries whose words cover the query. Pure.
pub fn lookup<'a>(lexicons: &'a [Lexicon], query: &str, limit: usize) -> Vec<&'a LexiconEntry> {
    let q = norm(query);
    if q.is_empty() {
        return Vec::new();
    }
    let words: Vec<&str> = q.split(' ').collect();
    let mut scored: Vec<(&LexiconEntry, f64)> = Vec::new();
    for entry in lexicons.iter().flat_map(|l| &l.entries) {
        let names: Vec<String> = std::iter::once(&entry.term).chain(&entry.aliases).map(|n| norm(n)).collect();
        let score = if names.contains(&q) || norm(&entry.id) == q {
            100.0
        } else if names.iter().any(|n| n.contains(&q)) {
            60.0
        } else {
            let hay = norm(&format!("{} {} {}", entry.term, entry.aliases.join(" "), entry.definition));
            let hits = words.iter().filter(|w| js::len16(w) > 2 && hay.contains(*w)).count();
            if hits == 0 { 0.0 } else { hits as f64 / words.len() as f64 * 40.0 }
        };
        if score > 0.0 {
            scored.push((entry, score));
        }
    }
    scored.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| js::locale_compare(&a.0.term, &b.0.term)));
    scored.into_iter().take(limit).map(|(e, _)| e).collect()
}

fn norm(text: &str) -> String {
    let lower = text.to_lowercase();
    js::trim(&crate::js_re!(r"[^a-z0-9/]+").replace_all(&lower, " ")).to_string()
}

/// Turns stage start marks into durations: each stage lasts until the next mark, the last until now.
fn stage_timings(
    start: Instant,
    core_start: Instant,
    marks: &[(Stage, Instant)],
    calls: &[crate::net::Exchange],
) -> StageTimings {
    let end = Instant::now();
    let ms = |from: Instant, to: Instant| to.saturating_duration_since(from).as_millis() as u64;
    let at = |stage: Stage| marks.iter().find(|(s, _)| *s == stage).map(|(_, t)| *t);
    let next_after = |t: Instant| marks.iter().map(|(_, m)| *m).filter(|m| *m > t).min().unwrap_or(end);
    let span = |stage: Stage| at(stage).map_or(0, |t| ms(t, next_after(t)));
    StageTimings {
        prepare_ms: ms(start, core_start),
        lexicon_ms: ms(core_start, at(Stage::Intent).unwrap_or(core_start)),
        intent_ms: span(Stage::Intent),
        render_ms: span(Stage::Render),
        fidelity_ms: span(Stage::Fidelity),
        calls: calls
            .iter()
            .map(|c| CallTiming { connect_ms: c.connect_ms, ttfb_ms: c.ttfb_ms, ms: c.ms, status: c.status })
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lookup_finds_terms_by_name_alias_or_plain_words() {
        let lexicons = builtin_lexicons();
        assert_eq!(lookup(lexicons, "global illumination", 3)[0].id, "graphics/global-illumination");
        assert!(lookup(lexicons, "", 3).is_empty());
    }

    #[test]
    fn stage_timings_run_each_stage_to_the_next_mark() {
        use std::time::Duration;
        let start = Instant::now();
        let at = |ms: u64| start + Duration::from_millis(ms);
        let marks =
            [(Stage::Lexicon, at(5)), (Stage::Intent, at(7)), (Stage::Render, at(907)), (Stage::Fidelity, at(908))];
        let call = crate::net::Exchange { connect_ms: 0, ttfb_ms: 300, ms: 899, status: 200 };
        let t = stage_timings(start, at(4), &marks, &[call]);
        assert_eq!((t.prepare_ms, t.lexicon_ms, t.intent_ms, t.render_ms), (4, 3, 900, 1));
        assert_eq!(t.calls, vec![CallTiming { connect_ms: 0, ttfb_ms: 300, ms: 899, status: 200 }]);
    }
}
