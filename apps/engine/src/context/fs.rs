//! File reads that never block on what an untrusted repo can carry, and Node's path arithmetic on '/' paths.

use std::io::Read;

/// Directory entries, sorted by byte order (as Node's readdir returns them); empty if unreadable.
pub fn list_dir(dir: &str) -> Vec<String> {
    let Ok(read) = std::fs::read_dir(dir) else { return Vec::new() };
    let mut names: Vec<String> = read.filter_map(|e| e.ok()?.file_name().into_string().ok()).collect();
    names.sort();
    names
}

/// Up to `max` bytes of a regular file, else "". Repos are untrusted: a symlink to a pipe, a device or
/// /dev/stdin (the daemon's RPC channel) would block or never end, so anything but a plain file is skipped.
pub fn read_text(path: &str, max: u64) -> String {
    let Ok(meta) = std::fs::metadata(path) else { return String::new() };
    if !meta.is_file() {
        return String::new();
    }
    let Ok(file) = std::fs::File::open(path) else { return String::new() };
    let mut bytes = Vec::new();
    if file.take(max).read_to_end(&mut bytes).is_err() {
        return String::new();
    }
    String::from_utf8_lossy(&bytes).into_owned()
}

pub const READ_MAX: u64 = 200_000;

pub fn is_dir(path: &str) -> bool {
    std::fs::metadata(path).is_ok_and(|m| m.is_dir())
}

pub fn is_absolute(path: &str) -> bool {
    path.starts_with('/')
}

/// `path.join`.
pub fn join(parts: &[&str]) -> String {
    let joined = parts.iter().filter(|p| !p.is_empty()).copied().collect::<Vec<_>>().join("/");
    if joined.is_empty() { ".".into() } else { normalize(&joined) }
}

/// `path.normalize` for a non-empty path: collapses `.`, `..` and repeated slashes, drops a trailing slash.
fn normalize(path: &str) -> String {
    let absolute = is_absolute(path);
    let mut parts: Vec<&str> = Vec::new();
    for seg in path.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                if parts.last().is_some_and(|p| *p != "..") {
                    parts.pop();
                } else if !absolute {
                    parts.push("..");
                }
            }
            s => parts.push(s),
        }
    }
    let body = parts.join("/");
    match (absolute, body.is_empty()) {
        (true, _) => format!("/{body}"),
        (false, true) => ".".into(),
        (false, false) => body,
    }
}

/// `path.resolve(...parts)`: right to left until absolute, then against the process's cwd.
pub fn resolve(parts: &[&str]) -> String {
    let mut acc = String::new();
    for part in parts.iter().rev() {
        if part.is_empty() {
            continue;
        }
        acc = if acc.is_empty() { part.to_string() } else { format!("{part}/{acc}") };
        if is_absolute(part) {
            return normalize(&acc);
        }
    }
    let cwd = std::env::current_dir().map(|p| p.to_string_lossy().into_owned()).unwrap_or_else(|_| "/".into());
    normalize(&if acc.is_empty() { cwd } else { format!("{cwd}/{acc}") })
}

/// `path.dirname`.
pub fn dirname(path: &str) -> String {
    let trimmed = path.trim_end_matches('/');
    if trimmed.is_empty() {
        return if path.starts_with('/') { "/".into() } else { ".".into() };
    }
    match trimmed.rfind('/') {
        None => ".".into(),
        Some(0) => "/".into(),
        Some(i) => match trimmed[..i].trim_end_matches('/') {
            "" => "/".into(),
            dir => dir.to_string(),
        },
    }
}

/// `path.basename`.
pub fn basename(path: &str) -> String {
    path.trim_end_matches('/').rsplit('/').next().unwrap_or("").to_string()
}

/// `path.relative(from, to)`.
pub fn relative(from: &str, to: &str) -> String {
    let from = resolve(&[from]);
    let to = resolve(&[to]);
    if from == to {
        return String::new();
    }
    let a: Vec<&str> = from.split('/').filter(|s| !s.is_empty()).collect();
    let b: Vec<&str> = to.split('/').filter(|s| !s.is_empty()).collect();
    let common = a.iter().zip(&b).take_while(|(x, y)| x == y).count();
    let mut out: Vec<&str> = vec![".."; a.len() - common];
    out.extend(&b[common..]);
    out.join("/")
}

/// A tracked file's bytes (up to `max`), only if it is a regular file inside `root`. A repo is untrusted: a
/// tracked symlink can point at any file on the machine, and `..` never names a file inside.
pub fn read_in_repo(root: &str, rel: &str, max: u64) -> Option<Vec<u8>> {
    if rel.is_empty() || rel.starts_with('/') || rel.split('/').any(|p| p == ".." || p.is_empty()) {
        return None;
    }
    let full = std::path::Path::new(root).join(rel);
    let link = std::fs::symlink_metadata(&full).ok()?;
    if link.file_type().is_symlink() {
        let base = std::fs::canonicalize(root).ok()?;
        let target = std::fs::canonicalize(&full).ok()?;
        if !target.starts_with(&base) {
            return None;
        }
    }
    let meta = std::fs::metadata(&full).ok()?;
    if !meta.is_file() {
        return None;
    }
    let mut bytes = Vec::new();
    std::fs::File::open(&full).ok()?.take(max).read_to_end(&mut bytes).ok()?;
    Some(bytes)
}

/// FNV-1a, 64-bit: a stable name for a path in the data dir (not for security).
pub fn fnv64(text: &str) -> u64 {
    text.bytes().fold(0xcbf2_9ce4_8422_2325, |h, b| (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3))
}

/// `<data_dir>/brain/<kind>-<hash of root>.json`: per-project state kept by the engine, next to its config.
pub fn brain_file(data_dir: &str, kind: &str, root: &str) -> String {
    join(&[data_dir, "brain", &format!("{kind}-{:016x}.json", fnv64(root))])
}

/// Write a file whole or not at all (temp file and rename), creating its directory. Mode 0600: what it holds
/// is the user's own.
pub fn write_private(path: &str, bytes: &[u8]) -> std::io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    std::fs::create_dir_all(dirname(path))?;
    static N: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
    let n = N.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let temp = format!("{path}.{}.{n}.tmp", std::process::id());
    let mut file = std::fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&temp)?;
    file.write_all(bytes)?;
    drop(file);
    std::fs::rename(&temp, path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn node_path_arithmetic() {
        assert_eq!(join(&["/a/b", "../c", "d/"]), "/a/c/d");
        assert_eq!(resolve(&["/a/b", "./c/.."]), "/a/b");
        assert_eq!(resolve(&["/x", "/a//b/"]), "/a/b");
        assert_eq!(dirname("/a/b/c"), "/a/b");
        assert_eq!(dirname("/a"), "/");
        assert_eq!(dirname("/"), "/");
        assert_eq!(basename("/a/b.git/"), "b.git");
        assert_eq!(relative("/a/b", "/a/b/c/d"), "c/d");
        assert_eq!(relative("/a/b", "/a/x"), "../x");
        assert_eq!(relative("/a/b", "/a/b"), "");
    }
}
