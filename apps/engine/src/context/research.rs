//! Compile-time research: the definitions and call sites of what the speaker named, with their code, so the
//! prompt can cite file:line instead of describing code from memory. Runs once the ramble is known, from the
//! symbol index the key-down gather warmed; within its budget (about 150 ms on a 5k-file repo).
//!
//! Names are matched the way people say them: identifiers as written (`AuthMiddleware`), words run together
//! ("intent system" → `INTENT_SYSTEM`, "auth middleware" → `authMiddleware`), "underscore" spoken out, file
//! names said aloud ("render dot rs"), and a single word that is a definition's whole name ("the gather
//! function" → `gather`). Only tracked files inside the repo are read; secrets files never.

use super::exec::remaining;
use super::index::tracked_files;
use super::repo::git_dirs;
use super::symbols::{FileInfo, RepoIndex, Symbol, is_indexable, repo_index, scan_file};
use super::text::{is_secret_path, redact_strict};
use super::tokens::{Query, query, squash};
use crate::contracts::{CodeHit, ContextPack};
use crate::js_re;
use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::time::{Duration, Instant};

pub const MAX_HITS: usize = 6;
pub const MAX_EXCERPT_LINES: usize = 12;
/// All hits together, in characters of JSON (about 1.7k tokens), on top of the pack's own budget.
pub const RESEARCH_CHARS: usize = 7000;
const MAX_DEFINITIONS: usize = 4;
const CALLS_PER_SYMBOL: usize = 2;
/// Call sites are looked for only for this many of the best definitions.
const CALLED_SYMBOLS: usize = 2;
const LINE_CHARS: usize = 160;
const MAX_FILE_BYTES: u64 = 512 * 1024;
/// A name defined in more files than this is too common to research ("new", "init").
const MAX_DEFINING_FILES: usize = 3;

/// A definition worth showing.
#[derive(Clone, Debug)]
struct Def {
    path: String,
    name: String,
    line: u32,
    score: f64,
    /// What the speaker said that named it, when it wasn't the name itself.
    said: Option<String>,
}

/// "underscore" said aloud joins words as written: "intent underscore system" → "intent_system".
fn spoken(utterance: &str) -> String {
    let mut text = utterance.to_string();
    // Twice, so "a underscore b underscore c" joins fully (matches can't overlap).
    for _ in 0..2 {
        text = js_re!(r"(?i)\b([A-Za-z0-9_]+)\s+underscore\s+([A-Za-z0-9_]+)")
            .replace_all(&text, "${1}_${2}")
            .into_owned();
    }
    text
}

/// The words of the utterance that run together into `joined` ("intent system" for "intentsystem").
fn phrase_for(utterance: &str, joined: &str) -> Option<String> {
    let words: Vec<&str> = js_re!(r"[A-Za-z0-9]+").find_iter(utterance).map(|m| m.as_str()).collect();
    for n in [2, 3] {
        for w in words.windows(n) {
            if w.concat().to_lowercase() == joined {
                return Some(w.join(" "));
            }
        }
    }
    None
}

fn sym(ix: &RepoIndex, at: (u32, u32)) -> (&FileInfo, &Symbol) {
    let f = &ix.files[at.0 as usize];
    (f, &f.symbols[at.1 as usize])
}

/// Words the speaker marks as a name by a code noun next to them: "the gather function", "class Paywall",
/// "the render module".
fn code_nouned(utterance: &str) -> Vec<String> {
    const NOUNS: &str = "function|func|fn|method|class|struct|type|enum|trait|interface|protocol|component|hook|module|constant|const|variable|macro|helper|handler|endpoint|route|view|screen|table|schema|command";
    // Before the name only nouns that read as a declaration ("class Paywall"); "function faster" isn't one.
    const DECLARING: &str = "class|struct|type|enum|trait|interface|protocol|component|hook|module|macro|table|schema";
    let mut out: Vec<String> = Vec::new();
    let after = crate::js::re(&format!(r"(?i)\b([A-Za-z_][A-Za-z0-9_]{{3,}})\s+(?:{NOUNS})s?\b"));
    let before = crate::js::re(&format!(r"(?i)\b(?:{DECLARING})\s+([A-Za-z_][A-Za-z0-9_]{{3,}})\b"));
    let named = crate::js::re(&format!(r"(?i)\b(?:{NOUNS})\s+(?:called|named)\s+([A-Za-z_][A-Za-z0-9_]{{3,}})\b"));
    for re in [&after, &before, &named] {
        for c in re.captures_iter(utterance) {
            let w = c[1].to_string();
            if !super::tokens::is_stop(&w.to_lowercase()) && !out.contains(&w) {
                out.push(w);
            }
        }
    }
    out
}

