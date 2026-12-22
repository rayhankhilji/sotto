//! GitHub, read-only, over the REST API with our own HTTP client: the current branch's PR (review state,
//! failing checks with their annotations, open review comments, changed files), CI on the branch and on the
//! default branch, every open PR with its checks (with a token), and open issues.
//!
//! Network-bound, so it never runs inside the gather budget: a snapshot per repo and branch is cached and
//! refreshed in the background, with conditional requests (ETags; a 304 costs no rate limit when
//! authenticated) and a stop when the rate limit runs low. Only the repo id, the branch and issue numbers
//! the user said go to GitHub; the ramble itself never does.

use super::exec::run;
use super::fs::join;
use super::text::{clip, one_line, redact_strict};
use crate::contracts::{CiState, FailingCheck, IssueDetail, IssueKind, OpenPull, PullContext, ReviewComment};
use crate::js;
use crate::net::{NetError, Request, Response};
use serde_json::Value;
use std::collections::HashMap;
use std::sync::{Arc, Condvar, LazyLock, Mutex};
use std::time::{Duration, Instant};

pub type Transport = Arc<dyn Fn(&Request) -> Result<Response, NetError> + Send + Sync>;

pub const API: &str = "https://api.github.com";
/// How long a snapshot is fresh. Unauthenticated calls share 60 an hour, so they refresh far less.
const TTL_AUTHED_MS: i64 = 60 * 1000;
const TTL_ANON_MS: i64 = 10 * 60 * 1000;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(8);
const OPEN_ISSUES: usize = 30;
const MAX_COMMENTS: usize = 8;
const MAX_FAILING: usize = 5;
const MAX_ANNOTATED: usize = 3;
const MAX_PR_FILES: usize = 40;
/// Open pull requests listed, newest first. Each costs two more requests (its checks) per refresh, so only
/// with a token: 60 unauthenticated calls an hour don't stretch that far.
pub const MAX_OPEN_PRS: usize = 10;

/// "owner/repo" for a github.com remote in any of its URL forms.
pub fn repo_id(remote: &str) -> Option<String> {
    let m = crate::js_re!(r"(?i)github\.com[:/]+([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+?)(?:\.git)?\/?$")
        .captures(remote.trim())?;
    Some(format!("{}/{}", &m[1], &m[2]))
}

// ── Auth ─────────────────────────────────────────────────────────────────────

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TokenSource {
    Env,
    GhHosts,
    GhCli,
}

/// The token from GH_TOKEN / GITHUB_TOKEN, gh's hosts.yml, or (when gh keeps it in the keychain) `gh auth
/// token`. None means unauthenticated: public repos still read, at a far lower rate limit.
pub fn find_token(home: &str, env: &HashMap<String, String>, allow_cli: bool) -> Option<(String, TokenSource)> {
    for key in ["GH_TOKEN", "GITHUB_TOKEN"] {
        if let Some(t) = env.get(key).map(|t| t.trim()).filter(|t| !t.is_empty()) {
            return Some((t.to_string(), TokenSource::Env));
        }
    }
    let config = env
        .get("GH_CONFIG_DIR")
        .cloned()
        .or_else(|| env.get("XDG_CONFIG_HOME").map(|x| join(&[x, "gh"])))
        .unwrap_or_else(|| join(&[home, ".config", "gh"]));
    if let Some(t) = hosts_token(&super::fs::read_text(&join(&[&config, "hosts.yml"]), 64_000)) {
        return Some((t, TokenSource::GhHosts));
    }
    if allow_cli {
        // gh keeps the token in the macOS keychain by default; `gh auth token` reads it.
        for gh in gh_paths(home, env) {
            let Some(out) = run(&[&gh, "auth", "token", "--hostname", "github.com"], home, Duration::from_secs(3))
            else {
                continue;
            };
            let t = out.trim();
            if !t.is_empty() && !t.contains(char::is_whitespace) {
                return Some((t.to_string(), TokenSource::GhCli));
            }
        }
    }
    None
}

