//! Just enough JSON Schema to check a model's structured output: type (incl. unions and "null"),
//! properties, required, additionalProperties, items, enum, const, anyOf/oneOf, minItems/maxItems.
//! Unknown keywords are ignored, so a schema that uses more is still checked on what we understand.

use crate::js;
use serde_json::Value;

fn stringify(value: &Value) -> String {
    serde_json::to_string(value).unwrap_or_default()
}

fn deep_equal(a: &Value, b: &Value) -> bool {
    stringify(a) == stringify(b)
}

pub fn validate(schema: &Value, value: &Value) -> Vec<String> {
    validate_at(schema, value, "$")
}

fn validate_at(schema: &Value, value: &Value, path: &str) -> Vec<String> {
    let mut errors = Vec::new();
    let get = |key: &str| schema.get(key).filter(|_| schema.is_object());

    if let Some(Value::Array(options)) = get("anyOf").or_else(|| get("oneOf")) {
        if !options.iter().any(|option| validate_at(option, value, path).is_empty()) {
            errors.push(format!("{path} doesn't match any allowed shape"));
        }
        return errors;
    }
    if let Some(Value::Array(options)) = get("enum")
        && !options.iter().any(|option| deep_equal(option, value))
    {
        let list: Vec<String> = options.iter().map(stringify).collect();
        errors.push(format!("{path} must be one of {}", list.join(", ")));
    }
    if let Some(expected) = get("const")
        && !deep_equal(expected, value)
    {
        errors.push(format!("{path} must be {}", stringify(expected)));
    }

    let types: Vec<String> = match get("type") {
        None => Vec::new(),
        Some(Value::Array(list)) => list.iter().map(js_string).collect(),
        Some(other) => vec![js_string(other)],
    };
    if !types.is_empty() && !types.iter().any(|t| matches_type(t, value)) {
        errors.push(format!("{path} must be {}", types.join(" or ")));
        return errors;
    }

    match value {
        Value::Array(list) => {
            if let Some(items) = get("items").filter(|i| i.is_object() || i.is_array()) {
                for (i, item) in list.iter().enumerate() {
                    errors.extend(validate_at(items, item, &format!("{path}[{i}]")));
                }
            }
            if let Some(min) = get("minItems").and_then(Value::as_f64)
                && (list.len() as f64) < min
            {
                errors.push(format!("{path} needs at least {} items", js_number(min)));
            }
            if let Some(max) = get("maxItems").and_then(Value::as_f64)
                && (list.len() as f64) > max
            {
                errors.push(format!("{path} allows at most {} items", js_number(max)));
            }
        }
        Value::Object(record) => {
            let properties = get("properties").and_then(Value::as_object);
            if let Some(Value::Array(required)) = get("required") {
                for key in required {
                    let key = js_string(key);
                    if !record.contains_key(&key) {
                        errors.push(format!("{path}.{key} is missing"));
                    }
                }
            }
            for (key, child) in record {
                match properties.and_then(|p| p.get(key)) {
                    Some(child_schema) if is_truthy(child_schema) => {
                        errors.extend(validate_at(child_schema, child, &format!("{path}.{key}")))
                    }
                    _ if get("additionalProperties") == Some(&Value::Bool(false)) => {
                        errors.push(format!("{path}.{key} isn't allowed"))
                    }
                    _ => {}
                }
            }
        }
        _ => {}
    }
    errors
}

fn is_truthy(value: &Value) -> bool {
    match value {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64().is_some_and(|f| f != 0.0),
        Value::String(s) => !s.is_empty(),
        _ => true,
    }
}

/// `String(value)` for the scalar values a schema keyword holds.
fn js_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Number(n) => js_number(n.as_f64().unwrap_or(0.0)),
        Value::Array(list) => list.iter().map(js_string).collect::<Vec<_>>().join(","),
        Value::Object(_) => "[object Object]".into(),
        other => other.to_string(),
    }
}

fn js_number(n: f64) -> String {
    if n.fract() == 0.0 && n.abs() < 1e21 { format!("{}", n as i64) } else { n.to_string() }
}

fn matches_type(kind: &str, value: &Value) -> bool {
    match kind {
        "string" => value.is_string(),
        "number" => value.is_number(),
        "integer" => value.as_f64().is_some_and(|n| n.fract() == 0.0),
        "boolean" => value.is_boolean(),
        "null" => value.is_null(),
        "array" => value.is_array(),
        "object" => value.is_object(),
        _ => true,
    }
}

