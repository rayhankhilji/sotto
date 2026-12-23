//! Cancellation that reaches into blocking IO: cancelling shuts down every socket registered with the
//! token, so a request stuck waiting on a model returns at once and the server sees the connection drop.

use std::net::{Shutdown, TcpStream};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant};

#[derive(Clone, Default, Debug)]
pub struct Cancel(Arc<Inner>);

#[derive(Default, Debug)]
struct Inner {
    state: Mutex<State>,
    wake: Condvar,
}

#[derive(Default, Debug)]
struct State {
    cancelled: bool,
    next: u64,
    sockets: Vec<(u64, TcpStream)>,
}

impl Cancel {
    pub fn new() -> Self {
        Self::default()
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.0.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn cancel(&self) {
        let mut state = self.lock();
        state.cancelled = true;
        for (_, socket) in state.sockets.drain(..) {
            let _ = socket.shutdown(Shutdown::Both);
        }
        self.0.wake.notify_all();
    }

    pub fn is_cancelled(&self) -> bool {
        self.lock().cancelled
    }

    /// Sleep up to `duration`; true when woken by cancellation.
    pub fn sleep(&self, duration: Duration) -> bool {
        let deadline = Instant::now() + duration;
        let mut state = self.lock();
        while !state.cancelled {
            let now = Instant::now();
            if now >= deadline {
                return false;
            }
            state = self.0.wake.wait_timeout(state, deadline - now).unwrap_or_else(|e| e.into_inner()).0;
        }
        true
    }

    /// Watch a socket until the returned guard drops. Fails (and shuts it) if already cancelled.
    pub fn watch(&self, socket: &TcpStream) -> Option<Watch> {
        let mut state = self.lock();
        if state.cancelled {
            let _ = socket.shutdown(Shutdown::Both);
            return None;
        }
        let clone = socket.try_clone().ok()?;
        state.next += 1;
        let id = state.next;
        state.sockets.push((id, clone));
        Some(Watch { cancel: self.clone(), id })
    }
}

pub struct Watch {
    cancel: Cancel,
    id: u64,
}

impl Drop for Watch {
    fn drop(&mut self) {
        self.cancel.lock().sockets.retain(|(id, _)| *id != self.id);
    }
}

/// Sleep without a token.
pub fn sleep(cancel: Option<&Cancel>, duration: Duration) -> bool {
    match cancel {
        Some(c) => c.sleep(duration),
        None => {
            std::thread::sleep(duration);
            false
        }
    }
}
