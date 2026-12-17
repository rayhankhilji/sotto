//! Previews while the model's reply streams in: the prompt as far as the reply goes, rendered by the same
//! code as the final prompt, so the person sees it build instead of waiting for the whole reply.

use super::intent::{RawIntent, parse_intent};
use crate::contracts::TextSink;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, mpsc};
use std::time::{Duration, Instant};

/// At most one preview per this long, so a fast stream doesn't flood the app with redraws.
const GAP: Duration = Duration::from_millis(80);

/// The longest prefix of a streaming JSON object that ends after a complete member, closed so it parses:
/// `{"outcome":"Fix it.","specifics":["a","b` gives `{"outcome":"Fix it.","specifics":["a"]}`. None until the
/// first member is complete. A model's `<think>` block before the object is skipped.
pub fn partial_json(text: &str) -> Option<String> {
    let after_think = match (text.rfind("<think>"), text.rfind("</think>")) {
        (Some(open), None) if open < text.find('{').unwrap_or(usize::MAX) => return None,
        (_, Some(close)) => &text[close + "</think>".len()..],
        _ => text,
    };
    let start = after_think.find('{')?;
    let json = &after_think[start..];
    let mut stack: Vec<u8> = Vec::new();
    let (mut in_string, mut escaped) = (false, false);
    let mut cut: Option<(usize, Vec<u8>)> = None;
    for (i, &b) in json.as_bytes().iter().enumerate() {
        if in_string {
            match b {
                _ if escaped => escaped = false,
                b'\\' => escaped = true,
                b'"' => in_string = false,
                _ => {}
            }
            continue;
        }
        match b {
            b'"' => in_string = true,
            b'{' | b'[' => stack.push(b),
            b'}' | b']' => {
                stack.pop();
                if stack.is_empty() {
                    return Some(json[..=i].to_string());
                }
            }
            b',' => cut = Some((i, stack.clone())),
            _ => {}
        }
    }
    let (at, open) = cut?;
    let mut closed = json[..at].to_string();
    closed.extend(open.iter().rev().map(|&b| if b == b'{' { '}' } else { ']' }));
    Some(closed)
}

