//! A cheap ctags: definitions (functions, types, classes) per language by regex, and the repo index built
//! from them and from the paths. Building scans every source file, so it runs in the background from the
//! key-down gather and is reused until the index changes; files git saw unchanged keep their symbols.

use super::fs::join;
use super::index::{Entry, Tracked};
use super::text::is_secret_path;
use super::tokens::{ident_stems, squash};
use regex::Regex;
use std::collections::{HashMap, HashSet};
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};

#[derive(Clone, Debug, PartialEq)]
pub struct Symbol {
    pub name: String,
    /// 1-based.
    pub line: u32,
}

/// Files larger than this are generated or data, not code someone is talking about.
const MAX_FILE_BYTES: u64 = 512 * 1024;
const MAX_SYMBOLS_PER_FILE: usize = 200;

/// Paths that are vendored, generated or built: never ranked.
pub fn is_noise_path(path: &str) -> bool {
    const DIRS: [&str; 16] = [
        "node_modules/",
        "vendor/",
        "third_party/",
        "third-party/",
        "Pods/",
        "dist/",
        "build/",
        ".build/",
        "target/",
        "DerivedData/",
        ".next/",
        "out/",
        "__snapshots__/",
        "Vendor/",
        "external/",
        "deps/",
    ];
    let lower = path.to_ascii_lowercase();
    DIRS.iter().any(|d| path.starts_with(d) || path.contains(&format!("/{d}")))
        || lower.ends_with(".min.js")
        || lower.ends_with(".map")
        || lower.contains(".generated.")
        || lower.ends_with(".lock")
        || lower.ends_with("-lock.json")
        || lower.ends_with(".snap")
        || lower.ends_with(".pb.go")
        || lower.ends_with(".d.ts")
}

