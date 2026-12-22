//! `sotto "ramble"`: gather, compile, print. Returns the process exit code.

use super::runtime::{CompileRun, Runtime};
use super::style::{StatusLine, Style, is_tty};
use crate::cancel::Cancel;
use crate::contracts::*;
use crate::core::compile::{Stage, question_id};
use crate::error::Error;
use std::collections::HashMap;
use std::io::{BufRead, Write};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

pub struct CompileFlags {
    pub utterance: String,
    pub target: Option<String>,
    pub model: Option<String>,
    pub learn: bool,
    pub json: bool,
    pub answer: Option<String>,
    pub cwd: String,
}

fn stage_text(stage: Stage) -> &'static str {
    match stage {
        Stage::Lexicon => "Finding the right words",
        Stage::Intent => "Working out what you mean",
        Stage::Question => "Checking for ambiguity",
        Stage::Render => "Writing the prompt",
        Stage::Fidelity => "Checking nothing got lost",
    }
}

static INTERRUPTED: AtomicBool = AtomicBool::new(false);

extern "C" fn on_interrupt(_: libc::c_int) {
    INTERRUPTED.store(true, Ordering::SeqCst);
}

/// Ctrl-C cancels the compile (its model request is dropped) instead of killing the process mid-write.
fn cancel_on_interrupt(cancel: &Cancel) {
    // SAFETY: the handler only stores to an atomic, which is async-signal-safe.
    unsafe {
        libc::signal(libc::SIGINT, on_interrupt as *const () as libc::sighandler_t);
    }
    let cancel = cancel.clone();
    std::thread::spawn(move || {
        while !INTERRUPTED.load(Ordering::SeqCst) {
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
        cancel.cancel();
    });
}

pub fn run_compile(runtime: &Arc<Runtime>, flags: &CompileFlags) -> Result<i32, Error> {
    let status = StatusLine::new();
    let cancel = Cancel::new();
    cancel_on_interrupt(&cancel);
    let result = run(runtime, flags, &status, &cancel);
    status.clear();
    result
}

fn run(runtime: &Arc<Runtime>, flags: &CompileFlags, status: &StatusLine, cancel: &Cancel) -> Result<i32, Error> {
    status.set("Reading the repo");
    // Open the model connection while the repo is read; warm never fails, and the compile reuses it.
    let warmer = runtime.clone();
    std::thread::spawn(move || warmer.warm());
    let context = runtime.gather_context(Some(flags.cwd.clone()), None, None);
    let mut request = CompileRequest {
        utterance: flags.utterance.clone(),
        target: choose_target(flags.target.as_deref(), &context, &runtime.get_config().default_target, runtime.env()),
        context: context.clone(),
        mode: None,
        learn: flags.learn.then_some(true),
        answers: None,
    };
    if let Some(answer) = flags.answer.as_deref().filter(|a| !a.is_empty()) {
        request.answers = Some([(question_id(&flags.utterance), answer.to_string())].into_iter().collect());
    }
    let (mut result, mut model) = compile_once(runtime, &request, flags.model.as_deref(), cancel, status)?;

    // One clarifying question at most; answer it here when a person is at the keyboard.
    if let CompileResult::Question(q) = &result
        && !flags.json
        && is_tty(0)
        && is_tty(2)
    {
        let Some(answer) = ask(q, Style::for_fd(2)) else { return Ok(130) };
        request.answers = Some([(q.id.clone(), answer)].into_iter().collect());
        (result, model) = compile_once(runtime, &request, flags.model.as_deref(), cancel, status)?;
    }

    let mut out = std::io::stdout();
    if flags.json {
        let mut value = serde_json::to_value(&result).unwrap_or_default();
        if let Some(map) = value.as_object_mut() {
            map.insert("model".into(), serde_json::json!(model));
        }
        let _ = writeln!(out, "{}", serde_json::to_string_pretty(&value).unwrap_or_default());
        return Ok(if matches!(result, CompileResult::Prompt(_)) { 0 } else { 3 });
    }
    match &result {
        CompileResult::Question(q) => {
            eprintln!(
                "{}\nAnswer with: sotto {} --answer \"<choice>\"",
                question_text(q, Style::for_fd(2)),
                serde_json::to_string(&flags.utterance).unwrap_or_default()
            );
            Ok(3)
        }
        CompileResult::Prompt(p) => {
            print_prompt(p, &model, &context);
            Ok(0)
        }
    }
}

/// `sotto suggest "<draft>"`: the expert rewrite of a prompt draft, as the app's type-ahead coach offers it.
/// Prints the rewrite to stdout (nothing when there's nothing worth offering) and what changed to stderr.
pub fn run_suggest(runtime: &Arc<Runtime>, flags: &CompileFlags) -> Result<i32, Error> {
    let status = StatusLine::new();
    let cancel = Cancel::new();
    cancel_on_interrupt(&cancel);
    status.set("Reading the repo");
    let warmer = runtime.clone();
    std::thread::spawn(move || warmer.warm());
    let context = runtime.gather_context(Some(flags.cwd.clone()), None, None);
    let target = choose_target(flags.target.as_deref(), &context, &runtime.get_config().default_target, runtime.env());
    status.set("Writing the prompt");
    let run = CompileRun { model: flags.model.as_deref(), cancel: Some(&cancel), on_stage: None, on_partial: None };
    let result = runtime.suggest(&flags.utterance, &target, context, &run);
    status.clear();
    if result.is_err() && cancel.is_cancelled() {
        return Err(Error::Aborted);
    }
    let result = result?;
    let mut out = std::io::stdout();
    if flags.json {
        let _ = writeln!(out, "{}", serde_json::to_string_pretty(&result).unwrap_or_default());
        return Ok(0);
    }
    if !result.worth {
        eprintln!("No suggestion: the draft is fine as it is, or isn't a request to rewrite.");
        return Ok(0);
    }
    let _ = writeln!(out, "{}", result.prompt);
    if is_tty(2) {
        let e = Style::for_fd(2);
        let mut lines = vec![String::new(), format!("  {}", e.bold(&result.gist))];
        for up in &result.upgrades {
            lines.push(format!("  you wrote \"{}\" → {}  {}", up.said, e.bold(&up.term), e.dim(&up.why)));
        }
        eprintln!("{}", lines.join("\n"));
    }
    Ok(0)
}

fn compile_once(
    runtime: &Runtime,
    request: &CompileRequest,
    model: Option<&str>,
    cancel: &Cancel,
    status: &StatusLine,
) -> Result<(CompileResult, String), Error> {
    let on_stage = |stage: Stage, _: Option<&str>| status.set(stage_text(stage));
    let result = runtime
        .compile(request, &CompileRun { model, cancel: Some(cancel), on_stage: Some(&on_stage), on_partial: None });
    status.clear();
    if result.is_err() && cancel.is_cancelled() {
        return Err(Error::Aborted);
    }
    result
}

/// --target wins; then the agent whose shell we're running in (each sets a marker env var: Claude Code
/// CLAUDECODE=1, Gemini CLI GEMINI_CLI=1, Codex CODEX_THREAD_ID); then the agent whose session we read;
/// then the configured default.
pub fn choose_target(
    flag: Option<&str>,
    context: &ContextPack,
    fallback: &Target,
    env: &HashMap<String, String>,
) -> Target {
    if let Some(target) = flag.and_then(crate::core::catalog::target_for) {
        return target;
    }
    let var = |k: &str| env.get(k).map(String::as_str).unwrap_or("");
    if var("CLAUDECODE") == "1" {
        return Target::agent(AgentKind::ClaudeCode);
    }
    if var("GEMINI_CLI") == "1" {
        return Target::agent(AgentKind::GeminiCli);
    }
    if !var("CODEX_THREAD_ID").is_empty() {
        return Target::agent(AgentKind::Codex);
    }
    if let Some(session) = &context.session {
        return Target::agent(session.agent);
    }
    fallback.clone()
}

fn print_prompt(result: &CompiledPrompt, model: &str, context: &ContextPack) {
    let s = Style::for_fd(1);
    // The prompt goes to stdout alone, so `sotto "…" | pbcopy` copies exactly the prompt.
    let prompt = if is_tty(1) { highlight_terms(&result.prompt, result, s) } else { result.prompt.clone() };
    let _ = writeln!(std::io::stdout(), "{prompt}");
    if !is_tty(2) {
        return;
    }
    let e = Style::for_fd(2);
    let mut lines = vec![String::new()];
    for term in &result.terms {
        lines.push(format!("  {}  {}", e.bold(&term.term), e.dim(&format!("settles {}", term.settles))));
        if let Some(gloss) = &term.gloss {
            lines.push(format!("  {}  {}", " ".repeat(crate::js::len16(&term.term)), e.dim(gloss)));
        }
    }
    // What the prompt says in the field's terms instead of the speaker's words, so the terms can be learned.
    for up in &result.upgrades {
        lines.push(format!("  you said \"{}\" → {}  {}", up.said, e.bold(&up.term), e.dim(&up.why)));
    }
    let fidelity = &result.fidelity;
    let kept = if fidelity.specifics_preserved { "your words kept" } else { "some of your words were rephrased" };
    let seconds = format!("{:.1} s", result.timings.total_ms as f64 / 1000.0);
    let mut facts = vec![result.profile.as_str(), model, seconds.as_str(), kept];
    if let Some(repo) = &context.repo {
        facts.push(&repo.name);
    }
    let facts: Vec<&str> = facts.into_iter().filter(|f| !f.is_empty()).collect();
    lines.push(e.dim(&format!("  {}", facts.join(" · "))));
    if !fidelity.untraced_claims.is_empty() {
        lines.push(e.dim(&format!("  not from what you said: {}", fidelity.untraced_claims.join("; "))));
    }
    eprintln!("{}", lines.join("\n"));
}

fn highlight_terms(prompt: &str, result: &CompiledPrompt, s: Style) -> String {
    let mut text = prompt.to_string();
    let mut words: Vec<&str> = result.terms.iter().map(|t| t.term.as_str()).collect();
    words
        .extend(result.upgrades.iter().map(|u| u.term.as_str()).filter(|t| !result.terms.iter().any(|x| x.term == *t)));
    for term in words {
        let pattern = format!(r"(?i)(?-u:\b){}(?-u:\b)", regex::escape(term));
        if let Ok(re) = regex::Regex::new(&pattern) {
            text = re.replace_all(&text, |c: &regex::Captures| s.bold(&c[0])).into_owned();
        }
    }
    text
}

fn question_text(q: &ClarifyingQuestion, s: Style) -> String {
    let options: Vec<String> =
        q.options.iter().enumerate().map(|(i, o)| format!("  {}  {o}", s.bold(&(i + 1).to_string()))).collect();
    format!("{}\n{}\n{}", s.bold(&q.question), options.join("\n"), s.dim(&format!("  {}", q.why)))
}

/// Number picks an option; anything else is taken as a free answer. Empty input cancels.
fn ask(q: &ClarifyingQuestion, s: Style) -> Option<String> {
    eprintln!("{}", question_text(q, s));
    eprint!("{}", s.dim("  Pick a number or type your answer: "));
    let mut line = String::new();
    std::io::stdin().lock().read_line(&mut line).ok()?;
    let raw = crate::js::trim(&line);
    if raw.is_empty() {
        return None;
    }
    match raw.parse::<usize>() {
        Ok(i) if i >= 1 && i <= q.options.len() => Some(q.options[i - 1].clone()),
        _ => Some(raw.to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn target_flag_then_agent_shell_then_session_then_default() {
        let pack = ContextPack {
            session: Some(SessionContext { agent: AgentKind::Codex, recent_turns: Vec::new() }),
            ..Default::default()
        };
        let fallback = Target::agent(AgentKind::Cursor);
        let claude: HashMap<String, String> = [("CLAUDECODE".to_string(), "1".to_string())].into();
        assert_eq!(choose_target(Some("gemini-cli"), &pack, &fallback, &claude), Target::agent(AgentKind::GeminiCli));
        assert_eq!(choose_target(None, &pack, &fallback, &claude), Target::agent(AgentKind::ClaudeCode));
        assert_eq!(choose_target(None, &pack, &fallback, &HashMap::new()), Target::agent(AgentKind::Codex));
        assert_eq!(choose_target(None, &ContextPack::default(), &fallback, &HashMap::new()), fallback);
    }
}
