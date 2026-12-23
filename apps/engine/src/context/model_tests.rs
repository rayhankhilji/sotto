//! The model each harness runs, from synthetic homes and repos: one fixture per source.

use super::*;
use crate::context::sessions::encode_claude_project;
use crate::context::tests::{TempDir, write};
use crate::contracts::{AgentKind, CompileRequest, CompileResult, ProjectPick, ProjectSource};
use serde_json::json;

const MIN: f64 = 60_000.0;

fn now() -> f64 {
    js::now_ms() as f64
}

fn iso(ms: f64) -> String {
    js::iso_time(ms as i64)
}

struct Fixture {
    home: TempDir,
    root: String,
    state: String,
    env: HashMap<String, String>,
}

fn fixture(name: &str) -> Fixture {
    let home = TempDir::new(&format!("model-{name}"));
    let root = home.path(&["code", "shop"]);
    std::fs::create_dir_all(join(&[&root, ".git"])).unwrap();
    let state = home.path(&["sotto-state", "usage"]);
    Fixture { root, state, env: HashMap::new(), home }
}

impl Fixture {
    fn detect(&self, harness: &str) -> Option<ModelPick> {
        self.detect_with(harness, true)
    }

    fn detect_with(&self, harness: &str, read_sessions: bool) -> Option<ModelPick> {
        detect(&DetectOptions {
            harness,
            root: Some(&self.root),
            home: &self.home.0,
            env: &self.env,
            now_ms: now(),
            read_sessions,
            statusline_dir: Some(&self.state),
        })
    }

    fn file(&self, parts: &[&str], text: &str) -> String {
        let path = self.home.path(parts);
        write(&path, text, None);
        path
    }

    fn repo_file(&self, parts: &[&str], text: &str) -> String {
        let mut all = vec![self.root.as_str()];
        all.extend(parts);
        let path = join(&all);
        write(&path, text, None);
        path
    }

    fn claude_transcript(&self, lines: &[serde_json::Value]) {
        let text: Vec<String> = lines.iter().map(|l| l.to_string()).collect();
        let dir = encode_claude_project(&self.root);
        self.file(&[".claude", "projects", &dir, "session-1.jsonl"], &(text.join("\n") + "\n"));
    }
}

fn pick(p: Option<ModelPick>) -> (String, ModelSource) {
    let p = p.expect("a model");
    (p.id, p.source)
}

fn reply(model: &str, at: f64) -> serde_json::Value {
    json!({
        "type": "assistant",
        "timestamp": iso(at),
        "cwd": "/somewhere",
        "message": { "model": model, "role": "assistant", "content": [{ "type": "text", "text": "Done." }] }
    })
}