fn lang_patterns(ext: &str) -> Option<&'static [Regex]> {
    macro_rules! patterns {
        ($($p:expr),+ $(,)?) => {{
            static P: LazyLock<Vec<Regex>> = LazyLock::new(|| vec![$(Regex::new(concat!("(?m)", $p)).expect("symbol regex")),+]);
            Some(P.as_slice())
        }};
    }
    match ext {
        "ts" | "tsx" | "js" | "jsx" | "mjs" | "cjs" | "vue" | "svelte" | "astro" => patterns!(
            r"^[ \t]*(?:export[ \t]+)?(?:default[ \t]+)?(?:async[ \t]+)?function\*?[ \t]+([A-Za-z_$][\w$]*)",
            r"^[ \t]*(?:export[ \t]+)?(?:default[ \t]+)?(?:abstract[ \t]+)?class[ \t]+([A-Za-z_$][\w$]*)",
            r"^[ \t]*(?:export[ \t]+)?(?:declare[ \t]+)?(?:interface|type|enum)[ \t]+([A-Za-z_$][\w$]*)",
            r"^[ \t]*(?:export[ \t]+)?(?:const|let|var)[ \t]+([A-Za-z_$][\w$]*)[ \t]*(?::[^=\n]+)?=[ \t]*(?:async[ \t]*)?(?:function|\([^)\n]*\)[ \t]*(?::[^=\n]+)?=>|[A-Za-z_$][\w$]*[ \t]*=>)",
            r"^export[ \t]+const[ \t]+([A-Za-z_$][\w$]*)",
            r"^[ \t]+(?:(?:public|private|protected|static|async|readonly|override)[ \t]+)*([A-Za-z_$][\w$]*)[ \t]*\([^)\n]*\)[ \t]*(?::[^{\n]+)?\{[ \t]*$",
        ),
        "swift" => patterns!(
            r"^[ \t]*(?:@[\w]+(?:\([^)\n]*\))?[ \t]+)*(?:(?:public|private|internal|fileprivate|open|final|static|class|override|mutating|nonisolated|indirect|convenience|required|dynamic)[ \t]+)*(?:func|class|struct|enum|protocol|actor|extension|typealias)[ \t]+([A-Za-z_][\w]*)",
        ),
        "rs" => patterns!(
            r"^[ \t]*(?:pub(?:\([^)\n]*\))?[ \t]+)?(?:const[ \t]+)?(?:async[ \t]+)?(?:unsafe[ \t]+)?(?:extern[ \t]+\S+[ \t]+)?(?:fn|struct|enum|trait|type|mod|union)[ \t]+([A-Za-z_][\w]*)",
            // Constants and statics (prompts, budgets, tables): `pub const INTENT_SYSTEM: &str`.
            r"^[ \t]*(?:pub(?:\([^)\n]*\))?[ \t]+)?(?:const|static)[ \t]+(?:mut[ \t]+)?([A-Za-z_][\w]*)[ \t]*:",
            r"^[ \t]*impl(?:<[^>\n]*>)?[ \t]+(?:[\w:]+[ \t]+for[ \t]+)?([A-Za-z_][\w]*)",
            r"^[ \t]*macro_rules![ \t]*([A-Za-z_][\w]*)",
        ),
        "py" => patterns!(r"^[ \t]*(?:async[ \t]+)?(?:def|class)[ \t]+([A-Za-z_][\w]*)"),
        "go" => patterns!(r"^func[ \t]+(?:\([^)\n]*\)[ \t]*)?([A-Za-z_][\w]*)", r"^type[ \t]+([A-Za-z_][\w]*)"),
        "rb" => patterns!(r"^[ \t]*(?:def|class|module)[ \t]+(?:self\.)?([A-Za-z_][\w]*[?!]?)"),
        "java" | "kt" | "kts" | "scala" | "cs" | "dart" | "groovy" => patterns!(
            r"^[ \t]*(?:(?:public|private|protected|internal|static|final|abstract|sealed|open|data|enum|inner|partial|override|suspend|async|virtual)[ \t]+)*(?:class|interface|enum|record|object|struct|trait)[ \t]+([A-Za-z_][\w]*)",
            r"^[ \t]*(?:(?:public|private|protected|internal|static|final|abstract|open|override|suspend|inline|operator)[ \t]+)*fun[ \t]+(?:<[^>\n]*>[ \t]*)?(?:[\w.]+\.)?([A-Za-z_][\w]*)",
            r"^[ \t]*(?:(?:public|private|protected|internal|static|final|abstract|override|async|virtual|synchronized)[ \t]+)+[\w<>\[\],.? \t]*?[ \t]([A-Za-z_][\w]*)[ \t]*\([^;\n]*$",
        ),
        "c" | "h" | "cc" | "cpp" | "cxx" | "hpp" | "hh" | "m" | "mm" | "glsl" | "hlsl" | "metal" | "shader" | "cu" => {
            patterns!(
                r"^(?:typedef[ \t]+)?(?:struct|class|enum|union)[ \t]+([A-Za-z_][\w]*)",
                r"^[A-Za-z_][\w:<>,\* \t]*?[ \t\*&]([A-Za-z_][\w:]*)[ \t]*\([^;\n]*$",
                r"^@(?:interface|implementation|protocol)[ \t]+([A-Za-z_][\w]*)",
                r"^[-+][ \t]*\([^)\n]*\)[ \t]*([A-Za-z_][\w]*)",
            )
        }
        "wgsl" => patterns!(r"^[ \t]*fn[ \t]+([A-Za-z_][\w]*)", r"^[ \t]*struct[ \t]+([A-Za-z_][\w]*)"),
        "php" => patterns!(r"^[ \t]*(?:[\w \t]*)(?:function|class|interface|trait)[ \t]+([A-Za-z_][\w]*)"),
        "gd" => patterns!(
            r"^(?:static[ \t]+)?func[ \t]+([A-Za-z_][\w]*)",
            r"^(?:class_name|class|signal)[ \t]+([A-Za-z_][\w]*)"
        ),
        "lua" => patterns!(r"^[ \t]*(?:local[ \t]+)?function[ \t]+(?:[\w.]+[.:])?([A-Za-z_][\w]*)"),
        "ex" | "exs" => patterns!(r"^[ \t]*(?:def|defp|defmacro|defmodule)[ \t]+([A-Za-z_][\w.]*[?!]?)"),
        "zig" => patterns!(r"^[ \t]*(?:pub[ \t]+)?(?:fn|const)[ \t]+([A-Za-z_][\w]*)"),
        "sql" => patterns!(
            r"(?i)^[ \t]*create[ \t]+(?:or[ \t]+replace[ \t]+)?(?:table|view|function|index)[ \t]+(?:if[ \t]+not[ \t]+exists[ \t]+)?([\w.]+)"
        ),
        "css" | "scss" | "sass" | "less" => patterns!(r"^\.([A-Za-z_][\w-]*)[ \t]*[{,]"),
        _ => None,
    }
}