/// Where `gh` may be: on the environment's PATH, then where package managers put it. An app launched from
/// Finder gets launchd's short PATH, so Homebrew, MacPorts, Nix and ~/.local installs are tried by path.
pub fn gh_paths(home: &str, env: &HashMap<String, String>) -> Vec<String> {
    let mut dirs: Vec<String> = env.get("PATH").map(|p| p.split(':').map(String::from).collect()).unwrap_or_default();
    for d in ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/run/current-system/sw/bin", "/usr/bin"] {
        dirs.push(d.to_string());
    }
    for d in [".nix-profile/bin", ".local/bin", "bin"] {
        dirs.push(join(&[home, d]));
    }
    let mut out: Vec<String> = Vec::new();
    for d in dirs.into_iter().filter(|d| d.starts_with('/')) {
        let gh = join(&[&d, "gh"]);
        if std::fs::metadata(&gh).is_ok_and(|m| m.is_file()) && !out.contains(&gh) {
            out.push(gh);
        }
    }
    out.truncate(3);
    out
}

/// `oauth_token` under `github.com:` in gh's hosts.yml (both the flat and the per-user layout).
pub fn hosts_token(yaml: &str) -> Option<String> {
    let mut in_host = false;
    for line in yaml.lines() {
        if !line.starts_with([' ', '\t']) && !line.trim().is_empty() {
            in_host = line.trim_end() == "github.com:";
            continue;
        }
        if in_host && let Some(rest) = line.trim().strip_prefix("oauth_token:") {
            let t = rest.trim().trim_matches(['"', '\'']);
            if !t.is_empty() {
                return Some(t.to_string());
            }
        }
    }
    None
}

// ── Client ───────────────────────────────────────────────────────────────────

#[derive(Default)]
struct Shared {
    /// URL → (ETag, body) for conditional requests.
    etags: HashMap<String, (String, Value)>,
    /// From the last response's X-RateLimit headers.
    remaining: Option<u32>,
    reset_at: i64,
}

/// Per API base URL (github.com, or a test server).
static SHARED: LazyLock<Mutex<HashMap<String, Shared>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

#[derive(Clone)]
pub struct Client {
    pub base: String,
    pub token: Option<String>,
    pub transport: Transport,
}

#[derive(Debug, PartialEq)]
pub enum ApiError {
    NotFound,
    Unauthorized,
    RateLimited { reset_at: i64 },
    Failed(String),
}

impl Client {
    pub fn new(token: Option<String>, transport: Option<Transport>, base: Option<&str>) -> Client {
        Client {
            base: base.unwrap_or(API).trim_end_matches('/').to_string(),
            token,
            transport: transport.unwrap_or_else(|| Arc::new(|r: &Request| crate::net::send(r, None))),
        }
    }

    pub fn get(&self, path: &str) -> Result<Value, ApiError> {
        let url = format!("{}{path}", self.base);
        let now_s = js::now_ms() / 1000;
        let cached = {
            let mut all = SHARED.lock().unwrap_or_else(|e| e.into_inner());
            let shared = all.entry(self.base.clone()).or_default();
            if shared.remaining.is_some_and(|r| r < 5) && shared.reset_at > now_s {
                return Err(ApiError::RateLimited { reset_at: shared.reset_at });
            }
            shared.etags.get(&url).cloned()
        };
        let mut req = Request::new("GET", &url, REQUEST_TIMEOUT)
            .header("accept", "application/vnd.github+json")
            .header("x-github-api-version", "2022-11-28")
            .header("user-agent", "sotto");
        if let Some(t) = &self.token {
            req = req.header("authorization", &format!("Bearer {t}"));
        }
        if let Some((etag, _)) = &cached {
            req = req.header("if-none-match", etag);
        }
        let res = (self.transport)(&req).map_err(|e| ApiError::Failed(e.to_string()))?;
        let mut all = SHARED.lock().unwrap_or_else(|e| e.into_inner());
        let shared = all.entry(self.base.clone()).or_default();
        if let Some(r) = res.header("x-ratelimit-remaining").and_then(|v| v.trim().parse().ok()) {
            shared.remaining = Some(r);
            shared.reset_at = res.header("x-ratelimit-reset").and_then(|v| v.trim().parse().ok()).unwrap_or(now_s + 60);
        }
        match res.status {
            304 => cached.map(|(_, body)| body).ok_or_else(|| ApiError::Failed("304 without a cached body".into())),
            200..=299 => {
                let body: Value = serde_json::from_slice(&res.body).map_err(|e| ApiError::Failed(e.to_string()))?;
                if let Some(etag) = res.header("etag") {
                    if shared.etags.len() > 2000 {
                        shared.etags.clear();
                    }
                    shared.etags.insert(url, (etag.to_string(), body.clone()));
                }
                Ok(body)
            }
            401 => Err(ApiError::Unauthorized),
            403 | 429 if shared.remaining == Some(0) || res.status == 429 => {
                Err(ApiError::RateLimited { reset_at: shared.reset_at })
            }
            404 | 422 => Err(ApiError::NotFound),
            s => Err(ApiError::Failed(format!("HTTP {s}"))),
        }
    }
}

