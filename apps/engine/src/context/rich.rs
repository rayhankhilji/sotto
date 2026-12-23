//! Pack v2, "rich context": the project identified wherever the user speaks (terminal, editor, browser tab),
//! the code their ramble is about, GitHub's view of their branch, recent changes and the agent session, all
//! under one budget filled by priority. Gathered at key-down like v1; `focus` adds what needs the ramble at
//! compile time from caches the gather warmed.

use super::exec::{before, remaining, spawn};
use super::github::{self, Settings, Snapshot};
use super::index::{Touched, recent_touched, tracked_files};
use super::project::{self, Candidate};
use super::relevance::{self, Signals};
use super::repo::git_dirs;
use super::sessions::{SessionOptions, read_session};
use super::symbols::repo_index;
use super::text::{clip, redact_strict};
use super::tokens::{Query, query};
use super::{GatherOptions, gather_repo, home_dir};
use crate::contracts::{
    AgentKind, ChangeRef, CodeRef, ContextPack, GitHubContext, IssueDetail, IssueRef, ProjectPick, ProjectSource,
    RepoContext,
};
use crate::js;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub const VERSION: u32 = 2;
/// The whole pack, in characters of JSON. About 6k tokens: room for code and PR state on every compile.
pub const PACK_BUDGET: usize = 24_000;
const MAX_CHANGES: usize = 12;
const MAX_REFERENCED: usize = 4;
/// Compile-time pass budget when the caller gives none. Everything it reads is cached by the gather.
pub const FOCUS_BUDGET_MS: u64 = 150;
/// Research's own budget, after the rest of the pass.
pub const RESEARCH_BUDGET_MS: u64 = 150;

/// Test and daemon hooks for reaching GitHub.
#[derive(Clone)]
pub struct GitHubOverride {
    pub base: String,
    pub transport: github::Transport,
}

impl std::fmt::Debug for GitHubOverride {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("GitHubOverride").field("base", &self.base).finish()
    }
}

fn settings(home: &str, env: &HashMap<String, String>, over: Option<&GitHubOverride>) -> Settings {
    Settings {
        home: home.to_string(),
        env: env.clone(),
        transport: over.map(|o| o.transport.clone()),
        base: over.map(|o| o.base.clone()),
        allow_cli: over.is_none(),
    }
}

fn note(pack: &mut ContextPack, text: impl Into<String>) {
    let text = text.into();
    let notes = pack.notes.get_or_insert_with(Vec::new);
    if !notes.contains(&text) {
        notes.push(text);
    }
}

/// The project list, waited for only until `deadline` (the first scan of a big home can take longer; it is
/// cached for the next press).
fn candidates_before(home: &str, env: &HashMap<String, String>, deadline: Instant) -> Option<Arc<Vec<Candidate>>> {
    let (home, env) = (home.to_string(), env.clone());
    before(spawn(move || Some(project::candidates(&home, &env))), deadline, None)
}

/// Start the slow, cached work for a repo so the compile finds it ready: the file list, the symbol index
/// and recent commits.
fn warm_repo(root: &str, dirty: Vec<String>) {
    let root = root.to_string();
    std::thread::spawn(move || {
        if let Some(dirs) = git_dirs(&root) {
            let tracked = tracked_files(&root, &dirs, Duration::from_secs(5));
            repo_index(&root, &tracked, &dirty, Instant::now());
            recent_touched(&root, &dirs, Duration::from_secs(5));
        }
    });
}