const NOT_NAMES: &str = "if for while switch catch return function new else do try with match case when constructor super \
this self init main get set async await typeof sizeof elif unless until loop where in of";

fn ext_of(path: &str) -> &str {
    let base = path.rsplit('/').next().unwrap_or(path);
    base.rsplit_once('.').map_or("", |(_, e)| e)
}

pub fn is_indexable(path: &str) -> bool {
    lang_patterns(&ext_of(path).to_ascii_lowercase()).is_some() && !is_noise_path(path) && !is_secret_path(path)
}

/// Definitions in one file's text, in line order.
pub fn scan_text(path: &str, text: &str) -> Vec<Symbol> {
    let Some(patterns) = lang_patterns(&ext_of(path).to_ascii_lowercase()) else { return Vec::new() };
    static NOT: LazyLock<HashSet<&'static str>> = LazyLock::new(|| NOT_NAMES.split_whitespace().collect());
    let mut found: Vec<(usize, String)> = Vec::new();
    for re in patterns {
        for c in re.captures_iter(text) {
            let Some(m) = c.get(1) else { continue };
            let name = m.as_str().rsplit("::").next().unwrap_or(m.as_str());
            if name.len() < 2 || NOT.contains(name) {
                continue;
            }
            found.push((m.start(), name.to_string()));
        }
    }
    // Two patterns can match the same definition (an exported arrow function).
    found.sort();
    found.dedup();
    let mut out = Vec::new();
    let (mut line, mut pos) = (1u32, 0usize);
    for (offset, name) in found {
        line += text.as_bytes()[pos..offset].iter().filter(|&&b| b == b'\n').count() as u32;
        pos = offset;
        out.push(Symbol { name, line });
        if out.len() >= MAX_SYMBOLS_PER_FILE {
            break;
        }
    }
    out
}

pub fn scan_file(root: &str, path: &str) -> Vec<Symbol> {
    let full = join(&[root, path]);
    let Ok(meta) = std::fs::metadata(&full) else { return Vec::new() };
    if !meta.is_file() || meta.len() > MAX_FILE_BYTES {
        return Vec::new();
    }
    let Some(bytes) = super::fs::read_in_repo(root, path, MAX_FILE_BYTES) else { return Vec::new() };
    if bytes.iter().take(8000).any(|&b| b == 0) {
        return Vec::new();
    }
    scan_text(path, &String::from_utf8_lossy(&bytes))
}

pub struct FileInfo {
    pub path: String,
    pub mtime: u32,
    pub size: u32,
    pub symbols: Vec<Symbol>,
}

/// Paths and definitions, with inverted maps from stems to where they appear.
#[derive(Default)]
pub struct RepoIndex {
    pub files: Vec<FileInfo>,
    /// Stem of a directory segment → files under it.
    pub dir_tokens: HashMap<String, Vec<u32>>,
    /// Stem of a file name part → files.
    pub base_tokens: HashMap<String, Vec<u32>>,
    /// File name without extension, squashed ("paywallscreen") → files.
    pub base_squash: HashMap<String, Vec<u32>>,
    /// Stem of a symbol part → (file, symbol).
    pub sym_tokens: HashMap<String, Vec<(u32, u32)>>,
    /// Squashed symbol name → (file, symbol).
    pub sym_squash: HashMap<String, Vec<(u32, u32)>>,
    /// Whether the symbols are in (false while only paths are indexed).
    pub has_symbols: bool,
}

