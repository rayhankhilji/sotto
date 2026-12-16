//! packages/context/test, ported: synthetic repos, transcripts and rollouts in throwaway directories.

use super::fs::join;
use super::sessions::encode_claude_project;
use super::stack::detect_stack;
use super::text::budget;
use super::{GatherOptions, gather, names::project_names};
use crate::contracts::{AgentKind, AppContext, ContextPack, Role, SessionTurn};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::time::{Duration, Instant, SystemTime};

pub struct TempDir(pub String);

impl TempDir {
    pub fn new(prefix: &str) -> Self {
        static COUNTER: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let n = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let base = std::env::temp_dir().canonicalize().unwrap();
        let path = base.join(format!("sotto-{prefix}-{}-{n}", std::process::id()));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).unwrap();
        TempDir(path.to_string_lossy().into_owned())
    }
    pub fn path(&self, parts: &[&str]) -> String {
        let mut all = vec![self.0.as_str()];
        all.extend(parts);
        join(&all)
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

pub fn write(path: &str, content: impl AsRef<[u8]>, mtime: Option<SystemTime>) {
    std::fs::create_dir_all(super::fs::dirname(path)).unwrap();
    std::fs::write(path, content).unwrap();
    if let Some(t) = mtime {
        std::fs::File::options().write(true).open(path).unwrap().set_modified(t).unwrap();
    }
}

pub fn git(cwd: &str, args: &[&str]) {
    let out = std::process::Command::new("git")
        .args(args)
        .current_dir(cwd)
        .env("GIT_AUTHOR_NAME", "Test")
        .env("GIT_AUTHOR_EMAIL", "test@example.com")
        .env("GIT_COMMITTER_NAME", "Test")
        .env("GIT_COMMITTER_EMAIL", "test@example.com")
        .output()
        .unwrap();
    assert!(out.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&out.stderr));
}

fn jsonl(lines: &[Value]) -> String {
    lines.iter().map(|l| format!("{l}\n")).collect()
}

fn ago(ms: u64) -> Option<SystemTime> {
    Some(SystemTime::now() - Duration::from_millis(ms))
}

/// Lines shaped like a Claude Code transcript: human turns, harness noise, thinking, tool calls.
fn claude_transcript(cwd: &str) -> Vec<Value> {
    let with_base = |mut v: Value| {
        let base = json!({ "isSidechain": false, "cwd": cwd, "sessionId": "s1", "version": "2.4.0" });
        let mut merged = base.as_object().unwrap().clone();
        for (k, val) in v.as_object_mut().unwrap().iter() {
            merged.insert(k.clone(), val.clone());
        }
        Value::Object(merged)
    };
    vec![
        json!({ "type": "queue-operation", "operation": "enqueue" }),
        with_base(
            json!({ "type": "user", "origin": { "kind": "human" }, "message": { "role": "user", "content": "add a sunlit room scene" } }),
        ),
        with_base(json!({ "type": "assistant", "message": { "role": "assistant", "content": [
            { "type": "thinking", "thinking": "private reasoning that must never leave" },
            { "type": "text", "text": "I'll add a room with a directional light." },
            { "type": "tool_use", "id": "t1", "name": "Edit", "input": { "file_path": format!("{cwd}/src/scene.ts"), "old_string": "a" } },
            { "type": "tool_use", "id": "t2", "name": "Bash", "input": { "command": "bun run dev", "description": "Start dev server" } }
        ] } })),
        with_base(
            json!({ "type": "user", "message": { "role": "user", "content": [{ "type": "tool_result", "tool_use_id": "t1", "content": "ok" }] } }),
        ),
        with_base(
            json!({ "type": "user", "isMeta": true, "message": { "role": "user", "content": "<system-reminder>internal</system-reminder>" } }),
        ),
        with_base(
            json!({ "type": "user", "origin": { "kind": "task-notification" }, "message": { "role": "user", "content": "done" } }),
        ),
        with_base(
            json!({ "isSidechain": true, "type": "assistant", "message": { "role": "assistant", "content": [{ "type": "text", "text": "subagent chatter" }] } }),
        ),
        with_base(
            json!({ "type": "assistant", "message": { "role": "assistant", "content": [{ "type": "text", "text": "The room renders. The far wall uses ambient light only." }] } }),
        ),
        with_base(
            json!({ "type": "user", "origin": { "kind": "human" }, "message": { "role": "user", "content": "no, the light is still flat. export KEY=sk-live-abcdefghijklmnopqrstuv" } }),
        ),
        json!({ "type": "last-prompt", "lastPrompt": "no, the light is still flat" }),
    ]
}