pub fn gather(options: GatherOptions, deadline: Instant) -> ContextPack {
    let home = options.home.clone().unwrap_or_else(home_dir);
    let env = options.env.clone().unwrap_or_else(|| std::env::vars().collect());
    let mut pack =
        ContextPack { gathered_at: js::iso_time(js::now_ms()), version: Some(VERSION), ..Default::default() };
    pack.app = options.app.clone();
    if let Some(selection) = options.selection.as_deref().filter(|s| !js::trim(s).is_empty()) {
        pack.selection = Some(clip(&redact_strict(selection), super::text::budget::SELECTION));
    }
    pack.page = options.page.clone().filter(|p| p.url.is_some() || p.title.is_some() || p.repo.is_some());
    let utterance = options.utterance.clone().filter(|u| !js::trim(u).is_empty());
    let q = utterance.as_deref().map(|u| query(u, &[]));
    // Leave the last part of the budget for reading the repo once we know which it is.
    let identify_by = deadline.checked_sub(Duration::from_millis(100)).unwrap_or(deadline);

    let cwd_root = options.cwd.as_deref().and_then(|cwd| super::repo::find_root(cwd, &home));
    let pick: Option<ProjectPick> = if let Some(root) = &cwd_root {
        Some(project::from_cwd(root))
    } else if options.project.is_some() || options.window_title.is_some() || pack.page.is_some() {
        match candidates_before(&home, &env, identify_by) {
            None => {
                note(&mut pack, "No repo context yet: still finding your recent projects.");
                None
            }
            Some(list) => {
                if let Some(choice) = options.project.as_deref() {
                    project::from_user(choice, &home, &list)
                } else if let Some(title) = options.window_title.as_deref() {
                    project::from_editor(title, &home, &list)
                } else {
                    let page = pack.page.clone().unwrap_or_default();
                    project::from_browser(&page, utterance.as_deref(), q.as_ref(), &list, js::now_ms() as f64)
                }
            }
        }
    } else {
        None
    };
    if pick.is_none() && cwd_root.is_none() && pack.notes.is_none() {
        if options.window_title.is_some() && options.project.is_none() {
            note(&mut pack, "No repo context: couldn't match this window to a project.");
        } else if pack.page.is_some() && options.project.is_none() {
            note(&mut pack, "No repo context: couldn't tell which project this tab is about.");
        } else if options.project.is_some() {
            note(&mut pack, "No repo context: couldn't find the project you chose.");
        }
    }
    let root = pick.as_ref().filter(|p| p.used).and_then(|p| p.root.clone());
    let known = options.harness.clone().filter(|h| !h.is_empty()).or_else(|| {
        options.app.as_ref().and_then(|a| a.agent).filter(|a| *a != AgentKind::Other).map(|a| a.as_str().into())
    });
    let early = known.clone().map(|h| detect_model(h, root.clone(), &options, &home, &env));
    apply_pick(&mut pack, pick, &options, &home, &env, deadline);
    // Without a harness from the app, the session's agent says which harness's model to read.
    let model = early.or_else(|| {
        let agent = pack.session.as_ref().map(|s| s.agent).filter(|a| *a != AgentKind::Other)?;
        Some(detect_model(agent.as_str().into(), root.clone(), &options, &home, &env))
    });
    // Past the deadline it's left out; compile reads it again for the request's target.
    if let Some(rx) = model {
        pack.model = before(rx, deadline, None);
    }
    if let Some(u) = utterance {
        let focus_options = FocusOptions {
            home: Some(home.clone()),
            env: Some(env.clone()),
            read_github: options.read_github,
            read_sessions: options.read_sessions,
            budget_ms: Some(remaining(deadline).as_millis() as u64),
            github: options.github.clone(),
            extra_terms: Vec::new(),
            data_dir: options.data_dir.clone(),
            memory: options.memory,
        };
        pack = focus(pack, &u, &focus_options);
    } else {
        fit(&mut pack, PACK_BUDGET);
    }
    pack
}

/// The model the harness runs for this project, read in the background (see `model`).
fn detect_model(
    harness: String,
    root: Option<String>,
    options: &GatherOptions,
    home: &str,
    env: &HashMap<String, String>,
) -> std::sync::mpsc::Receiver<Option<crate::contracts::ModelPick>> {
    let (home, env, read_sessions) = (home.to_string(), env.clone(), options.read_sessions);
    spawn(move || {
        let mut with_home = env.clone();
        with_home.entry("HOME".into()).or_insert_with(|| home.clone());
        let state = super::model::statusline_dir(&with_home);
        super::model::detect(&super::model::DetectOptions {
            harness: &harness,
            root: root.as_deref(),
            home: &home,
            env: &env,
            now_ms: js::now_ms() as f64,
            read_sessions,
            statusline_dir: Some(&state),
        })
    })
}

