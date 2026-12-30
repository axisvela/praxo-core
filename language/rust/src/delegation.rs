use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant, SystemTime};

use serde_json::Value;

use crate::errors::{PraxoError, Result};
use crate::model::{Message, Usage};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SubagentMode {
    Isolated,
    Fork,
}

impl SubagentMode {
    pub fn wire(&self) -> &'static str {
        match self {
            SubagentMode::Isolated => "isolated",
            SubagentMode::Fork => "fork",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SubagentStatus {
    Queued,
    Running,
    Completed,
    Failed,
    Canceled,
}

impl SubagentStatus {
    pub fn wire(&self) -> &'static str {
        match self {
            SubagentStatus::Queued => "queued",
            SubagentStatus::Running => "running",
            SubagentStatus::Completed => "completed",
            SubagentStatus::Failed => "failed",
            SubagentStatus::Canceled => "canceled",
        }
    }

    pub fn terminal(&self) -> bool {
        matches!(
            self,
            SubagentStatus::Completed | SubagentStatus::Failed | SubagentStatus::Canceled
        )
    }
}

#[derive(Debug, Clone)]
pub struct SubagentRequest {
    pub parent_session_id: String,
    pub agent_id: String,
    pub prompt: String,
    pub context: HashMap<String, Value>,
    pub mode: SubagentMode,
    pub history: Vec<Message>,
}

impl SubagentRequest {
    pub fn new(
        parent_session_id: impl Into<String>,
        agent_id: impl Into<String>,
        prompt: impl Into<String>,
    ) -> Self {
        Self {
            parent_session_id: parent_session_id.into(),
            agent_id: agent_id.into(),
            prompt: prompt.into(),
            context: HashMap::new(),
            mode: SubagentMode::Isolated,
            history: Vec::new(),
        }
    }

    pub fn mode(mut self, mode: SubagentMode) -> Self {
        self.mode = mode;
        self
    }

    pub fn history(mut self, history: Vec<Message>) -> Self {
        self.history = history;
        self
    }
}

#[derive(Debug, Clone)]
pub struct SubagentResult {
    pub task_id: String,
    pub agent_id: String,
    pub output: String,
    pub usage: Option<Usage>,
}

impl SubagentResult {
    pub fn output(output: impl Into<String>) -> Self {
        Self {
            task_id: String::new(),
            agent_id: String::new(),
            output: output.into(),
            usage: None,
        }
    }
}

#[derive(Debug, Clone)]
pub struct SubagentTask {
    pub id: String,
    pub parent_session_id: String,
    pub agent_id: String,
    pub mode: SubagentMode,
    pub status: SubagentStatus,
    pub output: String,
    pub error: String,
    pub created_at: SystemTime,
    pub updated_at: SystemTime,
}

pub trait SubagentRunner: Send + Sync {
    fn run(&self, request: &SubagentRequest) -> Result<SubagentResult>;

    fn update(&self, _task_id: &str, _prompt: &str) -> Result<()> {
        Err(PraxoError::new(
            "AGENT_SUBAGENT_UPDATE_UNSUPPORTED",
            "agent: subagent update unsupported",
        ))
    }
}

struct SlotState {
    task: SubagentTask,
    cancel_requested: bool,
}

struct Slot {
    state: Mutex<SlotState>,
    ready: Condvar,
}

impl Slot {
    fn new(task: SubagentTask) -> Self {
        Self {
            state: Mutex::new(SlotState {
                task,
                cancel_requested: false,
            }),
            ready: Condvar::new(),
        }
    }

    fn start(&self) -> bool {
        let mut state = self.state.lock().expect("task");
        if state.task.status.terminal() {
            return false;
        }
        if state.cancel_requested {
            state.task.status = SubagentStatus::Canceled;
            state.task.output.clear();
            state.task.error.clear();
            state.task.updated_at = SystemTime::now();
            self.ready.notify_all();
            return false;
        }
        state.task.status = SubagentStatus::Running;
        state.task.updated_at = SystemTime::now();
        true
    }

    fn finish(&self, result: Result<SubagentResult>) {
        let mut state = self.state.lock().expect("task");
        if state.task.status.terminal() {
            return;
        }
        if state.cancel_requested {
            state.task.status = SubagentStatus::Canceled;
            state.task.output.clear();
            state.task.error.clear();
        } else {
            match result {
                Ok(result) => {
                    state.task.status = SubagentStatus::Completed;
                    state.task.output = result.output;
                    state.task.error.clear();
                }
                Err(error) => {
                    state.task.status = SubagentStatus::Failed;
                    state.task.output.clear();
                    state.task.error = error.to_string();
                }
            }
        }
        state.task.updated_at = SystemTime::now();
        self.ready.notify_all();
    }