/// OpenAI-style strict mode requires every object to list all its properties as required and to
/// forbid extras. Only claim strict when the schema already obeys that, or the API rejects it.
pub fn is_strict_compatible(schema: &Value) -> bool {
    match schema {
        Value::Array(list) => list.iter().all(is_strict_compatible),
        Value::Object(record) => {
            if record.get("type") == Some(&Value::String("object".into())) || record.contains_key("properties") {
                let required: Vec<&Value> =
                    record.get("required").and_then(Value::as_array).map(|r| r.iter().collect()).unwrap_or_default();
                if record.get("additionalProperties") != Some(&Value::Bool(false)) {
                    return false;
                }
                let keys = record.get("properties").and_then(Value::as_object);
                if !keys.is_none_or(|k| k.keys().all(|key| required.iter().any(|r| r.as_str() == Some(key)))) {
                    return false;
                }
            }
            record.values().all(is_strict_compatible)
        }
        _ => true,
    }
}

/// Models without native structured output often wrap JSON in prose or code fences.
/// Returns the first complete top-level JSON object or array in the text, or None.
pub fn extract_json(text: &str) -> Option<Value> {
    let trimmed = js::trim(text);
    if let Ok(value) = serde_json::from_str(trimmed) {
        return Some(value);
    }
    if let Some(caps) = js::re(r"(?i)```(?:json)?\s*\n?([\s\S]*?)```").captures(trimmed)
        && let Some(inner) = caps.get(1).filter(|m| !m.as_str().is_empty())
        && let Ok(value) = serde_json::from_str(inner.as_str())
    {
        return Some(value);
    }
    let bytes = trimmed.as_bytes();
    for start in 0..bytes.len() {
        if bytes[start] != b'{' && bytes[start] != b'[' {
            continue;
        }
        let Some(end) = matching_close(bytes, start) else { continue };
        if let Ok(value) = serde_json::from_str(&trimmed[start..=end]) {
            return Some(value);
        }
    }
    None
}

fn matching_close(text: &[u8], start: usize) -> Option<usize> {
    let mut depth = 0i32;
    let mut in_string = false;
    let mut i = start;
    while i < text.len() {
        let ch = text[i];
        if in_string {
            if ch == b'\\' {
                i += 1;
            } else if ch == b'"' {
                in_string = false;
            }
        } else if ch == b'"' {
            in_string = true;
        } else if ch == b'{' || ch == b'[' {
            depth += 1;
        } else if ch == b'}' || ch == b']' {
            depth -= 1;
            if depth == 0 {
                return Some(i);
            }
        }
        i += 1;
    }
    None
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use serde_json::json;

    pub fn intent_schema() -> Value {
        json!({
            "type": "object",
            "properties": {
                "outcome": { "type": "string" },
                "specifics": { "type": "array", "items": { "type": "string" } },
            },
            "required": ["outcome", "specifics"],
            "additionalProperties": false,
        })
    }

    #[test]
    fn accepts_a_matching_value_and_reports_precise_paths_otherwise() {
        assert!(validate(&intent_schema(), &json!({ "outcome": "x", "specifics": ["a"] })).is_empty());
        assert_eq!(
            validate(&intent_schema(), &json!({ "outcome": 1, "specifics": ["a", 2], "extra": true })),
            ["$.outcome must be string", "$.specifics[1] must be string", "$.extra isn't allowed"]
        );
    }

    #[test]
    fn enums_nullable_unions_and_any_of() {
        let schema = json!({
            "type": "object",
            "properties": {
                "scope": { "enum": ["minimal", "normal", "ambitious"] },
                "question": { "type": ["string", "null"] },
                "answer": { "anyOf": [{ "type": "string" }, { "type": "array", "items": { "type": "string" } }] },
            },
        });
        assert!(validate(&schema, &json!({ "scope": "normal", "question": null, "answer": ["a"] })).is_empty());
        assert_eq!(validate(&schema, &json!({ "scope": "huge", "answer": 3 })).len(), 2);
        assert_eq!(
            validate(&schema, &json!({ "scope": "huge" })),
            [r#"$.scope must be one of "minimal", "normal", "ambitious""#]
        );
    }

    #[test]
    fn strict_only_when_every_object_requires_all_keys_and_forbids_extras() {
        assert!(is_strict_compatible(&intent_schema()));
        assert!(!is_strict_compatible(&json!({ "type": "object", "properties": { "a": {} }, "required": [] })));
        assert!(!is_strict_compatible(&json!({
            "type": "object",
            "properties": { "inner": { "type": "object", "properties": { "b": {} }, "required": ["b"] } },
            "required": ["inner"],
            "additionalProperties": false,
        })));
    }

    #[test]
    fn extracts_plain_fenced_and_wrapped_json() {
        assert_eq!(extract_json(r#"{"a":1}"#), Some(json!({ "a": 1 })));
        assert_eq!(extract_json("```json\n{\"a\":2}\n```"), Some(json!({ "a": 2 })));
        assert_eq!(extract_json(r#"Here you go: {"a":"}{"} hope that helps"#), Some(json!({ "a": "}{" })));
        assert_eq!(extract_json("no json here"), None);
    }
}