// ── Parsing ──────────────────────────────────────────────────────────────────

fn s<'a>(v: &'a Value, key: &str) -> &'a str {
    v.get(key).and_then(Value::as_str).unwrap_or("")
}

fn num(v: &Value, key: &str) -> Option<i64> {
    v.get(key).and_then(Value::as_i64)
}

/// A PR or issue body, as a few plain lines: no HTML comments, images, badges or empty checkboxes.
pub fn summarize_body(body: &str, max: usize) -> Option<String> {
    let mut t = crate::js_re!(r"<!--[\s\S]*?-->").replace_all(body, "").into_owned();
    t = crate::js_re!(r"!\[[^\]]*\]\([^)]*\)").replace_all(&t, "").into_owned();
    t = crate::js_re!(r"<[^>]+>").replace_all(&t, "").into_owned();
    t = crate::js_re!(r"(?m)^\s*[-*] \[ \].*$").replace_all(&t, "").into_owned();
    t = crate::js_re!(r"\n{2,}").replace_all(&t, "\n").into_owned();
    let t = js::trim(&t);
    (!t.is_empty()).then(|| clip(&redact_strict(t), max))
}

/// Per reviewer, their latest deciding review wins; any outstanding change request beats approvals.
pub fn review_state(reviews: &Value) -> String {
    let mut latest: HashMap<&str, &str> = HashMap::new();
    let mut commented = false;
    for r in reviews.as_array().into_iter().flatten() {
        let who = r.get("user").map_or("", |u| s(u, "login"));
        match s(r, "state") {
            st @ ("APPROVED" | "CHANGES_REQUESTED" | "DISMISSED") => {
                latest.insert(who, st);
            }
            "COMMENTED" => commented = true,
            _ => {}
        }
    }
    if latest.values().any(|st| *st == "CHANGES_REQUESTED") {
        "changes-requested".into()
    } else if latest.values().any(|st| *st == "APPROVED") {
        "approved".into()
    } else if commented {
        "commented".into()
    } else {
        "none".into()
    }
}

/// Review threads still open. REST has no "resolved" flag (only GraphQL does), so a thread counts as open
/// when it is still on the current diff (not outdated) and the PR's author hasn't replied last. Change
/// requests' overall comments come first.
pub fn open_comments(comments: &Value, reviews: &Value, author: &str) -> Vec<ReviewComment> {
    let list: Vec<&Value> = comments.as_array().into_iter().flatten().collect();
    let mut out: Vec<ReviewComment> = Vec::new();
    for r in reviews.as_array().into_iter().flatten().rev() {
        if s(r, "state") == "CHANGES_REQUESTED"
            && let Some(text) = summarize_body(s(r, "body"), 220)
        {
            let who = r.get("user").map_or("", |u| s(u, "login")).to_string();
            if !out.iter().any(|c| c.author == who) {
                out.push(ReviewComment { author: who, path: None, line: None, text: one_line(&text, 220) });
            }
        }
    }
    let mut threads: Vec<(&Value, &Value)> = Vec::new(); // (root, last)
    for c in &list {
        if c.get("in_reply_to_id").is_some_and(|v| !v.is_null()) {
            continue;
        }
        let id = num(c, "id");
        let last = list.iter().rfind(|r| r.get("in_reply_to_id").and_then(Value::as_i64) == id).copied().unwrap_or(c);
        threads.push((c, last));
    }
    threads.reverse(); // newest first
    for (root, last) in threads {
        let outdated = root.get("line").is_none_or(Value::is_null) && root.get("position").is_none_or(Value::is_null);
        let answered = last.get("user").map_or("", |u| s(u, "login")) == author && !author.is_empty();
        let text = one_line(&redact_strict(&strip_suggestion(s(root, "body"))), 220);
        if outdated || answered || text.is_empty() {
            continue;
        }
        out.push(ReviewComment {
            author: root.get("user").map_or("", |u| s(u, "login")).to_string(),
            path: Some(s(root, "path").to_string()).filter(|p| !p.is_empty()),
            line: root.get("line").or_else(|| root.get("original_line")).and_then(Value::as_u64).map(|l| l as u32),
            text,
        });
        if out.len() >= MAX_COMMENTS {
            break;
        }
    }
    out
}

