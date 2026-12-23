//! The project brain end to end: the brief from fixture repos (a JS monorepo with CI and CLAUDE.md, a Rust
//! crate, a Swift package, a Python project) and from this repo; its disk cache; memory; GitHub's open pull
//! requests through a fake transport; and research's spoken names, budget and repo boundary.

use super::brief::{self, git_conventions, workflow_gates};
use super::fs::{brain_file, join, resolve};
use super::memory::{self, Asked, Evidence};
use super::research::{self, MAX_EXCERPT_LINES, MAX_HITS};
use super::tests::{TempDir, git, write};
use super::{GatherOptions, gather};
use crate::contracts::{
    CiState, CommitRef, ContextPack, Gate, IssueDetail, OpenPull, RepoContext, Role, SessionContext, SessionTurn,
};
use crate::js;
use std::time::{Duration, Instant};

fn this_repo() -> String {
    resolve(&[env!("CARGO_MANIFEST_DIR"), "../.."])
}

fn has_gate(gates: &[Gate], command: &str, cwd: Option<&str>) -> bool {
    gates.iter().any(|g| g.command == command && g.cwd.as_deref() == cwd)
}

fn commit(repo: &str, message: &str) {
    git(repo, &["add", "-A"]);
    git(repo, &["commit", "-qm", message]);
}

