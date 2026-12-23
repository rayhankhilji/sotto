//! Where the project is, read from the context pack rather than guessed: `greenfield` (no code yet), `early` (a
//! scaffold or a few files, little history) or `established` (enough code, history or checks that the work is
//! extending it). The writer gets it as a plain line and shapes a kickoff from it: a greenfield kickoff plans and
//! decides the stack, an established one extends the systems that are there by real path and reuses the gates.
//!
//! The inputs are what the gatherer reports: the trimmed tree (top-level entries, directories with file counts:
//! "src/ (42 files)"), recent commits (capped at `context::text::budget::COMMITS`, 8), manifests, tests, CI and the
//! project brief's gates. Thresholds, with the reason for each:
//! - greenfield: no repo, or no code file at all. Nothing to extend, so the stack and layout are open.
//! - established: 25+ code files (more than any scaffold generator writes); or a full page of history (8+ commits)
//!   over 3+ code files (people have built on it); or tests plus CI or brief gates over 3+ code files (it has
//!   checks to keep green).
//! - early: anything in between, typically a fresh scaffold (`npm create vite`: ~6 code files, 1 commit). Its stack
//!   is decided by what is there; its gates may not exist yet.

use crate::contracts::ContextPack;
use crate::js_re;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stage {
    Greenfield,
    Early,
    Established,
}

impl Stage {
    pub fn as_str(self) -> &'static str {
        match self {
            Stage::Greenfield => "greenfield",
            Stage::Early => "early",
            Stage::Established => "established",
        }
    }
}

/// What the stage was read from, for the writer's line and for tests.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StageRead {
    pub stage: Stage,
    pub code_files: usize,
    pub commits: usize,
    pub manifests: Vec<String>,
    pub tests: bool,
    pub ci: bool,
    pub gates: usize,
}

const CODE_EXT: &str = r"tsx?|jsx?|mjs|cjs|vue|svelte|astro|py|rs|go|rb|php|java|kt|kts|swift|m|mm|c|cc|cpp|h|hpp|cs|gd|gdscript|lua|dart|ex|exs|scala|clj|zig|sql|glsl|wgsl|hlsl|frag|vert|shader|ipynb|r|jl|sh";

/// Directories whose files are not code: docs, assets, editor and CI settings.
const NOT_CODE_DIRS: [&str; 14] = [
    "docs", "doc", "assets", "public", "static", "images", "img", "media", "design", "research", ".github", ".vscode",
    ".idea", "fixtures",
];

const MANIFESTS: [&str; 18] = [
    "package.json",
    "cargo.toml",
    "pyproject.toml",
    "requirements.txt",
    "setup.py",
    "go.mod",
    "gemfile",
    "package.swift",
    "project.godot",
    "build.gradle",
    "build.gradle.kts",
    "pom.xml",
    "composer.json",
    "mix.exs",
    "deno.json",
    "pubspec.yaml",
    "cmakelists.txt",
    "manifest.json",
];

fn file_name(entry: &str) -> &str {
    entry.trim_end_matches('/').rsplit('/').next().unwrap_or(entry)
}

/// Read the stage from the pack. None when there is no repo and none was expected (see `stage_line`).
pub fn read_stage(context: &ContextPack) -> StageRead {
    let Some(repo) = &context.repo else {
        return StageRead {
            stage: Stage::Greenfield,
            code_files: 0,
            commits: 0,
            manifests: Vec::new(),
            tests: false,
            ci: false,
            gates: 0,
        };
    };
    let counted = js_re!(r"^(.+?)/\s*\((\d+)\+? files?\)$");
    let code = crate::js::re(&format!(r"(?i)\.(?:{CODE_EXT})$"));
    let test_like =
        js_re!(r"(?i)(^|/)(tests?|__tests__|spec|specs|e2e|\w+Tests)(/|$)|[._-](test|spec)\.\w+$|_test\.\w+$");
    let mut code_files = 0usize;
    let mut manifests: Vec<String> = Vec::new();
    let mut tests = false;
    let mut ci = false;
    for entry in &repo.tree {
        let entry = entry.trim();
        if let Some(c) = counted.captures(entry) {
            let dir = c[1].trim_matches('/');
            let n: usize = c[2].parse().unwrap_or(0);
            let top = dir.split('/').next().unwrap_or(dir).to_lowercase();
            if test_like.is_match(dir) {
                tests = true;
            }
            if top == ".github" || top == ".circleci" || top == ".buildkite" {
                ci = true;
            }
            if !NOT_CODE_DIRS.contains(&top.as_str()) {
                code_files += n;
            }
            continue;
        }
        let name = file_name(entry).to_lowercase();
        let top = entry.split('/').next().unwrap_or("").to_lowercase();
        if entry.starts_with(".github/") || name == ".gitlab-ci.yml" || entry.starts_with(".circleci") {
            ci = true;
        }
        if test_like.is_match(entry) {
            tests = true;
        }
        if MANIFESTS.contains(&name.as_str()) || name.ends_with(".xcodeproj") || name.ends_with(".csproj") {
            manifests.push(file_name(entry).to_string());
        }
        if code.is_match(entry) && !NOT_CODE_DIRS.contains(&top.as_str()) {
            code_files += 1;
        }
    }
    let gates = context.brief.as_ref().map_or(0, |b| b.gates.len());
    if gates > 0
        && context.brief.as_ref().is_some_and(|b| {
            b.gates.iter().any(|g| test_like.is_match(&g.command) || js_re!(r"(?i)\btest\b").is_match(&g.command))
        })
    {
        tests = true;
    }
    let commits = repo.recent_commits.len();
    let stage = if code_files == 0 {
        Stage::Greenfield
    } else if code_files >= 25 || (commits >= 8 && code_files >= 3) || (tests && (ci || gates > 0) && code_files >= 3) {
        Stage::Established
    } else {
        Stage::Early
    };
    StageRead { stage, code_files, commits, manifests, tests, ci, gates }
}