/// Lines shaped like a Codex rollout.
fn codex_rollout(cwd: &str) -> Vec<Value> {
    let ts = "2026-12-15T10:00:00.000Z";
    let item = |payload: Value| json!({ "timestamp": ts, "type": "response_item", "payload": payload });
    let message = |role: &str, kind: &str, text: &str| {
        item(json!({ "type": "message", "role": role, "content": [{ "type": kind, "text": text }] }))
    };
    vec![
        json!({ "timestamp": ts, "type": "session_meta", "payload": { "id": "t1", "session_id": "t1", "timestamp": ts, "cwd": cwd, "originator": "codex_cli", "cli_version": "1.0.0" } }),
        json!({ "timestamp": ts, "type": "turn_context", "payload": { "cwd": cwd, "model": "gpt-6.2-sol" } }),
        message("developer", "input_text", "system stuff"),
        message("user", "input_text", "<environment_context>cwd</environment_context>"),
        message("user", "input_text", "# AGENTS.md instructions for repo\n..."),
        message("user", "input_text", "make the synth pad warmer"),
        item(json!({ "type": "reasoning", "summary": [], "encrypted_content": "x" })),
        item(
            json!({ "type": "function_call", "name": "shell", "arguments": json!({ "command": ["bash", "-lc", "npm test"] }).to_string(), "call_id": "c1" }),
        ),
        item(json!({ "type": "function_call_output", "call_id": "c1", "output": "ok" })),
        item(
            json!({ "type": "custom_tool_call", "name": "apply_patch", "input": format!("*** Begin Patch\n*** Update File: {cwd}/src/synth.ts\n@@\n*** End Patch"), "call_id": "c2" }),
        ),
        json!({ "timestamp": ts, "type": "event_msg", "payload": { "type": "agent_message", "message": "duplicate of the response item" } }),
        message("assistant", "output_text", "Lowered the filter cutoff and added chorus."),
    ]
}

fn opts(cwd: Option<&str>, home: &str) -> GatherOptions {
    GatherOptions {
        cwd: cwd.map(String::from),
        read_sessions: true,
        read_github: false,
        home: Some(home.to_string()),
        env: Some(HashMap::new()),
        // The v1 pack (what the TypeScript engine wrote); rich context has its own tests.
        rich: Some(false),
        ..Default::default()
    }
}

fn turn(role: Role, text: &str) -> SessionTurn {
    SessionTurn { role, text: text.into() }
}

/// The sunroom repo of gather.test.ts.
fn sunroom(home: &TempDir) -> String {
    let repo = home.path(&["code", "sunroom"]);
    let p = |parts: &[&str]| {
        let mut all = vec![repo.as_str()];
        all.extend(parts);
        join(&all)
    };
    write(
        &p(&["package.json"]),
        json!({ "dependencies": { "three": "^0.180.0", "@react-three/fiber": "^9" }, "devDependencies": { "vite": "^7", "typescript": "^5" } }).to_string(),
        None,
    );
    write(
        &p(&["README.md"]),
        "[![CI](https://x/badge.svg)](https://x)\n# Sunroom\n\n<p align=center>hi</p>\nA room that catches the light.\n",
        None,
    );
    write(&p(&["CLAUDE.md"]), "Use bun. Keep scenes under 16 ms a frame.\n", None);
    write(&p(&["AGENTS.md"]), "x".repeat(5000), None);
    write(&p(&[".cursor", "rules", "style.mdc"]), "---\nalwaysApply: true\n---\nNo default exports.\n", None);
    write(&p(&["src", "scene.ts"]), "export const scene = 1;\n", None);
    write(&p(&["src", "light.ts"]), "export const light = 1;\n", None);
    write(&p(&["node_modules", "three", "index.js"]), "", None);
    write(&p(&[".gitignore"]), "node_modules\n", None);
    git(&repo, &["init", "-q", "-b", "main"]);
    git(
        &repo,
        &["remote", "add", "origin", "https://someone:ghp_secretsecretsecretsecret1234@github.com/acme/sunroom.git"],
    );
    git(&repo, &["add", "."]);
    git(&repo, &["commit", "-q", "-m", "Add the room"]);
    write(&p(&["src", "scene.ts"]), "export const scene = 2;\n", None);
    write(&p(&["notes.txt"]), "draft\n", None);
    repo
}

