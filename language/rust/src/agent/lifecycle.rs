use std::cell::RefCell;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::SystemTime;

use crate::errors::PraxoError;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum LifecycleKind {
    Run,
    Policy,
    ModelAction,
    ModelAttempt,
    ToolAction,
    ToolAttempt,
}

impl LifecycleKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Run => "run",
            Self::Policy => "policy",
            Self::ModelAction => "modelAction",
            Self::ModelAttempt => "modelAttempt",
            Self::ToolAction => "toolAction",
            Self::ToolAttempt => "toolAttempt",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum LifecyclePhase {
    Start,
    End,
}

impl LifecyclePhase {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Start => "start",
            Self::End => "end",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum LifecycleOutcome {
    Completed,
    PolicyDenied,
    Failed,
    Cancelled,
    Timeout,
    Unknown,
}

impl LifecycleOutcome {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Completed => "completed",
            Self::PolicyDenied => "policy-denied",
            Self::Failed => "failed",
            Self::Cancelled => "cancelled",
            Self::Timeout => "timeout",
            Self::Unknown => "unknown",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LifecycleError {
    pub code: String,
    pub category: String,
    pub operation: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LifecycleEvent {
    pub kind: LifecycleKind,
    pub phase: LifecyclePhase,
    pub run_id: String,
    pub root_run_id: String,
    pub parent_run_id: String,
    pub action_id: String,
    pub attempt_id: String,
    pub session_id: String,
    pub at: SystemTime,
    pub outcome: LifecycleOutcome,
    pub error: Option<LifecycleError>,
}

impl Default for LifecycleEvent {
    fn default() -> Self {
        Self {
            kind: LifecycleKind::Run,
            phase: LifecyclePhase::Start,
            run_id: String::new(),
            root_run_id: String::new(),
            parent_run_id: String::new(),
            action_id: String::new(),
            attempt_id: String::new(),
            session_id: String::new(),
            at: SystemTime::UNIX_EPOCH,
            outcome: LifecycleOutcome::Unknown,
            error: None,
        }
    }
}

impl LifecycleEvent {
    pub fn new(
        kind: LifecycleKind,
        phase: LifecyclePhase,
        run_id: impl Into<String>,
    ) -> Self {
        let run_id = run_id.into();
        Self {
            kind,
            phase,
            root_run_id: run_id.clone(),
            run_id,
            at: SystemTime::now(),
            ..Self::default()
        }
    }

    pub fn at(mut self, at: SystemTime) -> Self {
        self.at = at;
        self
    }

    pub fn outcome(mut self, outcome: LifecycleOutcome) -> Self {
        self.outcome = outcome;
        self
    }
}

pub trait LifecycleObserver: Send + Sync {
    fn observe_lifecycle(&self, event: &LifecycleEvent);
}

#[derive(Clone)]
pub(crate) struct LifecycleContext {
    pub run_id: String,
    pub root_run_id: String,
    pub parent_run_id: String,
    pub session_id: String,
    pub action_id: String,
    pub attempt_id: String,
    sequence: Arc<AtomicU64>,
}

impl LifecycleContext {
    fn new(
        run_id: String,
        root_run_id: String,
        parent_run_id: String,
        session_id: String,
    ) -> Self {
        Self {
            run_id,
            root_run_id,
            parent_run_id,
            session_id,
            action_id: String::new(),
            attempt_id: String::new(),
            sequence: Arc::new(AtomicU64::new(0)),
        }
    }

    pub fn with_action(&self, action_id: impl Into<String>) -> Self {
        let mut next = self.clone();
        next.action_id = action_id.into();
        next.attempt_id.clear();
        next
    }

    pub fn next_attempt(&self, attempt_kind: &str) -> Self {
        if self.action_id.is_empty() {
            return self.clone();
        }
        let mut next = self.clone();
        let sequence = self.sequence.fetch_add(1, Ordering::Relaxed) + 1;
        next.attempt_id = format!("{}:{}:{}", self.action_id, attempt_kind, sequence);
        next
    }
}

thread_local! {
    static CURRENT: RefCell<Option<LifecycleContext>> = const { RefCell::new(None) };
}

pub(crate) struct LifecycleScope {
    previous: Option<LifecycleContext>,
    active: bool,
}

impl Drop for LifecycleScope {
    fn drop(&mut self) {
        if self.active {
            CURRENT.with(|cell| *cell.borrow_mut() = self.previous.take());
        }
    }
}

pub(crate) fn enter_run() -> LifecycleScope {
    let Some(correlation) = crate::execution::current_correlation() else {
        return LifecycleScope {
            previous: None,
            active: false,
        };
    };
    let context = LifecycleContext::new(
        correlation.run_id,
        correlation.root_run_id,
        correlation.parent_run_id,
        correlation.session_id,
    );
    enter_context(context)
}

pub(crate) fn enter_context(context: LifecycleContext) -> LifecycleScope {
    let previous = CURRENT.with(|cell| cell.borrow_mut().replace(context));
    LifecycleScope {
        previous,
        active: true,
    }
}

pub(crate) fn current_context() -> Option<LifecycleContext> {
    CURRENT.with(|cell| cell.borrow().clone())
}

pub(crate) fn next_attempt(kind: &str) -> Option<LifecycleContext> {
    current_context().map(|context| context.next_attempt(kind))
}

pub(crate) fn observe(
    observer: Option<&Arc<dyn LifecycleObserver>>,
    context: Option<&LifecycleContext>,
    kind: LifecycleKind,
    phase: LifecyclePhase,
    error: Option<&PraxoError>,
) {
    let Some(observer) = observer else {
        return;
    };
    let mut event = LifecycleEvent {
        kind,
        phase,
        at: SystemTime::now(),
        ..LifecycleEvent::default()
    };
    if let Some(context) = context {
        event.run_id = context.run_id.clone();
        event.root_run_id = context.root_run_id.clone();
        event.parent_run_id = context.parent_run_id.clone();
        event.session_id = context.session_id.clone();
        event.action_id = context.action_id.clone();
        event.attempt_id = context.attempt_id.clone();
    }
    if let Some(error) = error {
        let classified = crate::classify::classify_error(error, operation(kind));
        event.outcome = outcome(error);
        event.error = Some(LifecycleError {
            code: classified.code,
            category: classified.category,
            operation: classified.operation,
        });
    } else if phase == LifecyclePhase::End {
        event.outcome = LifecycleOutcome::Completed;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| observer.observe_lifecycle(&event)));
}

fn operation(kind: LifecycleKind) -> &'static str {
    match kind {
        LifecycleKind::Policy => "policy.authorize",
        LifecycleKind::ModelAction | LifecycleKind::ModelAttempt => "model.generate",
        LifecycleKind::ToolAction | LifecycleKind::ToolAttempt => "tool.invoke",
        LifecycleKind::Run => "run.execute",
    }
}

fn outcome(error: &PraxoError) -> LifecycleOutcome {
    match error.code {
        "AGENT_POLICY_DENIED" | "AGENT_APPROVAL_DENIED" => LifecycleOutcome::PolicyDenied,
        "AGENT_ABORTED" | "AGENT_CANCELLED" => LifecycleOutcome::Cancelled,
        "AGENT_DEADLINE_EXCEEDED" => LifecycleOutcome::Timeout,
        _ => LifecycleOutcome::Failed,
    }
}
