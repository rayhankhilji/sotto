//! Which code the ramble is about: score tracked paths and definitions against the ramble's words, add the
//! recency and GitHub signals, and quote the matching definitions of the best few files.

use super::fs::{join, read_in_repo};
use super::index::Touched;
use super::symbols::{RepoIndex, Symbol, is_indexable, scan_text};
use super::text::{clip, is_secret_path, redact_strict};
use super::tokens::{Query, ident_stems, squash, stem};
use crate::contracts::{CodeLine, CodeRef};
use std::collections::{HashMap, HashSet};

pub const MAX_FILES: usize = 6;
const MAX_LINES: usize = 4;
const LINE_CHARS: usize = 160;
/// The most of one file read to quote it.
const READ_CAP: u64 = 4 * 1024 * 1024;
/// Without the symbol index yet, this many path matches are scanned on the spot.
const COLD_SCAN: usize = 48;

/// What else points at files, besides the ramble's words.
#[derive(Clone, Debug, Default)]
pub struct Signals<'a> {
    pub dirty: &'a [String],
    pub touched: &'a [Touched],
    pub pr_files: &'a [String],
    /// Files named by failing checks' annotations: (path, line, check name).
    pub failing: &'a [(String, Option<u32>, String)],
}

#[derive(Default, Debug, Clone)]
struct Score {
    path: f64,
    /// Symbol index → score.
    symbols: HashMap<String, f64>,
    terms: HashSet<String>,
    why: Vec<String>,
    explicit: bool,
    signal: f64,
}

impl Score {
    fn total(&self, spoken: usize, tests_wanted: bool, path: &str) -> f64 {
        let mut sym: Vec<f64> = self.symbols.values().copied().collect();
        sym.sort_by(|a, b| b.total_cmp(a));
        let sym_score = sym.first().copied().unwrap_or(0.0) + 0.25 * sym.iter().skip(1).take(3).sum::<f64>();
        let words = self.path + sym_score;
        // Files that match more of what was said beat files that match one word many times.
        let coverage = if spoken == 0 { 1.0 } else { 0.5 + self.terms.len().min(spoken) as f64 / spoken as f64 };
        let mut total = words * coverage + self.signal;
        if is_test_path(path) {
            total *= if tests_wanted { 1.3 } else { 0.7 };
        }
        total
    }
}

pub fn is_test_path(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    lower.contains("test") || lower.contains("spec") || lower.contains("__tests__")
}

fn idf(n: usize, df: usize) -> f64 {
    (1.0 + n as f64 / df.max(1) as f64).ln()
}

fn base_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

/// Score symbols of `ix` into `scores` (keyed by path), using `n` files for the idf.
fn score_symbols(ix: &RepoIndex, q: &Query, n: usize, scores: &mut HashMap<String, Score>) {
    for term in &q.terms {
        let Some(hits) = ix.sym_tokens.get(&term.stem) else { continue };
        let files: HashSet<u32> = hits.iter().map(|(f, _)| *f).collect();
        if files.len() > n / 3 + 3 {
            continue; // in a third of the repo: says nothing
        }
        let w = term.weight * idf(n, files.len());
        for (f, s) in hits {
            let file = &ix.files[*f as usize];
            let sym = &file.symbols[*s as usize];
            let e = scores.entry(file.path.clone()).or_default();
            *e.symbols.entry(sym.name.clone()).or_default() += w;
            if term.weight >= 1.0 {
                e.terms.insert(term.stem.clone());
            }
        }
    }
    for (key, exact_weight) in q.idents.iter().map(|i| (i, 10.0)).chain(q.joins.iter().map(|j| (j, 6.0))) {
        let Some(hits) = ix.sym_squash.get(key) else { continue };
        for (f, s) in hits.iter().take(20) {
            let file = &ix.files[*f as usize];
            let sym = &file.symbols[*s as usize];
            let e = scores.entry(file.path.clone()).or_default();
            *e.symbols.entry(sym.name.clone()).or_default() += exact_weight;
            e.explicit = true;
            push_why(&mut e.why, format!("defines {}", sym.name));
            for part in ident_stems(&sym.name) {
                if q.weight(&part) >= 1.0 {
                    e.terms.insert(part);
                }
            }
        }
    }
}

