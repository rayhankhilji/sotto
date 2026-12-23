//! Lexicons: curated field vocabularies. A term may only enter a prompt if it lives here. Files are untrusted
//! input, so they are parsed by a hand-written validator that reports every problem with its path.

use crate::error::Error;
use crate::js;
use serde::Serialize;
use serde_json::Value;
use std::collections::{HashMap, HashSet};

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LexiconEntry {
    pub id: String,
    pub term: String,
    pub field: String,
    pub aliases: Vec<String>,
    pub definition: String,
    pub settles: String,
    pub implies: String,
    pub stack_hints: Vec<String>,
    pub sources: Vec<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Lexicon {
    pub field: String,
    pub title: String,
    pub version: u32,
    pub entries: Vec<LexiconEntry>,
}

pub fn lexicon_error(source: &str, problems: Vec<String>) -> Error {
    let list: Vec<String> = problems.iter().map(|p| format!("  - {p}")).collect();
    Error::Lexicon {
        message: format!(
            "Lexicon {source} is invalid:\n{}\nFix the listed fields (see lexicons/lexicon.schema.json) and reload.",
            list.join("\n")
        ),
        problems,
    }
}

fn is_slug(s: &str) -> bool {
    !s.is_empty()
        && s.split('-')
            .all(|part| !part.is_empty() && part.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit()))
}

fn string_field(obj: &serde_json::Map<String, Value>, key: &str, path: &str, problems: &mut Vec<String>) -> String {
    match obj.get(key) {
        Some(Value::String(v)) if !js::trim(v).is_empty() => {
            if v != js::trim(v) {
                problems.push(format!("{path}.{key} has leading or trailing whitespace"));
            }
            v.clone()
        }
        _ => {
            problems.push(format!("{path}.{key} must be a non-empty string"));
            String::new()
        }
    }
}

fn string_list(
    obj: &serde_json::Map<String, Value>,
    key: &str,
    path: &str,
    problems: &mut Vec<String>,
    min_items: usize,
) -> Vec<String> {
    let Some(Value::Array(items)) = obj.get(key) else {
        problems.push(format!("{path}.{key} must be an array of strings"));
        return Vec::new();
    };
    let mut out = Vec::new();
    for (i, item) in items.iter().enumerate() {
        match item {
            Value::String(s) if !js::trim(s).is_empty() => out.push(s.clone()),
            _ => problems.push(format!("{path}.{key}[{i}] must be a non-empty string")),
        }
    }
    if out.len() < min_items {
        problems.push(format!("{path}.{key} needs at least {min_items} item(s)"));
    }
    if out.iter().collect::<HashSet<_>>().len() != out.len() {
        problems.push(format!("{path}.{key} has duplicates"));
    }
    out
}

const ENTRY_KEYS: [&str; 9] =
    ["id", "term", "field", "aliases", "definition", "settles", "implies", "stackHints", "sources"];

