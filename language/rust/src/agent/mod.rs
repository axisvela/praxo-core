mod governance;
mod interrupt;
mod middleware;
mod model;
mod run;
mod tools;
mod types;

#[cfg(test)]
#[path = "governance_tests.rs"]
mod governance_tests;

pub use types::{AgentOptions, CancellationToken, RunResult, Session, ToolScope, ToolScopeMode};

use std::collections::HashSet;

use serde_json::{Map, Value};

use crate::context::load_agents_md;
use crate::errors::{PraxoError, Result};
use crate::event::{now_iso, Event};
use crate::middleware::{
    fallback_model, merge_middleware, CallLimitMiddleware, Middleware, ModelMiddleware,
    PiiMiddleware, ToolSelectionMiddleware,
};

use governance::resolve_governed;

pub struct Agent {
    options: AgentOptions,
    system_prompt: String,
    middleware: Vec<Box<dyn Middleware>>,
    model_middleware: Vec<ModelMiddleware>,
    governed_tools: Option<HashSet<String>>,
}

impl Agent {
    pub fn new(mut options: AgentOptions) -> Result<Self> {
        let governed_tools = if options.legacy {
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
            None
        } else {
            Some(resolve_governed(&options)?)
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
        if let Some(selector) = options.tool_selector.take() {
            middleware.push(Box::new(ToolSelectionMiddleware::new(selector)));
        }
        if let Some(redactor) = options.pii_redactor.take() {
            middleware.push(Box::new(PiiMiddleware::new(redactor)));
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
}