fn score_paths(ix: &RepoIndex, q: &Query, scores: &mut HashMap<String, Score>) {
    let n = ix.files.len().max(1);
    for term in &q.terms {
        // A word in the file name and again in its folder ("screens/PaywallScreen") counts once.
        let mut in_base: HashSet<u32> = HashSet::new();
        for (map, weight) in [(&ix.base_tokens, 3.0), (&ix.dir_tokens, 1.0)] {
            let Some(files) = map.get(&term.stem) else { continue };
            if files.len() > n / 2 + 3 {
                continue;
            }
            let w = weight * term.weight * idf(n, files.len());
            for f in files {
                if weight < 3.0 && in_base.contains(f) {
                    continue;
                }
                in_base.insert(*f);
                let e = scores.entry(ix.files[*f as usize].path.clone()).or_default();
                e.path += w;
                if term.weight >= 1.0 {
                    e.terms.insert(term.stem.clone());
                }
            }
        }
    }
    for key in q.idents.iter().chain(&q.joins) {
        let Some(files) = ix.base_squash.get(key) else { continue };
        for f in files.iter().take(10) {
            let path = &ix.files[*f as usize].path;
            let e = scores.entry(path.clone()).or_default();
            e.path += 10.0;
            e.explicit = true;
            push_why(&mut e.why, "named".into());
        }
    }
    for name in &q.files {
        let stem_name = name.split_once('.').map_or(name.as_str(), |(s, _)| s);
        for f in &ix.files {
            let base = base_name(&f.path).to_ascii_lowercase();
            let exact = base == *name;
            if exact
                || (q.files.len() < 4 && squash(base.split_once('.').map_or(&base, |(s, _)| s)) == squash(stem_name))
            {
                let e = scores.entry(f.path.clone()).or_default();
                e.path += if exact { 20.0 } else { 8.0 };
                e.explicit = true;
                push_why(&mut e.why, "named".into());
                for part in ident_stems(stem_name) {
                    e.terms.insert(part);
                }
            }
        }
    }
}

fn push_why(why: &mut Vec<String>, reason: String) {
    if !why.contains(&reason) && why.len() < 4 {
        why.push(reason);
    }
}

fn add_signals(sig: &Signals, q: &Query, known: &HashSet<&str>, scores: &mut HashMap<String, Score>) {
    let failure_talk = ["fail", "test", "ci", "check", "build", "lint", "error", "red", "broken", "break", "flaky"]
        .iter()
        .any(|w| q.has(&stem(w)));
    for (path, _, check) in sig.failing {
        if !known.contains(path.as_str()) {
            continue;
        }
        // Unless the user is talking about the failure, it only lifts files their words already found.
        if !failure_talk && !scores.contains_key(path) {
            continue;
        }
        let e = scores.entry(path.clone()).or_default();
        e.signal += if failure_talk { 12.0 } else { 3.0 };
        e.explicit |= failure_talk;
        push_why(&mut e.why, format!("failing check: {check}"));
    }
    let pr_talk = q.has("pr") || q.has(&stem("pull")) || q.has(&stem("branch"));
    for path in sig.pr_files {
        if let Some(e) = scores.get_mut(path) {
            e.signal += if pr_talk { 2.0 } else { 1.0 };
            push_why(&mut e.why, "changed in this PR".into());
        }
    }
    for path in sig.dirty {
        if let Some(e) = scores.get_mut(path) {
            e.signal += 1.5;
            push_why(&mut e.why, "uncommitted".into());
        }
    }
    for t in sig.touched.iter().take(30) {
        if let Some(e) = scores.get_mut(&t.path) {
            e.signal += 0.8;
            push_why(&mut e.why, format!("changed in {}", t.commit.split(' ').next().unwrap_or("")));
        }
    }
}

