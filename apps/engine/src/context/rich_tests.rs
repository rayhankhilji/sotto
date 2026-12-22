//! Rich context (pack v2) end to end: synthetic repos and homes in throwaway directories, GitHub served
//! from recorded responses (tests/fixtures/github) through a fake transport.

use super::fs::join;
use super::github::{self, Client, Transport};
use super::rich::{FocusOptions, GitHubOverride, PACK_BUDGET, fit, focus};
use super::sessions::encode_claude_project;
use super::tests::{TempDir, git, write};
use super::{GatherOptions, gather};
use crate::contracts::{AgentKind, AppContext, ContextPack, PageRef, ProjectSource, Role};
use crate::net::{Request, Response};
use serde_json::json;
use std::collections::HashMap;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime};

const SHA: &str = "4f1c2b9e0d8a7c6b5a4f3e2d1c0b9a8f7e6d5c4b";
const SHA_57: &str = "9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b";

fn fixture(name: &str) -> &'static str {
    match name {
        "repo" => include_str!("../../tests/fixtures/github/repo.json"),
        "pulls" => include_str!("../../tests/fixtures/github/pulls.json"),
        "reviews" => include_str!("../../tests/fixtures/github/reviews.json"),
        "comments" => include_str!("../../tests/fixtures/github/comments.json"),
        "files" => include_str!("../../tests/fixtures/github/files.json"),
        "pr-check-runs" => include_str!("../../tests/fixtures/github/pr-check-runs.json"),
        "pr-status" => include_str!("../../tests/fixtures/github/pr-status.json"),
        "annotations-9001" => include_str!("../../tests/fixtures/github/annotations-9001.json"),
        "main-check-runs" => include_str!("../../tests/fixtures/github/main-check-runs.json"),
        "main-status" => include_str!("../../tests/fixtures/github/main-status.json"),
        "issues" => include_str!("../../tests/fixtures/github/issues.json"),
        "issue-88" => include_str!("../../tests/fixtures/github/issue-88.json"),
        "pulls-open" => include_str!("../../tests/fixtures/github/pulls-open.json"),
        "pr57-check-runs" => include_str!("../../tests/fixtures/github/pr57-check-runs.json"),
        _ => unreachable!("{name}"),
    }
}

/// What the fake GitHub saw.
#[derive(Default)]
pub struct Seen {
    pub requests: AtomicUsize,
    pub not_modified: AtomicUsize,
    pub urls: Mutex<Vec<String>>,
    pub auth: Mutex<Vec<Option<String>>>,
}

/// GitHub's REST API for acme/shop, from the recorded responses, with ETags.
pub fn fake_github(seen: Arc<Seen>) -> Transport {
    Arc::new(move |req: &Request| {
        seen.requests.fetch_add(1, Ordering::SeqCst);
        seen.urls.lock().unwrap().push(req.url.clone());
        let header = |n: &str| req.headers.iter().find(|(k, _)| k == n).map(|(_, v)| v.clone());
        seen.auth.lock().unwrap().push(header("authorization"));
        let path = req.url.split_once("://").map_or("", |(_, r)| r).split_once('/').map_or("", |(_, p)| p);
        let (path, query) = path.split_once('?').unwrap_or((path, ""));
        let name = match path {
            "repos/acme/shop" => "repo",
            "repos/acme/shop/pulls" if query.contains("head=acme:fix/session-refresh") => "pulls",
            "repos/acme/shop/pulls" if query.contains("state=open") && !query.contains("head=") => "pulls-open",
            "repos/acme/shop/pulls" => return Ok(ok("[]".into(), None)),
            p if p == format!("repos/acme/shop/commits/{SHA_57}/check-runs") => "pr57-check-runs",
            p if p == format!("repos/acme/shop/commits/{SHA_57}/status") => "main-status",
            "repos/acme/shop/pulls/42/reviews" => "reviews",
            "repos/acme/shop/pulls/42/comments" => "comments",
            "repos/acme/shop/pulls/42/files" => "files",
            p if p == format!("repos/acme/shop/commits/{SHA}/check-runs") => "pr-check-runs",
            p if p == format!("repos/acme/shop/commits/{SHA}/status") => "pr-status",
            "repos/acme/shop/check-runs/9001/annotations" => "annotations-9001",
            "repos/acme/shop/commits/main/check-runs" => "main-check-runs",
            "repos/acme/shop/commits/main/status" => "main-status",
            "repos/acme/shop/issues" => "issues",
            "repos/acme/shop/issues/88" => "issue-88",
            _ => return Ok(Response { status: 404, headers: vec![], body: b"{\"message\":\"Not Found\"}".to_vec() }),
        };
        let etag = format!("W/\"{name}\"");
        if header("if-none-match").as_deref() == Some(etag.as_str()) {
            seen.not_modified.fetch_add(1, Ordering::SeqCst);
            return Ok(Response { status: 304, headers: rate(4000), body: vec![] });
        }
        Ok(ok(fixture(name).to_string(), Some(etag)))
    })
}

fn rate(remaining: u32) -> Vec<(String, String)> {
    vec![("x-ratelimit-remaining".into(), remaining.to_string()), ("x-ratelimit-reset".into(), "4102444800".into())]
}

fn ok(body: String, etag: Option<String>) -> Response {
    let mut headers = rate(4000);
    if let Some(e) = etag {
        headers.push(("etag".into(), e));
    }
    Response { status: 200, headers, body: body.into_bytes() }
}

static BASES: AtomicUsize = AtomicUsize::new(0);

/// A fresh API base per test, so caches never cross tests.
pub fn github_override(seen: Arc<Seen>) -> GitHubOverride {
    let n = BASES.fetch_add(1, Ordering::SeqCst);
    GitHubOverride { base: format!("https://gh-{n}.test"), transport: fake_github(seen) }
}

fn ago(ms: u64) -> Option<SystemTime> {
    Some(SystemTime::now() - Duration::from_millis(ms))
}

