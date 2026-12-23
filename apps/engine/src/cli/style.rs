//! Terminal styling: bold and dim only, and none at all when the stream isn't a TTY or NO_COLOR is set.

use std::io::Write;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

pub fn is_tty(fd: i32) -> bool {
    // SAFETY: isatty only inspects the descriptor.
    unsafe { libc::isatty(fd) == 1 }
}

#[derive(Clone, Copy)]
pub struct Style {
    on: bool,
}

impl Style {
    /// fd 1 for stdout, 2 for stderr.
    pub fn for_fd(fd: i32) -> Self {
        let no_color = std::env::var("NO_COLOR").is_ok_and(|v| !v.is_empty());
        let dumb = std::env::var("TERM").is_ok_and(|v| v == "dumb");
        Style { on: is_tty(fd) && !no_color && !dumb }
    }

    fn wrap(self, open: &str, text: &str) -> String {
        if self.on { format!("\x1b[{open}m{text}\x1b[22m") } else { text.to_string() }
    }

    pub fn bold(self, text: &str) -> String {
        self.wrap("1", text)
    }

    pub fn dim(self, text: &str) -> String {
        self.wrap("2", text)
    }
}

/// A one-line status on stderr that rewrites itself; silent when stderr isn't a TTY.
pub struct StatusLine {
    text: Arc<Mutex<String>>,
    running: Arc<AtomicBool>,
    tty: bool,
}

const FRAMES: [&str; 10] = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];

impl StatusLine {
    pub fn new() -> Self {
        StatusLine { text: Arc::default(), running: Arc::default(), tty: is_tty(2) }
    }

    pub fn set(&self, next: &str) {
        if !self.tty {
            return;
        }
        *self.text.lock().unwrap_or_else(|e| e.into_inner()) = next.to_string();
        if !self.running.swap(true, Ordering::SeqCst) {
            let (text, running) = (self.text.clone(), self.running.clone());
            std::thread::spawn(move || {
                let mut frame = 0;
                while running.load(Ordering::SeqCst) {
                    let line = text.lock().unwrap_or_else(|e| e.into_inner()).clone();
                    if !line.is_empty() {
                        let _ = write!(
                            std::io::stderr(),
                            "\r\x1b[2K\x1b[2m{} {line}\x1b[22m",
                            FRAMES[frame % FRAMES.len()]
                        );
                    }
                    frame += 1;
                    std::thread::sleep(Duration::from_millis(80));
                }
            });
        }
    }

    pub fn clear(&self) {
        self.running.store(false, Ordering::SeqCst);
        let mut text = self.text.lock().unwrap_or_else(|e| e.into_inner());
        if self.tty && !text.is_empty() {
            let _ = write!(std::io::stderr(), "\r\x1b[2K");
        }
        text.clear();
    }
}

impl Default for StatusLine {
    fn default() -> Self {
        Self::new()
    }
}
