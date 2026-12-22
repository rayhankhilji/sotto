//! What Sotto knows about where the user is speaking. Fast (under 300 ms) and never fails: any piece that
//! fails or runs late is simply absent, and the compiler copes with an empty pack.

pub mod brief;
pub mod cite;
pub mod exec;
pub mod fs;
pub mod github;
pub mod index;
pub mod memory;
pub mod model;
pub mod names;
pub mod project;
pub mod relevance;
pub mod repo;
pub mod research;
pub mod rich;
pub mod sessions;
pub mod sqlite;
pub mod stack;
pub mod symbols;
pub mod text;
pub mod tokens;

#[cfg(test)]
mod brain_tests;
#[cfg(test)]
mod browser_tests;
#[cfg(test)]
mod rich_tests;
#[cfg(test)]
pub mod tests;

use crate::contracts::{AppContext, ContextPack, IssueKind, IssueRef, PageRef, RepoContext};
use crate::js;
use exec::{before, remaining, run, spawn};
use repo::{
    agent_instructions, dirty_files, find_root, git_dirs, read_branch, read_remote, readme_excerpt, recent_commits,
    repo_name, trimmed_tree,
};
use serde_json::Value;
use sessions::{SessionOptions, read_session};
use stack::detect_stack;
use std::collections::HashMap;
use std::sync::{Arc, Condvar, LazyLock, Mutex};
use std::time::{Duration, Instant};
use text::{budget, clip, one_line, redact};

#[derive(Clone, Debug, Default)]
pub struct GatherOptions {
    /// Where the user is speaking from: the terminal's cwd, or the CLI's.
    pub cwd: Option<String>,
    pub app: Option<AppContext>,
    pub read_sessions: bool,
    pub read_github: bool,
    pub selection: Option<String>,
    /// Overrides for tests.
    pub home: Option<String>,
    pub env: Option<HashMap<String, String>>,
    /// Total time budget. Pieces still running when it ends are left out. Default 280 ms.
    pub budget_ms: Option<u64>,
    // ── Rich context (pack v2) only; ignored otherwise. ──
    /// Rich context: the project wherever the user speaks, relevant code, GitHub's PR and CI state, one
    /// budget for the pack. None means `RICH_DEFAULT`.
    pub rich: Option<bool>,
    /// The ramble, when it is known at gather time (the CLI and MCP gather and compile in one go).
    pub utterance: Option<String>,
    /// The focused editor window's title.
    pub window_title: Option<String>,
    /// The focused browser tab.
    pub page: Option<PageRef>,
    /// The project the user picked over ours: a root path or a project name.
    pub project: Option<String>,
    /// Where GitHub's API is, for tests (recorded responses) and the daemon.
    pub github: Option<rich::GitHubOverride>,
    /// The catalog harness the user is talking to ("claude-code", "opencode"), when the app knows; else the
    /// app's agent or the session's. Picks whose model `pack.model` reads.
    pub harness: Option<String>,
    /// The engine's data dir (beside config.json): the project brief's disk cache and the memory live under
    /// its `brain/`. None keeps the brief in memory only and leaves memory out.
    pub data_dir: Option<String>,
    /// The `memory` setting: put the user's earlier requests in this project into the pack.
    pub memory: bool,
}

/// Rich context is on: the Rust engine ships, so packs no longer have to match the TypeScript engine's.
/// `rich: Some(false)` still gives a v1 pack.
pub const RICH_DEFAULT: bool = true;

pub fn home_dir() -> String {
    std::env::var("HOME").ok().filter(|h| !h.is_empty()).unwrap_or_else(|| "/".into())
}

pub fn gather(options: GatherOptions) -> ContextPack {
    let deadline = Instant::now() + Duration::from_millis(options.budget_ms.unwrap_or(280));
    if options.rich.unwrap_or(RICH_DEFAULT) {
        return rich::gather(options, deadline);
    }
    let home = options.home.unwrap_or_else(home_dir);
    let mut pack = ContextPack { gathered_at: js::iso_time(js::now_ms()), ..Default::default() };
    pack.app = options.app.clone();
    if let Some(selection) = options.selection.as_deref().filter(|s| !js::trim(s).is_empty()) {
        pack.selection = Some(clip(&redact(selection), budget::SELECTION));
    }
    let root = options.cwd.and_then(|cwd| {
        let home = home.clone();
        before(spawn(move || find_root(&cwd, &home)), deadline, None)
    });
    let Some(root) = root else { return pack };

    let session = options.read_sessions.then(|| {
        let (root, home) = (root.clone(), home.clone());
        let agent = options.app.as_ref().and_then(|a| a.agent);
        let env = options.env.clone().unwrap_or_else(|| std::env::vars().collect());
        spawn(move || {
            read_session(&SessionOptions {
                root: &root,
                home: &home,
                agent,
                env: &env,
                now_ms: js::now_ms() as f64,
                rich: false,
            })
        })
    });
    let issues = options.read_github.then(|| {
        let root = root.clone();
        spawn(move || github_issues(&root, deadline))
    });
    pack.repo = Some(gather_repo(&root, deadline));
    pack.session = session.and_then(|rx| before(rx, deadline, None));
    pack.issues = issues.and_then(|rx| rx.recv().ok().flatten()).filter(|i| !i.is_empty());
    pack
}

/// Run `work` on its own thread with the root and its entries.
fn task<T: Send + 'static>(
    root: &str,
    entries: &Arc<Vec<String>>,
    work: impl FnOnce(&str, &[String]) -> T + Send + 'static,
) -> std::sync::mpsc::Receiver<T> {
    let (root, entries) = (root.to_string(), entries.clone());
    spawn(move || work(&root, &entries))
}

