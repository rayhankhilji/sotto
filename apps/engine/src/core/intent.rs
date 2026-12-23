//! The structured brief: a reply that fills the brief's fields instead of writing the prompt (the shape Sotto asked for
//! before the model authored prompts itself). The deterministic renderer turns it into a prompt; restored history
//! and models that answer in this shape still compile through it.

use crate::cancel::Cancel;
use crate::contracts::{Llm, Scope};
use crate::error::{CompileCode, Error};
use crate::js;
use serde_json::Value;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct RawTerm {
    pub id: String,
    pub replaces: String,
    pub use_: String,
}

/// One place the model wrote a precise term in place of the speaker's lay wording, as it reported it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RawUpgrade {
    pub said: String,
    pub term: String,
    pub why: String,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct RawIntent {
    pub outcome: String,
    pub symptom: String,
    pub specifics: Vec<String>,
    pub constraints: Vec<String>,
    pub avoid: Vec<String>,
    pub done_when: Vec<String>,
    pub keep: Vec<String>,
    pub suggestions: Vec<String>,
    pub scope: Scope,
    pub terms: Vec<RawTerm>,
    pub question: String,
    pub options: Vec<String>,
    pub why: String,
    /// Suggestions a specialist in this kind of work would make for this request; rendered labelled, never as
    /// the speaker's requirements.
    pub specialist: Vec<String>,
    /// The work type the model picked from <work_types>, when the cues found none.
    pub work_type: String,
    /// Lay wording the model replaced with the field's terms (vocabulary "upgrade" only).
    pub upgrades: Vec<RawUpgrade>,
}

fn clean_strings(v: Option<&Value>) -> Vec<String> {
    let list: Vec<&Value> = match v {
        Some(Value::Array(a)) => a.iter().collect(),
        Some(s @ Value::String(_)) => vec![s],
        _ => Vec::new(),
    };
    let mut out: Vec<String> = Vec::new();
    for item in list {
        let Value::String(s) = item else { continue };
        let s = js::trim(s);
        if !s.is_empty() && !out.iter().any(|o| o == s) {
            out.push(s.to_string());
        }
    }
    out
}

fn clean_string(v: Option<&Value>) -> String {
    match v {
        Some(Value::String(s)) => js::trim(s).to_string(),
        _ => String::new(),
    }
}

/// Pull the JSON object out of a model reply: drops <think> blocks and code fences, takes the outermost braces.
pub fn extract_json(text: &str) -> Option<String> {
    let no_think = js::replace_all(crate::js_re!(r"(?is)<think>.*?</think>"), text, "");
    let start = no_think.find('{')?;
    let end = no_think.rfind('}')?;
    if end <= start {
        return None;
    }
    Some(no_think[start..=end].to_string())
}

pub type ParseResult = Result<RawIntent, Vec<String>>;