/// Record the pick and, when it is used, read its repo, session and GitHub state.
fn apply_pick(
    pack: &mut ContextPack,
    pick: Option<ProjectPick>,
    options: &GatherOptions,
    home: &str,
    env: &HashMap<String, String>,
    deadline: Instant,
) {
    let Some(pick) = pick else { return };
    if !pick.used {
        note(
            pack,
            format!(
                "No repo context: not sure which project this is about (best guess {}, {}%).",
                pick.name,
                (pick.confidence * 100.0).round()
            ),
        );
        pack.project = Some(pick);
        return;
    }
    let root = pick.root.clone();
    // The brief is cached; a repo's first ever gather builds it alongside everything else.
    let brief = root.clone().map(|root| {
        let data_dir = options.data_dir.clone();
        spawn(move || super::brief::brief(&root, data_dir.as_deref(), deadline))
    });
    let session = root.as_ref().filter(|_| options.read_sessions).map(|root| {
        let (root, home, env) = (root.clone(), home.to_string(), env.clone());
        // A browser tab isn't the agent the session belongs to: look for either agent's session.
        let agent =
            if pick.source == ProjectSource::Browser { None } else { options.app.as_ref().and_then(|a| a.agent) };
        spawn(move || {
            read_session(&SessionOptions {
                root: &root,
                home: &home,
                agent,
                env: &env,
                now_ms: js::now_ms() as f64,
                rich: true,
            })
        })
    });
    let branch_hint = root.as_deref().and_then(git_dirs).and_then(|d| super::repo::read_branch(&d));
    let github_repo = pick.github.clone();
    let snapshot = github_repo.clone().filter(|_| options.read_github).map(|repo| {
        let s = settings(home, env, options.github.as_ref());
        let branch = branch_hint.clone();
        spawn(move || github::snapshot(&repo, branch.as_deref(), &s, deadline))
    });
    if let Some(root) = &root {
        let mut repo = gather_repo(root, deadline);
        redact_repo(&mut repo);
        warm_repo(root, repo.dirty.clone());
        pack.repo = Some(repo);
    }
    if let Some(rx) = session {
        pack.session = before(rx, deadline, None);
    }
    if let Some(rx) = snapshot {
        match rx.recv().ok().flatten() {
            Some(snap) => apply_snapshot(pack, &snap, github_repo.as_deref().unwrap_or(""), &Query::default(), None),
            None => note(pack, "GitHub: still loading; it will be in the next prompt."),
        }
    }
    pack.brief = brief.and_then(|rx| before(rx, deadline, None));
    if let (Some(root), Some(dir), true) = (&root, &options.data_dir, options.memory) {
        let gh = pack.github.as_ref();
        let evidence = super::memory::Evidence {
            commits: pack.repo.as_ref().map_or(&[], |r| &r.recent_commits),
            prs: gh.map_or(&[], |g| &g.prs),
            referenced: gh.map_or(&[], |g| &g.referenced),
            session: pack.session.as_ref(),
        };
        pack.memory = Some(super::memory::recall(dir, root, &evidence, js::now_ms())).filter(|m| !m.is_empty());
    }
    pack.project = Some(pick);
}

fn redact_repo(repo: &mut RepoContext) {
    repo.readme = repo.readme.as_deref().map(redact_strict);
    if let Some(instructions) = &mut repo.agent_instructions {
        for v in instructions.values_mut() {
            *v = redact_strict(v);
        }
    }
    for c in &mut repo.recent_commits {
        c.subject = redact_strict(&c.subject);
    }
}

/// GitHub's state into the pack: the PR, CI, the referenced issues, and the v1 `issues` list.
fn apply_snapshot(
    pack: &mut ContextPack,
    snap: &Snapshot,
    repo: &str,
    q: &Query,
    referenced: Option<Vec<IssueDetail>>,
) {
    if let Some(n) = &snap.note {
        note(pack, n.clone());
    }
    if snap.default_branch.is_none() {
        return;
    }
    let mut gh = GitHubContext {
        repo: repo.to_string(),
        default_branch: snap.default_branch.clone(),
        pr: snap.pr.clone(),
        ci: snap.ci.clone(),
        referenced: referenced.unwrap_or_else(|| match_titles(&snap.open, q, snap.pr.as_ref().map(|p| p.number))),
        prs: snap.prs.clone(),
        default_branch_ci: snap.default_ci.clone(),
        fetched_at: js::iso_time(snap.fetched_at),
    };
    gh.referenced.truncate(MAX_REFERENCED);
    pack.issues = Some(
        snap.open
            .iter()
            .take(super::text::budget::ISSUES)
            .map(|i| IssueRef { kind: i.kind, number: i.number, title: i.title.clone(), url: i.url.clone() })
            .collect(),
    )
    .filter(|v: &Vec<IssueRef>| !v.is_empty());
    pack.github = Some(gh);
}

