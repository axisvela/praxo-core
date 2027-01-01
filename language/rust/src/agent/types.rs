use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use crate::context::{ContextBudget, ContextCompactor, Offloader};
use crate::event::Sink;
use crate::execution::OutcomeLedger;
use crate::agent::lifecycle::LifecycleObserver;
use crate::hitl::{InterruptApproval, InterruptHandler};
use crate::middleware::{
    Middleware, ModelMiddleware, PiiRedactor, StructuredOutput, ToolSelector,
};
use crate::model::{Message, Model, ResponseFormat, StreamingModel, Usage};
use crate::policy::Hook;
use crate::stream::StreamHandler;
use crate::tool::Registry;

pub struct Session {
    pub id: String,
    pub tenant_id: String,
    pub workspace_id: String,
    pub messages: Vec<Message>,
}

impl Session {
    pub fn new(id: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            tenant_id: "default".to_string(),
            workspace_id: String::new(),
            messages: Vec::new(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct RunResult {
    pub run_id: String,
    pub output: String,
    pub steps: usize,
    pub usage: Usage,
}

#[derive(Clone, Default)]
pub struct CancellationToken {
    inner: Arc<AtomicBool>,
}

impl CancellationToken {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn cancel(&self) {
        self.inner.store(true, Ordering::SeqCst);
    }

    pub fn is_cancelled(&self) -> bool {
        self.inner.load(Ordering::SeqCst)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ToolScopeMode {
    Unspecified,
    None,
    Named,
    AllRegistered,
}

#[derive(Debug, Clone)]
pub struct ToolScope {
    pub mode: ToolScopeMode,
    pub names: Vec<String>,
}

pub struct AgentOptions {
    pub model: Arc<dyn Model>,
    pub tools: Option<Arc<Registry>>,
    pub events: Option<Arc<dyn Sink>>,
    pub policy: Option<Arc<dyn Hook>>,
    pub system_prompt: String,
    pub memory_files: Vec<String>,
    pub context: Option<ContextBudget>,
    pub compactor: Option<Arc<dyn ContextCompactor>>,
    pub offloader: Option<Arc<dyn Offloader>>,
    pub offload_threshold_bytes: usize,
    pub middleware: Vec<Box<dyn Middleware>>,
    pub model_middleware: Vec<ModelMiddleware>,
    pub structured_output: Option<StructuredOutput>,
    pub allowed_tools: Vec<String>,
    pub tool_selector: Option<Arc<dyn ToolSelector>>,
    pub pii_redactor: Option<PiiRedactor>,
    pub model_call_limit: usize,
    pub tool_call_limit: usize,
    pub fallback_model: Option<Arc<dyn Model>>,
    pub tool_choice: Option<String>,
    pub response_format: Option<ResponseFormat>,
    pub max_steps: usize,
    pub max_parallel_tools: usize,
    pub cancellation: Option<CancellationToken>,
    pub streaming_model: Option<Arc<dyn StreamingModel>>,
    pub max_tokens: i64,
    pub interrupt_on: Vec<String>,
    pub on_interrupt_decision: Option<InterruptHandler>,
    pub on_interrupt: Option<InterruptApproval>,
    pub on_stream: Option<StreamHandler>,
    pub require_policy: bool,
    pub require_tool_scope: bool,
    pub scope: Option<ToolScope>,
    pub allow_no_policy: bool,
    pub legacy: bool,
    pub deadline_ms: u64,
    pub outcome_ledger: Option<Arc<dyn OutcomeLedger>>,
    pub lifecycle: Option<Arc<dyn LifecycleObserver>>,
}

impl AgentOptions {
    pub fn new(model: Arc<dyn Model>) -> Self {
        Self {
            model,
            tools: None,
            events: None,
            policy: None,
            system_prompt: String::new(),
            memory_files: Vec::new(),
            context: None,
            compactor: None,
            offloader: None,
            offload_threshold_bytes: 0,
            middleware: Vec::new(),
            model_middleware: Vec::new(),
            structured_output: None,
            allowed_tools: Vec::new(),
            tool_selector: None,
            pii_redactor: None,
            model_call_limit: 0,
            tool_call_limit: 0,
            fallback_model: None,
            tool_choice: None,
            response_format: None,
            max_steps: 8,
            max_parallel_tools: 0,
            cancellation: None,
            streaming_model: None,
            max_tokens: 0,
            interrupt_on: Vec::new(),
            on_interrupt_decision: None,
            on_interrupt: None,
            on_stream: None,
            require_policy: false,
            require_tool_scope: false,
            scope: None,
            allow_no_policy: false,
            legacy: false,
            deadline_ms: 0,
            outcome_ledger: None,
            lifecycle: None,
        }
    }

    pub fn legacy(model: Arc<dyn Model>) -> Self {
        let mut options = Self::new(model);
        options.legacy = true;
        options
    }
}