/// Fixture, sample and generated code: never what a single word means.
fn is_sample(path: &str) -> bool {
    js_re!(r"(?i)(^|/)(fixtures?|testdata|__fixtures__|examples?|samples?|snapshots?|generated)/").is_match(path)
}

/// Definitions the ramble names, best first.
fn definitions(ix: &RepoIndex, q: &Query, utterance: &str, relevant: &HashSet<&str>) -> Vec<Def> {
    let mut found: HashMap<(String, String), Def> = HashMap::new();
    let mut add = |ix: &RepoIndex, at: (u32, u32), score: f64, said: Option<String>| {
        let (f, s) = sym(ix, at);
        if is_secret_path(&f.path) {
            return;
        }
        let mut score = score;
        if relevant.contains(f.path.as_str()) {
            score += 1.0;
        }
        if super::relevance::is_test_path(&f.path) {
            score -= 2.0;
        }
        let key = (f.path.clone(), s.name.clone());
        let e =
            found.entry(key).or_insert(Def { path: f.path.clone(), name: s.name.clone(), line: s.line, score, said });
        e.score = e.score.max(score);
    };
    let spread = |hits: &[(u32, u32)]| hits.iter().map(|(f, _)| *f).collect::<HashSet<_>>().len();
    for ident in &q.idents {
        if let Some(hits) = ix.sym_squash.get(ident).filter(|h| spread(h) <= MAX_DEFINING_FILES * 2) {
            for at in hits.iter().take(8) {
                add(ix, *at, 10.0, None);
            }
        }
    }
    for (join, stems) in q.joins.iter().zip(&q.join_stems) {
        if let Some(hits) = ix.sym_squash.get(join).filter(|h| spread(h) <= MAX_DEFINING_FILES * 2) {
            let said = phrase_for(utterance, join);
            for at in hits.iter().take(8) {
                add(ix, *at, 5.0 + stems.len() as f64, said.clone());
            }
        }
    }
    // Any run of two to four spoken words may be a name said aloud ("begin work" → beginWork, "schedule update
    // on fiber" → scheduleUpdateOnFiber), stop words included: matched only against whole names.
    // Longest first; a run inside a longer one that named something ("get root" in "get root host container")
    // is part of that name.
    let mut named: Vec<(usize, usize)> = Vec::new();
    for (join, phrase, start, words) in phrases(utterance) {
        if q.joins.contains(&join) || named.iter().any(|(a, b)| *a <= start && start + words <= *b) {
            continue;
        }
        let Some(hits) = ix.sym_squash.get(&join) else { continue };
        let whole: Vec<(u32, u32)> = hits.iter().copied().filter(|at| !is_sample(&sym(ix, *at).0.path)).collect();
        if !whole.is_empty() && spread(&whole) <= MAX_DEFINING_FILES * 2 {
            named.push((start, start + words));
            for at in whole.into_iter().take(8) {
                add(ix, at, 5.0 + words as f64, Some(phrase.clone()));
            }
        }
    }
    // A single word is a name only when the speaker says it is one ("the gather function", "class Paywall"):
    // otherwise "form" or "fill" would find every Form and fill.
    for word in code_nouned(utterance) {
        let Some(hits) = ix.sym_tokens.get(&super::tokens::stem(&word)) else { continue };
        let whole: Vec<(u32, u32)> = hits
            .iter()
            .copied()
            .filter(|at| squash(&sym(ix, *at).1.name) == squash(&word) && !is_sample(&sym(ix, *at).0.path))
            .collect();
        if !whole.is_empty() && spread(&whole) <= MAX_DEFINING_FILES * 2 {
            for at in whole.into_iter().take(6) {
                add(ix, at, 4.0, Some(word.clone()).filter(|w| *w != sym(ix, at).1.name));
            }
        }
    }
    let mut defs: Vec<Def> = found.into_values().collect();
    defs.sort_by(|a, b| b.score.total_cmp(&a.score).then_with(|| a.path.cmp(&b.path)).then(a.line.cmp(&b.line)));
    defs
}

