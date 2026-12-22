//! The surface of an authored prompt, per target: how sections are delimited and how files are referenced. The model
//! writes one neutral form (paragraphs, tight lists, `##` headings for a kickoff, paths in backticks); `adapt` puts
//! it in the target's form, and `neutral` takes any adapted prompt back, so a retarget is neutral → adapt with no
//! model call. Code fences are left alone.

use super::profiles::{Layout, Profile};
use crate::js_re;

/// Extensions that make a backticked span a file reference rather than code (`AudioContext.currentTime`).
const FILE_EXT: &str = r"tsx?|jsx?|mjs|cjs|swift|py|rs|go|rb|php|java|kt|kts|c|cc|cpp|h|hpp|m|mm|cs|css|scss|sass|less|html?|vue|svelte|astro|json|jsonc|ya?ml|toml|ini|md|mdx|txt|sql|sh|bash|zsh|glsl|wgsl|hlsl|frag|vert|gd|tscn|unity|prefab|uasset|blend|fbx|gltf|glb|obj|usdz?|png|jpe?g|svg|gif|webp|mp3|wav|ogg|mp4|mov|csv|tsv|xlsx|pdf|docx|lock|env|plist|xcconfig|entitlements|gradle|dockerfile|tf|proto|graphql|prisma";

/// Section titles a kickoff uses, as written; any other tag becomes its words.
const TITLES: [&str; 8] =
    ["Frame", "What I said", "Diagnosis", "What to build", "Acceptance", "Constraints", "Process", "Report back"];

fn tag_for(title: &str) -> String {
    let lower = title.trim().to_lowercase();
    let t = js_re!(r"[^a-z0-9]+").replace_all(&lower, "_");
    t.trim_matches('_').to_string()
}

fn title_for(tag: &str) -> String {
    if let Some(t) = TITLES.iter().find(|t| tag_for(t) == tag) {
        return t.to_string();
    }
    crate::js::upper_first(&tag.replace('_', " "))
}

pub fn is_file(path: &str) -> bool {
    let re = crate::js::re(&format!(r"(?i)^(?:[\w@.~-]+/)*[\w.-]*\.(?:{FILE_EXT})$|^(?:[\w@.~-]+/)+[\w.-]*/?$"));
    !path.contains(' ') && path.len() > 2 && re.is_match(path)
}