/// Parse an untrusted value as a Lexicon, listing every problem. `source` names the file in messages.
pub fn validate_lexicon(value: &Value, source: &str) -> Result<Lexicon, Error> {
    let mut problems = Vec::new();
    let Value::Object(root) = value else {
        return Err(lexicon_error(source, vec!["root must be an object".into()]));
    };
    let field = string_field(root, "field", "$", &mut problems);
    if !field.is_empty() && !is_slug(&field) {
        problems.push(format!("$.field \"{field}\" must be a lowercase slug"));
    }
    let title = string_field(root, "title", "$", &mut problems);
    let version = root.get("version").and_then(Value::as_f64);
    let version_ok = version.is_some_and(|v| v.fract() == 0.0 && v >= 1.0);
    if !version_ok {
        problems.push("$.version must be a positive integer".into());
    }
    let mut entries = Vec::new();
    match root.get("entries") {
        Some(Value::Array(raw)) if !raw.is_empty() => {
            let mut ids = HashSet::new();
            let mut alias_owner: HashMap<String, String> = HashMap::new();
            for (i, raw) in raw.iter().enumerate() {
                let path = format!("$.entries[{i}]");
                let Value::Object(obj) = raw else {
                    problems.push(format!("{path} must be an object"));
                    continue;
                };
                for key in obj.keys() {
                    if !ENTRY_KEYS.contains(&key.as_str()) {
                        problems.push(format!("{path} has unknown key \"{key}\""));
                    }
                }
                let entry = LexiconEntry {
                    id: string_field(obj, "id", &path, &mut problems),
                    term: string_field(obj, "term", &path, &mut problems),
                    field: string_field(obj, "field", &path, &mut problems),
                    aliases: string_list(obj, "aliases", &path, &mut problems, 1),
                    definition: string_field(obj, "definition", &path, &mut problems),
                    settles: string_field(obj, "settles", &path, &mut problems),
                    implies: string_field(obj, "implies", &path, &mut problems),
                    stack_hints: string_list(obj, "stackHints", &path, &mut problems, 0),
                    sources: string_list(obj, "sources", &path, &mut problems, 1),
                };
                let label = if entry.id.is_empty() { path.clone() } else { entry.id.clone() };
                if !entry.field.is_empty() && !field.is_empty() && entry.field != field {
                    problems.push(format!("{label}: field \"{}\" does not match file field \"{field}\"", entry.field));
                }
                if !entry.id.is_empty() {
                    let parts: Vec<&str> = entry.id.split('/').collect();
                    let ok = parts.len() == 2 && parts[0] == field && is_slug(parts[1]);
                    if !ok {
                        problems.push(format!("{label}: id must be \"{field}/<lowercase-slug>\""));
                    }
                    if !ids.insert(entry.id.clone()) {
                        problems.push(format!("{label}: duplicate id"));
                    }
                }
                for alias in &entry.aliases {
                    if *alias != alias.to_lowercase() {
                        problems.push(format!("{label}: alias \"{alias}\" must be lowercase"));
                    }
                    if let Some(owner) = alias_owner.get(alias)
                        && *owner != label
                    {
                        problems.push(format!("{label}: alias \"{alias}\" is also used by {owner}"));
                    }
                    alias_owner.insert(alias.clone(), label.clone());
                }
                for url in &entry.sources {
                    let ok = url
                        .strip_prefix("https://")
                        .is_some_and(|rest| !rest.is_empty() && !rest.chars().any(js::is_space));
                    if !ok {
                        problems.push(format!("{label}: source \"{url}\" must be an https URL"));
                    }
                }
                for (key, text) in
                    [("definition", &entry.definition), ("settles", &entry.settles), ("implies", &entry.implies)]
                {
                    if js::len16(text) > 240 {
                        problems.push(format!("{label}: {key} is over 240 characters; keep it to one line"));
                    }
                }
                entries.push(entry);
            }
        }
        _ => problems.push("$.entries must be a non-empty array".into()),
    }
    if !problems.is_empty() {
        return Err(lexicon_error(source, problems));
    }
    Ok(Lexicon { field, title, version: version.unwrap_or(1.0) as u32, entries })
}

/// Every entry across lexicons, in order, findable by id.
pub struct Entries<'a> {
    pub list: Vec<&'a LexiconEntry>,
    by_id: HashMap<&'a str, usize>,
}

impl<'a> Entries<'a> {
    pub fn get(&self, id: &str) -> Option<&'a LexiconEntry> {
        self.by_id.get(id).map(|i| self.list[*i])
    }
    pub fn has(&self, id: &str) -> bool {
        self.by_id.contains_key(id)
    }
}

/// Index every entry by id. Fails if two lexicons claim the same id.
pub fn index_entries(lexicons: &[Lexicon]) -> Result<Entries<'_>, Error> {
    let mut list = Vec::new();
    let mut by_id = HashMap::new();
    for lex in lexicons {
        for e in &lex.entries {
            if by_id.contains_key(e.id.as_str()) {
                return Err(lexicon_error(&lex.field, vec![format!("duplicate id {} across lexicons", e.id)]));
            }
            by_id.insert(e.id.as_str(), list.len());
            list.push(e);
        }
    }
    Ok(Entries { list, by_id })
}

