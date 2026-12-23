//! Phrasing helpers for clauses. The per-model scope and continuation clauses themselves live in
//! catalog/models.json, each with the research note that justifies it; see core/catalog.rs.

fn gerund(verb: &str) -> Option<&'static str> {
    Some(match verb {
        "delete" => "deleting",
        "remove" => "removing",
        "drop" => "dropping",
        "rewrite" => "rewriting",
        "migrate" => "migrating",
        "push" => "pushing",
        "rename" => "renaming",
        "reset" => "resetting",
        "overwrite" => "overwriting",
        "replace" => "replacing",
        "change" => "changing",
        "touch" => "touching",
        "install" => "installing",
        "add" => "adding",
        "upgrade" => "upgrading",
        "modify" => "modifying",
        "edit" => "editing",
        _ => return None,
    })
}

/// Fable 5.2 treats "never" as absolute and caution piles up; the doc's fix is "ask before X".
/// https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2#keep-caution-from-piling-up
/// Only rewrites clear "never/don't <verb> …" lines with a known verb; anything else is left as said.
pub fn ask_before(line: &str) -> String {
    let trimmed = crate::js::trim(line);
    let Some(m) = crate::js_re!(r"(?i)^(?:never|don't|do not|dont)\s+([a-z]+)\b(.*)$").captures(trimmed) else {
        return line.to_string();
    };
    match gerund(&m[1].to_lowercase()) {
        Some(g) => format!("Ask before {g}{}", &m[2]),
        None => line.to_string(),
    }
}