/// Open issues and PRs whose titles share enough of the ramble's words.
fn match_titles(open: &[IssueDetail], q: &Query, skip: Option<i64>) -> Vec<IssueDetail> {
    let spoken: HashSet<&str> = q.terms.iter().filter(|t| t.weight >= 1.0).map(|t| t.stem.as_str()).collect();
    if spoken.is_empty() {
        return Vec::new();
    }
    let mut scored: Vec<(usize, &IssueDetail)> = open
        .iter()
        .filter(|i| Some(i.number) != skip)
        .filter_map(|i| {
            let title: HashSet<String> = super::tokens::query(&i.title, &[])
                .terms
                .into_iter()
                .filter(|t| t.weight >= 1.0)
                .map(|t| t.stem)
                .collect();
            let hits = title.iter().filter(|t| spoken.contains(t.as_str())).count();
            // Two shared words, or most of a short title.
            (hits >= 2 || (hits >= 1 && title.len() <= 2 && hits * 2 >= title.len())).then_some((hits, i))
        })
        .collect();
    scored.sort_by(|a, b| b.0.cmp(&a.0).then(b.1.number.cmp(&a.1.number)));
    scored.into_iter().take(2).map(|(_, i)| i.clone()).collect()
}

#[derive(Clone, Debug, Default)]
pub struct FocusOptions {
    pub home: Option<String>,
    pub env: Option<HashMap<String, String>>,
    pub read_github: bool,
    pub read_sessions: bool,
    /// Default `FOCUS_BUDGET_MS`.
    pub budget_ms: Option<u64>,
    pub github: Option<GitHubOverride>,
    /// Words from lexicon terms the ramble matched ("snap to the beat" → "quantize").
    pub extra_terms: Vec<String>,
    /// As in `GatherOptions`: where the brief's cache and the memory live, and whether memory is on.
    pub data_dir: Option<String>,
    pub memory: bool,
}