/// Run `call` with a sink for its streaming reply; meanwhile, on another thread, render each newer complete
/// prefix of the reply with `render` and hand the prompt to `emit` (skipping repeats). Every preview is
/// emitted before this returns, so none can arrive after the final result.
pub fn with_previews<T>(
    call: impl FnOnce(TextSink) -> T,
    render: &(dyn Fn(&RawIntent) -> Option<String> + Sync),
    emit: &(dyn Fn(&str) + Sync),
) -> T {
    let (tx, rx) = mpsc::channel::<String>();
    let done = AtomicBool::new(false);
    std::thread::scope(|scope| {
        let done = &done;
        scope.spawn(move || {
            let mut shown = String::new();
            let mut last: Option<Instant> = None;
            while let Ok(mut json) = rx.recv() {
                // Wait out the gap, keeping only the newest prefix; stop as soon as the reply is complete.
                let until = last.map(|at| at + GAP);
                loop {
                    let wait = until.map_or(Duration::ZERO, |u| u.saturating_duration_since(Instant::now()));
                    match rx.recv_timeout(wait) {
                        Ok(newer) => json = newer,
                        Err(mpsc::RecvTimeoutError::Timeout) => break,
                        Err(mpsc::RecvTimeoutError::Disconnected) => return,
                    }
                }
                if done.load(Ordering::SeqCst) {
                    return;
                }
                let Some(prompt) = parse_intent(&json).ok().and_then(|raw| render(&raw)) else { continue };
                if prompt != shown && !done.load(Ordering::SeqCst) {
                    emit(&prompt);
                    shown = prompt;
                    last = Some(Instant::now());
                }
            }
        });
        let sent = Arc::new(AtomicUsize::new(0));
        let sink = TextSink(Arc::new(move |text: &str| {
            if let Some(json) = partial_json(text)
                && json.len() > sent.load(Ordering::SeqCst)
            {
                sent.store(json.len(), Ordering::SeqCst);
                let _ = tx.send(json);
            }
        }));
        let out = call(sink);
        done.store(true, Ordering::SeqCst);
        out
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::{AgentPrefs, CompileRequest, CompileResult, Llm, LlmRequest, LlmResponse};
    use crate::core::builtin_lexicons;
    use crate::core::compile::{CompileOptions, compile, compile_streaming};
    use crate::core::test_helpers::{intent_reply, pack};
    use crate::error::Error;
    use serde_json::{Value, json};
    use std::sync::Mutex;

    #[test]
    fn partial_json_closes_after_the_last_complete_member() {
        assert_eq!(partial_json(r#"{"outcome":"Fix it"#), None);
        assert_eq!(
            partial_json(r#"{"outcome":"Fix it.","specifics":["a","b"#).as_deref(),
            Some(r#"{"outcome":"Fix it.","specifics":["a"]}"#)
        );
        assert_eq!(partial_json(r#"{"outcome":"a, b","sym"#).as_deref(), Some(r#"{"outcome":"a, b"}"#));
        assert_eq!(
            partial_json(r#"{"o":"x","terms":[{"id":"a\",b","use":"u"#).as_deref(),
            Some(r#"{"o":"x","terms":[{"id":"a\",b"}]}"#)
        );
        assert_eq!(partial_json("```json\n{\"o\":\"x\"}\n```").as_deref(), Some(r#"{"o":"x"}"#));
        assert_eq!(partial_json(r#"<think>{"no":1,"#), None);
        assert_eq!(partial_json(r#"<think>hm, ok</think>{"o":"x","p":"#).as_deref(), Some(r#"{"o":"x"}"#));
        // Every prefix of a real reply closes into JSON or nothing.
        let reply = r#"{"outcome":"Build a loop pedal.","specifics":["four loops","a [beat] light"],"terms":[{"id":"audio/q","use":"snap, then {play}"}],"scope":"normal"}"#;
        for end in 0..=reply.len() {
            if let Some(json) = partial_json(&reply[..end]) {
                assert!(serde_json::from_str::<Value>(&json).is_ok(), "{json}");
            }
        }
    }

    /// A model whose reply streams in a few characters at a time.
    struct Streaming(String);

    impl Llm for Streaming {
        fn id(&self) -> String {
            "fake/streaming".into()
        }
        fn complete(&self, request: &LlmRequest) -> Result<LlmResponse, Error> {
            if let Some(sink) = &request.on_text {
                for end in (7..self.0.len()).step_by(7) {
                    (sink.0)(&self.0[..end]);
                    std::thread::sleep(Duration::from_millis(2));
                }
            }
            Ok(LlmResponse { text: self.0.clone(), usage: None, ms: 5 })
        }
    }

    #[test]
    fn a_streaming_compile_previews_the_prompt_and_ends_with_the_same_result() {
        let reply = intent_reply(json!({
            "outcome": "Make the scroll on the dashboard smooth.",
            "specifics": ["it stutters when the chart redraws", "worse on the laptop"],
            "constraints": ["Keep the existing chart library."],
            "doneWhen": ["Scrolling the dashboard holds 60 fps while charts update."],
        }));
        let req = CompileRequest {
            utterance:
                "the dashboard scroll stutters when the chart redraws, worse on the laptop, keep the chart library"
                    .into(),
            target: serde_json::from_value(json!({ "agent": "claude-code" })).unwrap(),
            context: pack(),
            mode: None,
            learn: None,
            answers: None,
        };
        let llm = Streaming(reply);
        let options = CompileOptions {
            llm: &llm,
            lexicons: builtin_lexicons(),
            cancel: None,
            prefs: AgentPrefs::default(),
            user_terms: &[],
            on_stage: None,
        };
        let previews = Mutex::new(Vec::new());
        let emit = |prompt: &str| previews.lock().unwrap().push(prompt.to_string());
        let CompileResult::Prompt(streamed) = compile_streaming(&req, &options, Some(&emit)).unwrap() else { panic!() };
        let CompileResult::Prompt(plain) = compile(&req, &options).unwrap() else { panic!() };
        assert_eq!(streamed.prompt, plain.prompt, "streaming doesn't change the result");
        let previews = previews.into_inner().unwrap();
        assert!(!previews.is_empty());
        assert!(previews[0].contains("Make the scroll on the dashboard smooth."), "{}", previews[0]);
    }

    #[test]
    fn previews_render_newer_prefixes_and_all_arrive_before_the_call_returns() {
        let emitted = Mutex::new(Vec::new());
        let render = |raw: &RawIntent| Some(format!("{} ({} specifics)", raw.outcome, raw.specifics.len()));
        let emit = |prompt: &str| emitted.lock().unwrap().push(prompt.to_string());
        let out = with_previews(
            |sink| {
                let reply = r#"{"outcome":"Fix the lag.","specifics":["on scroll","on resize"],"scope":"minimal"}"#;
                for end in 1..=reply.len() {
                    (sink.0)(&reply[..end]);
                    if reply.as_bytes()[end - 1] == b',' {
                        std::thread::sleep(GAP * 2);
                    }
                }
                "final"
            },
            &render,
            &emit,
        );
        assert_eq!(out, "final");
        let emitted = emitted.into_inner().unwrap();
        assert!(!emitted.is_empty());
        assert_eq!(emitted[0], "Fix the lag. (0 specifics)");
        assert!(emitted.windows(2).all(|w| w[0] != w[1]));
    }
}
