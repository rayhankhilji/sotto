//! End-to-end tests over synthetic fixture logs (tests/fixtures/home mirrors a user's home).

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};

use sotto_usage::{
    Agent, Config, LimitSource, LimitStatus, SottoUsageEvent, SummaryRequest, Tracker, append_sotto_event,
    capture_statusline,
};

fn copy_dir(from: &Path, to: &Path) {
    fs::create_dir_all(to).unwrap();
    for entry in fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let target = to.join(entry.file_name());
        if entry.file_type().unwrap().is_dir() {
            copy_dir(&entry.path(), &target);
        } else {
            fs::copy(entry.path(), target).unwrap();
        }
    }
}

/// A private copy of the fixture home, so tests can append to and truncate logs. Removed on drop.
struct Home(PathBuf);

impl std::ops::Deref for Home {
    type Target = Path;
    fn deref(&self) -> &Path {
        &self.0
    }
}

impl Drop for Home {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn home() -> Home {
    static NEXT: AtomicU32 = AtomicU32::new(0);
    let dir = std::env::temp_dir().join(format!(
        "sotto-usage-test-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let _ = fs::remove_dir_all(&dir);
    copy_dir(
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/home"),
        &dir,
    );
    Home(dir)
}

fn tracker(home: &Path) -> Tracker {
    let mut tracker = Tracker::new(Config::for_home(home));
    tracker.refresh();
    tracker
}

fn all(timezone: &str) -> SummaryRequest {
    SummaryRequest {
        range: Some("all".into()),
        timezone: Some(timezone.into()),
        ..SummaryRequest::default()
    }
}

fn close(a: f64, b: f64) -> bool {
    (a - b).abs() < 1e-9
}

const NOW: i64 = 1_797_000_000_000; // 2026-12-11T14:40:00Z

#[test]
fn claude_dedupes_copies_and_counts_cache_tokens() {
    let home = home();
    let tracker = tracker(&home);
    let summary = tracker.summary_at(&all("+00:00"), NOW).unwrap();
    let claude = summary
        .agents
        .iter()
        .find(|a| a.agent == Agent::ClaudeCode)
        .unwrap();
    // msg_1 appears 3 times (two content blocks, one resumed copy), msg_4 has a sidechain replay.
    assert_eq!(claude.totals.requests, 5);
    assert_eq!(claude.totals.tokens.input, 1160);
    assert_eq!(claude.totals.tokens.output, 185);
    assert_eq!(claude.totals.tokens.cache_write, 1000);
    assert_eq!(claude.totals.tokens.cache_read, 2000);
    assert_eq!(claude.totals.total_tokens, 1160 + 185 + 1000 + 2000);
    // Sonnet 4.5 list prices (one-hour cache writes at their own rate) plus a recorded costUSD of 0.5.
    assert!(
        close(
            claude.totals.cost_usd,
            0.0063 + 0.000105 + 0.00021 + 0.00039 + 0.5
        ),
        "{}",
        claude.totals.cost_usd
    );
    assert_eq!(claude.totals.unpriced_requests, 0);

    let shader = summary
        .projects
        .iter()
        .find(|p| p.path.as_deref() == Some("/Users/dev/code/shader"))
        .unwrap();
    assert_eq!(shader.name.as_deref(), Some("shader"));
    assert!(shader.agents.contains(&Agent::ClaudeCode));
    // No cwd in the line: the project falls back to Claude's directory name.
    assert!(
        summary
            .projects
            .iter()
            .any(|p| p.path.as_deref() == Some("-Users-dev-code-api"))
    );
    assert!(
        summary
            .models
            .iter()
            .any(|m| m.model == "claude-opus-4-6" && close(m.totals.cost_usd, 0.5))
    );
}

#[test]
fn codex_takes_deltas_of_cumulative_totals_and_counts_forks_once() {
    let home = home();
    let tracker = tracker(&home);
    let summary = tracker.summary_at(&all("+00:00"), NOW).unwrap();
    let codex = summary.agents.iter().find(|a| a.agent == Agent::Codex).unwrap();
    assert_eq!(codex.totals.requests, 4);
    assert_eq!(codex.totals.tokens.input, 3000);
    assert_eq!(codex.totals.tokens.cache_read, 1500);
    assert_eq!(codex.totals.tokens.output, 400);
    assert_eq!(codex.totals.tokens.reasoning, 90);
    // gpt-5.5, the last two requests at priority rates after `thread_settings_applied`.
    assert!(
        close(codex.totals.cost_usd, 0.0071 + 0.0115 + 0.01625 + 0.006625),
        "{}",
        codex.totals.cost_usd
    );
    let api = summary
        .projects
        .iter()
        .find(|p| p.path.as_deref() == Some("/Users/dev/code/api"))
        .unwrap();
    assert!(api.agents.contains(&Agent::Codex) && api.agents.contains(&Agent::Sotto));
}

#[test]
fn reads_compressed_archived_rollouts() {
    let home = home();
    let source =
        fs::read(Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/codex-archived.jsonl")).unwrap();
    let archived = home.join(".codex/archived_sessions");
    fs::create_dir_all(&archived).unwrap();
    let compressed =
        ruzstd::encoding::compress_to_vec(&source[..], ruzstd::encoding::CompressionLevel::Fastest);
    fs::write(
        archived.join("rollout-2026-12-01T09-00-00-thread-old.jsonl.zst"),
        compressed,
    )
    .unwrap();
    let tracker = tracker(&home);
    let summary = tracker.summary_at(&all("+00:00"), NOW).unwrap();
    let old = summary
        .projects
        .iter()
        .find(|p| p.path.as_deref() == Some("/Users/dev/code/old"))
        .unwrap();
    assert_eq!(old.totals.tokens.input, 2000);
    assert!(close(old.totals.cost_usd, 0.0035), "{}", old.totals.cost_usd);

    // A plain copy of the same rollout wins over the compressed one; nothing is counted twice.
    fs::write(
        archived.join("rollout-2026-12-01T09-00-00-thread-old.jsonl"),
        &source,
    )
    .unwrap();
    let tracker = self::tracker(&home);
    let summary = tracker.summary_at(&all("+00:00"), NOW).unwrap();
    let old = summary
        .projects
        .iter()
        .find(|p| p.path.as_deref() == Some("/Users/dev/code/old"))
        .unwrap();
    assert_eq!(old.totals.requests, 1);
}

#[test]
fn gemini_counts_each_message_once_and_names_the_project() {
    let home = home();
    let tracker = tracker(&home);
    let summary = tracker
        .summary_at(
            &SummaryRequest {
                agents: Some(vec![Agent::GeminiCli]),
                ..all("+00:00")
            },
            NOW,
        )
        .unwrap();
    assert_eq!(summary.totals.requests, 2);
    // g1: cached is part of input (total = input + output + thoughts), thoughts billed as output.
    assert_eq!(summary.totals.tokens.input, 600 + 500);
    assert_eq!(summary.totals.tokens.cache_read, 400);
    assert_eq!(summary.totals.tokens.output, 250 + 100);
    assert!(
        summary
            .projects
            .iter()
            .any(|p| p.path.as_deref() == Some("/Users/dev/code/shader"))
    );
    // The legacy hashed directory names no project.
    assert!(summary.projects.iter().any(|p| p.path.is_none()));
    assert_eq!(summary.agents.len(), 1);
}

#[test]
fn sotto_log_round_trips_and_prices_calls_without_a_reported_cost() {
    let home = home();
    let log = home.join(".config/sotto/usage/sotto.jsonl");
    append_sotto_event(
        &log,
        &SottoUsageEvent {
            v: 1,
            ts: "2026-12-12T09:10:00.000Z".into(),
            kind: "retarget".into(),
            model: "gpt-5.5".into(),
            input_tokens: 100,
            output_tokens: 10,
            ..SottoUsageEvent::default()
        },
    )
    .unwrap();
    let tracker = tracker(&home);
    let summary = tracker
        .summary_at(
            &SummaryRequest {
                agents: Some(vec![Agent::Sotto]),
                ..all("+00:00")
            },
            NOW,
        )
        .unwrap();
    assert_eq!(summary.totals.requests, 3);
    // Reported 0.0042, Haiku 4.5 list price for the second, gpt-5.5 for the appended one.
    assert!(
        close(
            summary.totals.cost_usd,
            0.0042 + 0.002 + (100.0 * 5e-6 + 10.0 * 3e-5)
        ),
        "{}",
        summary.totals.cost_usd
    );
}

#[test]
fn day_boundaries_follow_the_requested_zone() {
    let home = home();
    let tracker = tracker(&home);
    let claude = |tz: &str| {
        let summary = tracker
            .summary_at(
                &SummaryRequest {
                    agents: Some(vec![Agent::ClaudeCode]),
                    ..all(tz)
                },
                NOW,
            )
            .unwrap();
        summary
            .days
            .iter()
            .map(|d| (d.date.clone(), d.totals.requests))
            .collect::<Vec<_>>()
    };
    assert_eq!(
        claude("+00:00"),
        [
            ("2026-12-10".to_string(), 1),
            ("2026-12-11".to_string(), 3),
            ("2026-12-12".to_string(), 1)
        ]
    );
    assert_eq!(
        claude("-08:00"),
        [("2026-12-10".to_string(), 4), ("2026-12-12".to_string(), 1)]
    );

    let one_day = tracker
        .summary_at(
            &SummaryRequest {
                since: Some("2026-12-11".into()),
                until: Some("2026-12-11".into()),
                timezone: Some("+00:00".into()),
                ..SummaryRequest::default()
            },
            NOW,
        )
        .unwrap();
    assert_eq!(one_day.days.len(), 1);
    assert_eq!(one_day.range.since.as_deref(), Some("2026-12-11"));
    // Day rows split by agent: Claude's three requests and Codex's four.
    let agents: Vec<_> = one_day.days[0]
        .agents
        .iter()
        .map(|a| (a.agent, a.totals.requests))
        .collect();
    assert!(agents.contains(&(Agent::ClaudeCode, 3)) && agents.contains(&(Agent::Codex, 4)));
}

#[test]
fn rejects_bad_ranges_with_a_next_step() {
    let home = home();
    let tracker = tracker(&home);
    let bad = |request: SummaryRequest| tracker.summary_at(&request, NOW).unwrap_err();
    assert!(
        bad(SummaryRequest {
            range: Some("fortnight".into()),
            ..SummaryRequest::default()
        })
        .hint
        .contains("7d")
    );
    assert!(
        bad(SummaryRequest {
            since: Some("12/01/2026".into()),
            ..SummaryRequest::default()
        })
        .hint
        .contains("YYYY-MM-DD")
    );
    assert!(
        bad(SummaryRequest {
            timezone: Some("Mars/Olympus".into()),
            ..SummaryRequest::default()
        })
        .message
        .contains("Mars")
    );
    let today = tracker
        .summary_at(
            &SummaryRequest {
                range: Some("today".into()),
                timezone: Some("+00:00".into()),
                ..SummaryRequest::default()
            },
            NOW,
        )
        .unwrap();
    assert_eq!(today.range.since.as_deref(), Some("2026-12-11"));
}

#[test]
fn skips_malformed_lines_without_losing_the_rest() {
    let home = home();
    let mut tracker = Tracker::new(Config::for_home(&home));
    let report = tracker.refresh();
    // The truncated assistant line and the record with null counters; plain prose has no usage.
    assert_eq!(report.lines_skipped_malformed, 2);
    assert!(report.changed);
    assert_eq!(report.generation, 1);
}

#[test]
fn refresh_reads_only_appended_bytes() {
    let home = home();
    let mut tracker = Tracker::new(Config::for_home(&home));
    let cold = tracker.refresh();
    assert!(cold.files_read >= 7);

    let warm = tracker.refresh();
    assert!(!warm.changed);
    assert_eq!((warm.files_read, warm.bytes_read, warm.generation), (0, 0, 1));

    let transcript = home.join(".claude/projects/-Users-dev-code-shader/s1.jsonl");
    let line = r#"{"type":"assistant","timestamp":"2026-12-11T03:00:00Z","sessionId":"s1","requestId":"req_6","message":{"id":"msg_6","model":"claude-sonnet-4-5","usage":{"input_tokens":7,"output_tokens":3}}}"#;
    // Half a line: the writer is mid-write, so nothing is consumed yet.
    let (head, tail) = line.split_at(40);
    fs::OpenOptions::new()
        .append(true)
        .open(&transcript)
        .unwrap()
        .write_all(head.as_bytes())
        .unwrap();
    let partial = tracker.refresh();
    assert_eq!(
        (partial.files_read, partial.bytes_read, partial.changed),
        (1, 0, false)
    );

    fs::OpenOptions::new()
        .append(true)
        .open(&transcript)
        .unwrap()
        .write_all(format!("{tail}\n").as_bytes())
        .unwrap();
    let appended = tracker.refresh();
    assert!(appended.changed);
    assert_eq!(appended.files_read, 1);
    assert_eq!(appended.bytes_read, line.len() as u64 + 1);
    assert_eq!(appended.generation, 2);
    let summary = tracker.summary_at(&all("+00:00"), NOW).unwrap();
    let claude = summary
        .agents
        .iter()
        .find(|a| a.agent == Agent::ClaudeCode)
        .unwrap();
    assert_eq!(claude.totals.requests, 6);
    assert_eq!(claude.totals.tokens.input, 1167);

    // A shrunk file means it was rewritten: Claude is re-read from scratch.
    fs::write(&transcript, "").unwrap();
    let rebuilt = tracker.refresh();
    assert_eq!(rebuilt.rebuilt, vec![Agent::ClaudeCode]);
    let summary = tracker.summary_at(&all("+00:00"), NOW).unwrap();
    let claude = summary
        .agents
        .iter()
        .find(|a| a.agent == Agent::ClaudeCode)
        .unwrap();
    // Only the resumed copy of msg_1, msg_3 and msg_5 remain.
    assert_eq!(claude.totals.requests, 3);

    // A deleted file rebuilds too.
    fs::remove_file(home.join(".config/sotto/usage/sotto.jsonl")).unwrap();
    let removed = tracker.refresh();
    assert_eq!(removed.rebuilt, vec![Agent::Sotto]);
    assert!(removed.changed);
}

#[test]
fn codex_limits_come_from_the_newest_rollout_event() {
    let home = home();
    let mut tracker = tracker(&home);
    // 2026-12-11T11:31:00Z, half an hour after the fork's reading.
    let limits = tracker.limits_at(1_796_988_660_000);
    let codex = limits.providers.iter().find(|p| p.agent == Agent::Codex).unwrap();
    assert_eq!(codex.source, Some(LimitSource::CodexLog));
    assert_eq!(codex.status, LimitStatus::Available);
    assert_eq!(codex.plan.as_deref(), Some("plus"));
    assert_eq!(codex.observed_at.as_deref(), Some("2026-12-11T11:01:00Z"));
    let five = &codex.meters[0];
    assert_eq!(
        (five.id.as_str(), five.label.as_str(), five.used_percent),
        ("five-hour", "5-hour", 20.0)
    );
    assert_eq!(five.resets_at.as_deref(), Some("2026-12-11T14:00:00Z"));
    // 20% in the first 2 h 1 min of a 5 h window: about 49.6% by the reset, never full.
    let projection = five.projection.as_ref().unwrap();
    assert!(
        (projection.percent_at_reset - 49.6).abs() < 0.1,
        "{}",
        projection.percent_at_reset
    );
    assert!(projection.full_at.is_none());
    assert_eq!(codex.meters[1].label, "Weekly");
    assert_eq!(codex.meters[1].used_percent, 42.0);

    // After the reset the reading no longer applies.
    let later = tracker.limits_at(1_797_000_000_000 + 3_600_000);
    let codex = later.providers.iter().find(|p| p.agent == Agent::Codex).unwrap();
    assert_eq!(codex.status, LimitStatus::Stale);
    assert!(codex.meters[0].reset_since_observed);
    assert_eq!(codex.meters[0].used_percent, 0.0);
}

#[test]
fn claude_limits_come_from_the_status_line_capture() {
    let home = home();
    let mut tracker = tracker(&home);
    let before = tracker.limits_at(NOW);
    let claude = before
        .providers
        .iter()
        .find(|p| p.agent == Agent::ClaudeCode)
        .unwrap();
    assert_eq!(claude.status, LimitStatus::Unavailable);
    assert_eq!(claude.reason, Some("statusline-not-captured"));
    assert!(claude.meters.is_empty());

    let state = tracker.config().state_dir.clone().unwrap();
    let no_limits = br#"{"session_id":"x","model":{"display_name":"Sonnet"},"cost":{"total_cost_usd":1.2}}"#;
    assert!(!capture_statusline(no_limits, &state, NOW).unwrap());
    // The window resets at 17:00 UTC; the reading is at 13:40, 1 h 40 min into it.
    let payload = br#"{"session_id":"x","cwd":"/Users/dev/code/shader","transcript_path":"/tmp/t.jsonl",
        "rate_limits":{"five_hour":{"used_percentage":25,"resets_at":1797008400},
                       "seven_day":{"used_percentage":1797206400,"resets_at":1797206400}}}"#;
    let at = NOW - 3_600_000;
    assert!(capture_statusline(payload, &state, at).unwrap());
    let saved = fs::read_to_string(state.join("claude-statusline.json")).unwrap();
    assert!(
        !saved.contains("transcript") && !saved.contains("/Users"),
        "{saved}"
    );

    let limits = tracker.limits_at(NOW);
    let claude = limits
        .providers
        .iter()
        .find(|p| p.agent == Agent::ClaudeCode)
        .unwrap();
    assert_eq!(claude.status, LimitStatus::Stale);
    assert_eq!(claude.source, Some(LimitSource::ClaudeStatusline));
    // The weekly window carried the reset epoch as its percentage (a known slip) and is dropped.
    assert_eq!(claude.meters.len(), 1);
    let five = &claude.meters[0];
    assert_eq!(five.used_percent, 25.0);
    // 25% after 100 minutes: 75% by the reset, never full.
    let projection = five.projection.as_ref().unwrap();
    assert!(
        (projection.percent_at_reset - 75.0).abs() < 0.1,
        "{}",
        projection.percent_at_reset
    );
    assert!(projection.full_at.is_none());
}

#[test]
fn local_blocks_estimate_burn_rate_and_projection() {
    let home = home();
    let mut tracker = tracker(&home);
    // 2026-12-11T02:30:00Z: inside the Claude block that started at 00:00 (msg_2 at 00:30).
    let limits = tracker.limits_at(1_796_956_200_000);
    let claude = limits
        .providers
        .iter()
        .find(|p| p.agent == Agent::ClaudeCode)
        .unwrap();
    let block = claude.block.as_ref().unwrap();
    assert!(block.active);
    // msg_1 at 23:30 opens the block at 23:00; msg_2, msg_4 and msg_3 follow within five hours.
    // msg_5 is a day later than `now`, so it is ignored.
    assert_eq!(block.start, "2026-12-10T23:00:00Z");
    assert_eq!(block.end, "2026-12-11T04:00:00Z");
    assert_eq!(block.requests, 4);
    assert_eq!(block.total_tokens, 3150 + 15 + 30 + 50);
    let rate = block.burn_rate.as_ref().unwrap();
    assert!((rate.tokens_per_minute - 3245.0 / 150.0).abs() < 1e-9);
    // 90 minutes left at that rate.
    let projected = block.projected.as_ref().unwrap();
    assert_eq!(
        projected.total_tokens,
        (3245.0 + 3245.0 / 150.0 * 90.0_f64).round() as u64
    );
    // No earlier block, so no limit estimate yet.
    assert!(block.limit_estimate.is_none());

    // Later that day: the Codex block, with the 23:00 Claude block now in the past.
    let limits = tracker.limits_at(1_797_000_000_000);
    let claude = limits
        .providers
        .iter()
        .find(|p| p.agent == Agent::ClaudeCode)
        .unwrap();
    let block = claude.block.as_ref().unwrap();
    assert!(!block.active);
    assert!(block.projected.is_none());
    let codex = limits.providers.iter().find(|p| p.agent == Agent::Codex).unwrap();
    let block = codex.block.as_ref().unwrap();
    assert_eq!(block.start, "2026-12-11T10:00:00Z");
    assert_eq!(block.requests, 4);
}
