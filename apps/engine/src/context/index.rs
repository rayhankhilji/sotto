//! The repo's tracked files, read straight from .git/index (no subprocess; 50k entries parse in a few ms),
//! the HEAD commit, and what changed recently. Cached per repo and keyed on the files git rewrites.

use super::exec::run;
use super::fs::{READ_MAX, join, read_text};
use super::repo::GitDirs;
use super::text::one_line;
use crate::js;
use std::collections::HashMap;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, UNIX_EPOCH};

/// A tracked file as the index records it.
#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub path: String,
    /// The mtime (seconds) and size git saw when it last refreshed the entry: enough to tell an unchanged file.
    pub mtime: u32,
    pub size: u32,
}

/// The tracked files, sorted by path. None when the index can't be parsed (the caller falls back to
/// `git ls-files`): split and sparse indexes leave entries out, so those count as unparseable.
pub fn parse_index(bytes: &[u8]) -> Option<Vec<Entry>> {
    if bytes.len() < 12 || &bytes[..4] != b"DIRC" {
        return None;
    }
    let version = u32::from_be_bytes(bytes[4..8].try_into().ok()?);
    if !(2..=4).contains(&version) {
        return None;
    }
    let count = u32::from_be_bytes(bytes[8..12].try_into().ok()?) as usize;
    let mut out: Vec<Entry> = Vec::with_capacity(count);
    let mut pos = 12;
    let mut prev: Vec<u8> = Vec::new();
    for _ in 0..count {
        let start = pos;
        let fixed = bytes.get(pos..pos + 62)?;
        let mtime = u32::from_be_bytes(fixed[8..12].try_into().ok()?);
        let mode = u32::from_be_bytes(fixed[24..28].try_into().ok()?);
        let size = u32::from_be_bytes(fixed[36..40].try_into().ok()?);
        let flags = u16::from_be_bytes(fixed[60..62].try_into().ok()?);
        pos += 62;
        if version >= 3 && flags & 0x4000 != 0 {
            let extended = u16::from_be_bytes(bytes.get(pos..pos + 2)?.try_into().ok()?);
            // skip-worktree: sparse checkout, the file isn't on disk.
            if extended & 0x4000 != 0 && mode == 0o040000 {
                return None;
            }
            pos += 2;
        }
        let path = if version == 4 {
            let (strip, used) = varint(bytes.get(pos..)?)?;
            pos += used;
            let end = pos + bytes.get(pos..)?.iter().position(|&b| b == 0)?;
            let keep = prev.len().checked_sub(strip)?;
            let mut p = prev[..keep].to_vec();
            p.extend_from_slice(&bytes[pos..end]);
            pos = end + 1;
            p
        } else {
            let end = pos + bytes.get(pos..)?.iter().position(|&b| b == 0)?;
            let p = bytes[pos..end].to_vec();
            // Entries are NUL-padded to a multiple of 8 bytes.
            let len = end - start;
            pos = start + (len + 8) / 8 * 8;
            p
        };
        // A directory entry means a sparse index.
        if mode == 0o040000 {
            return None;
        }
        let stage = (flags >> 12) & 0x3;
        let text = String::from_utf8_lossy(&path).into_owned();
        prev = path;
        // Conflicted files appear once per stage; keep one.
        if stage > 1 && out.last().is_some_and(|e| e.path == text) {
            continue;
        }
        // Submodules (gitlinks) aren't files.
        if mode & 0o170000 == 0o160000 {
            continue;
        }
        out.push(Entry { path: text, mtime, size });
    }
    // A split index keeps most entries in a shared file we don't read.
    if find_extension(bytes, pos, b"link") {
        return None;
    }
    Some(out)
}

/// Git's offset varint (index v4): each continuation adds one before shifting.
fn varint(bytes: &[u8]) -> Option<(usize, usize)> {
    let mut i = 0;
    let mut c = *bytes.first()?;
    let mut value = (c & 0x7f) as usize;
    while c & 0x80 != 0 {
        i += 1;
        c = *bytes.get(i)?;
        value = ((value + 1) << 7) | (c & 0x7f) as usize;
    }
    Some((value, i + 1))
}

