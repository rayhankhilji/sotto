//! The user's own names and project words. They live beside config.json, never in the repo's lexicons.

use crate::contracts::UserTerm;
use crate::error::Error;
use crate::js;
use serde_json::Value;
use std::collections::HashSet;

pub const TERMS_FILE: &str = "user-terms.json";
const MAX_TERMS: usize = 500;
const MAX_TERM: usize = 80;
const MAX_DEFINITION: usize = 300;

pub fn terms_path(config_path: &str) -> String {
    crate::context::fs::join(&[&crate::context::fs::dirname(config_path), TERMS_FILE])
}

fn tidy(text: &str) -> String {
    js::replace_all(&js::re(r"\s+"), js::trim(text), " ")
}

/// Validate and tidy a list from the app or the file: trimmed, empty dropped, the first of any
/// case-insensitive duplicate kept. Anything malformed is an error naming the entry, not a silent drop.
pub fn clean_terms(raw: &Value, source: &str) -> Result<Vec<UserTerm>, Error> {
    let Value::Array(items) = raw else {
        return Err(Error::config(format!("{source} must be a list."), r#"Example: [{"term": "SottoKit"}]"#));
    };
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for (i, item) in items.iter().enumerate() {
        let term = item.get("term").filter(|_| item.is_object());
        let definition = item.get("definition").filter(|_| item.is_object());
        let (Some(Value::String(term)), None | Some(Value::String(_))) = (term, definition) else {
            return Err(Error::config(
                format!("{source}[{i}] must be {{ term, definition? }} with strings."),
                format!("Got {}.", serde_json::to_string(item).unwrap_or_default()),
            ));
        };
        let t = tidy(term);
        let d = definition.and_then(Value::as_str).map(tidy).unwrap_or_default();
        if t.is_empty() || seen.contains(&t.to_lowercase()) {
            continue;
        }
        if js::len16(&t) > MAX_TERM || js::len16(&d) > MAX_DEFINITION {
            return Err(Error::config(
                format!("{source}[{i}] is too long."),
                format!("Keep terms under {MAX_TERM} characters and definitions under {MAX_DEFINITION}."),
            ));
        }
        seen.insert(t.to_lowercase());
        out.push(UserTerm { term: t, definition: (!d.is_empty()).then_some(d) });
    }
    if out.len() > MAX_TERMS {
        return Err(Error::config(format!("{source} has over {MAX_TERMS} terms."), "Remove some."));
    }
    Ok(out)
}

/// Missing file → no terms. A broken file is an error with the path, like config.json.
pub fn load_terms(path: &str) -> Result<Vec<UserTerm>, Error> {
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(e.into()),
    };
    let raw: Value = serde_json::from_str(&text).map_err(|_| {
        Error::config(format!("{path} isn't valid JSON."), "Fix the file, or delete it to start with no terms.")
    })?;
    clean_terms(&raw, path)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn tidies_dedupes_and_names_bad_entries() {
        let terms = clean_terms(&json!([{ "term": " Sotto  Kit " }, { "term": "sotto kit" }, { "term": "x", "definition": "a  b" }, { "term": "" }]), "t").unwrap();
        assert_eq!(
            terms,
            [
                UserTerm { term: "Sotto Kit".into(), definition: None },
                UserTerm { term: "x".into(), definition: Some("a b".into()) }
            ]
        );
        assert_eq!(
            clean_terms(&json!([{ "term": 1 }]), "t").unwrap_err().message(),
            "t[0] must be { term, definition? } with strings."
        );
        assert_eq!(clean_terms(&json!("x"), "t").unwrap_err().message(), "t must be a list.");
    }
}