/// A Bun monorepo: workspaces with descriptions, CI with wrappers and working directories, CLAUDE.md
/// rules and commands, commits that all carry a trailer, feature branches.
fn js_monorepo(dir: &TempDir) -> String {
    let repo = dir.path(&["web"]);
    let f = |p: &str, t: &str| write(&join(&[&repo, p]), t, None);
    f(
        "package.json",
        r#"{ "name": "acme-web", "private": true, "workspaces": ["packages/*"],
            "scripts": { "check": "bun run typecheck && bun run lint && bun test", "typecheck": "tsc -b", "lint": "biome check .", "dev": "vite" },
            "devDependencies": { "typescript": "^5" } }"#,
    );
    f("bun.lock", "{}\n");
    f("tsconfig.json", "{}\n");
    f(
        "packages/api/package.json",
        r#"{ "name": "@acme/api", "description": "The HTTP API: orders, auth and billing" }"#,
    );
    f("packages/api/src/server.ts", "export function serve() {}\n");
    f("packages/web/package.json", r#"{ "name": "@acme/web" }"#);
    f("packages/web/src/App.tsx", "export function App() { return null }\n");
    f("tests/fixtures/demo/package.json", r#"{ "name": "fixture-demo", "description": "never in the layout" }"#);
    f(
        "README.md",
        "# Acme Web\n\n[![ci](https://x/badge.svg)](https://x)\n\nThe storefront and its API, in one repo. Orders, auth and billing live in the API.\n\n\
         ```\npackages/api   the HTTP API (Hono)\npackages/web   the React storefront\n```\n",
    );
    f(
        "CLAUDE.md",
        "# Working here\n\n## Commands\n\n- `bun run check` before every push.\n- API tests: `bun test` in `packages/api`.\n\n\
         ## Git\n\n- Never push to main; open a PR from a `feat/` branch.\n- Squash-merge only.\n\n## Architecture\n\n- The API is stateless.\n",
    );
    f(
        ".github/workflows/ci.yml",
        "name: CI\non: [push]\njobs:\n  test:\n    name: Test\n    runs-on: ubuntu-latest\n    defaults:\n      run:\n        working-directory: packages/api\n    steps:\n\
         \x20     - uses: actions/checkout@v4\n      - name: Install\n        run: bun install --frozen-lockfile\n      - name: Unit\n        run: ../../scripts/ci/wrap.sh any -- bun test --coverage 2>&1 | tee out.log\n\
         \x20     - name: Lint and types\n        working-directory: .\n        run: |\n          echo starting\n          if [ -n \"$CI\" ]; then echo ci; fi\n          bunx tsc -b && bunx biome check .\n          echo \"${{ github.sha }}\"\n\
         \x20 mac:\n    runs-on: macos-15\n    steps:\n      - run: xcodebuild -version\n      - run: bun run build\n",
    );
    f(
        ".github/workflows/release.yml",
        "name: Release\njobs:\n  ship:\n    steps:\n      - run: bun run build --prod\n",
    );
    git(&dir.0, &["init", "-q", "-b", "main", "web"]);
    for (i, subject) in [
        "feat: add orders",
        "fix(api): auth redirect",
        "chore: bump deps",
        "feat(web): cart",
        "fix: totals",
        "docs: readme",
    ]
    .iter()
    .enumerate()
    {
        f("packages/api/src/n.ts", &format!("export const n = {i}\n"));
        commit(&repo, &format!("{subject}\n\nWhy it changed.\n\nSigned-off-by: Dana <dana@acme.test>"));
    }
    for b in ["feat/cart", "feat/apple-pay", "feat/search", "fix-typo"] {
        git(&repo, &["branch", b]);
    }
    repo
}

#[test]
fn a_js_monorepo_brief_has_its_parts_gates_and_conventions() {
    let dir = TempDir::new("brief-js");
    let repo = js_monorepo(&dir);
    let b = brief::build(&repo).brief;
    assert!(b.summary.starts_with("Acme Web: The storefront and its API, in one repo."), "{}", b.summary);
    assert!(b.summary.contains("TypeScript (Bun workspaces)"), "{}", b.summary);
    let role = |p: &str| b.layout.iter().find(|e| e.path == p).map(|e| e.role.as_str());
    assert_eq!(role("packages/api"), Some("the HTTP API (Hono) (TypeScript)"), "the README's map wins");
    assert_eq!(role("packages/web"), Some("the React storefront (TypeScript)"));
    assert!(role("tests/fixtures/demo").is_none(), "fixture repos aren't parts");
    assert_eq!(role(".github/workflows"), Some("CI workflows: ci.yml, release.yml"));

    // The umbrella script, not the scripts it runs; CI's commands with their working directories, wrappers,
    // pipes and plumbing stripped; nothing from the release workflow.
    assert!(has_gate(&b.gates, "bun run check", None), "{:#?}", b.gates);
    assert!(!b.gates.iter().any(|g| g.command == "bun run typecheck" || g.command == "bun run lint"));
    assert!(has_gate(&b.gates, "bun test --coverage", Some("packages/api")), "{:#?}", b.gates);
    assert!(has_gate(&b.gates, "bunx tsc -b", None) && has_gate(&b.gates, "bunx biome check .", None));
    assert!(has_gate(&b.gates, "bun run build", None));
    assert_eq!(b.gates.iter().find(|g| g.command == "bun run build").unwrap().name, "mac", "already says mac");
    assert!(b.gates.iter().all(|g| !g.command.contains("install") && !g.command.contains("echo")));
    assert!(!b.gates.iter().any(|g| g.command.contains("--prod")), "release workflows aren't checks");
    assert!(has_gate(&b.gates, "bun test", Some("packages/api")), "CLAUDE.md's command, with its folder");

    let joined = b.conventions.join("\n");
    assert!(joined.contains("`Signed-off-by: Dana <dana@acme.test>`"), "{joined}");
    assert!(joined.contains("Conventional Commits"), "{joined}");
    assert!(joined.contains("Branches are named `feat/<topic>` (3 of 4 branches)"), "{joined}");
    assert!(joined.contains("Never push to main; open a PR from a `feat/` branch."), "{joined}");
    assert!(!joined.contains("stateless"), "architecture notes aren't conventions");
    assert!(serde_json::to_string(&b).unwrap().len() <= brief::BRIEF_BUDGET);
}

#[test]
fn a_rust_crate_brief() {
    let dir = TempDir::new("brief-rust");
    let repo = dir.path(&["tiles"]);
    let f = |p: &str, t: &str| write(&join(&[&repo, p]), t, None);
    f(
        "Cargo.toml",
        "[package]\nname = \"tiles\"\nversion = \"0.1.0\"\ndescription = \"A tile map renderer for wgpu\"\n\n[dependencies]\n",
    );
    f("src/lib.rs", "pub fn render() {}\n");
    f(
        "Makefile",
        "test:\n\tcargo test --all-features\nlint: fmt\n\tcargo clippy\nfmt:\n\tcargo fmt\nrelease:\n\tcargo publish\n",
    );
    f("TODO.md", "# Todo\n\n## Next\n\n- Chunked uploads for big maps\n- Frustum culling\n\n## Later\n\n- Isometric\n");
    git(&dir.0, &["init", "-q", "-b", "main", "tiles"]);
    commit(&repo, "first");
    let b = brief::build(&repo).brief;
    assert_eq!(b.summary, "tiles: A tile map renderer for wgpu. Main tech: Rust.");
    for (cmd, cwd) in [("make test", None), ("make lint", None), ("make fmt", None), ("cargo test", None)] {
        assert!(has_gate(&b.gates, cmd, cwd), "{cmd}: {:#?}", b.gates);
    }
    assert!(!b.gates.iter().any(|g| g.command == "make release"));
    assert_eq!(b.status.len(), 1);
    assert_eq!(b.status[0].file, "TODO.md");
    assert_eq!(b.status[0].excerpt, "Next: - Chunked uploads for big maps - Frustum culling");
}

#[test]
fn a_swift_package_brief_reads_its_pr_template() {
    let dir = TempDir::new("brief-swift");
    let repo = dir.path(&["kit"]);
    let f = |p: &str, t: &str| write(&join(&[&repo, p]), t, None);
    f(
        "Package.swift",
        "// swift-tools-version:6.0\nimport PackageDescription\n\nlet package = Package(\n    name: \"PaywallKit\",\n    targets: []\n)\n",
    );
    f("Sources/PaywallKit/Paywall.swift", "public struct Paywall {}\n");
    f("README.md", "# PaywallKit\n\nDrop-in paywalls for iOS apps.\n");
    f(
        ".github/pull_request_template.md",
        "## Summary\n\n## Screenshots\n\n## Checklist\n\n- [ ] Tests added\n- [ ] Snapshots updated\n",
    );
    let b = brief::build(&repo).brief;
    assert!(b.summary.starts_with("PaywallKit: Drop-in paywalls for iOS apps."), "{}", b.summary);
    assert!(b.summary.contains("Swift"));
    assert!(has_gate(&b.gates, "swift test", None), "{:#?}", b.gates);
    assert!(b.conventions.contains(
        &"PRs follow .github/pull_request_template.md: sections Summary, Screenshots, Checklist; checklist: Tests added; Snapshots updated"
            .to_string()
    ), "{:#?}", b.conventions);
}

#[test]
fn a_python_project_brief() {
    let dir = TempDir::new("brief-py");
    let repo = dir.path(&["ml"]);
    let f = |p: &str, t: &str| write(&join(&[&repo, p]), t, None);
    f(
        "pyproject.toml",
        "[project]\nname = \"evalkit\"\ndescription = \"Offline evals for ranking models\"\n\n[tool.pytest.ini_options]\ntestpaths = [\"tests\"]\n",
    );
    f("uv.lock", "version = 1\n");
    f("evalkit/__init__.py", "def score(): pass\n");
    f(
        "docs/status/evals.md",
        "# evals\n\n## Now\n\n- NDCG@10 on the new split: 0.412, budget 2 GPU-hours left.\n\n## Done\n\n- old stuff\n",
    );
    f(
        "CONTRIBUTING.md",
        "# Contributing\n\nRun `uv run ruff check .` and `uv run pytest` before you push.\n\n- Always add a test for a bug fix.\n",
    );
    let b = brief::build(&repo).brief;
    assert_eq!(b.summary, "evalkit: Offline evals for ranking models. Main tech: Python.");
    assert!(has_gate(&b.gates, "uv run pytest", None), "{:#?}", b.gates);
    assert!(has_gate(&b.gates, "uv run ruff check .", None), "{:#?}", b.gates);
    assert!(b.conventions.contains(&"Always add a test for a bug fix.".to_string()), "{:#?}", b.conventions);
    assert_eq!(b.status[0].file, "docs/status/evals.md");
    assert!(b.status[0].excerpt.contains("NDCG@10 on the new split: 0.412, budget 2 GPU-hours left."));
}

#[test]
fn this_repos_brief_finds_its_real_gates_and_trailer() {
    let root = this_repo();
    let b = brief::build(&root).brief;
    assert!(b.summary.starts_with("Sotto: The intent layer between you and your coding agent."), "{}", b.summary);
    assert!(has_gate(&b.gates, "cargo clippy --all-targets -- -D warnings", Some("apps/engine")), "{:#?}", b.gates);
    assert!(has_gate(&b.gates, "cargo fmt --check", Some("apps/engine")));
    assert!(has_gate(&b.gates, "bun run check", None));
    assert!(has_gate(&b.gates, "swift test", Some("apps/mac")));
    assert!(
        b.conventions.iter().any(|c| c.contains("Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>")),
        "{:#?}",
        b.conventions
    );
    assert!(b.layout.iter().any(|e| e.path == "apps/engine" && e.role.contains("Rust")), "{:#?}", b.layout);
    assert!(serde_json::to_string(&b).unwrap().len() <= brief::BRIEF_BUDGET);
}

#[test]
fn workflow_steps_become_gates() {
    let yaml = "name: x\non: push\njobs:\n  rust:\n    name: Rust\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n\
                \x20     - name: Toolchain\n        run: rustup toolchain install stable\n      - name: Lint\n        working-directory: ./crates/core/\n        run: ../../ci/annotate.sh any -- cargo clippy -- -D warnings\n\
                \x20     - run: >\n          cargo test\n          --workspace\n      - name: Many\n        run: |\n          set +e\n          status=$(cat x)\n          SOTTO_BIN=target/release/x bun test apps/cli/test\n          scripts/e2e.sh || exit 1\n";
    let gates = workflow_gates(yaml);
    let got: Vec<(&str, &str, Option<&str>)> =
        gates.iter().map(|g| (g.name.as_str(), g.command.as_str(), g.cwd.as_deref())).collect();
    assert_eq!(
        got,
        [
            ("Rust: Lint", "cargo clippy -- -D warnings", Some("crates/core")),
            ("Rust", "cargo test", None),
            ("Rust: Many", "SOTTO_BIN=target/release/x bun test apps/cli/test", None),
            ("Rust: Many", "scripts/e2e.sh", None),
        ]
    );
}

#[test]
fn git_history_conventions() {
    let rec = |s: &str, b: &str| format!("\x1e{s}\x1f{b}");
    let log: String = (0..10)
        .map(|i| {
            rec(&format!("Fix thing {i}"), "Body.\n\nCo-Authored-By: Bot <bot@x.test>\nReviewed-by: Kim <k@x.test>")
        })
        .collect::<String>()
        + &rec("Fix other", "Body.\n\nCo-Authored-By: Bot <bot@x.test>");
    let out =
        git_conventions(&log, "origin/main\norigin/HEAD\norigin/claude/a\norigin/claude/b\norigin/wt/c", Some("main"));
    assert_eq!(
        out[0],
        "Commit messages end with the trailers `Co-Authored-By: Bot <bot@x.test>` and `Reviewed-by: Kim <k@x.test>` (11 of the last 11 commits)"
    );
    let log: String = (0..10)
        .map(|i| rec(&format!("feat: thing {i}"), &format!("Body.\n\nReviewed-by: R{i} <r{i}@x.test>")))
        .collect();
    let out2 = git_conventions(&log, "", None);
    assert_eq!(out2[0], "Commits carry a `Reviewed-by:` trailer (10 of the last 10)");
    assert_eq!(out2[1], "Commit subjects follow Conventional Commits (`feat:`, `fix(scope):`…), 10 of the last 10");
    assert_eq!(out[1], "Branches are named `claude/<topic>` (2 of 3 branches)");
    assert!(git_conventions("", "", None).is_empty());
}

#[test]
fn the_brief_is_cached_on_disk_and_rebuilt_when_its_sources_change() {
    let dir = TempDir::new("brief-cache");
    let repo = js_monorepo(&dir);
    let data = dir.path(&["data"]);
    let first = brief::brief(&repo, Some(&data), Instant::now() + Duration::from_secs(10)).expect("first build waits");
    assert!(brief::wait_built(&repo, Duration::from_secs(10)));
    let file = brain_file(&data, "brief", &repo);
    let mode = std::os::unix::fs::PermissionsExt::mode(&std::fs::metadata(&file).unwrap().permissions());
    assert_eq!(mode & 0o777, 0o600);

    // A fresh process (nothing in memory) reads the disk copy without waiting at all.
    brief::forget(&repo);
    let t = Instant::now();
    assert_eq!(brief::brief(&repo, Some(&data), Instant::now()), Some(first.clone()));
    assert!(t.elapsed() < Duration::from_millis(50));

    // An edited README: the stale brief comes back at once, the next one has the change.
    std::thread::sleep(Duration::from_millis(20));
    write(&join(&[&repo, "README.md"]), "# Acme Web\n\nNow a marketplace.\n", None);
    assert_eq!(brief::brief(&repo, Some(&data), Instant::now()), Some(first));
    assert!(brief::wait_built(&repo, Duration::from_secs(10)));
    let next = brief::brief(&repo, Some(&data), Instant::now()).unwrap();
    assert!(next.summary.starts_with("Acme Web: Now a marketplace."), "{}", next.summary);
}

#[test]
fn trimming_keeps_gates_and_conventions_longest() {
    let dir = TempDir::new("brief-trim");
    let repo = js_monorepo(&dir);
    let mut b = brief::build(&repo).brief;
    b.status = (0..6)
        .map(|i| crate::contracts::StatusExcerpt { file: format!("s{i}.md"), excerpt: "x".repeat(300) })
        .collect();
    brief::trim(&mut b, 1500);
    assert!(serde_json::to_string(&b).unwrap().len() <= 1500);
    assert!(b.status.is_empty());
    assert!(!b.gates.is_empty() && !b.conventions.is_empty());
}

// ── Memory ───────────────────────────────────────────────────────────────────

const HOUR: i64 = 3_600_000;

fn asked(ask: &str, at: i64) -> Asked<'_> {
    Asked { ask, open: Vec::new(), problem: false, now_ms: at }
}