fn find_extension(bytes: &[u8], mut pos: usize, sig: &[u8; 4]) -> bool {
    // Extensions follow the entries; the last 20 bytes are the checksum.
    while pos + 8 <= bytes.len().saturating_sub(20) {
        if &bytes[pos..pos + 4] == sig {
            return true;
        }
        let Ok(len) = bytes[pos + 4..pos + 8].try_into().map(u32::from_be_bytes) else { return false };
        pos += 8 + len as usize;
    }
    false
}

/// The tracked files and the stamp (mtime, size) of the git index they came from.
#[derive(Clone)]
pub struct Tracked {
    pub stamp: (u64, u64),
    pub entries: Arc<Vec<Entry>>,
}

static FILES: LazyLock<Mutex<HashMap<String, Tracked>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

fn stamp(path: &str) -> (u64, u64) {
    std::fs::metadata(path)
        .map(|m| {
            let t =
                m.modified().ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map_or(0, |d| d.as_nanos() as u64);
            (t, m.len())
        })
        .unwrap_or((0, 0))
}

/// The repo's tracked files, cached until git rewrites its index.
pub fn tracked_files(root: &str, dirs: &GitDirs, timeout: Duration) -> Tracked {
    let index = join(&[&dirs.git_dir, "index"]);
    let key = stamp(&index);
    if let Some(c) = FILES.lock().unwrap_or_else(|e| e.into_inner()).get(root)
        && c.stamp == key
    {
        return c.clone();
    }
    let parsed = std::fs::read(&index).ok().and_then(|b| parse_index(&b)).unwrap_or_else(|| {
        let out = run(&["git", "ls-files", "-z"], root, timeout).unwrap_or_default();
        out.split('\0').filter(|p| !p.is_empty()).map(|p| Entry { path: p.to_string(), mtime: 0, size: 0 }).collect()
    });
    let tracked = Tracked { stamp: key, entries: Arc::new(parsed) };
    FILES.lock().unwrap_or_else(|e| e.into_inner()).insert(root.to_string(), tracked.clone());
    tracked
}

/// The commit HEAD points at, from HEAD, the ref file or packed-refs.
pub fn head_sha(dirs: &GitDirs) -> Option<String> {
    let head = read_text(&join(&[&dirs.git_dir, "HEAD"]), READ_MAX);
    let head = js::trim(&head);
    let Some(reference) = head.strip_prefix("ref:").map(str::trim) else {
        return is_sha(head).then(|| head.to_string());
    };
    ref_sha(dirs, reference)
}

/// The commit a full ref name ("refs/remotes/origin/main") points at, from its file or packed-refs.
pub fn ref_sha(dirs: &GitDirs, reference: &str) -> Option<String> {
    for dir in [&dirs.git_dir, &dirs.common_dir] {
        let text = read_text(&join(&[dir, reference]), READ_MAX);
        let sha = js::trim(&text);
        if is_sha(sha) {
            return Some(sha.to_string());
        }
    }
    let packed = read_text(&join(&[&dirs.common_dir, "packed-refs"]), 8_000_000);
    packed.lines().find_map(|l| {
        let (sha, name) = l.split_once(' ')?;
        (name == reference && is_sha(sha)).then(|| sha.to_string())
    })
}

fn is_sha(s: &str) -> bool {
    s.len() == 40 && s.bytes().all(|b| b.is_ascii_hexdigit())
}

/// A file a recent commit touched.
#[derive(Clone, Debug, PartialEq)]
pub struct Touched {
    pub path: String,
    /// "a1b2c3d fix auth redirect".
    pub commit: String,
}

const RECENT_COMMITS: usize = 20;
const TOUCHED_MAX: usize = 60;
const BULK_COMMIT: usize = 15;

/// Per repo: the HEAD it was read at, and the files.
type RecentCache = HashMap<String, (String, Arc<Vec<Touched>>)>;
static RECENT: LazyLock<Mutex<RecentCache>> = LazyLock::new(|| Mutex::new(HashMap::new()));

