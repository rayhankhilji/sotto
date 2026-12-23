//! Names a project uses that a speaker might say and a transcriber might mangle.

use super::fs::{is_dir, join, list_dir};
use super::repo::{find_root, git_dirs, read_remote, repo_name};
use crate::js;
use std::collections::HashSet;

/// Folders whose children are a monorepo's own packages.
const WORKSPACES: [&str; 6] = ["packages", "apps", "crates", "libs", "services", "modules"];
/// Package names too generic to be worth protecting as a spelling.
const GENERIC: &str = "app apps api cli client common config core docs examples lib libs mac ios android server shared src test tests ui utils web www site types scripts tools";

/// The repo's name and its workspace packages. Suggestions only; the caller decides what to keep.
pub fn project_names(cwd: &str, home: &str) -> Vec<String> {
    let Some(root) = find_root(cwd, home) else { return Vec::new() };
    let remote = git_dirs(&root).and_then(|dirs| read_remote(&dirs));
    let mut names = vec![repo_name(&root, remote.as_deref())];
    for workspace in WORKSPACES {
        for entry in list_dir(&join(&[&root, workspace])) {
            let lower = entry.to_lowercase();
            if entry.starts_with('.') || GENERIC.split(' ').any(|g| g == lower) {
                continue;
            }
            if is_dir(&join(&[&root, workspace, &entry])) {
                names.push(entry);
            }
        }
    }
    let mut seen = HashSet::new();
    names.into_iter().filter(|n| js::len16(n) > 2 && seen.insert(n.to_lowercase())).collect()
}