#[test]
fn a_full_pack_from_a_nested_cwd_fast() {
    let home = TempDir::new("home");
    let repo = sunroom(&home);
    let started = Instant::now();
    let pack = gather(opts(Some(&join(&[&repo, "src"])), &home.0));
    assert!(started.elapsed() < Duration::from_millis(300), "{:?}", started.elapsed());
    let r = pack.repo.unwrap();
    assert_eq!(r.root, repo);
    assert_eq!(r.name, "sunroom");
    assert_eq!(r.branch.as_deref(), Some("main"));
    assert_eq!(r.remote.as_deref(), Some("https://github.com/acme/sunroom.git"));
    assert_eq!(r.stack, ["react-three-fiber", "three.js", "vite", "typescript"]);
    assert_eq!(
        r.tree,
        [".cursor/ (1 file)", "src/ (2 files)", ".gitignore", "AGENTS.md", "CLAUDE.md", "package.json", "README.md"]
    );
    assert_eq!(r.readme.as_deref(), Some("# Sunroom\n\nhi\nA room that catches the light."));
    let instructions = r.agent_instructions.unwrap();
    assert_eq!(instructions["CLAUDE.md"], "Use bun. Keep scenes under 16 ms a frame.");
    assert!(crate::js::len16(&instructions["AGENTS.md"]) <= budget::INSTRUCTION_FILE);
    assert!(instructions[".cursor/rules/style.mdc"].contains("No default exports."));
    assert_eq!(r.recent_commits.len(), 1);
    assert_eq!(r.recent_commits[0].subject, "Add the room");
    assert!(!r.recent_commits[0].sha.is_empty() && !r.recent_commits[0].date.is_empty());
    let mut dirty = r.dirty.clone();
    dirty.sort();
    assert_eq!(dirty, ["notes.txt", "src/scene.ts"]);
    assert!(crate::js::re(r"^\d{4}-\d\d-\d\dT").is_match(&pack.gathered_at));
}

#[test]
fn no_cwd_or_one_outside_any_project_gives_an_empty_pack() {
    let home = TempDir::new("empty");
    let pack = gather(opts(None, &home.0));
    assert_eq!(pack, ContextPack { gathered_at: pack.gathered_at.clone(), ..Default::default() });
    assert!(gather(opts(Some(&home.path(&["missing", "dir"])), &home.0)).repo.is_none());
}

#[test]
fn app_and_selection_pass_through_redacted_and_trimmed() {
    let home = TempDir::new("sel");
    let repo = sunroom(&home);
    let app = AppContext { name: Some("Ghostty".into()), agent: Some(AgentKind::ClaudeCode), ..Default::default() };
    let pack = gather(GatherOptions {
        app: Some(app.clone()),
        selection: Some(format!("token=abcdef123456 {}", "y".repeat(3000))),
        read_sessions: false,
        ..opts(Some(&repo), &home.0)
    });
    assert_eq!(pack.app, Some(app));
    let selection = pack.selection.unwrap();
    assert!(selection.starts_with("token=[redacted]"));
    assert!(crate::js::len16(&selection) <= budget::SELECTION);
    assert!(pack.session.is_none());
}