#[test]
fn memory_records_asks_newest_first_with_open_items() {
    let dir = TempDir::new("memory-record");
    let (data, root) = (dir.path(&["data"]), dir.path(&["repo"]));
    let now = js::now_ms();
    memory::record(&data, &root, asked("Add Apple Pay to the paywall screen", now - 2 * HOUR));
    let open = memory::open_items(&[
        "Use StoreKit 2. Whether to keep the annual plan is undecided, ask first. Ship it.",
        "- Pricing copy: TBD\n- Colors are fine",
    ]);
    assert_eq!(open, ["Whether to keep the annual plan is undecided, ask first", "Pricing copy: TBD"]);
    memory::record(
        &data,
        &root,
        Asked { ask: "Rework the paywall pricing table", open, problem: false, now_ms: now - HOUR },
    );
    let items = memory::recall(&data, &root, &Evidence::default(), now);
    assert_eq!(
        items.iter().map(|i| i.ask.as_str()).collect::<Vec<_>>(),
        ["Rework the paywall pricing table", "Add Apple Pay to the paywall screen"]
    );
    assert_eq!(items[0].open.len(), 2);
    assert_eq!(items[1].at, js::iso_time(now - 2 * HOUR));
    // Another project's memory is its own.
    assert!(memory::recall(&data, &dir.path(&["other"]), &Evidence::default(), now).is_empty());
    let mode = std::os::unix::fs::PermissionsExt::mode(
        &std::fs::metadata(brain_file(&data, "memory", &root)).unwrap().permissions(),
    );
    assert_eq!(mode & 0o777, 0o600);
    assert_eq!(memory::ask_of("", "Fix the login redirect. Then run the tests."), "Fix the login redirect.");
    assert_eq!(memory::ask_of("Make the jump snappier", "whatever"), "Make the jump snappier");
}

