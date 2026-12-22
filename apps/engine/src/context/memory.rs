//! What the user asked for earlier in this project and what came of it. Each compile records its request as
//! one line; later evidence is joined when it is cheap to see: a commit or pull request that matches, the
//! agent's session reporting it done, or a follow-up that reports a problem with it.
//!
//! Local only: one small file per project under the engine's data dir (mode 0600), at most `MAX_ITEMS`
//! requests. It leaves the machine only inside the pack, like the rest of the pack, and is never logged.
//! The `memory` setting (default on) stops recording and leaves it out of the pack.

use super::fs::{brain_file, read_text, write_private};
use super::text::{clip, one_line, redact_strict};
use super::tokens::query;
use crate::contracts::{CommitRef, IssueDetail, MemoryItem, OpenPull, Role, SessionContext};
use crate::{js, js_re};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::sync::Mutex;

pub const MAX_ITEMS: usize = 200;
/// Requests put in the pack, newest first.
pub const IN_PACK: usize = 8;
const ASK_CHARS: usize = 180;
const OUTCOME_CHARS: usize = 200;
const OPEN_CHARS: usize = 160;
const MAX_OPEN: usize = 4;
/// Evidence is looked for only this long after a request.
const JOIN_WINDOW_MS: i64 = 14 * 24 * 3_600_000;
/// A follow-up this soon after a request can report a problem with it.
const FOLLOW_UP_MS: i64 = 3 * 24 * 3_600_000;

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
struct Stored {
    at_ms: i64,
    ask: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    outcome: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    open: Vec<String>,
    /// The ask's content words, stemmed, for matching evidence.
    #[serde(default)]
    stems: Vec<String>,
}

#[derive(Serialize, Deserialize, Default)]
struct Store {
    root: String,
    /// Newest first.
    items: Vec<Stored>,
}

/// One read-modify-write at a time (the daemon compiles concurrently).
static LOCK: Mutex<()> = Mutex::new(());

fn load(path: &str, root: &str) -> Store {
    let store: Store = serde_json::from_str(&read_text(path, 4_000_000)).unwrap_or_default();
    if store.root == root { store } else { Store { root: root.to_string(), items: Vec::new() } }
}

fn save(path: &str, store: &Store) {
    if let Ok(bytes) = serde_json::to_vec(store) {
        // Losing a line of memory is better than failing a compile: the error is dropped on purpose.
        let _ = write_private(path, &bytes);
    }
}

fn stems(text: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for t in query(text, &[]).terms.into_iter().filter(|t| t.weight >= 1.0) {
        if !out.contains(&t.stem) {
            out.push(t.stem);
        }
    }
    out.truncate(16);
    out
}

/// Shared content words, and whether that is enough to call two texts the same piece of work: at least two,
/// and at least 40% of the shorter one's.
fn matches(ask: &[String], other: &HashSet<String>) -> bool {
    let shared = ask.iter().filter(|s| other.contains(*s)).count();
    let shorter = ask.len().min(other.len()).max(1);
    shared >= 2 && shared * 10 >= shorter * 4
}

/// The request in one line: the compiled intent's outcome, else the prompt's first sentence.
pub fn ask_of(outcome: &str, prompt: &str) -> String {
    let source = if js::trim(outcome).is_empty() {
        js_re!(r"(?s)^(.+?[.!?])(\s|$)").captures(js::trim(prompt)).map_or(prompt.to_string(), |c| c[1].to_string())
    } else {
        outcome.to_string()
    };
    redact_strict(&one_line(&source, ASK_CHARS))
}

/// Sentences that leave something open on purpose: "undecided, ask first", "TBD", "check with me".
pub fn open_items(texts: &[&str]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for text in texts {
        for sentence in js_re!(r"[\n.!?]+").split(text) {
            let s = js::trim(sentence.trim_start_matches(['-', '*', ' ']));
            let open = js_re!(
                r"(?i)\b(undecided|ask (me )?(first|before)|tbd|to be decided|not (yet )?decided|haven'?t decided|open question|unsure (whether|if)|check with me|decide later|leave (it|that|this) open)\b"
            )
            .is_match(s);
            if open && s.len() > 8 {
                let line = redact_strict(&one_line(s, OPEN_CHARS));
                if !out.contains(&line) {
                    out.push(line);
                }
            }
        }
    }
    out.truncate(MAX_OPEN);
    out
}

/// Words that say the last attempt didn't work.
pub fn reports_problem(utterance: &str) -> bool {
    js_re!(
        r"(?i)\b(still|again|broke|broken|breaks|doesn'?t work|didn'?t work|not working|isn'?t working|regress\w*|bug|wrong|fails?|failing|failed|crash\w*|didn'?t fix|revert|undo|worse)\b"
    )
    .is_match(utterance)
}