/// Suggested-change blocks read as the code they suggest.
fn strip_suggestion(body: &str) -> String {
    crate::js_re!(r"```suggestion\s*\n([\s\S]*?)```").replace_all(body, "suggests: $1").into_owned()
}

const FAILED: [&str; 5] = ["failure", "timed_out", "cancelled", "action_required", "startup_failure"];

/// Check runs and commit statuses on one ref, as counts plus the failing ones by name.
pub fn ci_state(git_ref: &str, check_runs: &Value, statuses: &Value) -> (CiState, Vec<i64>) {
    let mut ci = CiState { git_ref: git_ref.to_string(), state: "none".into(), ..Default::default() };
    let mut annotate: Vec<i64> = Vec::new();
    let runs = check_runs.get("check_runs").and_then(Value::as_array).into_iter().flatten();
    for run in runs {
        let conclusion = s(run, "conclusion");
        if s(run, "status") != "completed" {
            ci.pending += 1;
        } else if FAILED.contains(&conclusion) {
            if ci.failing.len() < MAX_FAILING {
                let output = run.get("output").cloned().unwrap_or(Value::Null);
                let summary = [s(&output, "title"), s(&output, "summary")]
                    .into_iter()
                    .find(|t| !t.trim().is_empty())
                    .and_then(|t| summarize_body(t, 200))
                    .map(|t| one_line(&t, 200));
                if output.get("annotations_count").and_then(Value::as_u64).unwrap_or(0) > 0 {
                    annotate.push(num(run, "id").unwrap_or(0));
                } else {
                    annotate.push(0);
                }
                ci.failing.push(FailingCheck {
                    name: s(run, "name").to_string(),
                    summary,
                    annotations: Vec::new(),
                    url: Some(s(run, "html_url").to_string()).filter(|u| !u.is_empty()),
                });
            }
        } else {
            ci.passed += 1;
        }
    }
    // Legacy commit statuses (Vercel, CircleCI, Netlify…).
    for st in statuses.get("statuses").and_then(Value::as_array).into_iter().flatten() {
        match s(st, "state") {
            "failure" | "error" if ci.failing.len() < MAX_FAILING => {
                ci.failing.push(FailingCheck {
                    name: s(st, "context").to_string(),
                    summary: Some(one_line(s(st, "description"), 200)).filter(|d| !d.is_empty()),
                    annotations: Vec::new(),
                    url: Some(s(st, "target_url").to_string()).filter(|u| !u.is_empty()),
                });
                annotate.push(0);
            }
            "pending" => ci.pending += 1,
            "success" => ci.passed += 1,
            _ => {}
        }
    }
    ci.state = if !ci.failing.is_empty() {
        "failing"
    } else if ci.pending > 0 {
        "pending"
    } else if ci.passed > 0 {
        "passing"
    } else {
        "none"
    }
    .into();
    (ci, annotate)
}

/// Failure annotations as "path:line title: message".
pub fn annotation_lines(annotations: &Value) -> Vec<String> {
    annotations
        .as_array()
        .into_iter()
        .flatten()
        .filter(|a| s(a, "annotation_level") == "failure")
        .take(4)
        .map(|a| {
            let line = num(a, "start_line").map(|l| format!(":{l}")).unwrap_or_default();
            let title = s(a, "title");
            let message = s(a, "message");
            let text = if title.is_empty() || message.contains(title) {
                message.to_string()
            } else {
                format!("{title}: {message}")
            };
            one_line(&redact_strict(&format!("{}{line} {text}", s(a, "path"))), 240)
        })
        .collect()
}

