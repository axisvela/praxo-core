use std::collections::HashMap;
use std::time::SystemTime;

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