/// The files the ramble is about, best first, with their relevant lines.
pub fn rank(root: &str, ix: &RepoIndex, q: &Query, sig: &Signals) -> Vec<CodeRef> {
    let n = ix.files.len().max(1);
    // Words that already name a file or definition outright ("paywall screen" → PaywallScreen) count for less
    // elsewhere, so the rest of the ramble ("haptics") picks the other files.
    let mut consumed: HashSet<String> = HashSet::new();
    for (join, stems) in q.joins.iter().zip(&q.join_stems) {
        if ix.base_squash.contains_key(join) || ix.sym_squash.contains_key(join) {
            consumed.extend(stems.iter().cloned());
        }
    }
    let q = &q.discounted(&consumed, 0.35);
    let mut scores: HashMap<String, Score> = HashMap::new();
    score_paths(ix, q, &mut scores);
    if ix.has_symbols {
        score_symbols(ix, q, n, &mut scores);
    } else {
        // Cold: the symbol scan is still running. Scan the best path matches and the signalled files now.
        let mut by_path: Vec<(&String, f64)> = scores.iter().map(|(p, s)| (p, s.path)).collect();
        by_path.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(b.0)));
        let mut pick: Vec<String> = by_path.iter().take(COLD_SCAN).map(|(p, _)| (*p).clone()).collect();
        pick.extend(sig.failing.iter().map(|f| f.0.clone()));
        pick.extend(sig.dirty.iter().cloned());
        pick.extend(sig.pr_files.iter().take(20).cloned());
        pick.sort();
        pick.dedup();
        let known: HashSet<&str> = ix.files.iter().map(|f| f.path.as_str()).collect();
        let files = pick
            .into_iter()
            .filter(|p| known.contains(p.as_str()) && is_indexable(p))
            .map(|p| super::symbols::FileInfo {
                symbols: super::symbols::scan_file(root, &p),
                path: p,
                mtime: 0,
                size: 0,
            })
            .collect();
        score_symbols(&RepoIndex::build(files, true), q, n, &mut scores);
    }
    let known: HashSet<&str> = ix.files.iter().map(|f| f.path.as_str()).collect();
    add_signals(sig, q, &known, &mut scores);
    let spoken = q.terms.iter().filter(|t| t.weight >= 1.0).count();
    let tests_wanted = q.has("test") || q.has("spec");
    let mut ranked: Vec<(String, f64, Score)> = scores
        .into_iter()
        .filter(|(p, s)| (s.path > 0.0 || !s.symbols.is_empty() || s.explicit) && !is_secret_path(p))
        .map(|(p, s)| {
            let t = s.total(spoken, tests_wanted, &p);
            (p, t, s)
        })
        .collect();
    ranked.sort_by(|a, b| b.2.explicit.cmp(&a.2.explicit).then(b.1.total_cmp(&a.1)).then_with(|| a.0.cmp(&b.0)));
    // Named files always make it; the rest must come near the best file that wasn't named.
    let top = ranked.iter().find(|r| !r.2.explicit).map_or(0.0, |r| r.1);
    let floor = (top * 0.3).max(2.0);
    let refs: Vec<CodeRef> = ranked
        .into_iter()
        // Beyond named files, a file must match something the user said (not only a synonym or recency).
        .filter(|(_, t, s)| s.explicit || (*t >= floor && !s.terms.is_empty()))
        .take(MAX_FILES)
        .map(|(path, _, s)| quote(root, path, s, q, sig))
        .collect();
    with_imports(root, refs, &known, q, sig)
}