#[cfg(test)]
/// Read and validate every `*.json` lexicon in a directory (skipping the schema file), sorted by name.
pub fn load_lexicons(dir: &std::path::Path) -> Result<Vec<Lexicon>, Error> {
    let shown = dir.display().to_string();
    let mut names: Vec<String> = std::fs::read_dir(dir)
        .map_err(|e| lexicon_error(&shown, vec![format!("can't read the directory: {e}")]))?
        .filter_map(|e| e.ok().map(|e| e.file_name().to_string_lossy().into_owned()))
        .filter(|n| n.ends_with(".json") && !n.ends_with(".schema.json"))
        .collect();
    names.sort();
    let mut out = Vec::new();
    for name in names {
        let path = dir.join(&name);
        let shown = path.display().to_string();
        let text =
            std::fs::read_to_string(&path).map_err(|e| lexicon_error(&shown, vec![format!("not valid JSON: {e}")]))?;
        let value: Value =
            serde_json::from_str(&text).map_err(|e| lexicon_error(&shown, vec![format!("not valid JSON: {e}")]))?;
        out.push(validate_lexicon(&value, &shown)?);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn entry() -> Value {
        json!({
            "id": "audio/reverb",
            "term": "reverb",
            "field": "audio",
            "aliases": ["echo in a big room"],
            "definition": "Reflections of a sound in a space.",
            "settles": "Space is simulated.",
            "implies": "Add a convolution reverb.",
            "stackHints": [],
            "sources": ["https://en.wikipedia.org/wiki/Reverberation"],
        })
    }

    fn with(base: Value, patch: Value) -> Value {
        let mut out = base;
        for (k, v) in patch.as_object().unwrap() {
            out[k] = v.clone();
        }
        out
    }

    #[test]
    fn accepts_a_well_formed_lexicon() {
        let lex = validate_lexicon(
            &json!({"field": "audio", "title": "Audio", "version": 1, "entries": [entry()]}),
            "lexicon",
        )
        .unwrap();
        assert_eq!(lex.entries[0].id, "audio/reverb");
    }

    #[test]
    fn reports_every_problem_with_its_path() {
        let bad = json!({
            "field": "audio",
            "title": "Audio",
            "version": 0,
            "entries": [
                with(entry(), json!({"id": "graphics/reverb", "aliases": ["Echo"], "sources": ["http://x"], "extra": 1})),
                with(entry(), json!({"id": "audio/reverb2", "aliases": ["echo"], "definition": ""})),
            ],
        });
        let Err(Error::Lexicon { message, problems }) = validate_lexicon(&bad, "audio.json") else { panic!() };
        let all = problems.join("\n");
        for needle in [
            "$.version must be a positive integer",
            "unknown key \"extra\"",
            "id must be \"audio/<lowercase-slug>\"",
            "alias \"Echo\" must be lowercase",
            "must be an https URL",
            "$.entries[1].definition must be a non-empty string",
        ] {
            assert!(all.contains(needle), "missing {needle}");
        }
        assert!(message.contains("audio.json"));
    }

    #[test]
    fn rejects_an_alias_claimed_by_two_entries() {
        let lex = json!({"field": "audio", "title": "Audio", "version": 1, "entries": [entry(), with(entry(), json!({"id": "audio/other"}))]});
        assert!(validate_lexicon(&lex, "lexicon").unwrap_err().message().contains("also used by"));
    }

    fn dir() -> std::path::PathBuf {
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../lexicons")
    }

    #[test]
    fn every_shipped_file_validates_and_the_bundled_set_is_the_files_on_disk() {
        let on_disk = load_lexicons(&dir()).unwrap();
        assert!(!on_disk.is_empty());
        for lex in &on_disk {
            assert!(lex.entries.len() >= 25);
        }
        let mut disk: Vec<_> = on_disk.iter().map(|l| l.field.clone()).collect();
        let mut built: Vec<_> = crate::core::builtin_lexicons().iter().map(|l| l.field.clone()).collect();
        disk.sort();
        built.sort();
        assert_eq!(built, disk);
        for lex in &on_disk {
            let bundled = crate::core::builtin_lexicons().iter().find(|b| b.field == lex.field).unwrap();
            assert_eq!(bundled, lex);
        }
    }

    #[test]
    fn ids_are_unique_across_all_lexicons() {
        assert!(index_entries(crate::core::builtin_lexicons()).is_ok());
    }

    #[test]
    fn loading_a_missing_directory_names_it() {
        assert!(load_lexicons(&dir().join("nope")).unwrap_err().message().contains("can't read the directory"));
    }
}