/// Apply `f` to each line outside code fences.
fn outside_fences(text: &str, mut f: impl FnMut(&str) -> String) -> String {
    let mut fenced = false;
    text.split('\n')
        .map(|line| {
            if line.trim_start().starts_with("```") || line.trim_start().starts_with("~~~") {
                fenced = !fenced;
                return line.to_string();
            }
            if fenced { line.to_string() } else { f(line) }
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// Any adapted prompt back in the neutral form: XML sections become `##` headings, `@path` mentions backticked paths.
pub fn neutral(prompt: &str) -> String {
    let open = js_re!(r"^<([a-z][a-z0-9_]*)>\s*$");
    let close = js_re!(r"^</([a-z][a-z0-9_]*)>\s*$");
    let mention = js_re!(r"(^|[\s(])@([\w.~/-]+[\w/])");
    let mut out: Vec<String> = Vec::new();
    for line in outside_fences(prompt, |line| {
        if let Some(c) = open.captures(line) {
            return format!("## {}", title_for(&c[1]));
        }
        if close.is_match(line) {
            return "\u{0}".to_string();
        }
        mention
            .replace_all(
                line,
                |c: &regex::Captures| {
                    if is_file(&c[2]) { format!("{}`{}`", &c[1], &c[2]) } else { c[0].to_string() }
                },
            )
            .into_owned()
    })
    .split('\n')
    {
        if line == "\u{0}" {
            continue;
        }
        out.push(line.to_string());
    }
    collapse_blank(&out.join("\n"))
}

fn collapse_blank(text: &str) -> String {
    js_re!(r"\n{3,}").replace_all(text.trim(), "\n\n").into_owned()
}

/// `##` sections as XML tags, for targets whose vendors document XML-delimited prompts. Text before the first
/// heading stays plain: it is the outcome line.
fn to_xml(text: &str) -> String {
    let heading = js_re!(r"^##\s+(.+?)\s*$");
    let mut out: Vec<String> = Vec::new();
    let mut open: Option<String> = None;
    let mut fenced = false;
    for line in text.split('\n') {
        if line.trim_start().starts_with("```") || line.trim_start().starts_with("~~~") {
            fenced = !fenced;
        }
        if !fenced && let Some(c) = heading.captures(line) {
            if let Some(tag) = open.take() {
                while out.last().is_some_and(|l| l.trim().is_empty()) {
                    out.pop();
                }
                out.push(format!("</{tag}>"));
                out.push(String::new());
            }
            let tag = tag_for(&c[1]);
            out.push(format!("<{tag}>"));
            open = Some(tag);
            continue;
        }
        if open.is_some()
            && out.last().is_some_and(|l| l.starts_with('<') && l.ends_with('>'))
            && line.trim().is_empty()
        {
            continue;
        }
        out.push(line.to_string());
    }
    if let Some(tag) = open {
        while out.last().is_some_and(|l| l.trim().is_empty()) {
            out.pop();
        }
        out.push(format!("</{tag}>"));
    }
    collapse_blank(&out.join("\n"))
}

/// Backticked file paths as `@path` mentions, for harnesses that read them.
fn to_mentions(text: &str) -> String {
    let span = js_re!(r"`([^`\s]+)`");
    outside_fences(text, |line| {
        span.replace_all(
            line,
            |c: &regex::Captures| {
                if is_file(&c[1]) { format!("@{}", &c[1]) } else { c[0].to_string() }
            },
        )
        .into_owned()
    })
}

/// The prompt in the target's form. Deterministic, no model call.
pub fn adapt(prompt: &str, profile: &Profile) -> String {
    let mut text = neutral(prompt);
    let sections = text.split('\n').filter(|l| l.starts_with("## ")).count();
    if profile.layout == Layout::ClaudeXml && sections >= 2 {
        text = to_xml(&text);
    }
    if profile.at_mentions() {
        text = to_mentions(&text);
    }
    text
}

/// The outcome: the prompt's first sentence, without markup.
pub fn outcome(prompt: &str) -> String {
    let n = neutral(prompt);
    let first = n
        .split("\n\n")
        .map(str::trim)
        .find(|p| !p.is_empty() && !p.starts_with("## ") && !p.starts_with('>'))
        .or_else(|| n.split('\n').find(|l| !l.trim().is_empty() && !l.starts_with("## ")))
        .unwrap_or("");
    let plain = js_re!(r"[`*_]").replace_all(first, "");
    let plain = js_re!(r"^\s*(?:[-*]|\d+\.)\s+").replace(&plain, "");
    let line = plain.split('\n').next().unwrap_or("");
    let sentence = js_re!(r"^(.+?[.!?])(?:\s|$)").captures(line).map(|c| c[1].to_string()).unwrap_or(line.to_string());
    super::text::truncate(sentence.trim(), 240)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::{AgentKind, Target};
    use crate::core::profiles::resolve_profile;

    const KICKOFF: &str = "Rebuild the compiler so the model writes the prompt.\n\n## Frame\nThe engine lives in `apps/engine/src/core/compile.rs`.\n\n## What to build\n1. A new `prompt.suggest` RPC.\n2. Keep `AudioContext.currentTime` scheduling.\n\n## Acceptance\n- 100% of names kept.";

    fn profile(harness: &str) -> crate::core::profiles::Profile {
        resolve_profile(&Target { harness: Some(harness.into()), ..Target::agent(AgentKind::Other) })
    }

    #[test]
    fn claude_gets_xml_sections_and_they_come_back() {
        let out = adapt(KICKOFF, &profile("claude-code"));
        assert!(out.starts_with("Rebuild the compiler"), "{out}");
        assert!(out.contains("<frame>\nThe engine lives in `apps/engine/src/core/compile.rs`.\n</frame>"), "{out}");
        assert!(out.contains("<what_to_build>\n1. A new"), "{out}");
        assert!(out.ends_with("</acceptance>"), "{out}");
        assert_eq!(neutral(&out), KICKOFF);
    }

    #[test]
    fn mention_harnesses_get_at_paths_but_code_stays_code() {
        let out = adapt(KICKOFF, &profile("cursor"));
        assert!(out.contains("@apps/engine/src/core/compile.rs"), "{out}");
        assert!(out.contains("`AudioContext.currentTime`"), "{out}");
        assert!(out.contains("`prompt.suggest`"), "{out}");
        assert!(out.contains("## Frame"));
        assert_eq!(neutral(&out), KICKOFF);
    }

    #[test]
    fn markdown_targets_keep_the_neutral_form_and_short_prompts_stay_plain() {
        assert_eq!(adapt(KICKOFF, &profile("codex")), KICKOFF);
        let short = "Fix the jump in `src/player.ts`: cut apex hang time.";
        assert_eq!(adapt(short, &profile("claude-code")), short);
    }

    #[test]
    fn code_fences_are_untouched() {
        let text = "Fix it.\n\n## Frame\nx\n\n## Diagnosis\n```\n## not a heading `a/b.ts`\n```";
        let out = adapt(text, &profile("cursor"));
        assert!(out.contains("## not a heading `a/b.ts`"));
    }

    #[test]
    fn the_outcome_is_the_first_sentence() {
        assert_eq!(outcome(KICKOFF), "Rebuild the compiler so the model writes the prompt.");
        assert_eq!(outcome("Fix `src/a.ts`: cut apex hang time. Then more."), "Fix src/a.ts: cut apex hang time.");
    }
}