/// acme/shop: an Express server with auth middleware and an iOS app with a paywall, on a PR branch.
pub fn shop(home: &TempDir) -> String {
    let repo = home.path(&["code", "shop"]);
    let f = |path: &str, text: &str| write(&join(&[&repo, path]), text, None);
    f("package.json", r#"{ "workspaces": ["server"], "devDependencies": { "typescript": "^5" } }"#);
    f("README.md", "# Shop\n\nA storefront: an Express API and an iOS app.\n");
    f("CLAUDE.md", "Run `bun test` in server/. Swift code follows the Swift API guidelines.\n");
    f(
        "server/src/middleware/auth.ts",
        "import { log } from '../log'\nimport { requestLogger } from './requestLogger'\nimport { refreshSession } from '../session'\n\n\
         export async function authMiddleware(req, res, next) {\n  requestLogger(req)\n  const session = await refreshSession(req)\n  if (!session) {\n    return res.status(401).end()\n  }\n  req.user = session.user\n  // logs again: requestLogger already did\n  log.info('auth ok', req.user)\n  log.info('request', req.method, req.url)\n  next()\n}\n",
    );
    f(
        "server/src/middleware/requestLogger.ts",
        "import { log } from '../log'\n\nexport const requestLogger = (req) => {\n  log.info('request', req.method, req.url)\n}\n",
    );
    f(
        "server/src/log.ts",
        "export const log = {\n  info: (...args) => console.log(...args),\n}\n\nexport function createLogger(scope: string) {\n  return log\n}\n",
    );
    f(
        "server/src/session.ts",
        "export interface Session { user: { id: string; email: string } }\n\nexport async function refreshSession(req): Promise<Session | null> {\n  return null\n}\n",
    );
    f(
        "server/test/auth.test.ts",
        "import { authMiddleware } from '../src/middleware/auth'\n\ndescribe('auth', () => {\n  it('refreshes an expired session', async () => {\n    const res = await call(authMiddleware)\n\n\n\n\n\n\n\n\n\n\n\n\n    expect(res.status).toBe(200)\n  })\n})\n",
    );
    f(
        "server/src/routes/orders.ts",
        "export function listOrders(req, res) {}\nexport function createOrder(req, res) {}\n",
    );
    // Built at runtime so no key-shaped literal sits in the source.
    f("server/.env", &format!("STRIPE_SECRET_KEY={}\n", fake_key()));
    f(
        "ios/Shop/Screens/PaywallScreen.swift",
        "import SwiftUI\n\nstruct PaywallScreen: View {\n    @State private var plan: Plan = .yearly\n\n    var body: some View {\n        VStack { PlanPicker(selection: $plan); PurchaseButton(action: purchase) }\n    }\n\n    private func purchase() async {\n        try? await Store.shared.buy(plan)\n    }\n}\n",
    );
    f(
        "ios/Shop/Support/Haptics.swift",
        "import UIKit\n\nenum Haptics {\n    static func success() {\n        UINotificationFeedbackGenerator().notificationOccurred(.success)\n    }\n\n    static func tap() {\n        UIImpactFeedbackGenerator(style: .light).impactOccurred()\n    }\n}\n",
    );
    f(
        "ios/Shop/Screens/SettingsScreen.swift",
        "import SwiftUI\n\nstruct SettingsScreen: View {\n    var body: some View { Text(\"Settings\") }\n}\n",
    );
    f(
        "ios/Shop/Screens/OnboardingScreen.swift",
        "import SwiftUI\n\nstruct OnboardingScreen: View {\n    var body: some View { Text(\"Hi\") }\n}\n",
    );
    f(".gitignore", "node_modules\n.env\n");
    git(&repo, &["init", "-q", "-b", "main"]);
    git(&repo, &["remote", "add", "origin", "git@github.com:acme/shop.git"]);
    git(&repo, &["add", "-A"]);
    git(&repo, &["add", "-f", "server/.env"]);
    git(&repo, &["commit", "-q", "-m", "Start the shop"]);
    git(&repo, &["checkout", "-q", "-b", "fix/session-refresh"]);
    f(
        "server/src/session.ts",
        "export interface Session { user: { id: string; email: string } }\n\nexport async function refreshSession(req): Promise<Session | null> {\n  // retry once\n  return null\n}\n",
    );
    git(&repo, &["commit", "-qam", "Refresh expired sessions once"]);
    f(
        "server/src/middleware/auth.ts",
        &std::fs::read_to_string(join(&[&repo, "server/src/middleware/auth.ts"]))
            .unwrap()
            .replace("next()\n}", "next()\n}\n"),
    );
    repo
}

/// A second project and a Claude Code session in the shop, so browser tabs have candidates to choose from.
pub fn home_with_projects(home: &TempDir) -> String {
    let shop = shop(home);
    let other = home.path(&["code", "loop-pedal"]);
    write(&join(&[&other, "package.json"]), r#"{ "devDependencies": { "vite": "^7" } }"#, None);
    git(&other, &["init", "-q", "-b", "main"]);
    git(&other, &["add", "-A"]);
    git(&other, &["commit", "-q", "-m", "init"]);
    // Last touched three days ago.
    for f in ["HEAD", "index", "logs/HEAD", "ORIG_HEAD", "FETCH_HEAD"] {
        let path = join(&[&other, ".git", f]);
        if let Ok(file) = std::fs::File::options().write(true).open(&path) {
            file.set_modified(SystemTime::now() - Duration::from_secs(3 * 86_400)).unwrap();
        }
    }
    let dir = home.path(&[".claude", "projects", &encode_claude_project(&shop)]);
    let line = json!({ "type": "user", "cwd": shop, "origin": { "kind": "human" }, "message": { "role": "user", "content": "make the session refresh once" } });
    let reply = json!({ "type": "assistant", "cwd": shop, "message": { "role": "assistant", "content": [{ "type": "text", "text": "refreshSession now retries once." }] } });
    write(&join(&[&dir, "s1.jsonl"]), format!("{line}\n{reply}\n"), ago(60_000));
    shop
}

fn rich_opts(cwd: Option<&str>, home: &TempDir, gh: Option<GitHubOverride>) -> GatherOptions {
    GatherOptions {
        cwd: cwd.map(String::from),
        read_sessions: true,
        read_github: gh.is_some(),
        home: Some(home.0.clone()),
        env: Some(HashMap::from([("GITHUB_TOKEN".to_string(), "test-token".to_string())])),
        rich: Some(true),
        github: gh,
        ..Default::default()
    }
}

fn focus_opts(home: &TempDir, gh: Option<GitHubOverride>) -> FocusOptions {
    FocusOptions {
        home: Some(home.0.clone()),
        env: Some(HashMap::from([("GITHUB_TOKEN".to_string(), "test-token".to_string())])),
        read_github: gh.is_some(),
        read_sessions: true,
        budget_ms: Some(2000),
        github: gh,
        ..Default::default()
    }
}

fn code_paths(pack: &ContextPack) -> Vec<&str> {
    pack.code.iter().flatten().map(|c| c.path.as_str()).collect()
}

/// Gather at key-down, let the background index finish (the user is still talking), then focus.
fn press(opts: GatherOptions, utterance: &str, home: &TempDir) -> ContextPack {
    let gh = opts.github.clone();
    let pack = gather(opts);
    if let Some(root) = pack.repo.as_ref().map(|r| r.root.clone()) {
        assert!(super::symbols::wait_built(&root, Duration::from_secs(10)));
    }
    focus(pack, utterance, &focus_opts(home, gh))
}

#[test]
fn rich_context_is_on_by_default_and_off_gives_a_v1_pack() {
    let home = TempDir::new("rich-off");
    let repo = shop(&home);
    let mut opts = rich_opts(Some(&repo), &home, None);
    opts.rich = None;
    assert_eq!(gather(opts.clone()).version, Some(2));
    opts.rich = Some(false);
    opts.utterance = Some("fix the auth middleware".into());
    let pack = gather(opts);
    assert!(pack.repo.is_some());
    assert_eq!(
        (pack.version, &pack.project, &pack.code, &pack.github, &pack.notes),
        (None, &None, &None, &None, &None)
    );
    let json = serde_json::to_string(&pack).unwrap();
    for key in ["version", "project", "code", "changes", "github", "notes", "page"] {
        assert!(!json.contains(&format!("\"{key}\"")), "{key} in a v1 pack");
    }
    assert_eq!(focus(pack.clone(), "fix the auth middleware", &focus_opts(&home, None)), pack, "focus leaves v1 alone");
}

#[test]
fn fix_the_failing_test_names_the_check_its_file_and_line() {
    let home = TempDir::new("rich-ci");
    let repo = shop(&home);
    let seen = Arc::new(Seen::default());
    let gh = github_override(seen.clone());
    let pack = press(rich_opts(Some(&repo), &home, Some(gh)), "fix the failing test on this PR", &home);
    let project = pack.project.as_ref().unwrap();
    assert_eq!((project.source, project.confidence, project.used), (ProjectSource::Cwd, 1.0, true));
    assert_eq!(project.github.as_deref(), Some("acme/shop"));
    let pr = pack.github.as_ref().unwrap().pr.as_ref().unwrap();
    assert_eq!((pr.number, pr.review.as_str()), (42, "changes-requested"));
    assert_eq!(pr.checks.state, "failing");
    assert_eq!((pr.checks.passed, pr.checks.pending), (2, 1), "lint and vercel passed, build pending");
    let failing = &pr.checks.failing[0];
    assert_eq!(failing.name, "test (ubuntu-latest)");
    assert_eq!(
        failing.annotations,
        [
            "server/test/auth.test.ts:18 auth › refreshes an expired session: expect(received).toBe(expected) Expected: 200 Received: 401"
        ]
    );
    let code = &pack.code.as_ref().unwrap()[0];
    assert_eq!(code.path, "server/test/auth.test.ts");
    assert_eq!(code.why[0], "failing check: test (ubuntu-latest)");
    assert!(code.lines.iter().any(|l| l.line == 18 && l.text == "expect(res.status).toBe(200)"));
    assert_eq!(
        pr.summary.as_deref(),
        Some("Expired sessions now refresh once instead of bouncing the user to sign in.\n- [x] Tests pass locally")
    );
    // Only GitHub saw the repo id and branch; the token went in the header.
    let urls = seen.urls.lock().unwrap().clone();
    assert!(
        urls.iter().all(|u| !u.contains("failing") && !u.contains("test%20")),
        "no ramble text in requests: {urls:?}"
    );
    assert!(seen.auth.lock().unwrap().iter().all(|a| a.as_deref() == Some("Bearer test-token")));
}

#[test]
fn address_the_review_comments_lists_the_open_threads_only() {
    let home = TempDir::new("rich-review");
    let repo = shop(&home);
    let gh = github_override(Arc::new(Seen::default()));
    let pack = press(rich_opts(Some(&repo), &home, Some(gh)), "address the review comments", &home);
    let pr = pack.github.unwrap().pr.unwrap();
    let comments: Vec<(Option<&str>, Option<u32>, &str)> =
        pr.comments.iter().map(|c| (c.path.as_deref(), c.line, c.text.as_str())).collect();
    assert_eq!(
        comments,
        [
            (None, None, "Please don't log the whole user object, it has the email in it."),
            (Some("server/test/auth.test.ts"), Some(18), "suggests: expect(res.status).toBe(200)"),
            (
                Some("server/src/middleware/auth.ts"),
                Some(14),
                "This logs on every request and again in `requestLogger`; pick one."
            ),
        ],
        "the outdated thread and the one the author answered are left out"
    );
}

#[test]
fn ramble_relevant_code_for_the_auth_middleware_and_the_paywall() {
    let home = TempDir::new("rich-code");
    let repo = shop(&home);
    let gh = github_override(Arc::new(Seen::default()));
    let pack =
        press(rich_opts(Some(&repo), &home, Some(gh.clone())), "the auth middleware is double-logging, sort it", &home);
    let paths = code_paths(&pack);
    assert_eq!(paths[0], "server/src/middleware/auth.ts");
    assert!(paths.contains(&"server/src/middleware/requestLogger.ts"), "{paths:?}");
    assert!(!paths.iter().any(|p| p.ends_with(".env")));
    let auth = &pack.code.as_ref().unwrap()[0];
    assert!(auth.explicit);
    assert!(auth.lines.iter().any(|l| l.text.starts_with("export async function authMiddleware")));
    assert!(auth.why.contains(&"uncommitted".to_string()) && auth.why.contains(&"changed in this PR".to_string()));
    let changes = pack.changes.as_ref().unwrap();
    assert_eq!(changes[0].path, "server/src/middleware/auth.ts");
    assert_eq!(changes[0].commit, None);
    assert!(changes.iter().any(|c| c.path == "server/src/session.ts"
        && c.commit.as_deref().unwrap().ends_with("Refresh expired sessions once")));

    let pack = press(rich_opts(Some(&repo), &home, Some(gh)), "add haptics to the paywall screen", &home);
    assert_eq!(code_paths(&pack)[..2], ["ios/Shop/Screens/PaywallScreen.swift", "ios/Shop/Support/Haptics.swift"]);
    let referenced = &pack.github.as_ref().unwrap().referenced;
    assert_eq!(referenced.iter().map(|i| i.number).collect::<Vec<_>>(), [57], "matched by title words");
}

#[test]
fn issues_said_by_number_are_fetched_when_not_open() {
    let home = TempDir::new("rich-num");
    let repo = shop(&home);
    let seen = Arc::new(Seen::default());
    let pack =
        press(rich_opts(Some(&repo), &home, Some(github_override(seen.clone()))), "this is issue 88 again", &home);
    let referenced = &pack.github.as_ref().unwrap().referenced;
    assert_eq!(referenced[0].number, 88);
    assert_eq!(referenced[0].state, "closed");
    assert_eq!(referenced[0].title, "Double logging after the auth refactor");
}

#[test]
fn github_refreshes_with_etags_and_degrades_cleanly() {
    let home = TempDir::new("rich-etag");
    let repo = shop(&home);
    let seen = Arc::new(Seen::default());
    let gh = github_override(seen.clone());
    let client = Client::new(Some("t".into()), Some(gh.transport.clone()), Some(&gh.base));
    let first = github::fetch_snapshot(&client, "acme/shop", Some("fix/session-refresh"));
    let sent = seen.requests.load(Ordering::SeqCst);
    let second = github::fetch_snapshot(&client, "acme/shop", Some("fix/session-refresh"));
    assert_eq!(seen.requests.load(Ordering::SeqCst), sent * 2);
    assert_eq!(seen.not_modified.load(Ordering::SeqCst), sent, "every repeat is conditional and comes back 304");
    assert_eq!(first.pr, second.pr);

    // No token and a private repo: a clear note, no GitHub fields.
    let anon = GitHubOverride {
        base: gh.base.replace("gh-", "anon-"),
        transport: Arc::new(|_: &Request| Ok(Response { status: 404, headers: vec![], body: b"{}".to_vec() })),
    };
    let mut opts = rich_opts(Some(&repo), &home, Some(anon));
    opts.env = Some(HashMap::from([("GH_CONFIG_DIR".to_string(), home.path(&["no-gh"]))]));
    let pack = gather(opts);
    assert!(pack.github.is_none());
    assert_eq!(
        pack.notes.unwrap(),
        ["GitHub: the repo isn't public and there's no token (run gh auth login or set GITHUB_TOKEN)."]
    );

    // Rate limited: stops calling until the reset.
    let calls = Arc::new(AtomicUsize::new(0));
    let c2 = calls.clone();
    let limited: Transport = Arc::new(move |_: &Request| {
        c2.fetch_add(1, Ordering::SeqCst);
        Ok(Response { status: 403, headers: rate(0), body: b"{}".to_vec() })
    });
    let client = Client::new(Some("t".into()), Some(limited), Some("https://limited.test"));
    let snap = github::fetch_snapshot(&client, "acme/shop", None);
    assert!(snap.note.unwrap().starts_with("GitHub: rate limit reached"));
    github::fetch_snapshot(&client, "acme/shop", None);
    assert_eq!(calls.load(Ordering::SeqCst), 1, "no calls while the limit is spent");
}

#[test]
fn tokens_come_from_the_environment_or_gh_hosts_file() {
    let home = TempDir::new("rich-token");
    write(
        &home.path(&[".config", "gh", "hosts.yml"]),
        "github.com:\n    users:\n        dana:\n            oauth_token: gho_fromhostsfile\n    git_protocol: ssh\n    oauth_token: gho_fromhostsfile\n    user: dana\n",
        None,
    );
    let env = HashMap::new();
    assert_eq!(github::find_token(&home.0, &env, false).map(|t| t.0).as_deref(), Some("gho_fromhostsfile"));
    let env = HashMap::from([("GITHUB_TOKEN".to_string(), "from-env".to_string())]);
    assert_eq!(github::find_token(&home.0, &env, false).map(|t| t.0).as_deref(), Some("from-env"));
    assert_eq!(github::hosts_token("github.com:\n    git_protocol: https\n"), None, "token in the keychain");
    assert_eq!(github::hosts_token("ghe.example.com:\n    oauth_token: x\n"), None);
}

#[test]
fn editor_windows_map_to_their_workspace() {
    let home = TempDir::new("rich-editor");
    let shop = home_with_projects(&home);
    let storage = json!({
        "windowsState": { "lastActiveWindow": { "folder": format!("file://{}", shop.replace(' ', "%20")) } },
        "profileAssociations": { "workspaces": { format!("file://{}", home.path(&["code", "loop-pedal"])): "__default__profile__" } }
    });
    write(&home.path(&[".config", "Cursor", "User", "globalStorage", "storage.json"]), storage.to_string(), None);
    let cases = [
        ("auth.ts — shop", "shop"),                 // VS Code / Cursor on macOS
        ("● auth.ts - shop - Cursor", "shop"),      // dirty marker, app name
        ("loop-pedal — src/main.ts", "loop-pedal"), // Zed: project first
        ("shop [~/code/shop] – auth.ts", "shop"),   // JetBrains with its path
        ("Shop — PaywallScreen.swift", "shop"),     // Xcode
    ];
    for (title, want) in cases {
        let mut opts = rich_opts(None, &home, None);
        opts.window_title = Some(title.to_string());
        let pack = gather(opts);
        let p = pack.project.unwrap_or_else(|| panic!("{title}"));
        assert_eq!((p.name.as_str(), p.source, p.used), (want, ProjectSource::Editor, true), "{title}");
        assert_eq!(pack.repo.map(|r| r.name).as_deref(), Some(want), "{title}");
    }
}

fn browser_opts(home: &TempDir, url: &str, title: &str) -> GatherOptions {
    let mut opts = rich_opts(None, home, None);
    opts.page = Some(PageRef { url: Some(url.into()), title: Some(title.into()), repo: None });
    opts.app = Some(AppContext {
        bundle_id: Some("com.google.Chrome".into()),
        agent: Some(AgentKind::ClaudeCode),
        ..Default::default()
    });
    opts
}

#[test]
fn a_vague_browser_tab_gets_no_repo_and_says_so() {
    let home = TempDir::new("rich-vague");
    home_with_projects(&home);
    let pack = gather(browser_opts(&home, "https://claude.ai/new", "New chat - Claude"));
    let p = pack.project.as_ref().unwrap();
    assert_eq!((p.name.as_str(), p.used, p.source), ("shop", false, ProjectSource::Browser));
    assert!(p.confidence < 0.6, "{}", p.confidence);
    assert!(pack.repo.is_none() && pack.code.is_none());
    assert_eq!(
        pack.notes.as_ref().unwrap()[0],
        format!(
            "No repo context: not sure which project this is about (best guess shop, {}%).",
            (p.confidence * 100.0).round()
        )
    );
    assert_eq!(p.alternatives[0].name, "loop-pedal");
    let pack = focus(pack, "how should onboarding work so people actually finish it", &focus_opts(&home, None));
    assert!(pack.repo.is_none(), "still vague with the ramble");
}

#[test]
fn a_browser_tab_settles_on_a_project_from_its_title_url_or_the_ramble() {
    let home = TempDir::new("rich-tab");
    let shop = home_with_projects(&home);
    // The title names it.
    let pack = gather(browser_opts(&home, "https://chatgpt.com/c/123", "Shop checkout bug - ChatGPT"));
    let p = pack.project.as_ref().unwrap();
    assert_eq!((p.name.as_str(), p.used, p.reason.as_str()), ("shop", true, "tab title names shop"));
    assert_eq!(pack.repo.as_ref().unwrap().root, shop);
    let session = pack.session.as_ref().expect("the shop's Claude Code session, though the tab is ChatGPT");
    assert_eq!(
        session.recent_turns.last().map(|t| (t.role, t.text.as_str())),
        Some((Role::Assistant, "refreshSession now retries once."))
    );

    // A Devin or GitHub tab names the repo itself.
    let pack = gather(browser_opts(
        &home,
        "https://github.com/acme/shop/pull/42",
        "Refresh expired sessions by dana · Pull Request #42 · acme/shop",
    ));
    assert_eq!(pack.project.as_ref().map(|p| (p.reason.as_str(), p.confidence)), Some(("tab is acme/shop", 0.99)));
    let pack = gather(browser_opts(&home, "https://app.devin.ai/sessions/abc", "acme/widgets: add dark mode | Devin"));
    let p = pack.project.unwrap();
    assert_eq!((p.root, p.github.as_deref(), p.used), (None, Some("acme/widgets"), true), "no clone: GitHub only");

    // A vague tab, then the ramble names a definition only the shop has.
    let pack = gather(browser_opts(&home, "https://claude.ai/new", "New chat - Claude"));
    assert!(!pack.project.as_ref().unwrap().used);
    let pack = focus(pack, "why does the PaywallScreen re-render twice", &focus_opts(&home, None));
    let p = pack.project.as_ref().unwrap();
    assert_eq!((p.name.as_str(), p.used, p.reason.as_str()), ("shop", true, "shop has the file you named"));
    assert!(pack.notes.iter().flatten().all(|n| !n.starts_with("No repo context")), "{:?}", pack.notes);
    assert_eq!(code_paths(&pack)[0], "ios/Shop/Screens/PaywallScreen.swift");
}

#[test]
fn the_pack_fits_one_budget_by_priority() {
    let home = TempDir::new("rich-budget");
    let repo = shop(&home);
    write(&join(&[&repo, "AGENTS.md"]), "rule ".repeat(2000), None);
    let gh = github_override(Arc::new(Seen::default()));
    let mut pack = press(rich_opts(Some(&repo), &home, Some(gh)), "fix the failing test in the auth middleware", &home);
    // The project brain's fields carry their own caps; `fit` governs the rest.
    let brain_free = |p: &ContextPack| {
        let mut p = p.clone();
        let (brief, research) = (p.brief.take(), p.research.take());
        assert!(serde_json::to_string(&brief).unwrap().len() <= super::brief::BRIEF_BUDGET);
        assert!(serde_json::to_string(&research).unwrap().len() <= super::research::RESEARCH_CHARS);
        serde_json::to_string(&p).unwrap().len()
    };
    assert!(pack.brief.is_some(), "the brief is built on the first press");
    let full = brain_free(&pack);
    assert!(full <= PACK_BUDGET + 600, "{full}");
    let code_before = pack.code.clone().unwrap();
    // A tight budget drops agent instructions and the README before code and PR state.
    fit(&mut pack, 5_000);
    let repo_ctx = pack.repo.as_ref().unwrap();
    assert!(repo_ctx.agent_instructions.as_ref().is_none_or(|m| !m.contains_key("AGENTS.md")));
    assert_eq!(pack.code.as_ref().unwrap()[0].path, code_before[0].path);
    assert!(pack.github.as_ref().unwrap().pr.is_some());
    assert!(brain_free(&pack) <= 5_600);
    // Tighter still: code keeps the explicit file, PR state goes before it.
    fit(&mut pack, 1_200);
    assert_eq!(pack.code.as_ref().map(|c| c[0].path.as_str()), Some(code_before[0].path.as_str()));
}

/// A vendor-shaped fake secret, assembled at runtime so the source holds no key literal.
fn fake_key() -> String {
    ["sk", "live", "abcdefghijklmnopqrstuvwxyz"].join("_")
}

#[test]
fn secrets_never_reach_the_pack() {
    let home = TempDir::new("rich-secret");
    let repo = shop(&home);
    write(
        &join(&[&repo, "server/src/config.ts"]),
        format!(
            "export const stripe = '{}'\nexport function databaseUrl() {{ return 'postgres://app:hunter2hunter@db.internal/shop' }}\n",
            fake_key()
        ),
        None,
    );
    git(&repo, &["add", "server/src/config.ts"]);
    let gh = github_override(Arc::new(Seen::default()));
    let pack = press(
        rich_opts(Some(&repo), &home, Some(gh)),
        "the stripe config and the database url in config dot ts and the env file",
        &home,
    );
    let json = serde_json::to_string(&pack).unwrap();
    assert!(json.contains("server/src/config.ts"));
    let key = fake_key();
    for secret in [key.as_str(), "hunter2hunter", "abcdef1234567890", "STRIPE_SECRET_KEY"] {
        assert!(!json.contains(secret), "{secret} leaked");
    }
    assert!(!code_paths(&pack).iter().any(|p| p.ends_with(".env")));
    assert_eq!(
        super::text::redact_strict("DATABASE_URL=postgres://app:hunter2@db/x"),
        "DATABASE_URL=postgres://app:[redacted]@db/x"
    );
    assert_eq!(super::text::redact_strict("client_secret: abcdefgh123"), "client_secret: [redacted]");
    assert_eq!(super::text::redact_strict("SG.abcdefghijklmnopqrstuv.abcdefghijklmnopqrstuv"), "[redacted]");
}

#[test]
fn rich_gather_stays_within_its_budget_even_cold() {
    let home = TempDir::new("rich-fast");
    let repo = shop(&home);
    let gh = github_override(Arc::new(Seen::default()));
    let started = Instant::now();
    let mut opts = rich_opts(Some(&repo), &home, Some(gh));
    opts.utterance = Some("the auth middleware is double-logging".into());
    let pack = gather(opts);
    assert!(started.elapsed() < Duration::from_millis(300), "{:?}", started.elapsed());
    assert_eq!(code_paths(&pack)[0], "server/src/middleware/auth.ts", "cold: file names and an on-the-spot scan");
}

fn percentile(samples: &mut [f64], p: f64) -> f64 {
    samples.sort_by(|a, b| a.total_cmp(b));
    samples[((samples.len() as f64 - 1.0) * p).round() as usize]
}

/// About 50k tracked files over a few hundred modules, each file with a few definitions. Built once in the
/// temp dir and reused.
fn large_repo() -> String {
    let root = std::env::temp_dir().join("sotto-bench-50k").to_string_lossy().into_owned();
    if std::path::Path::new(&join(&[&root, ".git", "index"])).exists() {
        return root;
    }
    let _ = std::fs::remove_dir_all(&root);
    let words = ["auth", "billing", "cart", "search", "profile", "feed", "media", "chat", "orders", "admin"];
    let kinds = ["service", "store", "view", "controller", "model", "utils", "client", "hooks", "routes", "schema"];
    let mut n = 0;
    for (a, area) in words.iter().enumerate() {
        for module in 0..50 {
            for (k, kind) in kinds.iter().enumerate() {
                for i in 0..10 {
                    let name = format!("{area}{module}{}{i}", kind[..1].to_uppercase() + &kind[1..]);
                    let (ext, text) = match (a + k + i) % 3 {
                        0 => (
                            "ts",
                            format!(
                                "export function {name}Load(id: string) {{}}\nexport class {name} {{\n  run() {{}}\n}}\n"
                            ),
                        ),
                        1 => ("swift", format!("import Foundation\n\nstruct {name} {{\n    func perform() {{}}\n}}\n")),
                        _ => {
                            ("rs", format!("pub struct {name};\n\nimpl {name} {{\n    pub fn handle(&self) {{}}\n}}\n"))
                        }
                    };
                    write(&format!("{root}/packages/{area}/{area}-{module}/src/{kind}/{name}.{ext}"), text, None);
                    n += 1;
                }
            }
        }
    }
    write(
        &format!("{root}/packages/auth/auth-7/src/middleware/AuthMiddleware.ts"),
        "export function authMiddleware(req, res, next) {\n  logRequest(req)\n  next()\n}\n",
        None,
    );
    write(&format!("{root}/README.md"), "# Large\n", None);
    git(&root, &["init", "-q", "-b", "main"]);
    git(&root, &["add", "-A"]);
    git(&root, &["commit", "-q", "-m", "init"]);
    assert!(n >= 50_000);
    root
}

/// `cargo test --release -- --ignored bench_large_repo --nocapture`: gather and focus p50 / p95 on ~50k files.
#[test]
#[ignore]
fn bench_large_repo() {
    let root = large_repo();
    let home = TempDir::new("bench-home");
    let opts = |rich: bool, utterance: Option<&str>| GatherOptions {
        cwd: Some(root.clone()),
        read_sessions: true,
        home: Some(home.0.clone()),
        env: Some(HashMap::new()),
        rich: Some(rich),
        utterance: utterance.map(String::from),
        ..Default::default()
    };
    let time = |f: &mut dyn FnMut()| {
        let t = Instant::now();
        f();
        t.elapsed().as_secs_f64() * 1000.0
    };
    let ramble = "the auth middleware is double-logging, sort it";
    let mut cold_pack = ContextPack::default();
    let cold = time(&mut || cold_pack = gather(opts(true, Some(ramble))));
    println!("cold rich gather+focus: {cold:.1} ms, code: {:?}", code_paths(&cold_pack));
    let t = Instant::now();
    assert!(super::symbols::wait_built(&root, Duration::from_secs(120)));
    println!(
        "symbol index built in the background: {:.0} ms after the cold gather",
        t.elapsed().as_secs_f64() * 1000.0
    );
    let runs = 30;
    let mut v1: Vec<f64> = (0..runs).map(|_| time(&mut || drop(gather(opts(false, None))))).collect();
    let mut keydown: Vec<f64> = (0..runs).map(|_| time(&mut || drop(gather(opts(true, None))))).collect();
    let pack = gather(opts(true, None));
    let fo = FocusOptions {
        home: Some(home.0.clone()),
        env: Some(HashMap::new()),
        read_sessions: true,
        ..Default::default()
    };
    let mut focused = ContextPack::default();
    let mut compile: Vec<f64> = (0..runs).map(|_| time(&mut || focused = focus(pack.clone(), ramble, &fo))).collect();
    let mut both: Vec<f64> = (0..runs).map(|_| time(&mut || drop(gather(opts(true, Some(ramble)))))).collect();
    let row = |name: &str, s: &mut Vec<f64>| {
        println!("{name:<34} p50 {:>6.1} ms   p95 {:>6.1} ms", percentile(s, 0.5), percentile(s, 0.95))
    };
    println!(
        "files tracked: {}",
        super::index::tracked_files(&root, &super::repo::git_dirs(&root).unwrap(), Duration::from_secs(5))
            .entries
            .len()
    );
    row("v1 gather (today)", &mut v1);
    row("v2 gather at key-down", &mut keydown);
    row("v2 focus at compile", &mut compile);
    row("v2 gather with the ramble (CLI)", &mut both);
    println!("code: {:?}", code_paths(&focused));
    assert!(percentile(&mut keydown, 0.95) < 280.0 && percentile(&mut both, 0.95) < 280.0);
    assert_eq!(code_paths(&focused)[0], "packages/auth/auth-7/src/middleware/AuthMiddleware.ts");
}

fn compile_with(pack: ContextPack, utterance: &str, outcome: &str) -> (String, String) {
    use crate::contracts::{AgentPrefs, CompileRequest, CompileResult, Target};
    use crate::core::compile::{CompileOptions, compile};
    use crate::core::test_helpers::{FakeLlm, intent_reply};
    let llm = FakeLlm::replies(&[intent_reply(json!({ "outcome": outcome }))]);
    let req = CompileRequest {
        utterance: utterance.into(),
        target: Target { model: Some("claude-opus-5-5".into()), ..Target::agent(AgentKind::ClaudeCode) },
        context: pack,
        mode: None,
        learn: None,
        answers: None,
    };
    let options = CompileOptions {
        llm: &llm,
        lexicons: crate::core::builtin_lexicons(),
        cancel: None,
        prefs: AgentPrefs::default(),
        user_terms: &[],
        on_stage: None,
    };
    let CompileResult::Prompt(p) = compile(&req, &options).unwrap() else { panic!("expected a prompt") };
    let sent = llm.requests()[0].messages.last().unwrap().content.clone();
    (sent, p.prompt)
}

#[test]
fn compiled_prompts_name_the_failing_check_the_comments_and_the_files() {
    let home = TempDir::new("rich-compile");
    let repo = shop(&home);
    let gh = github_override(Arc::new(Seen::default()));
    let pack = press(rich_opts(Some(&repo), &home, Some(gh.clone())), "fix the failing test on this PR", &home);
    let (sent, prompt) = compile_with(pack, "fix the failing test on this PR", "Fix the failing test on this PR.");
    assert!(sent.contains("<relevant_code>\nFiles matching what the speaker said"), "{sent}");
    assert!(sent.contains("<github_state>\nPR #42 \"Refresh expired sessions in the auth middleware\", review: changes-requested, checks: failing"));
    let check = "Failing check `test (ubuntu-latest)`: server/test/auth.test.ts:18 auth › refreshes an expired session: expect(received).toBe(expected) Expected: 200 Received: 401";
    assert!(prompt.contains(check), "{prompt}");
    assert!(prompt.contains("Files: `server/test/auth.test.ts`"), "{prompt}");
    assert!(
        prompt
            .contains("PR #42: Refresh expired sessions in the auth middleware (https://github.com/acme/shop/pull/42)")
    );
    assert!(!prompt.contains("Review comment"), "comments only when the review is the subject");

    let pack = press(rich_opts(Some(&repo), &home, Some(gh)), "address the review comments", &home);
    let (_, prompt) = compile_with(pack, "address the review comments", "Address the review comments on this PR.");
    assert!(prompt.contains("Review from sam: Please don't log the whole user object, it has the email in it."));
    assert!(prompt.contains("Review comment on server/src/middleware/auth.ts:14 (sam): This logs on every request"));
    assert!(!prompt.contains("Failing check"));
}

#[test]
fn a_browser_target_gets_the_code_quoted_because_it_cannot_see_the_repo() {
    let home = TempDir::new("rich-web-compile");
    home_with_projects(&home);
    let pack = gather(browser_opts(&home, "https://claude.ai/new", "Shop paywall - Claude"));
    let root = pack.repo.as_ref().unwrap().root.clone();
    assert!(super::symbols::wait_built(&root, Duration::from_secs(10)));
    let pack = focus(pack, "add haptics to the paywall screen", &focus_opts(&home, None));
    let (_, prompt) = compile_with(pack, "add haptics to the paywall screen", "Add haptics to the paywall screen.");
    assert!(prompt.contains("`ios/Shop/Screens/PaywallScreen.swift:3` struct PaywallScreen: View {"), "{prompt}");
    assert!(prompt.contains("`ios/Shop/Support/Haptics.swift:"), "{prompt}");
}

/// `cargo test -- --ignored demo_before_after --nocapture`: v1 and v2 packs, and the v2 prompt's cited
/// context, for four sample rambles.
#[test]
#[ignore]
fn demo_before_after() {
    let home = TempDir::new("demo");
    let repo = home_with_projects(&home);
    let gh = github_override(Arc::new(Seen::default()));
    let terminal = AppContext {
        bundle_id: Some("com.mitchellh.ghostty".into()),
        name: Some("Ghostty".into()),
        agent: Some(AgentKind::ClaudeCode),
    };
    let cases: [(&str, bool); 4] = [
        ("fix the failing test on this PR", false),
        ("add haptics to the paywall screen", false),
        ("the auth middleware is double-logging, sort it", false),
        ("how should the onboarding flow work so people actually finish it", true),
    ];
    for (ramble, web) in cases {
        let (v1_opts, v2_opts) = if web {
            let v2 = GatherOptions {
                github: Some(gh.clone()),
                read_github: true,
                ..browser_opts(&home, "https://claude.ai/new", "New chat - Claude")
            };
            (GatherOptions { rich: Some(false), ..v2.clone() }, v2)
        } else {
            let mut v2 = rich_opts(Some(&repo), &home, Some(gh.clone()));
            v2.app = Some(terminal.clone());
            (GatherOptions { rich: Some(false), ..v2.clone() }, v2)
        };
        let before = gather(v1_opts);
        let after = press(v2_opts, ramble, &home);
        let (sent, prompt) = compile_with(after.clone(), ramble, "(the model's outcome)");
        println!(
            "\n==================== {ramble}\n---- before (v1) ----\n{}",
            serde_json::to_string_pretty(&before).unwrap()
        );
        println!("---- after (v2) ----\n{}", serde_json::to_string_pretty(&after).unwrap());
        let blocks: Vec<&str> = sent
            .split("\n<")
            .filter(|b| b.starts_with("relevant_code") || b.starts_with("github_state") || b.starts_with("project"))
            .collect();
        println!("---- intent model sees (v2 blocks) ----\n<{}", blocks.join("\n<"));
        println!("---- rendered prompt ----\n{prompt}");
    }
}

#[test]
fn the_pack_names_the_model_the_agent_runs() {
    let home = TempDir::new("rich-model");
    let repo = shop(&home);
    let dir = home.path(&[".claude", "projects", &encode_claude_project(&repo)]);
    let at = crate::js::iso_time(crate::js::now_ms() - 60_000);
    let reply = json!({ "type": "assistant", "timestamp": at, "cwd": repo, "message": { "model": "claude-haiku-5-5", "role": "assistant", "content": [{ "type": "text", "text": "Done." }] } });
    write(&join(&[&dir, "s2.jsonl"]), format!("{reply}\n"), None);

    // The app says it's Claude Code.
    let app = AppContext { agent: Some(AgentKind::ClaudeCode), ..Default::default() };
    let pack = gather(GatherOptions { app: Some(app), ..rich_opts(Some(&repo), &home, None) });
    let model = pack.model.expect("a model");
    assert_eq!((model.id.as_str(), model.harness.as_str()), ("claude-haiku-5-5", "claude-code"));
    assert_eq!(model.source, crate::contracts::ModelSource::Session);
    assert_eq!(model.observed_at.as_deref(), Some(at.as_str()));

    // No harness from the app: the session's agent says which to read.
    let pack = gather(rich_opts(Some(&repo), &home, None));
    assert_eq!(pack.model.map(|m| m.id), Some("claude-haiku-5-5".into()));

    // A catalog harness the app detected, read from its own config.
    write(&home.path(&[".config", "opencode", "opencode.json"]), r#"{ "model": "openai/gpt-6.2-sol" }"#, None);
    let pack = gather(GatherOptions { harness: Some("opencode".into()), ..rich_opts(Some(&repo), &home, None) });
    let model = pack.model.expect("a model");
    assert_eq!((model.id.as_str(), model.harness.as_str()), ("openai/gpt-6.2-sol", "opencode"));
    let json = serde_json::to_value(&model).unwrap();
    assert_eq!(json["source"], "config");
    assert!(json["observedAt"].is_string());
}

#[test]
fn two_chrome_sessions_on_different_repos_each_get_their_own() {
    let home = TempDir::new("rich-two-tabs");
    let shop = home_with_projects(&home);
    let pedal = home.path(&["code", "loop-pedal"]);
    git(&pedal, &["remote", "add", "origin", "https://github.com/acme/loop-pedal.git"]);
    let press = |url: &str, title: &str, repo: Option<&str>| {
        let mut opts = browser_opts(&home, url, title);
        opts.page.as_mut().unwrap().repo = repo.map(String::from);
        gather(opts)
    };
    // Before: neither address nor title names a repo, so neither tab gets repo context.
    let a = press("https://claude.ai/code/session_A", "Fix auth - Claude", None);
    let b = press("https://claude.ai/code/session_B", "Add tests - Claude", None);
    assert!(a.repo.is_none() && b.repo.is_none());
    assert_eq!(a.project.as_ref().map(|p| &p.name), b.project.as_ref().map(|p| &p.name), "the same guess for both");
    // With the repo each page shows beside its composer, each request lands in its own session's repo.
    let a = press("https://claude.ai/code/session_A", "Fix auth - Claude", Some("acme/shop"));
    let b = press("https://claude.ai/code/session_B", "Add tests - Claude", Some("acme/loop-pedal · main"));
    assert_eq!(a.repo.map(|r| r.root), Some(shop));
    assert_eq!(b.repo.map(|r| r.root), Some(pedal));
    assert_eq!(b.project.map(|p| (p.source, p.used)), Some((ProjectSource::Browser, true)));
}