/// The compile-time pass: settle a browser tab's project with the ramble, rank the code it is about, match
/// issues it names, and fit the pack to the budget. A v1 pack comes back unchanged.
pub fn focus(mut pack: ContextPack, utterance: &str, options: &FocusOptions) -> ContextPack {
    if pack.version != Some(VERSION) {
        return pack;
    }
    let deadline = Instant::now() + Duration::from_millis(options.budget_ms.unwrap_or(FOCUS_BUDGET_MS));
    let home = options.home.clone().unwrap_or_else(home_dir);
    let env = options.env.clone().unwrap_or_else(|| std::env::vars().collect());
    let q = query(utterance, &options.extra_terms);

    // A tab we weren't sure about: the ramble may name the project.
    let unsure = pack.project.as_ref().is_none_or(|p| !p.used && p.source == ProjectSource::Browser);
    if unsure
        && pack.repo.is_none()
        && let Some(page) = pack.page.clone()
        && let Some(list) = candidates_before(&home, &env, deadline)
    {
        let pick = project::from_browser(&page, Some(utterance), Some(&q), &list, js::now_ms() as f64);
        if pick.as_ref().is_some_and(|p| p.used) {
            pack.notes = None;
            let gather_options = GatherOptions {
                read_github: options.read_github,
                read_sessions: options.read_sessions,
                app: pack.app.clone(),
                github: options.github.clone(),
                data_dir: options.data_dir.clone(),
                memory: options.memory,
                ..Default::default()
            };
            apply_pick(&mut pack, pick, &gather_options, &home, &env, deadline);
        } else if let Some(p) = pick {
            pack.project = Some(p);
        }
    }

    let github_repo = pack.project.as_ref().filter(|p| p.used).and_then(|p| p.github.clone());
    let snap = github_repo.as_deref().filter(|_| options.read_github).and_then(|repo| {
        let branch = pack.repo.as_ref().and_then(|r| r.branch.clone());
        github::snapshot(repo, branch.as_deref(), &settings(&home, &env, options.github.as_ref()), deadline)
    });
    if let (Some(snap), Some(repo)) = (&snap, &github_repo) {
        let mut referenced = match_titles(&snap.open, &q, snap.pr.as_ref().map(|p| p.number));
        for n in q.numbers.iter().rev() {
            referenced.retain(|i| i.number != *n);
            let found = snap.open.iter().find(|i| i.number == *n).cloned().or_else(|| {
                let s = settings(&home, &env, options.github.as_ref());
                github::issue(repo, *n, &s, deadline)
            });
            if let Some(i) = found {
                referenced.insert(0, i);
            }
        }
        pack.github = None;
        apply_snapshot(&mut pack, snap, repo, &q, Some(referenced));
    }

    if let Some(root) = pack.repo.as_ref().map(|r| r.root.clone())
        && let Some(dirs) = git_dirs(&root)
    {
        let dirty = pack.repo.as_ref().map(|r| r.dirty.clone()).unwrap_or_default();
        let tracked = tracked_files(&root, &dirs, remaining(deadline));
        let index =
            repo_index(&root, &tracked, &dirty, deadline.checked_sub(Duration::from_millis(30)).unwrap_or(deadline));
        let touched: Arc<Vec<Touched>> = before(
            {
                let (root, dirs) = (root.clone(), dirs.clone());
                spawn(move || recent_touched(&root, &dirs, Duration::from_secs(2)))
            },
            deadline,
            Arc::new(Vec::new()),
        );
        let pr = pack.github.as_ref().and_then(|g| g.pr.as_ref());
        let checks = pr.map(|p| &p.checks).or(pack.github.as_ref().and_then(|g| g.ci.as_ref()));
        let failing: Vec<(String, Option<u32>, String)> = checks
            .into_iter()
            .flat_map(|c| &c.failing)
            .flat_map(|f| {
                f.annotations
                    .iter()
                    .filter_map(|a| github::annotation_location(a).map(|(p, l)| (p, l, f.name.clone())))
                    .collect::<Vec<_>>()
            })
            .collect();
        let pr_files: Vec<String> = pr.map(|p| p.files.clone()).unwrap_or_default();
        let signals = Signals { dirty: &dirty, touched: &touched, pr_files: &pr_files, failing: &failing };
        let code = match &index {
            _ if q.is_empty() && failing.is_empty() => Vec::new(),
            Some(index) => relevance::rank(&root, index, &q, &signals),
            None => {
                note(&mut pack, "No code search this time: the repo's files are still being indexed.");
                Vec::new()
            }
        };
        pack.code = Some(code).filter(|c: &Vec<CodeRef>| !c.is_empty());
        let mut changes: Vec<ChangeRef> = dirty.iter().map(|p| ChangeRef { path: p.clone(), commit: None }).collect();
        for t in touched.iter() {
            if changes.len() >= MAX_CHANGES {
                break;
            }
            if !changes.iter().any(|c| c.path == t.path) {
                changes.push(ChangeRef { path: t.path.clone(), commit: Some(t.commit.clone()) });
            }
        }
        changes.truncate(MAX_CHANGES);
        pack.changes = Some(changes).filter(|c: &Vec<ChangeRef>| !c.is_empty());
        if index.as_ref().is_some_and(|i| !i.has_symbols) && pack.code.is_some() {
            note(&mut pack, "Code search used file names only; the symbol index is still building.");
        }
    }
    fit(&mut pack, PACK_BUDGET);
    // Definitions and call sites of what was named; bounded on its own (`research::RESEARCH_CHARS`).
    let hits = super::research::research(&pack, utterance, Duration::from_millis(RESEARCH_BUDGET_MS));
    pack.research = Some(hits).filter(|h| !h.is_empty());
    pack
}

// ── Budget ───────────────────────────────────────────────────────────────────

fn cost<T: serde::Serialize>(v: &T) -> usize {
    serde_json::to_string(v).map_or(0, |s| s.len())
}