/// Validate a model reply at the boundary: lenient where meaning is unambiguous, strict where the brief
/// would be wrong.
pub fn parse_intent(text: &str) -> ParseResult {
    let Some(json) = extract_json(text) else {
        return Err(vec!["the reply contained no JSON object".into()]);
    };
    let value: Value = match serde_json::from_str(&json) {
        Ok(v) => v,
        Err(e) => return Err(vec![format!("the JSON did not parse: {e}")]),
    };
    let Value::Object(obj) = value else {
        return Err(vec!["the reply was not a JSON object".into()]);
    };
    let mut problems = Vec::new();
    let outcome = clean_string(obj.get("outcome"));
    if outcome.is_empty() {
        problems.push(r#""outcome" must be a non-empty sentence"#.to_string());
    }
    let mut terms = Vec::new();
    match obj.get("terms") {
        Some(Value::Array(list)) => {
            for t in list {
                match t {
                    Value::String(s) if !js::trim(s).is_empty() => {
                        terms.push(RawTerm { id: js::trim(s).into(), replaces: String::new(), use_: String::new() })
                    }
                    Value::Object(o) => {
                        if let Some(Value::String(id)) = o.get("id")
                            && !js::trim(id).is_empty()
                        {
                            terms.push(RawTerm {
                                id: js::trim(id).into(),
                                replaces: clean_string(o.get("replaces")),
                                use_: clean_string(o.get("use")),
                            });
                        }
                    }
                    _ => {}
                }
            }
        }
        None | Some(Value::Null) => {}
        Some(_) => problems.push(r#""terms" must be an array of {"id","replaces","use"}"#.into()),
    }
    if !problems.is_empty() {
        return Err(problems);
    }
    // Lenient: a malformed upgrade is dropped, never a reason to repair the whole brief.
    let upgrades = match obj.get("upgrades") {
        Some(Value::Array(list)) => list
            .iter()
            .filter_map(|u| {
                let o = u.as_object()?;
                let up = RawUpgrade {
                    said: clean_string(o.get("said")),
                    term: clean_string(o.get("term")),
                    why: clean_string(o.get("why")),
                };
                (!up.said.is_empty() && !up.term.is_empty()).then_some(up)
            })
            .collect(),
        _ => Vec::new(),
    };
    let done_when = match obj.get("doneWhen") {
        None | Some(Value::Null) => obj.get("done_when"),
        some => some,
    };
    Ok(RawIntent {
        outcome,
        symptom: clean_string(obj.get("symptom")),
        specifics: clean_strings(obj.get("specifics")),
        constraints: clean_strings(obj.get("constraints")),
        avoid: clean_strings(obj.get("avoid")),
        done_when: clean_strings(done_when),
        keep: clean_strings(obj.get("keep")),
        suggestions: clean_strings(obj.get("suggestions")),
        scope: match obj.get("scope").and_then(Value::as_str) {
            Some("minimal") => Scope::Minimal,
            Some("ambitious") => Scope::Ambitious,
            _ => Scope::Normal,
        },
        terms,
        question: clean_string(obj.get("question")),
        options: clean_strings(obj.get("options")),
        why: clean_string(obj.get("why")),
        specialist: clean_strings(obj.get("specialist")),
        work_type: clean_string(obj.get("workType")),
        upgrades,
    })
}

/// A model call that failed, in the user's terms.
pub fn model_failure(llm: &dyn Llm, cancel: Option<&Cancel>, err: Error) -> Error {
    if cancel.is_some_and(Cancel::is_cancelled) {
        return Error::compile(CompileCode::Cancelled, "Compile was cancelled.", "Speak again when ready.");
    }
    Error::Compile {
        code: CompileCode::ModelFailed,
        message: format!("The model {} didn't respond: {}", llm.id(), err.message()),
        hint: "Check the provider is reachable and the key is valid, or pick another model in settings.".into(),
        cause: Some(Box::new(err)),
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::test_helpers::intent_reply;
    use serde_json::json;

    #[test]
    fn accepts_a_complete_reply() {
        let r = parse_intent(&intent_reply(json!({"outcome": "Build a forest.", "scope": "ambitious"}))).unwrap();
        assert_eq!(r.scope, Scope::Ambitious);
    }

    #[test]
    fn is_lenient_where_meaning_is_clear() {
        let r = parse_intent(&json!({"outcome": " Fix the jump. ", "specifics": "it feels late", "terms": ["graphics/coyote-time"], "scope": "tiny"}).to_string()).unwrap();
        assert_eq!(r.outcome, "Fix the jump.");
        assert_eq!(r.specifics, vec!["it feels late"]);
        assert_eq!(r.terms, vec![RawTerm { id: "graphics/coyote-time".into(), ..Default::default() }]);
        assert_eq!(r.scope, Scope::Normal);
        assert!(r.keep.is_empty());
    }

    #[test]
    fn is_strict_where_the_brief_would_be_wrong() {
        assert_eq!(
            parse_intent("Sure! Here's your prompt."),
            Err(vec!["the reply contained no JSON object".to_string()])
        );
        assert!(parse_intent(&intent_reply(json!({"outcome": ""}))).is_err());
        assert!(parse_intent("{ outcome: nope }").is_err());
    }

    #[test]
    fn upgrades_parse_leniently() {
        let reply = json!({
            "outcome": "Eliminate layout shift on load.",
            "upgrades": [
                { "said": " not jump around ", "term": "layout shift (CLS)", "why": "content moving after it appears" },
                { "said": "", "term": "debounce", "why": "" },
                "nonsense"
            ]
        });
        let r = parse_intent(&reply.to_string()).unwrap();
        assert_eq!(
            r.upgrades,
            vec![RawUpgrade {
                said: "not jump around".into(),
                term: "layout shift (CLS)".into(),
                why: "content moving after it appears".into()
            }]
        );
        assert!(parse_intent(&json!({ "outcome": "x", "upgrades": "no" }).to_string()).unwrap().upgrades.is_empty());
    }

    #[test]
    fn extracts_json_from_fences_and_thinking() {
        assert_eq!(
            extract_json("<think>{\"no\":1}</think>\n```json\n{\"outcome\":\"x\"}\n```").unwrap(),
            "{\"outcome\":\"x\"}"
        );
    }
}