/// Runs of two to four consecutive spoken words, longest first: (squashed, as said, first word, word count). A possessive is its noun
/// ("the reconciler's begin work" → reconciler, begin, work). Runs of only stop words, and short ones, are
/// left out: "of the" is nobody's function.
fn phrases(utterance: &str) -> Vec<(String, String, usize, usize)> {
    let lower = utterance.to_lowercase().replace("'s ", " ").replace("\u{2019}s ", " ");
    let words: Vec<&str> = lower.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).collect();
    let mut out: Vec<(String, String, usize, usize)> = Vec::new();
    for n in (2..=4).rev() {
        for (start, w) in words.windows(n).enumerate() {
            if w.iter().all(|x| super::tokens::is_stop(x)) {
                continue;
            }
            let join: String = w.concat();
            if join.len() >= 6 && !out.iter().any(|(j, ..)| *j == join) {
                out.push((join, w.join(" "), start, n));
            }
        }
    }
    out
}

/// Files the speaker named ("render dot rs", "paywall.swift").
fn named_files<'a>(ix: &'a RepoIndex, q: &Query) -> Vec<&'a FileInfo> {
    let mut out: Vec<&FileInfo> = Vec::new();
    for name in &q.files {
        let mut matching: Vec<&FileInfo> = ix
            .files
            .iter()
            .filter(|f| {
                f.path.rsplit('/').next().is_some_and(|b| b.eq_ignore_ascii_case(name)) && !is_secret_path(&f.path)
            })
            .collect();
        // A name in many folders (mod.rs, index.ts) says little on its own: keep the shallowest few.
        matching.sort_by_key(|f| (f.path.matches('/').count(), f.path.clone()));
        out.extend(matching.into_iter().take(2));
    }
    out
}

/// The file's lines, if it is a regular text file inside the repo (a tracked symlink may point anywhere).
fn read_inside(root: &Path, rel: &str) -> Option<Vec<String>> {
    let bytes = super::fs::read_in_repo(root.to_str()?, rel, MAX_FILE_BYTES + 1)?;
    if bytes.len() as u64 > MAX_FILE_BYTES || bytes.iter().take(8000).any(|&b| b == 0) {
        return None;
    }
    Some(String::from_utf8_lossy(&bytes).lines().map(String::from).collect())
}

/// Lines `from..to` of `lines` as "n: text", numbered from `first` (the 0-based line of `lines[0]`), dedented
/// by up to `dedent` spaces, each clipped and redacted.
fn numbered(lines: &[String], from: usize, to: usize, dedent: usize, first: usize) -> String {
    (from..to)
        .map(|i| {
            let l = &lines[i];
            let cut = l.len() - l.trim_start().len();
            let text = &l[cut.min(dedent)..];
            let text: String = if text.chars().count() > LINE_CHARS {
                text.chars().take(LINE_CHARS - 1).collect::<String>() + "…"
            } else {
                text.trim_end().to_string()
            };
            format!("{}: {}", first + i + 1, redact_strict(&text))
        })
        .collect::<Vec<_>>()
        .join("\n")
}

fn is_doc_line(line: &str) -> bool {
    let t = line.trim_start();
    ["///", "//!", "//", "/**", "*", "#[", "#", "@", "\"\"\"", "--"].iter().any(|p| t.starts_with(p))
}