/// "src/a.test.ts:42 …" → ("src/a.test.ts", Some(42)).
pub fn annotation_location(line: &str) -> Option<(String, Option<u32>)> {
    let first = line.split(' ').next()?;
    let (path, n) = match first.rsplit_once(':') {
        Some((p, n)) if n.bytes().all(|b| b.is_ascii_digit()) && !n.is_empty() => (p, n.parse().ok()),
        _ => (first, None),
    };
    (path.contains('.') || path.contains('/')).then(|| (path.to_string(), n))
}

pub fn issue_detail(v: &Value) -> Option<IssueDetail> {
    let pr = v.get("pull_request").is_some_and(|p| !p.is_null()) || v.get("merged_at").is_some();
    Some(IssueDetail {
        kind: if pr { IssueKind::Pr } else { IssueKind::Issue },
        number: num(v, "number")?,
        title: one_line(s(v, "title"), 140),
        state: s(v, "state").to_string(),
        summary: summarize_body(s(v, "body"), 300).map(|b| one_line(&b, 300)),
        url: Some(s(v, "html_url").to_string()).filter(|u| !u.is_empty()),
    })
}

// ── Snapshot ─────────────────────────────────────────────────────────────────

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Snapshot {
    pub default_branch: Option<String>,
    pub pr: Option<PullContext>,
    pub ci: Option<CiState>,
    pub open: Vec<IssueDetail>,
    /// Every open PR, newest first, with its checks. Empty without a token.
    pub prs: Vec<OpenPull>,
    /// CI on the default branch's head.
    pub default_ci: Option<CiState>,
    /// Why something is missing, for the pack's notes.
    pub note: Option<String>,
    pub fetched_at: i64,
}

fn note_for(e: &ApiError, authed: bool) -> String {
    match e {
        ApiError::NotFound if !authed => {
            "GitHub: the repo isn't public and there's no token (run gh auth login or set GITHUB_TOKEN).".into()
        }
        ApiError::NotFound => "GitHub: this token can't see the repo.".into(),
        ApiError::Unauthorized => "GitHub: the token was refused; sign in again with gh auth login.".into(),
        ApiError::RateLimited { reset_at } => {
            let mins = ((reset_at - js::now_ms() / 1000) / 60).max(1);
            format!("GitHub: rate limit reached; using cached data for about {mins} min.")
        }
        ApiError::Failed(m) => format!("GitHub: couldn't reach the API ({m})."),
    }
}

/// Everything for one repo and branch. Several requests; most are 304s on a refresh.
#[cfg(test)]
pub fn fetch_snapshot(client: &Client, repo: &str, branch: Option<&str>) -> Snapshot {
    let mut snap = fetch_core(client, repo, branch);
    fetch_overview(client, repo, &mut snap);
    snap
}

/// The repo, this branch's PR and CI, and the open issues: what a gather waits for on a first fetch.
fn fetch_core(client: &Client, repo: &str, branch: Option<&str>) -> Snapshot {
    let mut snap = Snapshot { fetched_at: js::now_ms(), ..Default::default() };
    let authed = client.token.is_some();
    let info = match client.get(&format!("/repos/{repo}")) {
        Ok(v) => v,
        Err(e) => {
            snap.note = Some(note_for(&e, authed));
            return snap;
        }
    };
    let default_branch = s(&info, "default_branch").to_string();
    snap.default_branch = Some(default_branch.clone()).filter(|b| !b.is_empty());
    let owner = repo.split('/').next().unwrap_or("");
    let branch = branch.filter(|b| !b.is_empty());
    if let Some(b) = branch.filter(|b| *b != default_branch)
        && let Ok(list) = client.get(&format!("/repos/{repo}/pulls?state=open&per_page=1&head={owner}:{}", enc(b)))
        && let Some(pr) = list.as_array().and_then(|l| l.first())
    {
        snap.pr = Some(pull_context(client, repo, pr));
    }
    let ci_ref = match (&snap.pr, branch) {
        (None, Some(b)) => b.to_string(),
        _ => default_branch.clone(),
    };
    if !ci_ref.is_empty()
        && let Some((mut ci, ids)) = checks_on(client, repo, &ci_ref, &ci_ref)
    {
        annotate(client, repo, &mut ci, &ids);
        snap.ci = Some(ci);
    }
    if ci_ref == default_branch {
        snap.default_ci = snap.ci.clone();
    }
    match client.get(&format!("/repos/{repo}/issues?state=open&sort=updated&per_page={OPEN_ISSUES}")) {
        Ok(list) => snap.open = list.as_array().into_iter().flatten().filter_map(issue_detail).collect(),
        Err(e) if snap.note.is_none() => snap.note = Some(note_for(&e, authed)),
        Err(_) => {}
    }
    snap
}

