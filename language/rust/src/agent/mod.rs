mod governance;
mod interrupt;
mod lifecycle;
mod middleware;
mod model;
mod run;
mod tools;
mod types;

#[cfg(test)]
#[path = "governance_tests.rs"]
mod governance_tests;

pub use lifecycle::{
    LifecycleError, LifecycleEvent, LifecycleKind, LifecycleObserver, LifecycleOutcome,
    LifecyclePhase,
};
pub use types::{AgentOptions, CancellationToken, RunResult, Session, ToolScope, ToolScopeMode};

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use serde_json::{Map, Value};

use crate::context::load_agents_md;
use crate::errors::{PraxoError, Result};
use crate::event::{now_iso, Event};
use crate::middleware::{
    fallback_model, merge_middleware, CallLimitMiddleware, Middleware, ModelMiddleware,
    PiiMiddleware, ToolSelectionMiddleware,
};
use crate::stream::StreamPart;
use crate::tool::Tool;

use governance::{bind_governed, resolve_governed};

pub struct Agent {
    options: AgentOptions,
    system_prompt: String,
    middleware: Vec<Box<dyn Middleware>>,
    model_middleware: Vec<ModelMiddleware>,
    governed_tools: Option<HashSet<String>>,
    governed_tool_binding: Option<HashMap<String, Arc<dyn Tool>>>,
}

impl Agent {
    pub fn new(mut options: AgentOptions) -> Result<Self> {
        let (governed_tools, governed_tool_binding) = if options.legacy {
            if options.require_policy && options.policy.is_none() {
                return Err(PraxoError::new(
                    "AGENT_INVALID_OPTIONS",
                    "agent: require policy: policy is required",
                ));
            }
            if options.require_tool_scope && options.allowed_tools.is_empty() {
                return Err(PraxoError::new(
                    "AGENT_INVALID_OPTIONS",
                    "agent: require tool scope: allowed_tools must not be empty",
                ));
            }
            (None, None)
        } else {
            let allowed = resolve_governed(&options)?;
            let binding = bind_governed(&allowed, options.tools.as_deref())?;
            (Some(allowed), Some(binding))
        };
        let memory = load_agents_md(&options.memory_files)?;
        let system_prompt = if memory.is_empty() {
            options.system_prompt.clone()
        } else {
            format!("{}\n\n{}", options.system_prompt, memory)
                .trim()
                .to_string()
        };
        let mut middleware = std::mem::take(&mut options.middleware);
        if let Some(structured) = options.structured_output.take() {
            middleware.push(Box::new(structured));
        }
        if let Some(redactor) = options.pii_redactor.take() {
            middleware.push(Box::new(PiiMiddleware::new(redactor)));
        }
        if let Some(selector) = options.tool_selector.take() {
            middleware.push(Box::new(ToolSelectionMiddleware::new(selector)));
        }
        if options.model_call_limit > 0 || options.tool_call_limit > 0 {
            middleware.push(Box::new(CallLimitMiddleware::new(
                options.model_call_limit,
                options.tool_call_limit,
            )));
        }
        let mut model_middleware = std::mem::take(&mut options.model_middleware);
        if let Some(fallback) = options.fallback_model.take() {
            model_middleware.push(fallback_model(Some(fallback)));
        }
        Ok(Self {
            options,
            system_prompt,
            middleware: merge_middleware(middleware),
            model_middleware,
            governed_tools,
            governed_tool_binding,
        })
    }

    fn emit(
        &self,
        kind: &str,
        session_id: &str,
        run_id: &str,
        data: Option<Map<String, Value>>,
    ) -> Result<()> {
        let Some(events) = &self.options.events else {
            return Ok(());
        };
        let event = Event {
            kind: kind.to_string(),
            session_id: session_id.to_string(),
            run_id: Some(run_id.to_string()),
            data,
            at: Some(now_iso()),
        };
        events.emit(&event)
    }

    pub(super) fn emit_stream(
        &self,
        run_id: &str,
        session_id: &str,
        kind: &str,
        step: usize,
        data: Option<Value>,
    ) -> Result<()> {
        let Some(handler) = &self.options.on_stream else {
            return Ok(());
        };
        let part = StreamPart {
            run_id: run_id.to_string(),
            session_id: session_id.to_string(),
            kind: kind.to_string(),
            step,
            data,
            at: Some(now_iso()),
        };
        match handler(&part) {
            Ok(()) => Ok(()),
            Err(error) => Err(self.classify_stream_error(error)),
        }
    }

    pub(super) fn classify_stream_error(&self, error: PraxoError) -> PraxoError {
        if self.options.legacy {
            return error;
        }
        let classified = crate::classify::classify_error(&error, "stream.deliver");
        if classified.code == error.code {
            error
        } else {
            PraxoError::new("STREAM_DELIVERY_FAILED", error.message)
        }
    }
}