/// Relative imports of a file ("../src/middleware/auth"), resolved to tracked paths.
pub fn local_imports(path: &str, text: &str, known: &HashSet<&str>) -> Vec<String> {
    let dir = path.rsplit_once('/').map_or("", |(d, _)| d);
    let mut out = Vec::new();
    let specs = crate::js_re!(r#"(?:from\s+|require\(\s*|import\s+)['"](\.{1,2}\/[^'"]+)['"]"#);
    for c in specs.captures_iter(text) {
        let base = join(&[dir, &c[1]]);
        let tries = [
            base.clone(),
            format!("{base}.ts"),
            format!("{base}.tsx"),
            format!("{base}.js"),
            format!("{base}.jsx"),
            format!("{base}.mjs"),
            format!("{base}/index.ts"),
            format!("{base}/index.js"),
        ];
        if let Some(hit) = tries.iter().find(|t| known.contains(t.as_str()))
            && !out.contains(hit)
        {
            out.push(hit.clone());
        }
    }
    out
}

/// A failing test's code under test: the local files it imports, right after it, when there's room.
fn with_imports(root: &str, mut refs: Vec<CodeRef>, known: &HashSet<&str>, q: &Query, sig: &Signals) -> Vec<CodeRef> {
    let failing: Vec<String> =
        refs.iter().filter(|r| r.why.iter().any(|w| w.starts_with("failing check"))).map(|r| r.path.clone()).collect();
    for test in failing {
        let text = String::from_utf8_lossy(&read_in_repo(root, &test, READ_CAP).unwrap_or_default()).into_owned();
        let mut at = refs.iter().position(|r| r.path == test).map_or(refs.len(), |i| i + 1);
        for import in local_imports(&test, &text, known).into_iter().take(2) {
            if refs.len() >= MAX_FILES || refs.iter().any(|r| r.path == import) {
                continue;
            }
            let score = Score { why: vec![format!("imported by {test}")], ..Default::default() };
            refs.insert(at.min(refs.len()), quote(root, import, score, q, sig));
            at += 1;
        }
    }
    refs
}

/// The file's relevant lines: definitions whose names match, failing lines, else its first definitions.
fn quote(root: &str, path: String, mut s: Score, q: &Query, sig: &Signals) -> CodeRef {
    let text = String::from_utf8_lossy(&read_in_repo(root, &path, READ_CAP).unwrap_or_default()).into_owned();
    let lines: Vec<&str> = text.lines().collect();
    let symbols = scan_text(&path, &text);
    let mut picked: Vec<(f64, &Symbol)> = symbols
        .iter()
        .filter_map(|sym| {
            let parts = ident_stems(&sym.name);
            let words: f64 = parts.iter().map(|p| q.weight(p)).sum();
            let exact = q.idents.iter().chain(&q.joins).any(|k| *k == squash(&sym.name));
            let score = words + if exact { 10.0 } else { 0.0 } + s.symbols.get(&sym.name).copied().unwrap_or(0.0);
            (score > 0.0).then_some((score, sym))
        })
        .collect();
    picked.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.line.cmp(&b.1.line)));
    let mut out: Vec<CodeLine> = Vec::new();
    let add = |out: &mut Vec<CodeLine>, line: u32| {
        if out.len() >= MAX_LINES || out.iter().any(|l| l.line == line) {
            return;
        }
        if let Some(t) = lines.get(line as usize - 1).map(|l| l.trim()).filter(|t| !t.is_empty()) {
            out.push(CodeLine { line, text: clip(&redact_strict(t), LINE_CHARS) });
        }
    };
    for (p, line, _) in sig.failing {
        if *p == path
            && let Some(l) = line.filter(|l| *l >= 1)
        {
            add(&mut out, l);
        }
    }
    for (_, sym) in &picked {
        add(&mut out, sym.line);
    }
    if out.is_empty() {
        let top_level =
            symbols.iter().filter(|sym| lines.get(sym.line as usize - 1).is_some_and(|l| !l.starts_with([' ', '\t'])));
        for sym in top_level.take(3) {
            add(&mut out, sym.line);
        }
    }
    out.sort_by_key(|l| l.line);
    if s.why.iter().all(|w| w.starts_with("changed") || w == "uncommitted") {
        let mut words: Vec<&String> = s.terms.iter().collect();
        words.sort();
        if let Some((_, sym)) = picked.first() {
            s.why.insert(0, format!("defines {}", sym.name));
        } else if !words.is_empty() {
            s.why
                .insert(0, format!("path matches {}", words.iter().map(|w| w.as_str()).collect::<Vec<_>>().join(", ")));
        }
    }
    CodeRef { path, why: s.why, lines: out, explicit: s.explicit }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::context::symbols::FileInfo;
    use crate::context::tests::{TempDir, write};
    use crate::context::tokens::query;

    fn index(dir: &TempDir, files: &[(&str, &str)], symbols: bool) -> RepoIndex {
        let infos = files
            .iter()
            .map(|(p, text)| {
                write(&dir.path(&[p]), text, None);
                FileInfo {
                    path: p.to_string(),
                    mtime: 1,
                    size: 1,
                    symbols: if symbols { scan_text(p, text) } else { Vec::new() },
                }
            })
            .collect();
        RepoIndex::build(infos, symbols)
    }

    fn fixture(dir: &TempDir, symbols: bool) -> RepoIndex {
        let mut files: Vec<(String, String)> = vec![
            ("server/src/middleware/auth.ts".into(), "import { log } from '../log'\n\nexport function authMiddleware(req, res, next) {\n  requestLogger(req)\n  log.info('auth', req.user)\n  next()\n}\n".into()),
            ("server/src/middleware/requestLogger.ts".into(), "export const requestLogger = (req) => {\n  console.log(req.method, req.url)\n}\n".into()),
            ("server/src/log.ts".into(), "export const log = { info: (...a) => console.log(...a) }\nexport function createLogger(name: string) {}\n".into()),
            ("app/screens/PaywallScreen.tsx".into(), "export default function PaywallScreen() {\n  return <View />\n}\nfunction PlanCard() {}\n".into()),
            ("app/lib/haptics.ts".into(), "import * as Haptics from 'expo-haptics'\nexport function tapFeedback() {\n  Haptics.impactAsync()\n}\n".into()),
            ("app/screens/SettingsScreen.tsx".into(), "export default function SettingsScreen() {}\n".into()),
            ("server/test/auth.test.ts".into(), "describe('authMiddleware', () => {})\nfunction expectStatus() {}\n".into()),
            (".env".into(), "API_KEY=abc\n".into()),
        ];
        for i in 0..40 {
            files.push((format!("app/components/Widget{i}.tsx"), format!("export function Widget{i}() {{}}\n")));
        }
        let refs: Vec<(&str, &str)> = files.iter().map(|(a, b)| (a.as_str(), b.as_str())).collect();
        index(dir, &refs, symbols)
    }

    fn paths(refs: &[CodeRef]) -> Vec<&str> {
        refs.iter().map(|r| r.path.as_str()).collect()
    }

    #[test]
    fn the_ramble_finds_its_code_with_definitions_quoted() {
        let dir = TempDir::new("rel");
        let ix = fixture(&dir, true);
        let refs =
            rank(&dir.0, &ix, &query("the auth middleware is double-logging, sort it", &[]), &Signals::default());
        assert_eq!(refs[0].path, "server/src/middleware/auth.ts");
        assert!(refs[0].explicit, "auth middleware names authMiddleware");
        assert_eq!(
            refs[0].lines[0],
            CodeLine { line: 3, text: "export function authMiddleware(req, res, next) {".into() }
        );
        assert!(
            paths(&refs).contains(&"server/src/log.ts")
                || paths(&refs).contains(&"server/src/middleware/requestLogger.ts")
        );
        assert!(!paths(&refs).contains(&".env"));

        let refs = rank(&dir.0, &ix, &query("add haptics to the paywall screen", &[]), &Signals::default());
        assert_eq!(paths(&refs)[..2], ["app/screens/PaywallScreen.tsx", "app/lib/haptics.ts"]);
        assert!(refs[0].why.contains(&"named".to_string()));
    }

    #[test]
    fn cold_ranking_without_the_symbol_index_still_finds_the_files() {
        let dir = TempDir::new("rel-cold");
        let ix = fixture(&dir, false);
        let refs = rank(&dir.0, &ix, &query("add haptics to the paywall screen", &[]), &Signals::default());
        assert_eq!(paths(&refs)[..2], ["app/screens/PaywallScreen.tsx", "app/lib/haptics.ts"]);
        assert_eq!(refs[0].lines[0].text, "export default function PaywallScreen() {");
    }

    #[test]
    fn failing_checks_and_recency_point_at_files_the_words_cannot() {
        let dir = TempDir::new("rel-sig");
        let ix = fixture(&dir, true);
        let failing = vec![("server/test/auth.test.ts".to_string(), Some(2), "test (ubuntu)".to_string())];
        let sig = Signals { failing: &failing, ..Default::default() };
        let refs = rank(&dir.0, &ix, &query("fix the failing test on this PR", &[]), &sig);
        assert_eq!(refs[0].path, "server/test/auth.test.ts");
        assert_eq!(refs[0].why[0], "failing check: test (ubuntu)");
        assert_eq!(refs[0].lines[0].line, 2);
    }

    #[test]
    fn a_vague_ramble_picks_no_code() {
        let dir = TempDir::new("rel-vague");
        let ix = fixture(&dir, true);
        assert!(rank(&dir.0, &ix, &query("can you make it better please", &[]), &Signals::default()).is_empty());
    }
}