/// The rest of the project's picture: the default branch's CI (when this branch isn't it) and, with a token,
/// every open PR with its checks. Fetched after the core is published, so a first gather never waits on it.
fn fetch_overview(client: &Client, repo: &str, snap: &mut Snapshot) {
    let Some(default_branch) = snap.default_branch.clone() else { return };
    if snap.ci.as_ref().is_none_or(|ci| ci.git_ref != default_branch) {
        snap.default_ci = checks_on(client, repo, &default_branch, &default_branch).map(|(ci, _)| ci);
    }
    if client.token.is_some() {
        snap.prs = open_pulls(client, repo, snap.pr.as_ref());
    }
}

/// Check runs and statuses on `sha_or_ref`, reported under `git_ref`. None when neither could be read.
fn checks_on(client: &Client, repo: &str, sha_or_ref: &str, git_ref: &str) -> Option<(CiState, Vec<i64>)> {
    let at = enc(sha_or_ref);
    let runs = client.get(&format!("/repos/{repo}/commits/{at}/check-runs?filter=latest&per_page=100"));
    let statuses = client.get(&format!("/repos/{repo}/commits/{at}/status"));
    (runs.is_ok() || statuses.is_ok())
        .then(|| ci_state(git_ref, &runs.unwrap_or(Value::Null), &statuses.unwrap_or(Value::Null)))
}

/// The open pull request list, newest first, each with its checks (the current branch's PR reuses its own).
/// The checks are read in parallel: a refresh runs in the background, but ten round trips in a row are slow.
pub fn open_pulls(client: &Client, repo: &str, current: Option<&PullContext>) -> Vec<OpenPull> {
    let path = format!("/repos/{repo}/pulls?state=open&sort=created&direction=desc&per_page={MAX_OPEN_PRS}");
    let Ok(list) = client.get(&path) else { return Vec::new() };
    let pulls: Vec<&Value> = list.as_array().into_iter().flatten().take(MAX_OPEN_PRS).collect();
    std::thread::scope(|scope| {
        let handles: Vec<_> = pulls
            .iter()
            .map(|pr| {
                scope.spawn(move || {
                    let number = num(pr, "number")?;
                    let head = pr.get("head").cloned().unwrap_or(Value::Null);
                    let branch = s(&head, "ref").to_string();
                    let checks = match current.filter(|c| c.number == number) {
                        Some(c) => c.checks.clone(),
                        None => {
                            let sha = Some(s(&head, "sha")).filter(|s| !s.is_empty()).unwrap_or(&branch);
                            checks_on(client, repo, sha, &branch).map(|(ci, _)| ci).unwrap_or_else(|| CiState {
                                git_ref: branch.clone(),
                                state: "none".into(),
                                ..Default::default()
                            })
                        }
                    };
                    Some(OpenPull {
                        number,
                        title: one_line(s(pr, "title"), 140),
                        branch,
                        draft: pr.get("draft").and_then(Value::as_bool).unwrap_or(false),
                        checks,
                    })
                })
            })
            .collect();
        handles.into_iter().filter_map(|h| h.join().ok().flatten()).collect()
    })
}