#[test]
fn claude_code_reads_the_latest_main_thread_reply() {
    let f = fixture("claude-session");
    let t = now();
    f.claude_transcript(&[
        json!({ "type": "user", "timestamp": iso(t - 20.0 * MIN), "message": { "role": "user", "content": "fix it" } }),
        reply("claude-sonnet-5-5", t - 10.0 * MIN),
        reply("claude-opus-5-5-20261201", t - 5.0 * MIN),
        // A subagent's line and a synthetic one say nothing about the main session's model.
        json!({ "type": "assistant", "isSidechain": true, "timestamp": iso(t - 2.0 * MIN), "message": { "model": "claude-haiku-5-5" } }),
        reply("<synthetic>", t - MIN),
    ]);
    f.file(&[".claude", "settings.json"], r#"{ "model": "haiku" }"#);
    let p = f.detect("claude-code").unwrap();
    assert_eq!((p.id.as_str(), p.source), ("claude-opus-5-5-20261201", ModelSource::Session));
    assert_eq!(p.harness, "claude-code");
    assert_eq!(p.observed_at, Some(iso(t - 5.0 * MIN)));
    // With session reading off, only the settings file is read.
    assert_eq!(pick(f.detect_with("claude-code", false)), ("haiku".into(), ModelSource::Config));
}

#[test]
fn a_remapped_claude_code_slot_shows_the_real_model() {
    let f = fixture("claude-remap");
    f.claude_transcript(&[reply("glm-5.4", now() - MIN)]);
    assert_eq!(pick(f.detect("claude-code")), ("glm-5.4".into(), ModelSource::Session));
}

#[test]
fn the_status_line_wins_when_it_is_newer_than_the_last_reply() {
    let f = fixture("statusline");
    let t = now();
    f.claude_transcript(&[reply("claude-sonnet-5-5", t - 30.0 * MIN)]);
    // Launched in a subdir: the capture also keys the repo root.
    let sub = join(&[&f.root, "server"]);
    let payload = json!({
        "session_id": "abc",
        "transcript_path": "/secret/path.jsonl",
        "cwd": sub,
        "model": { "id": "claude-opus-5-5", "display_name": "Opus" },
        "workspace": { "current_dir": sub, "project_dir": sub },
        "cost": { "total_cost_usd": 1.0 }
    });
    let dir = Path::new(&f.state);
    assert!(capture_statusline(payload.to_string().as_bytes(), dir, t as i64).unwrap());
    // The same model again within a minute doesn't rewrite the file.
    assert!(!capture_statusline(payload.to_string().as_bytes(), dir, t as i64 + 5_000).unwrap());
    let stored = std::fs::read_to_string(dir.join(STATUSLINE_MODELS_FILE)).unwrap();
    for leak in ["shop", "server", "abc", "secret", "cost", "Opus"] {
        assert!(!stored.contains(leak), "{leak} kept in the capture: {stored}");
    }
    let p = f.detect("claude-code").unwrap();
    assert_eq!((p.id.as_str(), p.source), ("claude-opus-5-5", ModelSource::Statusline));
    // A newer reply beats an older status line.
    f.claude_transcript(&[reply("claude-sonnet-5-5", t + 1_000.0)]);
    assert_eq!(pick(f.detect("claude-code")), ("claude-sonnet-5-5".into(), ModelSource::Session));
    // Payloads without a model keep nothing.
    assert!(!capture_statusline(br#"{"rate_limits":{}}"#, dir, t as i64).unwrap());
}

#[test]
fn an_old_session_gives_way_to_settings_then_to_the_default() {
    let f = fixture("stale");
    let t = now();
    f.claude_transcript(&[reply("claude-haiku-5-5", t - 3.0 * 24.0 * 60.0 * MIN)]);
    // No settings: the old reply is still the best evidence.
    assert_eq!(pick(f.detect("claude-code")), ("claude-haiku-5-5".into(), ModelSource::Session));
    // Settings name what a new session starts with.
    f.file(&[".claude", "settings.json"], r#"{ "model": "claude-sonnet-5-5" }"#);
    assert_eq!(pick(f.detect("claude-code")), ("claude-sonnet-5-5".into(), ModelSource::Config));
    // Older than two weeks and no settings: the catalog default.
    let g = fixture("ancient");
    g.claude_transcript(&[reply("claude-haiku-5-5", t - 30.0 * 24.0 * 60.0 * MIN)]);
    let p = g.detect("claude-code").unwrap();
    assert_eq!(p.source, ModelSource::Default);
    assert_eq!(Some(p.id), crate::core::catalog::catalog().harness("claude-code").unwrap().default_model.clone());
    assert_eq!(p.observed_at, None);
}

#[test]
fn claude_code_settings_follow_their_precedence() {
    let f = fixture("claude-settings");
    f.file(&[".claude", "settings.json"], r#"{ "model": "opus" }"#);
    assert_eq!(pick(f.detect("claude-code")).0, "opus");
    f.repo_file(&[".claude", "settings.json"], r#"{ "model": "sonnet" }"#);
    assert_eq!(pick(f.detect("claude-code")).0, "sonnet");
    f.repo_file(&[".claude", "settings.local.json"], "{\n  // mine\n  \"model\": \"haiku\",\n}");
    assert_eq!(pick(f.detect("claude-code")).0, "haiku");
    // ANTHROPIC_MODEL in any settings file's env outranks the model setting.
    f.file(&[".claude", "settings.json"], r#"{ "model": "opus", "env": { "ANTHROPIC_MODEL": "glm-5.4" } }"#);
    assert_eq!(pick(f.detect("claude-code")).0, "glm-5.4");
    // "default" means the account's default: no signal.
    let g = fixture("claude-default");
    g.file(&[".claude", "settings.json"], r#"{ "model": "default" }"#);
    assert_eq!(g.detect("claude-code").unwrap().source, ModelSource::Default);
}

fn rollout(f: &Fixture, name: &str, lines: &[serde_json::Value]) {
    let text: Vec<String> = lines.iter().map(|l| l.to_string()).collect();
    f.file(&[".codex", "sessions", "2026", "12", "17", name], &(text.join("\n") + "\n"));
}

#[test]
fn codex_reads_the_latest_turn_context_then_the_active_profile() {
    let f = fixture("codex");
    let t = now();
    let meta = |cwd: &str| json!({ "timestamp": iso(t - 30.0 * MIN), "type": "session_meta", "payload": { "id": "x", "cwd": cwd } });
    let turn = |model: &str, at: f64| json!({ "timestamp": iso(at), "type": "turn_context", "payload": { "cwd": f.root, "model": model, "approval_policy": "on-request" } });
    let message = json!({ "timestamp": iso(t - MIN), "type": "response_item", "payload": { "type": "message", "role": "assistant", "content": [{ "type": "output_text", "text": "\"turn_context\" in a reply" }] } });
    rollout(
        &f,
        "rollout-2026-12-17T10-00-00-a.jsonl",
        &[meta(&f.root), turn("gpt-6.2-sol", t - 20.0 * MIN), turn("gpt-6.3-astra", t - 2.0 * MIN), message],
    );
    // Another project's rollout is newer but isn't this repo.
    rollout(&f, "rollout-2026-12-17T11-00-00-b.jsonl", &[meta("/elsewhere"), turn("gpt-6.1", t)]);
    let p = f.detect("codex").unwrap();
    assert_eq!((p.id.as_str(), p.source), ("gpt-6.3-astra", ModelSource::Session));
    assert_eq!(p.observed_at, Some(iso(t - 2.0 * MIN)));

    let g = fixture("codex-config");
    g.file(
        &[".codex", "config.toml"],
        "# Codex\nmodel = \"gpt-6.2-sol\"\nprofile = \"deep\"\n\n[profiles.deep]\nmodel = \"gpt-6.3-astra\" # hardest work\n\n[profiles.fast]\nmodel = 'gpt-6.2-sol-mini'\n",
    );
    assert_eq!(pick(g.detect("codex")), ("gpt-6.3-astra".into(), ModelSource::Config));
    g.file(&[".codex", "config.toml"], "model = \"gpt-6.2-sol\"\n[profiles.deep]\nmodel = \"gpt-6.3-astra\"\n");
    assert_eq!(pick(g.detect("codex")).0, "gpt-6.2-sol");
    // CODEX_HOME moves the whole dir.
    let mut h = fixture("codex-home");
    h.file(&["elsewhere", "config.toml"], "model = \"gpt-6.1\"\n");
    h.env.insert("CODEX_HOME".into(), h.home.path(&["elsewhere"]));
    assert_eq!(pick(h.detect("codex")).0, "gpt-6.1");
}

#[test]
fn gemini_and_qwen_read_model_name_project_first() {
    for (harness, dir) in [("gemini-cli", ".gemini"), ("qwen-code", ".qwen")] {
        let f = fixture(harness);
        f.file(&[dir, "settings.json"], r#"{ "model": { "name": "user-model" }, "ui": { "theme": "x" } }"#);
        assert_eq!(pick(f.detect(harness)), ("user-model".into(), ModelSource::Config), "{harness}");
        f.repo_file(&[dir, "settings.json"], r#"{ "model": { "name": "project-model" } }"#);
        assert_eq!(pick(f.detect(harness)).0, "project-model", "{harness}");
        // Older flat settings files.
        let g = fixture(&format!("{harness}-flat"));
        g.file(&[dir, "settings.json"], r#"{ "model": "flat-model" }"#);
        assert_eq!(pick(g.detect(harness)).0, "flat-model", "{harness}");
    }
}

#[test]
fn opencode_reads_jsonc_and_dot_opencode_wins() {
    let f = fixture("opencode");
    f.file(
        &[".config", "opencode", "opencode.jsonc"],
        "{\n  \"$schema\": \"https://opencode.ai/config.json\", // the schema\n  /* default */ \"model\": \"anthropic/claude-sonnet-5-5\",\n}\n",
    );
    assert_eq!(pick(f.detect("opencode")), ("anthropic/claude-sonnet-5-5".into(), ModelSource::Config));
    f.repo_file(&["opencode.json"], r#"{ "model": "openai/gpt-6.2-sol" }"#);
    assert_eq!(pick(f.detect("opencode")).0, "openai/gpt-6.2-sol");
    f.repo_file(&[".opencode", "opencode.json"], r#"{ "model": "deepseek/deepseek-v4-pro" }"#);
    assert_eq!(pick(f.detect("opencode")).0, "deepseek/deepseek-v4-pro");
}

#[test]
fn crush_reads_the_large_model() {
    let f = fixture("crush");
    let large = |m: &str| {
        json!({ "models": { "large": { "model": m, "provider": "x" }, "small": { "model": "tiny", "provider": "x" } } })
            .to_string()
    };
    f.file(&[".config", "crush", "crush.json"], &large("global-config"));
    assert_eq!(pick(f.detect("crush")).0, "global-config");
    f.file(&[".local", "share", "crush", "crush.json"], &large("global-data"));
    assert_eq!(pick(f.detect("crush")).0, "global-data");
    f.repo_file(&[".crush.json"], &large("project"));
    assert_eq!(pick(f.detect("crush")).0, "project");
    f.repo_file(&[".crush", "crush.json"], &large("workspace"));
    assert_eq!(pick(f.detect("crush")).0, "workspace");
}

#[test]
fn kimi_resolves_the_default_alias() {
    let f = fixture("kimi");
    f.file(
        &[".kimi-code", "config.toml"],
        "default_model = \"kimi-code/k3\"\ndefault_permission_mode = \"manual\"\n\n[providers.\"managed:kimi-code\"]\ntype = \"kimi\"\n\n[models.\"kimi-code/k3\"]\nprovider = \"managed:kimi-code\"\nmodel = \"kimi-k3\"\nmax_context_size = 262144\n",
    );
    assert_eq!(pick(f.detect("kimi-code")), ("kimi-k3".into(), ModelSource::Config));
    // The older Kimi CLI's file, alias without a table.
    let g = fixture("kimi-legacy");
    g.file(&[".kimi", "config.toml"], "default_model = \"kimi-k2.7-code\"\n");
    assert_eq!(pick(g.detect("kimi-code")).0, "kimi-k2.7-code");
}

#[test]
fn copilot_ignores_auto_and_the_repo_wins() {
    let f = fixture("copilot");
    f.file(&[".copilot", "settings.json"], r#"{ "model": "auto" }"#);
    assert_eq!(f.detect("copilot-cli"), None, "auto names no model, and Copilot CLI has no catalog default");
    f.file(&[".copilot", "settings.json"], r#"{ "model": "claude-sonnet-5-5" }"#);
    assert_eq!(pick(f.detect("copilot-cli")).0, "claude-sonnet-5-5");
    f.repo_file(&[".github", "copilot", "settings.json"], r#"{ "model": "gpt-6.2-sol" }"#);
    assert_eq!(pick(f.detect("copilot-cli")).0, "gpt-6.2-sol");
}

#[test]
fn grok_build_reads_the_default_model_table() {
    let f = fixture("grok");
    f.file(
        &[".grok", "config.toml"],
        "[models]\ndefault = \"grok-4.7\"\nweb_search = \"grok-4.7\"\n\n[model.\"grok-4.7\"]\nmodel = \"grok-4.7-0915\"\nbase_url = \"https://api.x.ai/v1\"\n",
    );
    assert_eq!(pick(f.detect("grok-build-cli")), ("grok-4.7-0915".into(), ModelSource::Config));
    let g = fixture("grok-plain");
    g.file(&[".grok", "config.toml"], "[models]\ndefault = \"grok-build\"\n");
    assert_eq!(pick(g.detect("grok-build-cli")).0, "grok-build");
}

#[test]
fn harnesses_without_a_local_signal() {
    let f = fixture("none");
    // Amp routes models itself; Aider names no default: nothing to say.
    assert_eq!(f.detect("amp"), None);
    assert_eq!(f.detect("aider"), None);
    // A harness with a catalog default but nothing local.
    let p = f.detect("qwen-code").unwrap();
    assert_eq!(p.source, ModelSource::Default);
}

#[test]
fn toml_and_jsonc_readers() {
    let t = Toml::parse(
        "a = \"1\" # c\n'b.c' = 'x#y'\nd.e = \"two\"\n[t.\"x.y\"]\nk = \"v\\\"q\"\n[[arr]]\nk = \"skip\"\n[u]\nn = 3\n",
    );
    assert_eq!(t.get(&["a"]), Some("1"));
    assert_eq!(t.get(&["b.c"]), Some("x#y"));
    assert_eq!(t.get(&["d", "e"]), Some("two"));
    assert_eq!(t.get(&["t", "x.y", "k"]), Some("v\"q"));
    assert_eq!(t.get(&["k"]), None);
    assert_eq!(t.get(&["u", "n"]), None);
    let v: Value = serde_json::from_str(&strip_jsonc(
        "{ \"url\": \"https://x//y\", /* c */ \"a\": [1, 2,], // end\n \"s\": \"/*not*/\", }",
    ))
    .unwrap();
    assert_eq!(v, json!({ "url": "https://x//y", "a": [1, 2], "s": "/*not*/" }));
}

fn pack_with(model: Option<ModelPick>) -> ContextPack {
    ContextPack { model, ..crate::core::test_helpers::pack() }
}

fn picked(id: &str, harness: &str, source: ModelSource) -> Option<ModelPick> {
    Some(ModelPick { id: id.into(), source, harness: harness.into(), observed_at: None })
}

#[test]
fn the_compiler_uses_the_pack_model_only_for_its_harness() {
    let claude = Target::agent(AgentKind::ClaudeCode);
    let pack = pack_with(picked("claude-haiku-5-5", "claude-code", ModelSource::Session));
    assert_eq!(for_target(&pack, &claude), Some("claude-haiku-5-5".into()));
    assert_eq!(for_target(&pack, &Target::agent(AgentKind::Codex)), None);
    let default = pack_with(picked("claude-opus-5-5", "claude-code", ModelSource::Default));
    assert_eq!(for_target(&default, &claude), None);
}

fn compiled_profile(target: Target, model: Option<ModelPick>) -> String {
    use crate::core::compile::{CompileOptions, compile};
    use crate::core::test_helpers::{FakeLlm, intent_reply};
    let llm = FakeLlm::replies(&[intent_reply(json!({ "outcome": "Add a settings screen." }))]);
    let req = CompileRequest {
        utterance: "add a settings screen".into(),
        target,
        context: pack_with(model),
        mode: None,
        learn: None,
        answers: None,
    };
    let options = CompileOptions {
        llm: &llm,
        lexicons: crate::core::builtin_lexicons(),
        cancel: None,
        prefs: Default::default(),
        user_terms: &[],
        on_stage: None,
    };
    match compile(&req, &options).unwrap() {
        CompileResult::Prompt(p) => p.profile,
        CompileResult::Question(_) => panic!("expected a prompt"),
    }
}

#[test]
fn a_model_led_harness_takes_its_layout_from_the_detected_model() {
    let opencode = || crate::core::catalog::target_for("opencode").unwrap();
    let none = compiled_profile(opencode(), None);
    let claude = compiled_profile(opencode(), picked("anthropic/claude-sonnet-5-5", "opencode", ModelSource::Config));
    let gpt = compiled_profile(opencode(), picked("openai/gpt-6.2-sol", "opencode", ModelSource::Config));
    assert_eq!(claude, "opencode/xml@1");
    assert_eq!(gpt, "opencode/md@1");
    assert_ne!(none, claude);
    // An explicit model on the request wins over the detected one.
    let explicit = Target { model: Some("openai/gpt-6.2-sol".into()), ..opencode() };
    let won = compiled_profile(explicit, picked("anthropic/claude-sonnet-5-5", "opencode", ModelSource::Config));
    assert_eq!(won, "opencode/md@1");
}

#[test]
fn ensure_reads_the_target_harness_when_the_pack_has_another() {
    let f = fixture("ensure");
    f.file(&[".config", "opencode", "opencode.json"], r#"{ "model": "openai/gpt-6.2-sol" }"#);
    let mut pack = pack_with(picked("claude-opus-5-5", "claude-code", ModelSource::Session));
    pack.project = Some(ProjectPick {
        name: "shop".into(),
        root: Some(f.root.clone()),
        github: None,
        source: ProjectSource::Cwd,
        confidence: 1.0,
        used: true,
        reason: "cwd".into(),
        alternatives: Vec::new(),
    });
    let options = EnsureOptions {
        home: f.home.0.clone(),
        env: HashMap::new(),
        read_sessions: true,
        statusline_dir: Some(f.state.clone()),
    };
    let opencode = crate::core::catalog::target_for("opencode").unwrap();
    ensure(&mut pack, &opencode, &options);
    assert_eq!(
        pack.model.as_ref().map(|m| (m.id.as_str(), m.harness.as_str())),
        Some(("openai/gpt-6.2-sol", "opencode"))
    );
    // A request that names its model is left alone.
    let mut other = pack_with(None);
    ensure(&mut other, &Target { model: Some("x".into()), ..opencode }, &options);
    assert_eq!(other.model, None);
}

fn sqlite_fixture(name: &str) -> String {
    format!("{}/tests/fixtures/sqlite/{name}", env!("CARGO_MANIFEST_DIR"))
}

#[test]
fn grok_build_app_reads_the_agent_model_from_state_vscdb() {
    let f = fixture("cursor-app");
    let dir = f.home.path(&["Library", "Application Support", "Cursor", "User", "globalStorage"]);
    std::fs::create_dir_all(&dir).unwrap();
    let db = join(&[&dir, "state.vscdb"]);
    std::fs::copy(sqlite_fixture("plain.vscdb"), &db).unwrap();
    let p = f.detect("cursor").unwrap();
    assert_eq!((p.id.as_str(), p.source, p.harness.as_str()), ("claude-sonnet-5-5", ModelSource::Config, "cursor"));
    assert!(p.observed_at.is_some());
    // The editor running: the newer choice is only in the WAL. The cache notices the new stamp.
    std::fs::copy(sqlite_fixture("wal.vscdb"), &db).unwrap();
    std::fs::copy(sqlite_fixture("wal.vscdb-wal"), format!("{db}-wal")).unwrap();
    assert_eq!(pick(f.detect("cursor")).0, "grok-4.7");
    // Linux keeps it under ~/.config.
    let g = fixture("cursor-linux");
    let linux = g.home.path(&[".config", "Cursor", "User", "globalStorage", "state.vscdb"]);
    std::fs::create_dir_all(dirname(&linux)).unwrap();
    std::fs::copy(sqlite_fixture("plain.vscdb"), &linux).unwrap();
    assert_eq!(pick(g.detect("cursor")).0, "claude-sonnet-5-5");
    // No editor data: Grok Build has no catalog default, so nothing.
    assert_eq!(fixture("cursor-none").detect("cursor"), None);
}

#[test]
fn cursor_auto_modes_name_no_model() {
    for auto in ["auto", "Auto", "auto-smart", "default", ""] {
        assert_eq!(cursor_model(Some(auto)), None, "{auto}");
    }
    assert_eq!(cursor_model(Some("claude-opus-4-8[context=1m]")), Some("claude-opus-4-8[context=1m]".into()));
}

#[test]
fn cursor_cli_reads_cli_config_model_only() {
    let mut f = fixture("cursor-cli");
    let config = |model: serde_json::Value| {
        json!({ "authInfo": { "email": "someone@example.com", "accessToken": "not-real" }, "model": model, "hasChangedDefaultModel": true })
            .to_string()
    };
    f.file(
        &[".cursor", "cli-config.json"],
        &config(json!({ "modelId": "grok-4.7", "displayModelId": "grok-4.7-high" })),
    );
    assert_eq!(pick(f.detect("cursor-cli")), ("grok-4.7-high".into(), ModelSource::Config));
    f.file(&[".cursor", "cli-config.json"], &config(json!({ "modelId": "gpt-6.2-sol", "displayModelId": "auto" })));
    assert_eq!(pick(f.detect("cursor-cli")).0, "gpt-6.2-sol");
    f.file(&[".cursor", "cli-config.json"], &config(json!({ "modelId": "auto-smart" })));
    assert_eq!(f.detect("cursor-cli"), None);
    f.file(&["elsewhere", "cli-config.json"], &config(json!({ "modelId": "claude-sonnet-5-5" })));
    f.env.insert("CURSOR_CONFIG_DIR".into(), f.home.path(&["elsewhere"]));
    assert_eq!(pick(f.detect("cursor-cli")).0, "claude-sonnet-5-5");
}

#[test]
fn t3_code_reads_its_default_then_the_inner_agent_session() {
    let mut f = fixture("t3");
    f.file(
        &[".t3", "userdata", "settings.json"],
        r#"{ "defaultModelSelection": { "instanceId": "codex", "model": "gpt-6.3-astra" }, "cloudSpeechCredentials": { "openai": "not-real" } }"#,
    );
    assert_eq!(pick(f.detect("t3-code")), ("gpt-6.3-astra".into(), ModelSource::Config));
    // A thread in this project ran Claude Code a minute ago: that's the model in use.
    f.claude_transcript(&[reply("claude-opus-5-5", now() - MIN)]);
    assert_eq!(pick(f.detect("t3-code")), ("claude-opus-5-5".into(), ModelSource::Session));
    assert_eq!(pick(f.detect_with("t3-code", false)).0, "gpt-6.3-astra");
    f.file(
        &["t3home", "userdata", "settings.json"],
        r#"{ "defaultModelSelection": { "instanceId": "claudeAgent", "model": "claude-haiku-5-5" } }"#,
    );
    f.env.insert("T3CODE_HOME".into(), f.home.path(&["t3home"]));
    assert_eq!(pick(f.detect_with("t3-code", false)).0, "claude-haiku-5-5");
}

#[test]
fn paradev_reads_the_inner_agent_session() {
    let f = fixture("paradev");
    assert_eq!(f.detect("paradev"), None);
    let t = now();
    rollout(
        &f,
        "rollout-2026-12-17T12-00-00-p.jsonl",
        &[
            json!({ "timestamp": iso(t - 10.0 * MIN), "type": "session_meta", "payload": { "id": "p", "cwd": f.root } }),
            json!({ "timestamp": iso(t - 3.0 * MIN), "type": "turn_context", "payload": { "cwd": f.root, "model": "gpt-6.2-sol" } }),
        ],
    );
    let p = f.detect("paradev").unwrap();
    assert_eq!((p.id.as_str(), p.source, p.harness.as_str()), ("gpt-6.2-sol", ModelSource::Session, "paradev"));
}

#[test]
fn web_tabs_and_devin_desktop_have_no_local_reader() {
    let f = fixture("web");
    // Web tabs keep their choice in the browser; the Mac app reads the page's picker instead.
    assert_eq!(f.detect("grok-build-web"), None);
    assert_eq!(f.detect("t3-chat"), None);
    // No source confirms where Devin Desktop keeps its model: only the catalog default.
    let p = f.detect("devin-desktop").unwrap();
    assert_eq!((p.id.as_str(), p.source), ("swe-1.6", ModelSource::Default));
}