/// Fill the pack by priority within `budget` characters of JSON: explicit references, then the rest of
/// the relevant code, PR and CI state, recent changes, session turns, and last the README, tree and agent
/// instructions. Each tier is trimmed step by step until it fits what the tiers above it left.
/// The project brain's fields are capped on their own and not counted here: `brief` (`brief::BRIEF_BUDGET`),
/// `memory` (`memory::IN_PACK` one-line items) and `research` (`research::RESEARCH_CHARS`).
pub fn fit(pack: &mut ContextPack, budget: usize) {
    // Always kept: small and what everything else hangs off.
    let fixed = cost(&pack.app)
        + cost(&pack.project)
        + cost(&pack.page)
        + cost(&pack.notes)
        + cost(&pack.selection)
        + pack.repo.as_ref().map_or(0, |r| {
            cost(&r.root) + cost(&r.name) + cost(&r.remote) + cost(&r.branch) + cost(&r.stack) + cost(&r.dirty)
        });
    let mut left = budget.saturating_sub(fixed);

    // 1–2. Code: explicit references first (they sort first), then the rest.
    let mut referenced: Vec<IssueDetail> =
        pack.github.as_mut().map(|g| std::mem::take(&mut g.referenced)).unwrap_or_default();
    left = left.saturating_sub(shrink(&mut referenced, left, |v| {
        v.pop();
    }));
    let mut code = pack.code.take().unwrap_or_default();
    left = left.saturating_sub(shrink(&mut code, left, |v| {
        // Drop a quoted line from the last file that has more than one, else the last file.
        if let Some(r) = v.iter_mut().rev().find(|r| r.lines.len() > 1) {
            r.lines.pop();
        } else {
            v.pop();
        }
    }));
    pack.code = Some(code).filter(|c| !c.is_empty());
    if let Some(g) = pack.github.as_mut() {
        g.referenced = referenced;
    }

    // 3. PR and CI.
    let mut gh = pack.github.take();
    left = left.saturating_sub(shrink(&mut gh, left, |g| {
        let Some(gh) = g else { return };
        // The open-PR list and the default branch's CI go first: the current branch's PR matters more.
        if let Some(p) = gh.prs.iter_mut().find(|p| !p.checks.failing.is_empty()) {
            p.checks.failing.clear();
            return;
        }
        if gh.prs.len() > 5 {
            gh.prs.truncate(5);
            return;
        }
        // Same as `ci` (no PR on the default branch): `ci.ref` already says it's the default branch.
        if gh.default_branch_ci.is_some() && gh.default_branch_ci == gh.ci {
            gh.default_branch_ci = None;
            return;
        }
        if gh.prs.pop().is_some() {
            return;
        }
        if gh.default_branch_ci.take().is_some() {
            return;
        }
        if let Some(pr) = gh.pr.as_mut() {
            if pr.files.len() > 10 {
                pr.files.truncate(10);
                return;
            }
            if pr.comments.len() > 3 {
                pr.comments.truncate(3);
                return;
            }
            if pr.summary.take().is_some() {
                return;
            }
            if let Some(f) = pr.checks.failing.iter_mut().find(|f| f.annotations.len() > 1) {
                f.annotations.truncate(1);
                return;
            }
            if !pr.files.is_empty() {
                pr.files.clear();
                return;
            }
        }
        if gh.ci.take().is_some() {
            return;
        }
        *g = None;
    }));
    pack.github = gh;

    // 4. Recent changes.
    let mut changes = pack.changes.take().unwrap_or_default();
    left = left.saturating_sub(shrink(&mut changes, left, |v| {
        v.pop();
    }));
    pack.changes = Some(changes).filter(|c| !c.is_empty());

    // 5. Session turns, oldest dropped first.
    let mut session = pack.session.take();
    left = left.saturating_sub(shrink(&mut session, left, |s| match s {
        Some(sess) if sess.recent_turns.len() > 1 => {
            sess.recent_turns.remove(0);
        }
        _ => *s = None,
    }));
    pack.session = session;

    // 6. Issues list, commits, README, tree, agent instructions.
    let mut issues = pack.issues.take();
    left = left.saturating_sub(shrink(&mut issues, left, |v| match v {
        Some(list) if list.len() > 1 => {
            list.pop();
        }
        _ => *v = None,
    }));
    pack.issues = issues;
    if let Some(repo) = pack.repo.as_mut() {
        let mut low = (
            std::mem::take(&mut repo.recent_commits),
            repo.readme.take(),
            std::mem::take(&mut repo.tree),
            repo.agent_instructions.take(),
        );
        shrink(&mut low, left, |(commits, readme, tree, instructions)| {
            if let Some(map) = instructions.as_mut().filter(|m| !m.is_empty()) {
                map.pop();
                if map.is_empty() {
                    *instructions = None;
                }
            } else if readme.as_ref().is_some_and(|r| r.len() > 300) {
                *readme = readme.as_deref().map(|r| clip(r, r.chars().count() / 2));
            } else if tree.len() > 10 {
                tree.truncate(tree.len() / 2);
            } else if commits.len() > 3 {
                commits.truncate(3);
            } else if readme.take().is_none() {
                tree.clear();
                commits.clear();
            }
        });
        (repo.recent_commits, repo.readme, repo.tree, repo.agent_instructions) = low;
    }
}

/// Apply `step` until `value` costs at most `left` (or stops shrinking). Returns its final cost.
fn shrink<T: serde::Serialize>(value: &mut T, left: usize, step: impl Fn(&mut T)) -> usize {
    let mut c = cost(value);
    while c > left {
        step(value);
        let next = cost(value);
        if next >= c {
            break;
        }
        c = next;
    }
    c.min(left)
}