/// The definition at `line` (1-based) with the doc comment above it and its first lines, at most 12.
fn definition_excerpt(lines: &[String], line: u32) -> String {
    let at = (line as usize).saturating_sub(1).min(lines.len().saturating_sub(1));
    let mut start = at;
    while start > 0 && at - start < 3 && is_doc_line(&lines[start - 1]) && !lines[start - 1].trim().is_empty() {
        start -= 1;
    }
    let indent = lines[at].len() - lines[at].trim_start().len();
    let mut end = at + 1;
    while end < lines.len() && end - start < MAX_EXCERPT_LINES {
        let l = &lines[end];
        end += 1;
        let closes = !l.trim().is_empty()
            && l.len() - l.trim_start().len() <= indent
            && js_re!(r"^\s*([}\])]+[;,)]*|end|\x22\x22\x22|\x22#;?)\s*$").is_match(l);
        if closes {
            break;
        }
    }
    numbered(lines, start, end, indent, 0)
}

/// A line that mentions a definition: its path, 0-based line, and the lines around it (from `from`).
struct Call {
    path: String,
    at: usize,
    from: usize,
    window: Vec<String>,
}

/// Call sites of each definition's name across `files`, scanned in parallel until `deadline`. The
/// definition's own line, imports and `use` lines don't count.
/// `all` holds every definition shown, so another file's definition of the same name isn't a use of it.
fn call_sites(
    root: &Path,
    files: &[&str],
    defs: &[&Def],
    all: &[&Def],
    deadline: Instant,
) -> HashMap<String, Vec<Call>> {
    let mut found: HashMap<String, Vec<Call>> = HashMap::new();
    let words: Vec<(&Def, regex::Regex)> = defs
        .iter()
        .filter_map(|d| Some((*d, regex::Regex::new(&format!(r"\b{}\b", regex::escape(&d.name))).ok()?)))
        .collect();
    if words.is_empty() || files.is_empty() {
        return found;
    }
    let threads = std::thread::available_parallelism().map_or(4, |n| n.get()).clamp(1, 8);
    let chunk = files.len().div_ceil(threads).max(1);
    std::thread::scope(|scope| {
        let handles: Vec<_> = files
            .chunks(chunk)
            .map(|part| {
                let words = &words;
                scope.spawn(move || {
                    let mut out: Vec<(String, Call)> = Vec::new();
                    let mut per_name: HashMap<&str, usize> = HashMap::new();
                    for path in part {
                        if Instant::now() >= deadline {
                            break;
                        }
                        // Through the guard, but only split into lines when a name is in it.
                        let Some(bytes) =
                            root.to_str().and_then(|r| super::fs::read_in_repo(r, path, MAX_FILE_BYTES + 1))
                        else {
                            continue;
                        };
                        if bytes.len() as u64 > MAX_FILE_BYTES || bytes.iter().take(8000).any(|&b| b == 0) {
                            continue;
                        }
                        let text = String::from_utf8_lossy(&bytes);
                        let wanted: Vec<&(&Def, regex::Regex)> = words
                            .iter()
                            .filter(|(d, _)| {
                                per_name.get(d.name.as_str()).copied().unwrap_or(0) < 8
                                    && text.contains(d.name.as_str())
                            })
                            .collect();
                        if wanted.is_empty() {
                            continue;
                        }
                        let lines: Vec<String> = text.lines().map(String::from).collect();
                        for (d, word) in wanted {
                            let mut n = 0;
                            for (i, l) in lines.iter().enumerate() {
                                let t = l.trim_start();
                                // Any definition of the name (two files can define it) isn't a use of it.
                                let own =
                                    all.iter().any(|o| o.name == d.name && *path == o.path && i + 1 == o.line as usize);
                                let comment = ["//", "#", "*", "/*", "--"].iter().any(|c| t.starts_with(c));
                                // A line that is only the name is one entry of a multi-line import list.
                                let listed = t.trim_end().trim_end_matches(',').trim_end() == d.name
                                    || t.trim_end().trim_end_matches(',').ends_with(&format!(" as {}", d.name));
                                let import = listed
                                    || ["use ", "import ", "from ", "export {", "pub use ", "mod "]
                                        .iter()
                                        .any(|p| t.starts_with(p));
                                if own || comment || import || !word.is_match(l) {
                                    continue;
                                }
                                let (from, to) = (i.saturating_sub(2), (i + 3).min(lines.len()));
                                let call =
                                    Call { path: path.to_string(), at: i, from, window: lines[from..to].to_vec() };
                                out.push((d.name.clone(), call));
                                *per_name.entry(d.name.as_str()).or_default() += 1;
                                n += 1;
                                if n >= CALLS_PER_SYMBOL {
                                    break;
                                }
                            }
                        }
                    }
                    out
                })
            })
            .collect();
        for h in handles {
            for (name, call) in h.join().unwrap_or_default() {
                found.entry(name).or_default().push(call);
            }
        }
    });
    found
}