#[test]
fn memory_joins_commits_prs_sessions_and_follow_ups() {
    let dir = TempDir::new("memory-join");
    let (data, root) = (dir.path(&["data"]), dir.path(&["repo"]));
    let now = js::now_ms();
    for (ask, ago) in [
        ("Fix the auth redirect loop after login", 30),
        ("Add Apple Pay to the paywall screen", 20),
        ("Speed up the search index rebuild", 10),
        ("Make the cart badge bounce on add", 5),
    ] {
        memory::record(&data, &root, asked(ask, now - ago * HOUR));
    }
    let commits = vec![
        CommitRef {
            sha: "a1b2c3d".into(),
            subject: "Fix auth redirect loop on login".into(),
            date: js::iso_time(now - 25 * HOUR),
        },
        // Older than the ask: not its outcome.
        CommitRef {
            sha: "0ld0ld0".into(),
            subject: "Speed up search index rebuild".into(),
            date: js::iso_time(now - 40 * HOUR),
        },
    ];
    let prs = vec![OpenPull {
        number: 57,
        title: "Add Apple Pay to the paywall".into(),
        branch: "feat/apple-pay".into(),
        draft: true,
        checks: CiState { git_ref: "feat/apple-pay".into(), state: "failing".into(), ..Default::default() },
    }];
    let session = SessionContext {
        agent: crate::contracts::AgentKind::ClaudeCode,
        recent_turns: vec![
            SessionTurn {
                role: Role::User,
                text: "Make the cart badge bounce when an item is added to the cart".into(),
            },
            SessionTurn { role: Role::Tool, text: "Edit CartBadge.tsx".into() },
            SessionTurn {
                role: Role::Assistant,
                text: "Done: the cart badge now bounces with a 180 ms spring. Tests pass.".into(),
            },
        ],
    };
    let referenced: Vec<IssueDetail> = Vec::new();
    let ev = Evidence { commits: &commits, prs: &prs, referenced: &referenced, session: Some(&session) };
    let items = memory::recall(&data, &root, &ev, now);
    let outcome = |ask: &str| items.iter().find(|i| i.ask.starts_with(ask)).and_then(|i| i.outcome.clone());
    assert_eq!(outcome("Fix the auth").as_deref(), Some("committed a1b2c3d \"Fix auth redirect loop on login\""));
    assert_eq!(
        outcome("Add Apple Pay").as_deref(),
        Some("draft PR #57 \"Add Apple Pay to the paywall\" is open (checks failing)")
    );
    assert_eq!(outcome("Speed up"), None);
    assert_eq!(
        outcome("Make the cart badge").as_deref(),
        Some("the agent reported: Done: the cart badge now bounces with a 180 ms spring. Tests pass.")
    );
    // Joined outcomes are saved: they're there without the evidence.
    assert!(
        memory::recall(&data, &root, &Evidence::default(), now).iter().filter(|i| i.outcome.is_some()).count() == 3
    );

    // A follow-up that reports a problem marks the request it follows up.
    assert!(memory::reports_problem("the search rebuild is still slow"));
    assert!(!memory::reports_problem("now add dark mode"));
    memory::record(
        &data,
        &root,
        Asked { ask: "Search index rebuild is still slow on big repos", open: Vec::new(), problem: true, now_ms: now },
    );
    let items = memory::recall(&data, &root, &Evidence::default(), now);
    assert_eq!(
        items.iter().find(|i| i.ask.starts_with("Speed up")).unwrap().outcome.as_deref(),
        Some("a follow-up reported a problem: Search index rebuild is still slow on big repos")
    );
}