fn annotate(client: &Client, repo: &str, ci: &mut CiState, ids: &[i64]) {
    for (check, id) in ci.failing.iter_mut().zip(ids).filter(|(_, id)| **id > 0).take(MAX_ANNOTATED) {
        if let Ok(list) = client.get(&format!("/repos/{repo}/check-runs/{id}/annotations?per_page=20")) {
            check.annotations = annotation_lines(&list);
        }
    }
}

fn pull_context(client: &Client, repo: &str, pr: &Value) -> PullContext {
    let number = num(pr, "number").unwrap_or(0);
    let author = pr.get("user").map_or("", |u| s(u, "login")).to_string();
    let head_sha = pr.get("head").map_or("", |h| s(h, "sha")).to_string();
    let reviews = client.get(&format!("/repos/{repo}/pulls/{number}/reviews?per_page=100")).unwrap_or(Value::Null);
    let comments = client.get(&format!("/repos/{repo}/pulls/{number}/comments?per_page=100")).unwrap_or(Value::Null);
    let files = client.get(&format!("/repos/{repo}/pulls/{number}/files?per_page=100")).unwrap_or(Value::Null);
    let git_ref = pr.get("head").map_or("", |h| s(h, "ref")).to_string();
    let sha = if head_sha.is_empty() { git_ref.clone() } else { head_sha };
    let (mut checks, ids) =
        checks_on(client, repo, &sha, &git_ref).unwrap_or_else(|| ci_state(&git_ref, &Value::Null, &Value::Null));
    annotate(client, repo, &mut checks, &ids);
    PullContext {
        number,
        title: one_line(s(pr, "title"), 140),
        url: s(pr, "html_url").to_string(),
        draft: pr.get("draft").and_then(Value::as_bool).unwrap_or(false),
        summary: summarize_body(s(pr, "body"), 400),
        review: review_state(&reviews),
        checks,
        comments: open_comments(&comments, &reviews, &author),
        files: files
            .as_array()
            .into_iter()
            .flatten()
            .map(|f| s(f, "filename").to_string())
            .filter(|f| !f.is_empty())
            .take(MAX_PR_FILES)
            .collect(),
    }
}

/// Percent-encode a ref for a URL path or query.
fn enc(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'/' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect()
}

// ── Background cache ─────────────────────────────────────────────────────────

/// How to reach GitHub. Tests swap the transport for recorded responses.
#[derive(Clone)]
pub struct Settings {
    pub home: String,
    pub env: HashMap<String, String>,
    pub transport: Option<Transport>,
    pub base: Option<String>,
    /// Allow `gh auth token` (a subprocess) when no token is in the environment or hosts.yml.
    pub allow_cli: bool,
}

#[derive(Default)]
struct Pending {
    done: Mutex<bool>,
    ready: Condvar,
}

#[derive(Default)]
struct Entry {
    snapshot: Option<Snapshot>,
    authed: bool,
    refreshing: Option<Arc<Pending>>,
}

static CACHE: LazyLock<Mutex<HashMap<String, Entry>>> = LazyLock::new(|| Mutex::new(HashMap::new()));
/// Per home and env tokens: the token found, and when no token was found, when we looked.
type TokenCache = HashMap<String, (Option<String>, i64)>;
static TOKENS: LazyLock<Mutex<TokenCache>> = LazyLock::new(|| Mutex::new(HashMap::new()));
/// With no token found, look again after this: the user may run `gh auth login` while the daemon runs.
const NO_TOKEN_RETRY_MS: i64 = 5 * 60 * 1000;

fn token_for(settings: &Settings) -> Option<String> {
    let key = format!("{}|{:?}|{:?}", settings.home, settings.env.get("GH_TOKEN"), settings.env.get("GITHUB_TOKEN"));
    if let Some((t, at)) = TOKENS.lock().unwrap_or_else(|e| e.into_inner()).get(&key)
        && (t.is_some() || js::now_ms() - at < NO_TOKEN_RETRY_MS)
    {
        return t.clone();
    }
    let token = find_token(&settings.home, &settings.env, settings.allow_cli).map(|(t, _)| t);
    TOKENS.lock().unwrap_or_else(|e| e.into_inner()).insert(key, (token.clone(), js::now_ms()));
    token
}