/// Symbols of a few files scanned on the spot, while the repo's symbol index is still being built.
fn cold_index(root: &str, ix: &RepoIndex, q: &Query, relevant: &[String]) -> RepoIndex {
    let mut pick: Vec<String> = relevant.to_vec();
    for f in &ix.files {
        let base = f.path.rsplit('/').next().unwrap_or("").to_lowercase();
        let stem = squash(base.split_once('.').map_or(base.as_str(), |(s, _)| s));
        if q.files.contains(&base) || q.joins.contains(&stem) || q.idents.contains(&stem) {
            pick.push(f.path.clone());
        }
    }
    pick.sort();
    pick.dedup();
    pick.truncate(48);
    let files = pick
        .into_iter()
        .filter(|p| is_indexable(p))
        .map(|p| FileInfo { symbols: scan_file(root, &p), path: p, mtime: 0, size: 0 })
        .collect();
    RepoIndex::build(files, true)
}

/// The definitions and call sites of what `utterance` names in the pack's repo, at most six, each with its
/// code (at most 12 lines), best first. Empty without a repo, without names, or when `budget` runs out first.
pub fn research(pack: &ContextPack, utterance: &str, budget: Duration) -> Vec<CodeHit> {
    let deadline = Instant::now() + budget;
    let Some(repo) = pack.repo.as_ref().filter(|r| !r.root.is_empty()) else { return Vec::new() };
    let Some(dirs) = git_dirs(&repo.root) else { return Vec::new() };
    let Ok(root) = std::fs::canonicalize(&repo.root) else { return Vec::new() };
    let said = spoken(utterance);
    let q = query(&said, &[]);
    if q.idents.is_empty() && q.joins.is_empty() && q.files.is_empty() && q.terms.is_empty() {
        return Vec::new();
    }
    let tracked = tracked_files(&repo.root, &dirs, remaining(deadline));
    // The index is warm from the key-down gather; on a cold repo, wait at most a third of the budget.
    let wait = Instant::now() + remaining(deadline) / 3;
    let Some(ix) = repo_index(&repo.root, &tracked, &repo.dirty, wait) else { return Vec::new() };
    let relevant: Vec<String> = pack.code.iter().flatten().map(|c| c.path.clone()).collect();
    let cold;
    let ix: &RepoIndex = if ix.has_symbols {
        &ix
    } else {
        cold = cold_index(&repo.root, &ix, &q, &relevant);
        &cold
    };
    let relevant_set: HashSet<&str> = relevant.iter().map(String::as_str).collect();
    let defs = definitions(ix, &q, &said, &relevant_set);
    let mut hits: Vec<CodeHit> = Vec::new();
    let mut cache: HashMap<String, Option<Vec<String>>> = HashMap::new();
    let mut lines_of = |path: &str| cache.entry(path.to_string()).or_insert_with(|| read_inside(&root, path)).clone();

    for f in named_files(ix, &q) {
        let Some(lines) = lines_of(&f.path) else { continue };
        let head = lines.iter().take(8).take_while(|l| !l.trim().is_empty() || lines.len() < 3).count().clamp(1, 8);
        let names: Vec<&str> = f.symbols.iter().map(|s| s.name.as_str()).take(6).collect();
        let why = if names.is_empty() {
            "the file you named".to_string()
        } else {
            format!("the file you named; defines {}", names.join(", "))
        };
        hits.push(CodeHit {
            path: f.path.clone(),
            line: 1,
            symbol: None,
            excerpt: numbered(&lines, 0, head.min(lines.len()), 0, 0),
            why,
        });
    }
    let mut shown: Vec<&Def> = Vec::new();
    for d in &defs {
        if shown.len() >= MAX_DEFINITIONS || hits.len() >= MAX_HITS || Instant::now() >= deadline {
            break;
        }
        let Some(lines) = lines_of(&d.path) else { continue };
        let why = match &d.said {
            Some(p) => format!("defines {} (you said \"{p}\")", d.name),
            None => format!("defines {}", d.name),
        };
        hits.push(CodeHit {
            path: d.path.clone(),
            line: d.line,
            symbol: Some(d.name.clone()),
            excerpt: definition_excerpt(&lines, d.line),
            why,
        });
        shown.push(d);
    }

    // Call sites of the best definitions whose names are specific enough to grep for.
    let mut callable: Vec<&Def> = Vec::new();
    for d in shown.iter().copied().filter(|d| d.name.len() >= 4) {
        if callable.len() < CALLED_SYMBOLS && !callable.iter().any(|c| c.name == d.name) {
            callable.push(d);
        }
    }
    if hits.len() < MAX_HITS && !callable.is_empty() && Instant::now() < deadline {
        let mut files: Vec<&str> = tracked
            .entries
            .iter()
            .filter(|e| u64::from(e.size) <= MAX_FILE_BYTES && is_indexable(&e.path))
            .map(|e| e.path.as_str())
            .collect();
        // The ranked files first, then the definitions' own folders: the likeliest callers are read first.
        let dirs: Vec<&str> = callable.iter().map(|d| d.path.rsplit_once('/').map_or("", |(d, _)| d)).collect();
        files.sort_by_key(|p| (!relevant_set.contains(p), !dirs.iter().any(|d| p.starts_with(d)), *p));
        let margin = deadline.checked_sub(Duration::from_millis(5)).unwrap_or(deadline);
        let mut calls = call_sites(&root, &files, &callable, &shown, margin);
        for d in &callable {
            let Some(list) = calls.get_mut(&d.name) else { continue };
            // The definition's own language first (elsewhere it's a namesake), then non-tests, then other
            // files before its own, the ranked ones first.
            let ext = |p: &str| p.rsplit_once('.').map_or(String::new(), |(_, e)| e.to_string());
            let test = |p: &str| super::relevance::is_test_path(p);
            list.sort_by_key(|c| {
                let other_lang = ext(&c.path) != ext(&d.path);
                (
                    other_lang,
                    test(&c.path),
                    c.path == d.path,
                    !relevant_set.contains(c.path.as_str()),
                    c.path.clone(),
                    c.at,
                )
            });
            for c in list.iter().take(CALLS_PER_SYMBOL) {
                if hits.len() >= MAX_HITS {
                    break;
                }
                let line = &c.window[c.at - c.from];
                let indent = line.len() - line.trim_start().len();
                let calls_it = line.contains(&format!("{}(", d.name));
                let excerpt = numbered(&c.window, 0, c.window.len(), indent, c.from);
                hits.push(CodeHit {
                    path: c.path.clone(),
                    line: c.at as u32 + 1,
                    symbol: Some(d.name.clone()),
                    excerpt,
                    why: format!("{} {}", if calls_it { "calls" } else { "uses" }, d.name),
                });
            }
        }
    }
    hits.truncate(MAX_HITS);
    fit(&mut hits, RESEARCH_CHARS);
    hits
}

/// Trim to `budget` characters of JSON: the longest excerpts lose their last lines first (down to four), then
/// the last hits go.
pub fn fit(hits: &mut Vec<CodeHit>, budget: usize) {
    let cost = |h: &Vec<CodeHit>| serde_json::to_string(h).map_or(0, |s| s.len());
    while cost(hits) > budget {
        let longest =
            (0..hits.len()).filter(|i| hits[*i].excerpt.lines().count() > 4).max_by_key(|i| hits[*i].excerpt.len());
        match longest {
            Some(i) => {
                let keep: Vec<&str> = hits[i].excerpt.lines().collect();
                hits[i].excerpt = keep[..keep.len() - 1].join("\n");
            }
            None if hits.pop().is_some() => {}
            None => break,
        }
    }
}