#[test]
fn reads_the_latest_claude_transcript_and_the_apps_agent_picks_the_store() {
    let home = TempDir::new("sessions");
    let repo = sunroom(&home);
    let dir = home.path(&[".claude", "projects", &encode_claude_project(&repo)]);
    write(
        &join(&[&dir, "old.jsonl"]),
        jsonl(&[json!({ "type": "user", "message": { "role": "user", "content": "stale" } })]),
        ago(60_000),
    );
    write(&join(&[&dir, "current.jsonl"]), jsonl(&claude_transcript(&repo)), None);
    let pack = gather(opts(Some(&repo), &home.0));
    let session = pack.session.unwrap();
    assert_eq!(session.agent, AgentKind::ClaudeCode);
    assert_eq!(
        session.recent_turns,
        [
            turn(Role::User, "add a sunlit room scene"),
            turn(Role::Assistant, "I'll add a room with a directional light."),
            turn(Role::Tool, "Edit: src/scene.ts · Bash: Start dev server"),
            turn(Role::Assistant, "The room renders. The far wall uses ambient light only."),
            turn(Role::User, "no, the light is still flat. export KEY=[redacted]"),
        ]
    );
    assert!(!serde_json::to_string(&session).unwrap().contains("private reasoning"));

    let day = home.path(&[".codex", "sessions", "2026", "12", "15"]);
    write(&join(&[&day, "rollout-2026-12-15T10-00-00-t1.jsonl"]), jsonl(&codex_rollout(&repo)), None);
    let app = AppContext { agent: Some(AgentKind::Codex), ..Default::default() };
    let pack = gather(GatherOptions { app: Some(app.clone()), ..opts(Some(&repo), &home.0) });
    let session = pack.session.unwrap();
    assert_eq!(session.agent, AgentKind::Codex);
    assert_eq!(
        session.recent_turns,
        [
            turn(Role::User, "make the synth pad warmer"),
            turn(Role::Tool, "shell: npm test · apply_patch: src/synth.ts"),
            turn(Role::Assistant, "Lowered the filter cutoff and added chorus."),
        ]
    );

    // Compressed rollouts and CODEX_HOME.
    let codex_home = home.path(&["alt-codex"]);
    let day = join(&[&codex_home, "sessions", "2026", "12", "15"]);
    let bytes = ruzstd::encoding::compress_to_vec(
        jsonl(&codex_rollout(&repo)).as_bytes(),
        ruzstd::encoding::CompressionLevel::Fastest,
    );
    write(&join(&[&day, "rollout-2026-12-15T11-00-00-t2.jsonl.zst"]), bytes, None);
    let env = HashMap::from([("CODEX_HOME".to_string(), codex_home.clone())]);
    let pack = gather(GatherOptions { app: Some(app), env: Some(env), ..opts(Some(&repo), &home.0) });
    assert_eq!(pack.session.unwrap().recent_turns.last().unwrap().text, "Lowered the filter cutoff and added chorus.");
}

#[test]
fn a_transcript_under_a_parent_dir_counts_only_if_its_cwd_is_inside() {
    let other = TempDir::new("other");
    let other_repo = other.path(&["proj", "game"]);
    write(&join(&[&other_repo, "project.godot"]), "config_version=5\n", None);
    let parent = other.path(&[".claude", "projects", &encode_claude_project(&other.path(&["proj"]))]);
    write(&join(&[&parent, "a.jsonl"]), jsonl(&claude_transcript(&other.path(&["proj", "elsewhere"]))), None);
    let pack = gather(opts(Some(&other_repo), &other.0));
    assert_eq!(pack.repo.unwrap().stack, ["godot"]);
    assert!(pack.session.is_none());
    write(&join(&[&parent, "b.jsonl"]), jsonl(&claude_transcript(&other_repo)), None);
    let pack = gather(opts(Some(&other_repo), &other.0));
    assert_eq!(pack.session.unwrap().agent, AgentKind::ClaudeCode);
}

#[test]
fn a_sibling_repo_whose_name_extends_this_one_is_not_mistaken() {
    let other = TempDir::new("sibling");
    let app = other.path(&["code", "app"]);
    let sibling = other.path(&["code", "app-two"]);
    write(&join(&[&app, "go.mod"]), "module app\n", None);
    write(&join(&[&sibling, "go.mod"]), "module app-two\n", None);
    let projects = other.path(&[".claude", "projects"]);
    write(&join(&[&projects, &encode_claude_project(&sibling), "s.jsonl"]), jsonl(&claude_transcript(&sibling)), None);
    assert!(gather(opts(Some(&app), &other.0)).session.is_none());
    let inside = join(&[&app, "pkg"]);
    write(&join(&[&projects, &encode_claude_project(&inside), "s.jsonl"]), jsonl(&claude_transcript(&inside)), None);
    assert_eq!(gather(opts(Some(&app), &other.0)).session.unwrap().agent, AgentKind::ClaudeCode);
}

#[test]
fn old_sessions_are_ignored_and_read_sessions_false_reads_nothing() {
    let other = TempDir::new("aged");
    let r = other.path(&["r"]);
    write(&join(&[&r, "go.mod"]), "module r\n", None);
    let dir = other.path(&[".claude", "projects", &encode_claude_project(&r)]);
    write(&join(&[&dir, "s.jsonl"]), jsonl(&claude_transcript(&r)), ago(7 * 3_600_000));
    assert!(gather(opts(Some(&r), &other.0)).session.is_none());
    write(&join(&[&dir, "t.jsonl"]), jsonl(&claude_transcript(&r)), None);
    assert!(gather(opts(Some(&r), &other.0)).session.is_some());
    assert!(gather(GatherOptions { read_sessions: false, ..opts(Some(&r), &other.0) }).session.is_none());
}