/// The cached snapshot for `repo` at `branch`, refreshed in the background when stale. Waits for a refresh
/// only until `deadline` (a first fetch rarely makes it; the next gather has it).
pub fn snapshot(repo: &str, branch: Option<&str>, settings: &Settings, deadline: Instant) -> Option<Snapshot> {
    let key = format!("{}|{repo}|{}", settings.base.as_deref().unwrap_or(API), branch.unwrap_or(""));
    let mut cache = CACHE.lock().unwrap_or_else(|e| e.into_inner());
    let entry = cache.entry(key.clone()).or_default();
    let ttl = if entry.authed { TTL_AUTHED_MS } else { TTL_ANON_MS };
    let fresh = entry.snapshot.as_ref().is_some_and(|s| js::now_ms() - s.fetched_at < ttl);
    if fresh {
        return entry.snapshot.clone();
    }
    let pending = match &entry.refreshing {
        Some(p) => p.clone(),
        None => {
            let pending = Arc::new(Pending::default());
            entry.refreshing = Some(pending.clone());
            let (p, settings, repo, branch, key) =
                (pending.clone(), settings.clone(), repo.to_string(), branch.map(String::from), key.clone());
            std::thread::spawn(move || {
                let token = token_for(&settings);
                let authed = token.is_some();
                let client = Client::new(token, settings.transport.clone(), settings.base.as_deref());
                let mut snap = fetch_core(&client, &repo, branch.as_deref());
                let mut cache = CACHE.lock().unwrap_or_else(|e| e.into_inner());
                let entry = cache.entry(key.clone()).or_default();
                // A failed refresh keeps the last good data (marked by its older fetchedAt) and its note.
                if snap.default_branch.is_none()
                    && let Some(old) = &entry.snapshot
                    && old.default_branch.is_some()
                {
                    let note = snap.note.take();
                    snap = Snapshot { note, fetched_at: js::now_ms(), ..old.clone() };
                } else if let Some(old) = &entry.snapshot {
                    // Until the overview below lands, the last one stands.
                    (snap.prs, snap.default_ci) = (old.prs.clone(), snap.default_ci.take().or(old.default_ci.clone()));
                }
                let fetched = snap.default_branch.is_some();
                entry.snapshot = Some(snap.clone());
                entry.authed = authed;
                drop(cache);
                // Waiting gathers take the core now; the PR list and default-branch CI follow.
                *p.done.lock().unwrap_or_else(|e| e.into_inner()) = true;
                p.ready.notify_all();
                if fetched {
                    let mut full = snap.clone();
                    fetch_overview(&client, &repo, &mut full);
                    let mut cache = CACHE.lock().unwrap_or_else(|e| e.into_inner());
                    let entry = cache.entry(key.clone()).or_default();
                    if let Some(cur) = entry.snapshot.as_mut().filter(|c| c.fetched_at == snap.fetched_at) {
                        (cur.prs, cur.default_ci) = (full.prs, full.default_ci);
                    }
                }
                CACHE.lock().unwrap_or_else(|e| e.into_inner()).entry(key).or_default().refreshing = None;
            });
            pending
        }
    };
    let stale = entry.snapshot.clone();
    drop(cache);
    let mut done = pending.done.lock().unwrap_or_else(|e| e.into_inner());
    while !*done {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return stale;
        }
        done = pending.ready.wait_timeout(done, left).unwrap_or_else(|e| e.into_inner()).0;
    }
    drop(done);
    CACHE.lock().unwrap_or_else(|e| e.into_inner()).get(&key).and_then(|e| e.snapshot.clone())
}

/// One issue or PR by number, for a number the user said that isn't among the open ones.
pub fn issue(repo: &str, number: i64, settings: &Settings, deadline: Instant) -> Option<IssueDetail> {
    let (settings, repo) = (settings.clone(), repo.to_string());
    let rx = super::exec::spawn(move || {
        let client = Client::new(token_for(&settings), settings.transport.clone(), settings.base.as_deref());
        client.get(&format!("/repos/{repo}/issues/{number}")).ok().as_ref().and_then(issue_detail)
    });
    super::exec::before(rx, deadline, None)
}