impl RepoIndex {
    pub fn build(files: Vec<FileInfo>, has_symbols: bool) -> RepoIndex {
        let mut ix = RepoIndex { has_symbols, ..Default::default() };
        for (i, f) in files.iter().enumerate() {
            let i = i as u32;
            let mut segs: Vec<&str> = f.path.split('/').collect();
            let base = segs.pop().unwrap_or("");
            let stem_name = base.split_once('.').map_or(base, |(s, _)| s);
            let mut seen = HashSet::new();
            for seg in segs {
                for s in ident_stems(seg) {
                    if seen.insert(s.clone()) {
                        ix.dir_tokens.entry(s).or_default().push(i);
                    }
                }
            }
            let mut seen = HashSet::new();
            for s in ident_stems(stem_name) {
                if seen.insert(s.clone()) {
                    ix.base_tokens.entry(s).or_default().push(i);
                }
            }
            ix.base_squash.entry(squash(stem_name)).or_default().push(i);
            for (j, sym) in f.symbols.iter().enumerate() {
                let at = (i, j as u32);
                let mut seen = HashSet::new();
                for s in ident_stems(&sym.name) {
                    if seen.insert(s.clone()) {
                        ix.sym_tokens.entry(s).or_default().push(at);
                    }
                }
                ix.sym_squash.entry(squash(&sym.name)).or_default().push(at);
            }
        }
        ix.files = files;
        ix
    }
}

/// Scan every indexable file, reusing symbols of files whose index stamp is unchanged.
pub fn build_index(root: &str, entries: &[Entry], previous: Option<&RepoIndex>, rescan: &HashSet<String>) -> RepoIndex {
    let old: HashMap<&str, &FileInfo> = previous
        .filter(|p| p.has_symbols)
        .map(|p| p.files.iter().map(|f| (f.path.as_str(), f)).collect())
        .unwrap_or_default();
    let todo: Vec<&Entry> = entries.iter().filter(|e| !is_noise_path(&e.path) && !is_secret_path(&e.path)).collect();
    let threads = std::thread::available_parallelism().map_or(4, |n| n.get()).clamp(1, 8);
    let chunk = todo.len().div_ceil(threads).max(1);
    let mut files: Vec<FileInfo> = Vec::with_capacity(todo.len());
    std::thread::scope(|scope| {
        let handles: Vec<_> = todo
            .chunks(chunk)
            .map(|part| {
                let old = &old;
                scope.spawn(move || {
                    part.iter()
                        .map(|e| {
                            let reuse = old.get(e.path.as_str()).filter(|f| {
                                e.mtime != 0 && f.mtime == e.mtime && f.size == e.size && !rescan.contains(&e.path)
                            });
                            let symbols = match reuse {
                                Some(f) => f.symbols.clone(),
                                None if is_indexable(&e.path) && u64::from(e.size) <= MAX_FILE_BYTES => {
                                    scan_file(root, &e.path)
                                }
                                None => Vec::new(),
                            };
                            FileInfo { path: e.path.clone(), mtime: e.mtime, size: e.size, symbols }
                        })
                        .collect::<Vec<_>>()
                })
            })
            .collect();
        for h in handles {
            files.extend(h.join().unwrap_or_default());
        }
    });
    RepoIndex::build(files, true)
}

/// Paths only: instant, for the first gather of a repo while its symbols are still being scanned.
pub fn path_index(entries: &[Entry]) -> RepoIndex {
    let files = entries
        .iter()
        .filter(|e| !is_noise_path(&e.path) && !is_secret_path(&e.path))
        .map(|e| FileInfo { path: e.path.clone(), mtime: e.mtime, size: e.size, symbols: Vec::new() })
        .collect();
    RepoIndex::build(files, false)
}

struct Slot {
    /// What the index was built from: the git index's stamp and the uncommitted files.
    key: ((u64, u64), Vec<String>),
    /// None until the first background pass has indexed the paths.
    index: Option<Arc<RepoIndex>>,
    building: bool,
}

static INDEXES: LazyLock<Mutex<HashMap<String, Slot>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