/// Files the last commits touched, newest first, each once. Cached per HEAD.
pub fn recent_touched(root: &str, dirs: &GitDirs, timeout: Duration) -> Arc<Vec<Touched>> {
    let head = head_sha(dirs).unwrap_or_default();
    if let Some((h, t)) = RECENT.lock().unwrap_or_else(|e| e.into_inner()).get(root)
        && *h == head
    {
        return t.clone();
    }
    let n = format!("-n{RECENT_COMMITS}");
    let out = run(&["git", "log", &n, "--no-merges", "--name-only", "--format=%x1e%h%x1f%s"], root, timeout);
    let Some(out) = out else { return Arc::new(Vec::new()) };
    let touched = Arc::new(parse_touched(&out));
    RECENT.lock().unwrap_or_else(|e| e.into_inner()).insert(root.to_string(), (head, touched.clone()));
    touched
}

pub fn parse_touched(log: &str) -> Vec<Touched> {
    let mut out: Vec<Touched> = Vec::new();
    for record in log.split('\x1e').filter(|r| !r.trim().is_empty()) {
        let mut lines = record.lines();
        let header = lines.next().unwrap_or("");
        let (sha, subject) = header.split_once('\x1f').unwrap_or((header, ""));
        let commit = one_line(&format!("{sha} {subject}"), 80);
        let paths: Vec<&str> = lines.map(str::trim).filter(|l| !l.is_empty()).collect();
        // An import, a bulk rename or the first commit touches everything: no signal about what's recent.
        if paths.len() > BULK_COMMIT {
            continue;
        }
        for path in paths.into_iter().filter(|p| !super::text::is_secret_path(p)) {
            if out.len() >= TOUCHED_MAX {
                return out;
            }
            if !out.iter().any(|t| t.path == path) {
                out.push(Touched { path: path.to_string(), commit: commit.clone() });
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::context::repo::git_dirs;
    use crate::context::tests::{TempDir, git, write};

    #[test]
    fn the_index_parser_agrees_with_git_ls_files_for_every_version() {
        let dir = TempDir::new("index");
        let r = dir.path(&["r"]);
        git(&dir.0, &["init", "-q", "r"]);
        for p in ["a.ts", "src/b c.ts", "src/deep/ünï.rs", "src/deep/z.swift", "README.md"] {
            write(&dir.path(&["r", p]), "x", None);
        }
        git(&r, &["add", "-A"]);
        let expected = run(&["git", "ls-files", "-z"], &r, Duration::from_secs(5)).unwrap();
        let mut expected: Vec<&str> = expected.split('\0').filter(|p| !p.is_empty()).collect();
        expected.sort();
        for version in ["2", "3", "4"] {
            git(&r, &["update-index", "--index-version", version]);
            let bytes = std::fs::read(dir.path(&["r", ".git", "index"])).unwrap();
            let files = parse_index(&bytes).unwrap_or_else(|| panic!("v{version} parses"));
            let paths: Vec<&str> = files.iter().map(|e| e.path.as_str()).collect();
            assert_eq!(paths, expected, "index v{version}");
            assert!(files.iter().all(|e| e.size == 1));
        }
        let dirs = git_dirs(&r).unwrap();
        assert_eq!(tracked_files(&r, &dirs, Duration::from_secs(1)).entries.len(), 5);
    }

    #[test]
    fn head_and_recent_commits_resolve() {
        let dir = TempDir::new("recent");
        let r = dir.path(&["r"]);
        git(&dir.0, &["init", "-q", "-b", "main", "r"]);
        write(&dir.path(&["r", "a.ts"]), "1", None);
        git(&r, &["add", "-A"]);
        git(&r, &["commit", "-qm", "first"]);
        write(&dir.path(&["r", "b.ts"]), "2", None);
        write(&dir.path(&["r", "a.ts"]), "3", None);
        git(&r, &["add", "-A"]);
        git(&r, &["commit", "-qm", "fix the auth redirect"]);
        let dirs = git_dirs(&r).unwrap();
        let sha = head_sha(&dirs).unwrap();
        assert_eq!(sha.len(), 40);
        git(&r, &["pack-refs", "--all"]);
        assert_eq!(head_sha(&dirs).as_deref(), Some(sha.as_str()), "packed refs");
        let touched = recent_touched(&r, &dirs, Duration::from_secs(5));
        let paths: Vec<&str> = touched.iter().map(|t| t.path.as_str()).collect();
        assert_eq!(paths, ["a.ts", "b.ts"]);
        assert!(touched[0].commit.ends_with("fix the auth redirect"));
    }
}
