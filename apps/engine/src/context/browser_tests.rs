//! Two browser tabs on two agent sessions (claude.ai/code, chatgpt.com/codex, Devin, Jules) whose address and
//! title don't name the repo: each request must land in its own session's repo.

use super::project::{Candidate, from_browser};
use crate::contracts::PageRef;

const MIN: f64 = 60_000.0;

fn candidates(now: f64) -> Vec<Candidate> {
    vec![
        Candidate {
            root: "/Users/me/code/shop".into(),
            name: "shop".into(),
            github: Some("acme/shop".into()),
            active_ms: now - 5.0 * MIN,
            sources: vec!["claude"],
        },
        Candidate {
            root: "/Users/me/code/loop-pedal".into(),
            name: "loop-pedal".into(),
            github: Some("acme/loop-pedal".into()),
            active_ms: now - 30.0 * MIN,
            sources: vec!["claude"],
        },
    ]
}

fn tab(url: &str, title: &str) -> PageRef {
    PageRef { url: Some(url.into()), title: Some(title.into()), ..Default::default() }
}

#[test]
fn two_sessions_without_a_repo_in_the_address_resolve_to_the_same_guess() {
    let now = 1_800_000_000_000.0;
    let list = candidates(now);
    let a =
        from_browser(&tab("https://claude.ai/code/session_A", "Fix auth - Claude"), None, None, &list, now).unwrap();
    let b =
        from_browser(&tab("https://claude.ai/code/session_B", "Add tests - Claude"), None, None, &list, now).unwrap();
    eprintln!("session_A → {} ({:.2}, used {}, {})", a.name, a.confidence, a.used, a.reason);
    eprintln!("session_B → {} ({:.2}, used {}, {})", b.name, b.confidence, b.used, b.reason);
    assert_eq!(a.name, b.name, "both tabs fall to the same project");
    assert!(a.reason.starts_with("most recent project"));
}

fn shown(url: &str, title: &str, repo: &str) -> PageRef {
    PageRef { repo: Some(repo.into()), ..tab(url, title) }
}

#[test]
fn the_repo_the_page_shows_sends_each_session_to_its_own_repo() {
    let now = 1_800_000_000_000.0;
    let list = candidates(now);
    for (a_url, b_url) in [
        ("https://claude.ai/code/session_A", "https://claude.ai/code/session_B"),
        ("https://chatgpt.com/codex/tasks/task_e_A", "https://chatgpt.com/codex/tasks/task_e_B"),
        ("https://app.devin.ai/sessions/aaaa", "https://app.devin.ai/sessions/bbbb"),
        ("https://jules.google.com/session/1111", "https://jules.google.com/session/2222"),
    ] {
        let a = from_browser(&shown(a_url, "Fix auth", "acme/shop"), None, None, &list, now).unwrap();
        // The older project: recency alone would have picked the shop.
        let b = from_browser(&shown(b_url, "Add tests", "acme/loop-pedal · main"), None, None, &list, now).unwrap();
        assert_eq!((a.name.as_str(), a.used), ("shop", true), "{a_url}");
        assert_eq!((b.name.as_str(), b.used), ("loop-pedal", true), "{b_url}");
        assert_eq!(b.root.as_deref(), Some("/Users/me/code/loop-pedal"));
        assert_eq!(b.reason, "page shows acme/loop-pedal");
        assert!(b.confidence >= 0.9);
    }
    // A repo with no clone here: GitHub only, still not the other session's repo.
    let c =
        from_browser(&shown("https://claude.ai/code/session_C", "Docs", "acme/docs"), None, None, &list, now).unwrap();
    assert_eq!((c.github.as_deref(), c.root.as_deref()), (Some("acme/docs"), None));
}

#[test]
fn only_owner_repo_shaped_labels_count() {
    use super::project::owner_repo;
    assert_eq!(owner_repo("acme/shop"), Some("acme/shop".into()));
    assert_eq!(owner_repo("acme/shop · main"), Some("acme/shop".into()));
    assert_eq!(owner_repo("rayhan-k/sotto.app"), Some("rayhan-k/sotto.app".into()));
    for not in ["", "1/2", "12/17", "/usr/bin", "https://github.com/acme/shop", "acme / shop", "a.b/c", "-x/y"] {
        assert_eq!(owner_repo(not), None, "{not}");
    }
}

#[test]
fn the_log_line_names_the_page_without_its_query() {
    use super::project::describe_pick;
    let now = 1_800_000_000_000.0;
    let list = candidates(now);
    let page = shown("https://claude.ai/code/session_A?token=secret#frag", "Fix auth", "acme/shop");
    let pick = from_browser(&page, None, None, &list, now);
    let line = describe_pick(&page, pick.as_ref());
    assert_eq!(
        line,
        "browser page claude.ai/code/session_A (shows acme/shop) → shop [/Users/me/code/shop] confidence 0.99: page shows acme/shop"
    );
    assert!(!line.contains("secret") && !line.contains("frag"));
    let vague = tab("https://claude.ai/code/session_B", "Add tests - Claude");
    let line = describe_pick(&vague, from_browser(&vague, None, None, &list, now).as_ref());
    assert!(line.contains("(shows -) → shop") && line.contains("not used"), "{line}");
}