    fn request_cancel(&self) {
        let mut state = self.state.lock().expect("task");
        if state.task.status.terminal() || state.cancel_requested {
            return;
        }
        state.cancel_requested = true;
        if state.task.status == SubagentStatus::Queued {
            state.task.status = SubagentStatus::Canceled;
            state.task.output.clear();
            state.task.error.clear();
            state.task.updated_at = SystemTime::now();
            self.ready.notify_all();
        }
    }
}

pub struct SubagentManager {
    runner: Arc<dyn SubagentRunner>,
    tasks: Mutex<HashMap<String, Arc<Slot>>>,
    sequence: AtomicU64,
}

impl SubagentManager {
    pub fn new(runner: Arc<dyn SubagentRunner>) -> Self {
        Self {
            runner,
            tasks: Mutex::new(HashMap::new()),
            sequence: AtomicU64::new(0),
        }
    }

    pub fn launch(&self, request: SubagentRequest) -> Result<SubagentTask> {
        if request.parent_session_id.is_empty() || request.agent_id.is_empty() {
            return Err(PraxoError::new(
                "AGENT_SUBAGENT_INVALID",
                "agent: subagent parent session and agent id are required",
            ));
        }
        let id = format!(
            "subagent-{}",
            self.sequence.fetch_add(1, Ordering::SeqCst) + 1
        );
        let now = SystemTime::now();
        let task = SubagentTask {
            id: id.clone(),
            parent_session_id: request.parent_session_id.clone(),
            agent_id: request.agent_id.clone(),
            mode: request.mode,
            status: SubagentStatus::Queued,
            output: String::new(),
            error: String::new(),
            created_at: now,
            updated_at: now,
        };
        let slot = Arc::new(Slot::new(task.clone()));
        self.tasks
            .lock()
            .expect("tasks")
            .insert(id.clone(), slot.clone());
        let runner = Arc::clone(&self.runner);
        std::thread::spawn(move || {
            if !slot.start() {
                return;
            }
            slot.finish(runner.run(&request));
        });
        Ok(task)
    }

    pub fn check(&self, task_id: &str) -> Option<SubagentTask> {
        self.tasks
            .lock()
            .expect("tasks")
            .get(task_id)
            .map(|slot| slot.state.lock().expect("task").task.clone())
    }

    pub fn wait(&self, task_id: &str, timeout: Option<Duration>) -> Result<SubagentTask> {
        let slot = self.slot(task_id)?;
        let deadline = timeout.map(|value| Instant::now() + value);
        let mut state = slot.state.lock().expect("task");
        loop {
            if state.task.status.terminal() {
                return Ok(state.task.clone());
            }
            state = match deadline {
                None => slot.ready.wait(state).expect("task"),
                Some(deadline) => {
                    let now = Instant::now();
                    if now >= deadline {
                        return Err(PraxoError::new(
                            "AGENT_SUBAGENT_TIMEOUT",
                            "agent: subagent wait timed out",
                        ));
                    }
                    slot.ready
                        .wait_timeout(state, deadline - now)
                        .expect("task")
                        .0
                }
            };
        }
    }

    pub fn update(&self, task_id: &str, prompt: &str) -> Result<()> {
        let slot = self.slot(task_id)?;
        {
            let state = slot.state.lock().expect("task");
            if state.task.status != SubagentStatus::Running || state.cancel_requested {
                return Err(PraxoError::new(
                    "AGENT_SUBAGENT_NOT_RUNNING",
                    format!("agent: subagent task \"{task_id}\" is not running"),
                ));
            }
        }
        self.runner.update(task_id, prompt)
    }

    pub fn cancel(&self, task_id: &str) -> Result<()> {
        let slot = self.slot(task_id)?;
        slot.request_cancel();
        Ok(())
    }

    fn slot(&self, task_id: &str) -> Result<Arc<Slot>> {
        self.tasks
            .lock()
            .expect("tasks")
            .get(task_id)
            .cloned()
            .ok_or_else(|| {
                PraxoError::new(
                    "AGENT_SUBAGENT_NOT_FOUND",
                    format!("agent: unknown subagent task \"{task_id}\""),
                )
            })
    }
}