/// A finished compile.
pub struct Asked<'a> {
    pub ask: &'a str,
    pub open: Vec<String>,
    /// The ramble reports a problem; an earlier matching request then gets that as its outcome.
    pub problem: bool,
    pub now_ms: i64,
}

/// Record a request for the project at `root`.
pub fn record(data_dir: &str, root: &str, asked: Asked) {
    let ask = js::trim(asked.ask);
    if ask.is_empty() {
        return;
    }
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = brain_file(data_dir, "memory", root);
    let mut store = load(&path, root);
    let item = Stored { at_ms: asked.now_ms, ask: ask.to_string(), outcome: None, open: asked.open, stems: stems(ask) };
    if asked.problem {
        let new: HashSet<String> = item.stems.iter().cloned().collect();
        if let Some(earlier) = store
            .items
            .iter_mut()
            .find(|i| asked.now_ms - i.at_ms <= FOLLOW_UP_MS && i.ask != item.ask && matches(&i.stems, &new))
        {
            earlier.outcome = Some(clip(&format!("a follow-up reported a problem: {}", item.ask), OUTCOME_CHARS));
        }
    }
    // Saying the same thing again replaces the older line.
    store.items.retain(|i| i.ask != item.ask);
    store.items.insert(0, item);
    store.items.truncate(MAX_ITEMS);
    save(&path, &store);
}

/// What the pack has that can show a request's outcome.
#[derive(Default)]
pub struct Evidence<'a> {
    pub commits: &'a [CommitRef],
    pub prs: &'a [OpenPull],
    pub referenced: &'a [IssueDetail],
    pub session: Option<&'a SessionContext>,
}

const DONE_WORDS: &str = r"(?i)\b(done|finished|implemented|added|fixed|pushed|merged|committed|opened (a )?(pr|pull request)|tests? pass(es|ing)?|all (checks|gates|tests) (pass|green)|complete[d]?)\b";

/// Evidence for one request made at `at_ms`, best first: a commit, a pull request, the agent's report.
fn outcome_for(item: &Stored, ev: &Evidence) -> Option<String> {
    for c in ev.commits {
        let after = js::parse_iso(&c.date).is_none_or(|t| t >= item.at_ms);
        if after && matches(&item.stems, &stems(&c.subject).into_iter().collect()) {
            return Some(format!("committed {} \"{}\"", c.sha, c.subject));
        }
    }
    for p in ev.prs {
        if matches(&item.stems, &stems(&p.title).into_iter().collect()) {
            let draft = if p.draft { "draft " } else { "" };
            return Some(format!("{draft}PR #{} \"{}\" is open (checks {})", p.number, p.title, p.checks.state));
        }
    }
    for i in ev.referenced {
        if matches(&item.stems, &stems(&i.title).into_iter().collect()) {
            let kind = if i.kind == crate::contracts::IssueKind::Pr { "PR" } else { "issue" };
            return Some(format!("{kind} #{} \"{}\" is {}", i.number, i.title, i.state));
        }
    }
    let turns = &ev.session?.recent_turns;
    let asked_at = turns.iter().rposition(|t| {
        t.role == Role::User && {
            let words: HashSet<String> = stems(&t.text).into_iter().collect();
            item.stems.iter().filter(|s| words.contains(*s)).count() * 2 >= item.stems.len().max(2)
        }
    })?;
    turns[asked_at + 1..]
        .iter()
        .take_while(|t| t.role != Role::User)
        .filter(|t| t.role == Role::Assistant && js_re!(DONE_WORDS).is_match(&t.text))
        .last()
        .map(|t| format!("the agent reported: {}", one_line(&t.text, 160)))
}

/// The latest requests for the project at `root`, newest first, with any new evidence joined in (and saved).
pub fn recall(data_dir: &str, root: &str, ev: &Evidence, now_ms: i64) -> Vec<MemoryItem> {
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = brain_file(data_dir, "memory", root);
    let mut store = load(&path, root);
    let mut changed = false;
    for item in store.items.iter_mut().filter(|i| i.outcome.is_none() && now_ms - i.at_ms <= JOIN_WINDOW_MS) {
        if let Some(found) = outcome_for(item, ev) {
            item.outcome = Some(redact_strict(&clip(&found, OUTCOME_CHARS)));
            changed = true;
        }
    }
    if changed {
        save(&path, &store);
    }
    store
        .items
        .iter()
        .take(IN_PACK)
        .map(|i| MemoryItem {
            at: js::iso_time(i.at_ms),
            ask: i.ask.clone(),
            outcome: i.outcome.clone(),
            open: i.open.clone(),
        })
        .collect()
}
