use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use super::bindings::{AssemblyReport, CloseAction};

type CloseOutcome = std::result::Result<(), String>;

struct LeaseState {
    closer: Option<Arc<CloseAction>>,
    finished: bool,
    succeeded: bool,
    close_requested: bool,
    close_started: bool,
    close_done: bool,
    close_failed: bool,
}

struct LeaseCore {
    state: Mutex<LeaseState>,
    condvar: Condvar,
}

#[derive(Clone)]
pub(crate) struct ResourceLease {
    core: Arc<LeaseCore>,
}

fn lock<'a, T>(mutex: &'a Mutex<T>) -> std::sync::MutexGuard<'a, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn spawn_close_if_ready(core: &Arc<LeaseCore>, state: &mut LeaseState) {
    if !state.close_requested || state.close_done || state.close_started {
        return;
    }
    if let Some(closer) = state.closer.clone() {
        state.close_started = true;
        let target = core.clone();
        std::thread::spawn(move || {
            let result: CloseOutcome = closer();
            let mut inner = lock(&target.state);
            inner.close_failed = result.is_err();
            inner.close_done = true;
            target.condvar.notify_all();
        });
    } else if state.finished {
        state.close_done = true;
        core.condvar.notify_all();
    }
}

impl ResourceLease {
    pub fn new() -> Self {
        Self {
            core: Arc::new(LeaseCore {
                state: Mutex::new(LeaseState {
                    closer: None,
                    finished: false,
                    succeeded: false,
                    close_requested: false,
                    close_started: false,
                    close_done: false,
                    close_failed: false,
                }),
                condvar: Condvar::new(),
            }),
        }
    }

    pub fn attach_closer(&self, closer: Arc<CloseAction>) {
        let mut state = lock(&self.core.state);
        state.closer = Some(closer);
        spawn_close_if_ready(&self.core, &mut state);
        self.core.condvar.notify_all();
    }

    pub fn finish(&self, succeeded: bool) {
        let mut state = lock(&self.core.state);
        state.succeeded = succeeded;
        state.finished = true;
        spawn_close_if_ready(&self.core, &mut state);
        self.core.condvar.notify_all();
    }

    pub fn request_close(&self) {
        let mut state = lock(&self.core.state);
        state.close_requested = true;
        spawn_close_if_ready(&self.core, &mut state);
        self.core.condvar.notify_all();
    }

    pub fn wait_finished(&self, timeout: Duration) -> Option<bool> {
        let deadline = Instant::now() + timeout;
        let mut state = lock(&self.core.state);
        while !state.finished {
            let now = Instant::now();
            if now >= deadline {
                return None;
            }
            let (next, _) = self
                .core
                .condvar
                .wait_timeout(state, deadline - now)
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            state = next;
        }
        Some(state.succeeded)
    }

    pub fn wait_closed(&self, budget: Duration) -> CloseOutcome {
        let deadline = Instant::now() + budget;
        let mut state = lock(&self.core.state);
        while !state.close_done {
            let now = Instant::now();
            if now >= deadline {
                return Err("timeout".to_string());
            }
            let (next, _) = self
                .core
                .condvar
                .wait_timeout(state, deadline - now)
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            state = next;
        }
        if state.close_failed {
            Err("close failed".to_string())
        } else {
            Ok(())
        }
    }
}

struct LifetimeState {
    entries: Vec<(Vec<String>, ResourceLease)>,
    release_started: bool,
    release_done: bool,
    diagnostics: Vec<super::Diagnostic>,
}

struct LifetimeCore {
    state: Mutex<LifetimeState>,
    condvar: Condvar,
}

#[derive(Clone)]
pub(crate) struct Lifetime {
    core: Arc<LifetimeCore>,
    cleanup_timeout: Duration,
}

fn cleanup_diagnostic(code: &str, path: &[String]) -> super::Diagnostic {
    super::diagnostics::cleanup_diagnostic(code, path)
}

impl Lifetime {
    pub fn new(cleanup_timeout: Duration) -> Self {
        Self {
            core: Arc::new(LifetimeCore {
                state: Mutex::new(LifetimeState {
                    entries: Vec::new(),
                    release_started: false,
                    release_done: false,
                    diagnostics: Vec::new(),
                }),
                condvar: Condvar::new(),
            }),
            cleanup_timeout,
        }
    }

    pub fn cleanup_timeout(&self) -> Duration {
        self.cleanup_timeout
    }

    pub fn add_lease(&self, path: Vec<String>) -> ResourceLease {
        let lease = ResourceLease::new();
        lock(&self.core.state)
            .entries
            .push((path, lease.clone()));
        lease
    }

    pub fn has_entries(&self) -> bool {
        !lock(&self.core.state).entries.is_empty()
    }

    pub fn attach(&self, report: &mut AssemblyReport) {
        if self.has_entries() {
            report.lifetime = Some(self.clone());
        }
    }

    pub fn fail(&self, report: &mut AssemblyReport, primary: super::Diagnostic) -> Vec<super::Diagnostic> {
        self.attach(report);
        let mut out = vec![primary];
        if self.has_entries() {
            out.extend(self.release(self.cleanup_timeout));
        }
        out
    }

    pub fn release(&self, budget: Duration) -> Vec<super::Diagnostic> {
        let mut state = lock(&self.core.state);
        if !state.release_started {
            state.release_started = true;
            let entries = state.entries.clone();
            let timeout = self.cleanup_timeout;
            let core = self.core.clone();
            std::thread::spawn(move || {
                let deadline = Instant::now() + timeout;
                let mut diags = Vec::new();
                for (path, lease) in entries.iter().rev() {
                    lease.request_close();
                    let remaining = deadline.saturating_duration_since(Instant::now());
                    match lease.wait_closed(remaining) {
                        Ok(()) => {}
                        Err(message) if message == "close failed" => {
                            diags.push(cleanup_diagnostic("CONFIG_CLEANUP_FAILED", path));
                        }
                        Err(_) => {
                            diags.push(cleanup_diagnostic("CONFIG_CLEANUP_INCOMPLETE", path));
                        }
                    }
                }
                let mut inner = lock(&core.state);
                inner.diagnostics = diags;
                inner.release_done = true;
                core.condvar.notify_all();
            });
        }
        let deadline = Instant::now() + budget;
        while !state.release_done {
            let now = Instant::now();
            if now >= deadline {
                return vec![cleanup_diagnostic("CONFIG_CLEANUP_INCOMPLETE", &[])];
            }
            let (next, _) = self
                .core
                .condvar
                .wait_timeout(state, deadline - now)
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            state = next;
        }
        state.diagnostics.clone()
    }
}