/// The line the writer gets, or None for targets that don't work in a project (a chat tab, an app builder).
pub fn stage_line(context: &ContextPack, works_in_project: bool) -> Option<String> {
    if !works_in_project {
        return None;
    }
    let r = read_stage(context);
    let what = match (&context.repo, r.stage) {
        (None, _) => "no repository in the folder the tool works in: nothing is built yet".to_string(),
        (Some(_), Stage::Greenfield) => {
            let m = if r.manifests.is_empty() {
                String::new()
            } else {
                format!(" (only {}, which may fix the stack)", r.manifests.join(", "))
            };
            format!("a repository with no code yet{m}")
        }
        (Some(_), stage) => {
            let mut parts = vec![format!("{} code files", r.code_files)];
            parts.push(if r.commits >= 8 { "8+ recent commits".into() } else { format!("{} commits", r.commits) });
            if !r.manifests.is_empty() {
                parts.push(format!("manifests: {}", r.manifests.join(", ")));
            }
            parts.push(if r.tests { "tests".into() } else { "no tests".into() });
            parts.push(if r.ci || r.gates > 0 { "CI or gates".into() } else { "no CI".into() });
            let lead = if stage == Stage::Early { "a scaffold or early code" } else { "an existing codebase" };
            format!("{lead} ({})", parts.join(", "))
        }
    };
    Some(format!("{}: {what}", r.stage.as_str()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::{CommitRef, Gate, ProjectBrief, RepoContext};

    fn pack(tree: &[&str], commits: usize) -> ContextPack {
        ContextPack {
            repo: Some(RepoContext {
                root: "/x".into(),
                name: "x".into(),
                tree: tree.iter().map(|s| s.to_string()).collect(),
                recent_commits: (0..commits)
                    .map(|i| CommitRef { sha: format!("{i}"), subject: "c".into(), date: String::new() })
                    .collect(),
                ..Default::default()
            }),
            ..Default::default()
        }
    }

    #[test]
    fn no_repo_or_no_code_is_greenfield() {
        assert_eq!(read_stage(&ContextPack::default()).stage, Stage::Greenfield);
        assert_eq!(read_stage(&pack(&[], 0)).stage, Stage::Greenfield);
        assert_eq!(read_stage(&pack(&["README.md", "LICENSE", ".gitignore"], 1)).stage, Stage::Greenfield);
        // A manifest alone is still no code; the line says it may fix the stack.
        let p = pack(&["README.md", "package.json"], 1);
        assert_eq!(read_stage(&p).stage, Stage::Greenfield);
        assert!(stage_line(&p, true).unwrap().contains("only package.json"));
        // Docs and assets are not code.
        assert_eq!(
            read_stage(&pack(&["docs/ (12 files)", "assets/ (40 files)", "README.md"], 3)).stage,
            Stage::Greenfield
        );
    }

    #[test]
    fn a_fresh_scaffold_is_early() {
        let vite = pack(
            &["index.html", "package.json", "public/ (1 file)", "src/ (4 files)", "tsconfig.json", "vite.config.ts"],
            1,
        );
        let r = read_stage(&vite);
        assert_eq!((r.stage, r.code_files), (Stage::Early, 5));
        assert_eq!(r.manifests, vec!["package.json"]);
        // Listed paths count one each.
        assert_eq!(read_stage(&pack(&["main.py", "util.py"], 2)).stage, Stage::Early);
    }

    #[test]
    fn code_history_or_checks_make_it_established() {
        assert_eq!(read_stage(&pack(&["src/ (42 files)", "package.json"], 2)).stage, Stage::Established);
        assert_eq!(read_stage(&pack(&["src/ (2000+ files)"], 0)).stage, Stage::Established);
        assert_eq!(read_stage(&pack(&["src/a.ts", "src/b.ts", "src/c.ts"], 8)).stage, Stage::Established);
        assert_eq!(read_stage(&pack(&["src/a.ts", "src/b.ts", "src/c.ts"], 7)).stage, Stage::Early);
        let checked = pack(&["src/ (6 files)", "tests/ (3 files)", ".github/ (2 files)", "package.json"], 2);
        let r = read_stage(&checked);
        assert!(r.tests && r.ci);
        assert_eq!(r.stage, Stage::Established);
        // Brief gates count as checks.
        let mut gated = pack(&["src/ (5 files)", "src/app.test.ts"], 1);
        gated.brief = Some(ProjectBrief {
            gates: vec![Gate { name: "test".into(), command: "bun test".into(), cwd: None }],
            ..Default::default()
        });
        assert_eq!(read_stage(&gated).stage, Stage::Established);
    }

    #[test]
    fn the_line_is_only_for_tools_that_work_in_a_project() {
        assert_eq!(stage_line(&ContextPack::default(), false), None);
        assert!(stage_line(&ContextPack::default(), true).unwrap().starts_with("greenfield: no repository"));
        let line = stage_line(&pack(&["src/ (42 files)", "package.json", "tests/ (9 files)"], 8), true).unwrap();
        assert_eq!(
            line,
            "established: an existing codebase (51 code files, 8+ recent commits, manifests: package.json, tests, no CI)"
        );
    }
}