/// The best index we have for the repo right now, starting a background (re)build when the file list or the
/// uncommitted files changed. A repo seen for the first time gets its paths indexed first (fast), then its
/// symbols. Waits only until `deadline`, and only when there is no index at all yet.
pub fn repo_index(root: &str, tracked: &Tracked, dirty: &[String], deadline: Instant) -> Option<Arc<RepoIndex>> {
    let key = (tracked.stamp, dirty.to_vec());
    let mut slots = INDEXES.lock().unwrap_or_else(|e| e.into_inner());
    let stale = slots.get(root).is_none_or(|slot| slot.key != key && !slot.building);
    if stale {
        let previous = slots.get(root).and_then(|s| s.index.clone());
        slots.insert(root.to_string(), Slot { key: key.clone(), index: previous.clone(), building: true });
        let (root, entries, dirty) = (root.to_string(), tracked.entries.clone(), dirty.to_vec());
        std::thread::spawn(move || {
            if previous.is_none() {
                let paths = Arc::new(path_index(&entries));
                if let Some(slot) = INDEXES.lock().unwrap_or_else(|e| e.into_inner()).get_mut(&root) {
                    slot.index = Some(paths);
                }
            }
            let rescan: HashSet<String> = dirty.iter().cloned().collect();
            let built = Arc::new(build_index(&root, &entries, previous.as_deref(), &rescan));
            let mut slots = INDEXES.lock().unwrap_or_else(|e| e.into_inner());
            slots.insert(root, Slot { key, index: Some(built), building: false });
        });
    }
    drop(slots);
    loop {
        if let Some(ix) = INDEXES.lock().unwrap_or_else(|e| e.into_inner()).get(root).and_then(|s| s.index.clone()) {
            return Some(ix);
        }
        if Instant::now() >= deadline {
            return None;
        }
        std::thread::sleep(Duration::from_millis(2));
    }
}

/// Wait (up to `timeout`) for a background build of this repo to finish. For tests and the benchmark.
#[cfg(test)]
pub fn wait_built(root: &str, timeout: Duration) -> bool {
    let until = Instant::now() + timeout;
    loop {
        let done = INDEXES
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .get(root)
            .is_some_and(|s| !s.building && s.index.as_ref().is_some_and(|i| i.has_symbols));
        if done || Instant::now() >= until {
            return done;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn names(path: &str, text: &str) -> Vec<String> {
        scan_text(path, text).into_iter().map(|s| format!("{}:{}", s.line, s.name)).collect()
    }

    #[test]
    fn definitions_per_language() {
        let ts = "import x from 'y'\nexport async function authMiddleware(req) {\n}\nexport class SessionStore {\n  async refresh(token: string): Promise<void> {\n  }\n  if (x) {\n}\nexport const requestLogger = (req, res) => {}\nexport type User = { id: string }\ninterface Props {}\n";
        assert_eq!(
            names("src/auth.ts", ts),
            ["2:authMiddleware", "4:SessionStore", "5:refresh", "9:requestLogger", "10:User", "11:Props"]
        );
        let swift = "import SwiftUI\n\n@MainActor\nstruct PaywallScreen: View {\n    var body: some View { Text(\"\") }\n    private func triggerHaptic() {}\n}\nextension PaywallScreen {}\n";
        assert_eq!(names("App/PaywallScreen.swift", swift), ["4:PaywallScreen", "6:triggerHaptic", "8:PaywallScreen"]);
        let rs = "pub fn gather() {}\nstruct Pack;\nimpl Display for Pack {}\npub(crate) async fn focus() {}\n";
        assert_eq!(names("src/lib.rs", rs), ["1:gather", "2:Pack", "3:Pack", "4:focus"]);
        let py = "class Logger:\n    def log(self):\n        pass\nasync def handler():\n";
        assert_eq!(names("a.py", py), ["1:Logger", "2:log", "4:handler"]);
        let go = "func (s *Server) ServeHTTP(w http.ResponseWriter) {\n}\ntype Config struct{}\n";
        assert_eq!(names("main.go", go), ["1:ServeHTTP", "3:Config"]);
        assert!(names("notes.txt", "function x() {}").is_empty());
    }

    #[test]
    fn noise_and_secret_paths_are_never_indexed() {
        for p in
            ["node_modules/a/index.js", "web/dist/app.js", "a.min.js", ".env.local", "certs/server.key", "src/api.d.ts"]
        {
            assert!(!is_indexable(p), "{p}");
        }
        assert!(is_indexable("src/server/auth.ts"));
    }
}