#[test]
fn stack_detection_engines_unity_xcode_rust_python_blender() {
    let t = TempDir::new("stacks");
    write(&t.path(&["unity", "ProjectSettings", "ProjectVersion.txt"]), "m_EditorVersion: 6000.0\n", None);
    write(&t.path(&["unity", "Assets", "a.cs"]), "", None);
    write(&t.path(&["rs", "Cargo.toml"]), "[dependencies]\nbevy = \"0.16\"\n", None);
    write(&t.path(&["py", "pyproject.toml"]), "[project]\ndependencies = [\"numpy>=2\"]\n", None);
    write(&t.path(&["py", "addon.py"]), "import bpy\n", None);
    write(&t.path(&["mac", "App.xcodeproj", "project.pbxproj"]), "", None);
    let stack = |d: &str| detect_stack(&t.path(&[d]), &super::fs::list_dir(&t.path(&[d])));
    assert_eq!(stack("unity"), ["unity"]);
    assert_eq!(stack("rs"), ["bevy", "rust"]);
    assert_eq!(stack("py"), ["blender", "numpy", "python"]);
    assert_eq!(stack("mac"), ["xcode", "swift"]);
}

#[test]
fn uncommitted_names_with_spaces_accents_and_renames_are_real_paths() {
    let t = TempDir::new("dirty");
    let r = t.path(&["r"]);
    write(&join(&[&r, "go.mod"]), "module r\n", None);
    write(&join(&[&r, "old.ts"]), "a\n", None);
    write(&join(&[&r, "a b.ts"]), "a\n", None);
    git(&r, &["init", "-q", "-b", "main"]);
    git(&r, &["add", "."]);
    git(&r, &["commit", "-q", "-m", "init"]);
    git(&r, &["mv", "old.ts", "new.ts"]);
    write(&join(&[&r, "a b.ts"]), "b\n", None);
    write(&join(&[&r, "café.ts"]), "c\n", None);
    let pack = gather(GatherOptions { budget_ms: Some(3000), ..opts(Some(&r), &t.0) });
    let mut dirty = pack.repo.unwrap().dirty;
    dirty.sort();
    assert_eq!(dirty, ["a b.ts", "café.ts", "new.ts"]);
}

#[test]
fn instruction_files_that_are_pipes_or_devices_are_skipped() {
    let t = TempDir::new("special");
    let r = t.path(&["cloned"]);
    write(&join(&[&r, "go.mod"]), "module cloned\n", None);
    let fifo = t.path(&["pipe"]);
    let c = std::ffi::CString::new(fifo.clone()).unwrap();
    assert_eq!(unsafe { libc::mkfifo(c.as_ptr(), 0o644) }, 0);
    std::os::unix::fs::symlink(&fifo, join(&[&r, "CLAUDE.md"])).unwrap();
    std::os::unix::fs::symlink("/dev/zero", join(&[&r, "AGENTS.md"])).unwrap();
    std::os::unix::fs::symlink("/dev/zero", join(&[&r, "README.md"])).unwrap();
    let started = Instant::now();
    let pack = gather(GatherOptions { budget_ms: Some(3000), ..opts(Some(&r), &t.0) });
    assert!(started.elapsed() < Duration::from_secs(1));
    let repo = pack.repo.unwrap();
    assert!(repo.agent_instructions.is_none());
    assert!(repo.readme.is_none());
}

#[test]
fn project_names_suggest_the_repo_and_its_own_packages() {
    let home = TempDir::new("names");
    let repo = home.path(&["code", "moss-runner"]);
    write(&join(&[&repo, "package.json"]), "{}", None);
    write(
        &join(&[&repo, ".git", "config"]),
        "[remote \"origin\"]\n\turl = git@github.com:someone/MossRunner.git\n",
        None,
    );
    for dir in ["packages/levelkit", "packages/core", "apps/web", "apps/editor-pro", "packages/.cache"] {
        std::fs::create_dir_all(join(&[&repo, dir])).unwrap();
    }
    write(&join(&[&repo, "packages", "notes.md"]), "not a package", None);
    let mut names = project_names(&join(&[&repo, "packages", "levelkit"]), &home.0);
    names.sort();
    assert_eq!(names, ["MossRunner", "editor-pro", "levelkit"]);
    assert!(project_names(&home.0, &home.0).is_empty());
}
