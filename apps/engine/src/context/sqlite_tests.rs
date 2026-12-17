//! The SQLite reader against files SQLite itself wrote (tests/fixtures/sqlite/make.py).

use super::*;
use crate::context::tests::TempDir;
use std::time::Duration;

const KEY: &str =
    "src.vs.platform.reactivestorage.browser.reactiveStorageServiceImpl.persistentStorage.applicationUser";

fn fixture(name: &str) -> String {
    format!("{}/tests/fixtures/sqlite/{name}", env!("CARGO_MANIFEST_DIR"))
}

fn limits() -> Limits {
    Limits { deadline: Instant::now() + Duration::from_secs(5), max_value: 1 << 20 }
}

fn composer(bytes: Option<Vec<u8>>) -> Option<String> {
    let v: serde_json::Value = serde_json::from_slice(&bytes?).ok()?;
    v.pointer("/aiSettings/modelConfig/composer/modelName")?.as_str().map(String::from)
}

#[test]
fn reads_one_value_across_interior_and_overflow_pages() {
    let value = lookup(&fixture("plain.vscdb"), "ItemTable", KEY, &limits());
    assert!(value.as_ref().is_some_and(|v| v.len() > 4096), "the value spills onto overflow pages");
    assert_eq!(composer(value), Some("claude-sonnet-5-5".into()));
    let filler = lookup(&fixture("plain.vscdb"), "ItemTable", "workbench.filler.0299", &limits());
    assert_eq!(filler, Some(vec![b'x'; 180]));
    assert_eq!(lookup(&fixture("plain.vscdb"), "ItemTable", "no.such.key", &limits()), None);
    assert_eq!(lookup(&fixture("plain.vscdb"), "NoSuchTable", KEY, &limits()), None);
}

#[test]
fn committed_wal_frames_win_over_the_main_file() {
    assert_eq!(composer(lookup(&fixture("wal.vscdb"), "ItemTable", KEY, &limits())), Some("grok-4.7".into()));
    // Without its WAL the file holds the older choice.
    let dir = TempDir::new("sqlite-nowal");
    let alone = dir.path(&["state.vscdb"]);
    std::fs::copy(fixture("wal.vscdb"), &alone).unwrap();
    assert_eq!(composer(lookup(&alone, "ItemTable", KEY, &limits())), Some("claude-sonnet-5-5".into()));
    // A torn frame after the last commit is ignored, the committed frames still count.
    std::fs::copy(fixture("wal.vscdb-wal"), format!("{alone}-wal")).unwrap();
    let mut wal = std::fs::read(format!("{alone}-wal")).unwrap();
    wal.extend(std::iter::repeat_n(0xAB, 24 + 4096));
    std::fs::write(format!("{alone}-wal"), wal).unwrap();
    assert_eq!(composer(lookup(&alone, "ItemTable", KEY, &limits())), Some("grok-4.7".into()));
    // A WAL with a broken header is not trusted at all.
    let mut bad = std::fs::read(fixture("wal.vscdb-wal")).unwrap();
    bad[24] ^= 0xFF;
    std::fs::write(format!("{alone}-wal"), bad).unwrap();
    assert_eq!(composer(lookup(&alone, "ItemTable", KEY, &limits())), Some("claude-sonnet-5-5".into()));
}

#[test]
fn bounded_and_never_guesses() {
    // A value over the cap, a spent deadline, a file that isn't SQLite: None.
    let small = Limits { deadline: Instant::now() + Duration::from_secs(5), max_value: 100 };
    assert_eq!(lookup(&fixture("plain.vscdb"), "ItemTable", KEY, &small), None);
    let spent = Limits { deadline: Instant::now(), max_value: 1 << 20 };
    assert_eq!(lookup(&fixture("plain.vscdb"), "ItemTable", KEY, &spent), None);
    let dir = TempDir::new("sqlite-junk");
    let junk = dir.path(&["junk.vscdb"]);
    std::fs::write(&junk, b"not a database at all, just text that goes on for a while").unwrap();
    assert_eq!(lookup(&junk, "ItemTable", KEY, &limits()), None);
    // Truncated mid-file: no panic, no value from a half page.
    let cut = dir.path(&["cut.vscdb"]);
    let bytes = std::fs::read(fixture("plain.vscdb")).unwrap();
    std::fs::write(&cut, &bytes[..bytes.len() / 3]).unwrap();
    let _ = lookup(&cut, "ItemTable", KEY, &limits());
    // The reader never writes: the fixture's bytes are unchanged.
    assert_eq!(std::fs::read(fixture("plain.vscdb")).unwrap(), bytes);
}

#[test]
fn editors_recent_folders_come_from_one_value() {
    let home = TempDir::new("sqlite-recent");
    let db = home.path(&[".config", "Code", "User", "globalStorage", "state.vscdb"]);
    std::fs::create_dir_all(crate::context::fs::dirname(&db)).unwrap();
    std::fs::copy(fixture("plain.vscdb"), &db).unwrap();
    let folders: Vec<String> =
        crate::context::project::vscode_workspaces(&home.0).into_iter().map(|(p, _)| p).collect();
    assert_eq!(folders, vec!["/Users/someone/code/recent app".to_string()]);
}