#[test]
fn memory_keeps_the_latest_two_hundred_and_puts_eight_in_the_pack() {
    let dir = TempDir::new("memory-cap");
    let (data, root) = (dir.path(&["data"]), dir.path(&["repo"]));
    let now = js::now_ms();
    for i in 0..230 {
        memory::record(&data, &root, asked(&format!("Request number {i} about widget {i}"), now - (230 - i) * 60_000));
    }
    let text = std::fs::read_to_string(brain_file(&data, "memory", &root)).unwrap();
    let stored: serde_json::Value = serde_json::from_str(&text).unwrap();
    assert_eq!(stored["items"].as_array().unwrap().len(), memory::MAX_ITEMS);
    let items = memory::recall(&data, &root, &Evidence::default(), now);
    assert_eq!(items.len(), memory::IN_PACK);
    assert_eq!(items[0].ask, "Request number 229 about widget 229");
    // Saying the same thing again moves it to the top instead of repeating it.
    memory::record(&data, &root, asked("Request number 225 about widget 225", now));
    let items = memory::recall(&data, &root, &Evidence::default(), now);
    assert_eq!(items[0].ask, "Request number 225 about widget 225");
    assert_eq!(items.iter().filter(|i| i.ask == "Request number 225 about widget 225").count(), 1);
}

#[test]
fn memory_reaches_the_pack_only_when_switched_on() {
    let dir = TempDir::new("memory-switch");
    let repo = dir.path(&["r"]);
    write(&join(&[&repo, "README.md"]), "# R\n\nA thing.\n", None);
    git(&dir.0, &["init", "-q", "-b", "main", "r"]);
    commit(&repo, "first");
    let data = dir.path(&["data"]);
    memory::record(&data, &repo, asked("Add a dark mode toggle", js::now_ms()));
    let opts = |memory: bool| GatherOptions {
        cwd: Some(repo.clone()),
        home: Some(dir.0.clone()),
        env: Some(Default::default()),
        rich: Some(true),
        budget_ms: Some(3000),
        data_dir: Some(data.clone()),
        memory,
        ..Default::default()
    };
    let on = gather(opts(true));
    assert_eq!(on.memory.as_ref().map(|m| m[0].ask.as_str()), Some("Add a dark mode toggle"));
    assert!(on.brief.is_some());
    assert!(gather(opts(false)).memory.is_none());
}

// ── GitHub ───────────────────────────────────────────────────────────────────

#[test]
fn github_lists_every_open_pr_with_its_checks_and_the_default_branch_ci() {
    use super::github::{self, Client};
    use super::rich_tests::{Seen, github_override};
    let seen = std::sync::Arc::new(Seen::default());
    let gh = github_override(seen.clone());
    let client = Client::new(Some("t".into()), Some(gh.transport.clone()), Some(&gh.base));
    let snap = github::fetch_snapshot(&client, "acme/shop", Some("fix/session-refresh"));
    let prs: Vec<(i64, &str, bool, &str, u32, u32)> = snap
        .prs
        .iter()
        .map(|p| (p.number, p.branch.as_str(), p.draft, p.checks.state.as_str(), p.checks.passed, p.checks.pending))
        .collect();
    assert_eq!(
        prs,
        [(57, "feat/apple-pay", true, "failing", 0, 1), (42, "fix/session-refresh", false, "failing", 2, 1)]
    );
    assert_eq!(snap.prs[0].checks.failing[0].name, "test (ubuntu-latest)");
    assert_eq!(snap.prs[1].checks, snap.pr.as_ref().unwrap().checks, "the current PR's checks are reused");
    let main = snap.default_ci.as_ref().unwrap();
    assert_eq!((main.git_ref.as_str(), main.state.as_str(), main.passed), ("main", "passing", 2));
    let urls = seen.urls.lock().unwrap().clone();
    assert!(urls.iter().any(|u| u.ends_with("/pulls?state=open&sort=created&direction=desc&per_page=10")));
    assert!(urls.iter().all(|u| !u.contains("ramble")), "only the repo id goes to GitHub");

    // Without a token the list (and its 20 extra calls) is skipped.
    let anon = Client::new(None, Some(gh.transport.clone()), Some(&gh.base));
    assert!(github::fetch_snapshot(&anon, "acme/shop", Some("fix/session-refresh")).prs.is_empty());
}

