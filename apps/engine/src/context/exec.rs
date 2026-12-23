//! Short read-only subprocesses and deadlines for the gather, which never waits past its budget.

use std::io::Read;
use std::process::{Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::time::{Duration, Instant};

/// Run a short read-only command. Returns stdout, or None if it failed, was missing, or ran past the timeout.
pub fn run(cmd: &[&str], cwd: &str, timeout: Duration) -> Option<String> {
    let (program, args) = cmd.split_first()?;
    let mut child = Command::new(program)
        .args(args)
        .current_dir(cwd)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        // Never take git's index lock: the user's own git commands must not wait on us.
        .env("GIT_OPTIONAL_LOCKS", "0")
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GH_PROMPT_DISABLED", "1")
        .spawn()
        .ok()?;
    let mut stdout = child.stdout.take()?;
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let mut out = Vec::new();
        let _ = stdout.read_to_end(&mut out);
        let _ = tx.send(out);
    });
    let out = match rx.recv_timeout(timeout.max(Duration::from_millis(1))) {
        Ok(out) => out,
        Err(_) => {
            let _ = child.kill();
            let _ = child.wait();
            return None;
        }
    };
    let status = child.wait().ok()?;
    status.success().then(|| String::from_utf8_lossy(&out).into_owned())
}

/// Start `work` on its own thread. It keeps running if nobody waits for it, as a promise would.
pub fn spawn<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> Receiver<T> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let _ = tx.send(work());
    });
    rx
}

/// The work's value, or `fallback` once the deadline passes (or the work panicked).
pub fn before<T>(rx: Receiver<T>, deadline: Instant, fallback: T) -> T {
    let now = Instant::now();
    if deadline <= now {
        // Out of time, but a result that is already in takes no waiting.
        return rx.try_recv().unwrap_or(fallback);
    }
    rx.recv_timeout(deadline - now).unwrap_or(fallback)
}

/// Time left before the deadline, never less than 20 ms: a subprocess needs a moment to answer at all.
pub fn remaining(deadline: Instant) -> Duration {
    deadline.saturating_duration_since(Instant::now()).max(Duration::from_millis(20))
}