fn gather_repo(root: &str, deadline: Instant) -> RepoContext {
    let entries = Arc::new(fs::list_dir(root));
    let dirs = git_dirs(root);
    // Each piece runs on its own thread and is left out if it misses the deadline.
    let branch = dirs.clone().map(|d| spawn(move || read_branch(&d)));
    let remote = dirs.clone().map(|d| spawn(move || read_remote(&d)));
    let stack = task(root, &entries, detect_stack);
    let tree = task(root, &entries, move |root, entries| trimmed_tree(root, entries, remaining(deadline)));
    let readme = task(root, &entries, readme_excerpt);
    let instructions = task(root, &entries, agent_instructions);
    let commits = dirs.as_ref().map(|_| task(root, &entries, move |root, _| recent_commits(root, remaining(deadline))));
    let dirty = dirs.as_ref().map(|_| task(root, &entries, move |root, _| dirty_files(root, remaining(deadline))));

    let remote = remote.and_then(|rx| before(rx, deadline, None));
    let instructions = before(instructions, deadline, Default::default());
    RepoContext {
        root: root.to_string(),
        name: repo_name(root, remote.as_deref()),
        stack: before(stack, deadline, Vec::new()),
        tree: before(tree, deadline, Vec::new()),
        recent_commits: commits.map(|rx| before(rx, deadline, Vec::new())).unwrap_or_default(),
        dirty: dirty.map(|rx| before(rx, deadline, Vec::new())).unwrap_or_default(),
        remote,
        branch: branch.and_then(|rx| before(rx, deadline, None)),
        readme: before(readme, deadline, None),
        agent_instructions: (!instructions.is_empty()).then_some(instructions),
    }
}

// ── GitHub ───────────────────────────────────────────────────────────────────
// Open issues and PRs via the GitHub CLI. Network-bound, so it rarely fits the gather budget on the first
// call; results are cached per repo and refreshed in the background for the next gather.

const ISSUE_TTL_MS: i64 = 5 * 60 * 1000;

#[derive(Default)]
struct Refresh {
    done: Mutex<Option<Vec<IssueRef>>>,
    ready: Condvar,
}

#[derive(Clone)]
struct Cached {
    at: i64,
    issues: Vec<IssueRef>,
    refreshing: Option<Arc<Refresh>>,
}

static ISSUE_CACHE: LazyLock<Mutex<HashMap<String, Cached>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

fn github_issues(root: &str, deadline: Instant) -> Option<Vec<IssueRef>> {
    let mut cache = ISSUE_CACHE.lock().unwrap_or_else(|e| e.into_inner());
    let cached = cache.get(root).cloned();
    if let Some(c) = &cached
        && js::now_ms() - c.at < ISSUE_TTL_MS
    {
        return Some(c.issues.clone());
    }
    let refreshing = match cached.as_ref().and_then(|c| c.refreshing.clone()) {
        Some(r) => r,
        None => {
            let refresh = Arc::new(Refresh::default());
            let (r, root) = (refresh.clone(), root.to_string());
            std::thread::spawn(move || {
                let issues = fetch_issues(&root);
                *r.done.lock().unwrap_or_else(|e| e.into_inner()) = Some(issues.clone());
                r.ready.notify_all();
                let mut cache = ISSUE_CACHE.lock().unwrap_or_else(|e| e.into_inner());
                cache.insert(root, Cached { at: js::now_ms(), issues, refreshing: None });
            });
            refresh
        }
    };
    let fallback = cached.as_ref().map(|c| c.issues.clone());
    cache.insert(
        root.to_string(),
        Cached {
            at: cached.as_ref().map_or(0, |c| c.at),
            issues: fallback.clone().unwrap_or_default(),
            refreshing: Some(refreshing.clone()),
        },
    );
    drop(cache);
    let mut done = refreshing.done.lock().unwrap_or_else(|e| e.into_inner());
    while done.is_none() {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return fallback;
        }
        done = refreshing.ready.wait_timeout(done, left).unwrap_or_else(|e| e.into_inner()).0;
    }
    done.clone()
}

/// One REST call (`gh api`, which fills {owner}/{repo} from the current repo); the issues endpoint returns
/// open PRs too, marked with `pull_request`.
fn fetch_issues(root: &str) -> Vec<IssueRef> {
    let per_page = format!("per_page={}", budget::ISSUES);
    let args = ["gh", "api", "-X", "GET", "repos/{owner}/{repo}/issues", "-f", "state=open", "-f", &per_page];
    parse_issues(run(&args, root, Duration::from_secs(5)).as_deref())
}

pub fn parse_issues(out: Option<&str>) -> Vec<IssueRef> {
    let Some(Ok(Value::Array(list))) = out.filter(|o| !o.is_empty()).map(serde_json::from_str::<Value>) else {
        return Vec::new();
    };
    list.iter()
        .filter_map(|item| {
            let number = item.get("number")?.as_f64()? as i64;
            let title = item.get("title")?.as_str()?;
            let is_pr = match item.get("pull_request") {
                None | Some(Value::Null | Value::Bool(false)) => false,
                Some(Value::String(s)) => !s.is_empty(),
                Some(Value::Number(n)) => n.as_f64() != Some(0.0),
                Some(_) => true,
            };
            Some(IssueRef {
                kind: if is_pr { IssueKind::Pr } else { IssueKind::Issue },
                number,
                title: one_line(title, budget::ISSUE_TITLE),
                url: item.get("html_url").and_then(Value::as_str).map(String::from),
            })
        })
        .collect()
}