#[test]
fn a_first_fetch_gives_the_gather_its_core_before_the_pr_list() {
    use super::github::{self, Settings};
    use super::rich_tests::{Seen, github_override};
    let gh = github_override(std::sync::Arc::new(Seen::default()));
    let inner = gh.transport.clone();
    // The open-PR list and its checks are slow; everything a gather needs is not.
    let slow: super::github::Transport = std::sync::Arc::new(move |r: &crate::net::Request| {
        if r.url.contains("sort=created") || r.url.contains(SHA_57_PREFIX) {
            std::thread::sleep(Duration::from_millis(600));
        }
        inner(r)
    });
    let base = "https://slow-list.test".to_string();
    let settings = Settings {
        home: TempDir::new("gh-slow").0.clone(),
        env: std::collections::HashMap::from([("GH_TOKEN".to_string(), "t".to_string())]),
        transport: Some(slow),
        base: Some(base),
        allow_cli: false,
    };
    let t = Instant::now();
    let first = github::snapshot("acme/shop", Some("fix/session-refresh"), &settings, t + Duration::from_millis(400))
        .expect("the core arrives inside the gather's wait");
    assert!(t.elapsed() < Duration::from_millis(400), "did not wait for the PR list: {:?}", t.elapsed());
    assert!(first.pr.is_some() && first.prs.is_empty());
    let until = Instant::now() + Duration::from_secs(5);
    let later = loop {
        let s = github::snapshot("acme/shop", Some("fix/session-refresh"), &settings, Instant::now()).unwrap();
        if !s.prs.is_empty() || Instant::now() > until {
            break s;
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    assert_eq!(later.prs.iter().map(|p| p.number).collect::<Vec<_>>(), [57, 42], "the list follows in the background");
    assert_eq!(later.default_ci.as_ref().map(|c| c.git_ref.as_str()), Some("main"));
}

const SHA_57_PREFIX: &str = "9a8b7c6d";

#[test]
fn github_stops_at_the_rate_limit_before_listing_prs() {
    use super::github::{self, Client};
    use crate::net::{Request, Response};
    let calls = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let c = calls.clone();
    let low = std::sync::Arc::new(move |_: &Request| {
        c.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        Ok(Response {
            status: 200,
            headers: vec![
                ("x-ratelimit-remaining".into(), "2".into()),
                ("x-ratelimit-reset".into(), "4102444800".into()),
            ],
            body: br#"{ "default_branch": "main" }"#.to_vec(),
        })
    });
    let client = Client::new(Some("t".into()), Some(low), Some("https://low-limit.test"));
    let snap = github::fetch_snapshot(&client, "acme/shop", Some("main"));
    assert_eq!(snap.default_branch.as_deref(), Some("main"));
    assert!(snap.prs.is_empty() && snap.default_ci.is_none());
    assert_eq!(calls.load(std::sync::atomic::Ordering::SeqCst), 1, "nothing after the limit ran low");
    assert!(github::open_pulls(&client, "acme/shop", None).is_empty());
    assert_eq!(calls.load(std::sync::atomic::Ordering::SeqCst), 1);
}

// ── Research ─────────────────────────────────────────────────────────────────

/// A small engine: a prompt constant, a renderer, a compiler that uses both, a test, and a tracked symlink to
/// a file outside the repo.
fn engine_repo(dir: &TempDir) -> String {
    let repo = dir.path(&["engine"]);
    let f = |p: &str, t: &str| write(&join(&[&repo, p]), t, None);
    f(
        "src/core/intent.rs",
        "use serde::Deserialize;\n\n/// The system prompt for the intent call.\n/// It fills a form.\npub const INTENT_SYSTEM: &str = r#\"You turn a ramble into a brief.\nFill every field.\n\"#;\n\npub fn intent_schema() -> String {\n    String::new()\n}\n",
    );
    f(
        "src/core/render.rs",
        "//! The deterministic renderer.\n//! Same brief, same text.\n\nuse crate::core::intent::INTENT_SYSTEM;\n\npub fn render_prompt(brief: &str) -> String {\n    let mut out = String::new();\n    out.push_str(brief);\n    out\n}\n\npub struct Section;\n",
    );
    f(
        "src/core/compile.rs",
        "use crate::core::intent::INTENT_SYSTEM;\nuse crate::core::render::render_prompt;\n\npub fn compile(ramble: &str) -> String {\n    // INTENT_SYSTEM is sent first\n    let system = INTENT_SYSTEM.to_string();\n    let brief = ask(&system, ramble);\n    render_prompt(&brief)\n}\n\nfn ask(s: &str, r: &str) -> String { format!(\"{s}{r}\") }\n",
    );
    f("tests/compile_test.rs", "#[test]\nfn renders() {\n    assert!(render_prompt(\"x\").len() > 0);\n}\n");
    let outside = dir.path(&["outside", "loot.rs"]);
    write(&outside, "pub fn leaky_helper() { let key = \"OUTSIDE-THE-REPO\"; }\n", None);
    std::os::unix::fs::symlink(&outside, join(&[&repo, "src/leak.rs"])).unwrap();
    git(&dir.0, &["init", "-q", "-b", "main", "engine"]);
    commit(&repo, "engine");
    repo
}

fn pack_for(repo: &str) -> ContextPack {
    ContextPack { repo: Some(RepoContext { root: repo.to_string(), ..Default::default() }), ..Default::default() }
}

fn warm(repo: &str) -> ContextPack {
    let pack = pack_for(repo);
    research::research(&pack, "warm up", Duration::from_millis(1));
    assert!(super::symbols::wait_built(repo, Duration::from_secs(10)));
    pack
}

#[test]
fn research_matches_names_the_way_people_say_them() {
    let dir = TempDir::new("research-spoken");
    let repo = engine_repo(&dir);
    let pack = warm(&repo);
    let hits = research::research(&pack, "the intent system prompt makes it fill a form", Duration::from_millis(500));
    let def = &hits[0];
    assert_eq!((def.path.as_str(), def.line, def.symbol.as_deref()), ("src/core/intent.rs", 5, Some("INTENT_SYSTEM")));
    assert_eq!(def.why, "defines INTENT_SYSTEM (you said \"intent system\")");
    assert_eq!(
        def.excerpt,
        "3: /// The system prompt for the intent call.\n4: /// It fills a form.\n5: pub const INTENT_SYSTEM: &str = r#\"You turn a ramble into a brief.\n6: Fill every field.\n7: \"#;"
    );
    let uses: Vec<(&str, u32, &str)> = hits[1..].iter().map(|h| (h.path.as_str(), h.line, h.why.as_str())).collect();
    assert_eq!(uses, [("src/core/compile.rs", 6, "uses INTENT_SYSTEM")], "imports and comments aren't uses");
    assert!(hits.iter().all(|h| h.symbol.as_deref() != Some("Form")));

    let hits = research::research(&pack, "and look at render dot rs", Duration::from_millis(500));
    assert_eq!((hits[0].path.as_str(), hits[0].line, hits[0].symbol.as_deref()), ("src/core/render.rs", 1, None));
    assert_eq!(hits[0].why, "the file you named; defines render_prompt, Section");
    assert_eq!(hits[0].excerpt, "1: //! The deterministic renderer.\n2: //! Same brief, same text.");

    for said in ["render underscore prompt", "the render prompt", "make render_prompt faster"] {
        let hits = research::research(&pack, said, Duration::from_millis(500));
        assert_eq!(hits[0].symbol.as_deref(), Some("render_prompt"), "{said}");
        let calls: Vec<&str> =
            hits.iter().filter(|h| h.why == "calls render_prompt").map(|h| h.path.as_str()).collect();
        assert_eq!(calls, ["src/core/compile.rs", "tests/compile_test.rs"], "{said}: non-test callers first");
    }
    let hits = research::research(&pack, "make the compile function shorter", Duration::from_millis(500));
    assert_eq!((hits[0].path.as_str(), hits[0].symbol.as_deref()), ("src/core/compile.rs", Some("compile")));
    assert!(research::research(&pack, "can you make it better", Duration::from_millis(500)).is_empty());
    assert!(hits.len() <= MAX_HITS && hits.iter().all(|h| h.excerpt.lines().count() <= MAX_EXCERPT_LINES));
}

#[test]
fn research_hears_names_said_as_several_words() {
    let dir = TempDir::new("research-phrases");
    let repo = dir.path(&["fiber"]);
    let f = |p: &str, t: &str| write(&join(&[&repo, p]), t, None);
    f(
        "src/WorkLoop.js",
        "export function scheduleUpdateOnFiber(root, fiber) {\n  return root;\n}\n\nexport function getRoot(x) {\n  return x;\n}\n\nexport function getRootHostContainer() {\n  return getRoot(1);\n}\n",
    );
    f(
        "src/BeginWork.js",
        "import {\n  scheduleUpdateOnFiber,\n  getRootHostContainer,\n} from './WorkLoop';\n\nfunction beginWork(current) {\n  scheduleUpdateOnFiber(current, null);\n  return getRootHostContainer();\n}\n",
    );
    git(&dir.0, &["init", "-q", "-b", "main", "fiber"]);
    commit(&repo, "fiber");
    let pack = warm(&repo);
    let said = "the reconciler's begin work is slow, and schedule update on fiber after get root host container";
    let hits = research::research(&pack, said, Duration::from_millis(500));
    let got: Vec<(&str, u32, &str)> = hits.iter().map(|h| (h.path.as_str(), h.line, h.why.as_str())).collect();
    assert_eq!(
        got,
        [
            ("src/WorkLoop.js", 1, "defines scheduleUpdateOnFiber (you said \"schedule update on fiber\")"),
            ("src/WorkLoop.js", 9, "defines getRootHostContainer (you said \"get root host container\")"),
            ("src/BeginWork.js", 6, "defines beginWork (you said \"begin work\")"),
            ("src/BeginWork.js", 7, "calls scheduleUpdateOnFiber"),
            ("src/BeginWork.js", 8, "calls getRootHostContainer"),
        ],
        "no getRoot (part of a longer name said), no import-list lines"
    );
}

#[test]
fn research_never_reads_outside_the_repo() {
    let dir = TempDir::new("research-outside");
    let repo = engine_repo(&dir);
    let pack = warm(&repo);
    let hits = research::research(&pack, "the leaky helper function in leak dot rs", Duration::from_millis(500));
    assert!(hits.iter().all(|h| h.path != "src/leak.rs" && !h.excerpt.contains("OUTSIDE-THE-REPO")), "{hits:#?}");
    let index = super::symbols::repo_index(
        &repo,
        &super::index::tracked_files(&repo, &super::repo::git_dirs(&repo).unwrap(), Duration::from_secs(1)),
        &[],
        Instant::now() + Duration::from_secs(1),
    )
    .unwrap();
    let leak = index.files.iter().find(|f| f.path == "src/leak.rs").unwrap();
    assert!(leak.symbols.is_empty(), "the symbol index doesn't follow it either");
    // No repo, no research.
    assert!(research::research(&ContextPack::default(), "the intent system", Duration::from_millis(100)).is_empty());
}

#[test]
fn research_respects_its_budget() {
    let dir = TempDir::new("research-budget");
    let repo = engine_repo(&dir);
    // Thousands of files that mention the name, so the call-site scan can't finish in a millisecond.
    for i in 0..3000 {
        write(
            &join(&[&repo, &format!("src/gen/m{i}.rs")]),
            format!(
                "pub fn f{i}() {{ let _ = crate::core::render::render_prompt(\"{i}\"); }}\n{}",
                "// pad\n".repeat(1500)
            ),
            None,
        );
    }
    commit(&repo, "many");
    let pack = warm(&repo);
    let said = "the render prompt function";
    // The whole scan, for scale: the budget has to cut it short, not merely happen to exceed it.
    let t = Instant::now();
    research::research(&pack, said, Duration::from_secs(60));
    let full = t.elapsed();
    for budget in [1, 10] {
        let t = Instant::now();
        let hits = research::research(&pack, said, Duration::from_millis(budget));
        let took = t.elapsed();
        // Checked between files, so it overruns a little; the slack covers slow shared CI runners.
        assert!(took < Duration::from_millis(budget + 60), "{budget} ms budget took {took:?}");
        assert!(took < full, "{budget} ms budget took {took:?}, no shorter than the full scan ({full:?})");
        assert!(hits.len() <= MAX_HITS);
    }
}

/// `cargo test --release -- --ignored bench_research --nocapture` with BENCH_REPO=<a big clone> (and
/// optionally BENCH_UTTERANCE): research's time on a warm index.
#[test]
#[ignore]
fn bench_research() {
    let repo = std::env::var("BENCH_REPO").unwrap_or_else(|_| this_repo());
    let said = std::env::var("BENCH_UTTERANCE")
        .unwrap_or_else(|_| "the intent system prompt in render dot rs, and make the gather function faster".into());
    let pack = warm(&repo);
    let files = super::index::tracked_files(&repo, &super::repo::git_dirs(&repo).unwrap(), Duration::from_secs(5))
        .entries
        .len();
    let mut times: Vec<f64> = (0..30)
        .map(|_| {
            let t = Instant::now();
            std::hint::black_box(research::research(&pack, &said, Duration::from_millis(150)));
            t.elapsed().as_secs_f64() * 1000.0
        })
        .collect();
    times.sort_by(f64::total_cmp);
    let hits = research::research(&pack, &said, Duration::from_millis(150));
    println!("{repo} ({files} files): p50 {:.1} ms, p95 {:.1} ms, {} hits", times[15], times[28], hits.len());
    for h in &hits {
        println!("{}:{} {}", h.path, h.line, h.why);
    }
    if std::env::var("BENCH_JSON").is_ok() {
        println!("{}", serde_json::to_string_pretty(&hits).unwrap());
    }
}

/// `cargo test -- --ignored print_brief --nocapture` (BENCH_REPO=<repo> for another): the brief as built.
#[test]
#[ignore]
fn print_brief() {
    let repo = std::env::var("BENCH_REPO").unwrap_or_else(|_| this_repo());
    let t = Instant::now();
    let built = brief::build(&repo);
    println!("{}\nbuilt in {:?}", serde_json::to_string_pretty(&built.brief).unwrap(), t.elapsed());
}

#[test]
fn gh_auth_token_is_found_off_the_path() {
    use super::github::{TokenSource, find_token, gh_paths};
    let home = TempDir::new("gh-path");
    let gh = home.path(&[".local", "bin", "gh"]);
    write(&gh, "#!/bin/sh\n[ \"$1 $2\" = \"auth token\" ] && echo gho_fromkeychain\n", None);
    std::fs::set_permissions(&gh, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    // launchd's PATH, no hosts.yml token (gh keeps it in the keychain): `gh auth token` by its path.
    let env = std::collections::HashMap::from([
        ("PATH".to_string(), "/usr/sbin:/sbin".to_string()),
        ("GH_CONFIG_DIR".to_string(), home.path(&["no-gh"])),
    ]);
    assert!(gh_paths(&home.0, &env).contains(&gh), "found by path, off launchd's PATH");
    // This machine may have its own gh; put the fake first so the answer is the fake's.
    let mut env = env;
    env.insert("PATH".to_string(), home.path(&[".local", "bin"]));
    let found = find_token(&home.0, &env, true);
    assert_eq!(found, Some(("gho_fromkeychain".to_string(), TokenSource::GhCli)));
    assert_eq!(find_token(&home.0, &env, false), None, "tests and the daemon's fakes never run gh");
}

#[test]
fn a_result_already_in_is_taken_after_the_deadline() {
    let (tx, rx) = std::sync::mpsc::channel();
    tx.send(Some(7)).unwrap();
    assert_eq!(super::exec::before(rx, Instant::now() - Duration::from_millis(5), None), Some(7));
    let (_tx, rx) = std::sync::mpsc::channel::<Option<i32>>();
    assert_eq!(super::exec::before(rx, Instant::now() - Duration::from_millis(5), None), None);
}
