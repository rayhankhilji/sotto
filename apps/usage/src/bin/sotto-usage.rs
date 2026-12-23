//! Dev tool: prints the tracker's JSON for manual testing.
//!
//!   sotto-usage summary [--range 7d] [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--tz Zone]
//!   sotto-usage limits [--oauth]
//!   sotto-usage sources
//!   sotto-usage refresh            cold and warm refresh, summary and limits, with timings
//!   sotto-usage statusline [-- <your status-line command>...]
//!
//! `statusline` is a reference for the engine's status-line hook: it saves the plan-limit part of
//! the payload Claude Code pipes in, then hands the payload to the user's own status-line command
//! (if given) and prints its output, so their status line keeps working.

use std::io::{Read, Write};
use std::process::{Command, ExitCode, Stdio};

use sotto_usage::{Config, SummaryRequest, Tracker, capture_statusline};

fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1))
        .cloned()
}

fn print(value: &impl serde::Serialize) {
    println!("{}", serde_json::to_string_pretty(value).unwrap_or_default());
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut config = Config::from_env();
    config.claude_oauth_limits = args.iter().any(|a| a == "--oauth");
    match args.first().map(String::as_str) {
        Some("summary") => {
            let mut tracker = Tracker::new(config);
            tracker.refresh();
            let request = SummaryRequest {
                range: flag(&args, "--range"),
                since: flag(&args, "--since"),
                until: flag(&args, "--until"),
                timezone: flag(&args, "--tz"),
                ..SummaryRequest::default()
            };
            match tracker.summary(&request) {
                Ok(summary) => print(&summary),
                Err(error) => {
                    eprintln!("{error}");
                    return ExitCode::FAILURE;
                }
            }
        }
        Some("limits") => {
            let mut tracker = Tracker::new(config);
            tracker.refresh();
            print(&tracker.limits());
        }
        Some("sources") => {
            let mut tracker = Tracker::new(config);
            tracker.refresh();
            print(&tracker.sources());
        }
        Some("refresh") => {
            let mut tracker = Tracker::new(config);
            let cold = tracker.refresh();
            let warm = tracker.refresh();
            let started = std::time::Instant::now();
            let summary = tracker.summary(&SummaryRequest {
                range: Some("all".into()),
                ..SummaryRequest::default()
            });
            let summary_ms = started.elapsed().as_secs_f64() * 1000.0;
            let started = std::time::Instant::now();
            tracker.limits();
            let limits_ms = started.elapsed().as_secs_f64() * 1000.0;
            let records: usize = tracker.sources().sources.iter().map(|s| s.records).sum();
            print(&serde_json::json!({
                "cold": cold,
                "warm": warm,
                "records": records,
                "summaryMs": summary_ms,
                "limitsMs": limits_ms,
                "summaryOk": summary.is_ok(),
            }));
        }
        Some("statusline") => {
            let mut payload = Vec::new();
            if std::io::stdin().read_to_end(&mut payload).is_err() {
                return ExitCode::FAILURE;
            }
            if let Some(dir) = &config.state_dir {
                let now = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map_or(0, |d| d.as_millis() as i64);
                let _ = capture_statusline(&payload, dir, now);
            }
            let command: Vec<&String> = args.iter().skip_while(|a| *a != "--").skip(1).collect();
            if let Some((program, rest)) = command.split_first() {
                let child = Command::new(program)
                    .args(rest)
                    .stdin(Stdio::piped())
                    .stdout(Stdio::inherit())
                    .spawn();
                let Ok(mut child) = child else {
                    return ExitCode::FAILURE;
                };
                if let Some(mut stdin) = child.stdin.take() {
                    let _ = stdin.write_all(&payload);
                }
                return match child.wait() {
                    Ok(status) if status.success() => ExitCode::SUCCESS,
                    _ => ExitCode::FAILURE,
                };
            }
        }
        _ => {
            eprintln!("usage: sotto-usage summary|limits|sources|refresh|statusline [options]");
            return ExitCode::FAILURE;
        }
    }
    ExitCode::SUCCESS
}
