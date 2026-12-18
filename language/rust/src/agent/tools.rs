use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use serde_json::{Map, Value};

use crate::errors::{PraxoError, Result};
use crate::middleware::{MiddlewareToolCall, ToolResult};
use crate::model::{Message, ToolCall, ToolSpec};
use crate::policy::Action;
use crate::tool::Tool;

use super::Agent;

impl Agent {
    pub(super) fn tool_specs(&self) -> Vec<ToolSpec> {
        let Some(tools) = &self.options.tools else {
            return Vec::new();
        };
        let specs = tools.specs();
        if let Some(governed) = &self.governed_tools {
            return specs
                .into_iter()
                .filter(|spec| governed.contains(&spec.name))
                .collect();
        }
        if self.options.allowed_tools.is_empty() {
            return specs;
        }
        specs
            .into_iter()
            .filter(|spec| self.options.allowed_tools.contains(&spec.name))
            .collect()
    }

    fn tool_allowed(&self, name: &str) -> bool {
        if let Some(governed) = &self.governed_tools {
            return governed.contains(name);
        }
        self.options.allowed_tools.is_empty()
            || self.options.allowed_tools.iter().any(|item| item == name)
    }

    pub(super) fn invoke_tools(
        &self,
        calls: &[ToolCall],
        run_id: &str,
        session_id: &str,
    ) -> Result<(Vec<Message>, Vec<ToolCall>)> {
        if self.options.max_parallel_tools <= 1 || calls.len() <= 1 {
            let mut out = Vec::new();
            let mut effective = Vec::new();
            for call in calls {
                let (message, active) = self.invoke_tool(call, run_id, session_id)?;
                out.push(message);
                effective.push(active);
            }
            return Ok((out, effective));
        }
        let mut prepared = Vec::new();
        for call in calls {
            prepared.push(self.prepare_tool(call, run_id, session_id)?);
        }
        let workers = self.options.max_parallel_tools.min(prepared.len());
        let next = AtomicUsize::new(0);
        let results: Mutex<Vec<Option<ToolResult>>> =
            Mutex::new((0..prepared.len()).map(|_| None).collect());
        std::thread::scope(|scope| {
            for _ in 0..workers {
                scope.spawn(|| loop {
                    let index = next.fetch_add(1, Ordering::SeqCst);
                    if index >= prepared.len() {
                        break;
                    }
                    let result = self.execute_prepared(&prepared[index]);
                    results.lock().expect("tool results")[index] = Some(result);
                });
            }
        });
        let mut out = Vec::new();
        let mut first_error = None;
        for (index, item) in prepared.iter().enumerate() {
            let result = results
                .lock()
                .expect("tool results")
                .get_mut(index)
                .and_then(Option::take)
                .expect("tool result");
            match self.finish_tool(item, result) {
                Ok(message) => out.push(message),
                Err(error) => {
                    first_error.get_or_insert(error);
                }
            }
        }
        let effective = prepared.iter().map(|item| item.active.clone()).collect();
        first_error.map_or(Ok((out, effective)), Err)
    }

    fn invoke_tool(
        &self,
        call: &ToolCall,
        run_id: &str,
        session_id: &str,
    ) -> Result<(Message, ToolCall)> {
        let prepared = self.prepare_tool(call, run_id, session_id)?;
        let active = prepared.active.clone();
        let result = self.execute_prepared(&prepared);
        let message = self.finish_tool(&prepared, result)?;
        Ok((message, active))
    }

    fn prepare_tool(
        &self,
        call: &ToolCall,
        run_id: &str,
        session_id: &str,
    ) -> Result<PreparedTool> {
        self.throw_if_cancelled()?;
        let original_name = call.name.clone();
        let original_arguments = call.arguments.clone();
        if !self.tool_allowed(&original_name) {
            return Err(PraxoError::new(
                "AGENT_TOOL_NOT_ALLOWED",
                format!("agent: tool {original_name} is not allowed"),
            ));
        }
        self.authorize(&Action {
            kind: "tool.invoke".to_string(),
            session_id: session_id.to_string(),
            tool_name: Some(original_name.clone()),
            arguments: Some(original_arguments.clone()),
        })?;
        let mut middleware_call = MiddlewareToolCall {
            run_id: run_id.to_string(),
            session_id: session_id.to_string(),
            call: call.clone(),
            skip: false,
            result: None,
            error: None,
        };
        self.before_tool(&mut middleware_call)?;
        let mut active = middleware_call.call.clone();
        if !self.tool_allowed(&active.name) {
            return Err(PraxoError::new(
                "AGENT_TOOL_NOT_ALLOWED",
                format!("agent: tool {} is not allowed", active.name),
            ));
        }
        if middleware_call.skip {
            let value = middleware_call.result.take().unwrap_or(Value::Null);
            let error = middleware_call.error.take();
            return Ok(PreparedTool {
                middleware_call,
                active,
                tool: None,
                skip: true,
                value,
                error,
            });
        }
        if let Some(value) = self.apply_interrupt(&mut active, run_id, session_id)? {
            middleware_call.call = active.clone();
            return Ok(PreparedTool {
                middleware_call,
                active,
                tool: None,
                skip: true,
                value,
                error: None,
            });
        }
        middleware_call.call = active.clone();
        if active.name != original_name || active.arguments != original_arguments {
            self.authorize(&Action {
                kind: "tool.invoke".to_string(),
                session_id: session_id.to_string(),
                tool_name: Some(active.name.clone()),
                arguments: Some(active.arguments.clone()),
            })?;
        }
        let tools = self.options.tools.as_ref().ok_or_else(|| {
            PraxoError::tool_not_found(format!("tool {} is not registered", active.name))
        })?;
        let tool = tools.get(&active.name)?;
        let mut data = Map::new();
        data.insert("name".to_string(), Value::String(active.name.clone()));
        data.insert(
            "arguments".to_string(),
            Value::Object(active.arguments.clone()),
        );
        self.emit("tool.call", session_id, run_id, Some(data))?;
        Ok(PreparedTool {
            middleware_call,
            active,
            tool: Some(tool),
            skip: false,
            value: Value::Null,
            error: None,
        })
    }

    fn execute_prepared(&self, prepared: &PreparedTool) -> ToolResult {
        if let Err(error) = self.throw_if_cancelled() {
            return ToolResult {
                value: Value::Null,
                error: Some(error),
            };
        }
        if prepared.skip {
            return ToolResult {
                value: prepared.value.clone(),
                error: prepared.error.clone(),
            };
        }
        let tool = prepared.tool.as_ref().expect("prepared tool");
        match tool.invoke(&prepared.active.arguments) {
            Ok(value) => ToolResult { value, error: None },
            Err(error) => ToolResult {
                value: Value::Null,
                error: Some(error),
            },
        }
    }

    fn finish_tool(&self, prepared: &PreparedTool, mut result: ToolResult) -> Result<Message> {
        let observer_error = self.after_tool(&prepared.middleware_call, &mut result).err();
        if let Some(error) = result.error.take() {
            return Err(with_secondary_diagnostic(error, observer_error));
        }
        if let Some(error) = observer_error {
            return Err(error);
        }
        let mut content = serde_json::to_string(&result.value)
            .map_err(|error| PraxoError::new("TOOL_RESULT", error.to_string()))?;
        let raw = content.as_bytes();
        if let Some(offloader) = &self.options.offloader {
            if self.options.offload_threshold_bytes > 0
                && raw.len() > self.options.offload_threshold_bytes
            {
                let reference =
                    offloader.offload(&prepared.active.name, &prepared.active.id, raw)?;
                if reference.is_empty() {
                    return Err(PraxoError::new(
                        "AGENT_OFFLOAD",
                        "agent: offloader returned an empty placeholder",
                    ));
                }
                content = reference;
            }
        }
        Ok(Message::tool(content, prepared.active.id.clone()))
    }
}

struct PreparedTool {
    middleware_call: MiddlewareToolCall,
    active: ToolCall,
    tool: Option<Arc<dyn Tool>>,
    skip: bool,
    value: Value,
    error: Option<PraxoError>,
}

fn with_secondary_diagnostic(
    mut primary: PraxoError,
    secondary: Option<PraxoError>,
) -> PraxoError {
    if let Some(secondary) = secondary {
        primary.message = format!(
            "{}; after_tool observer failed: {}: {}",
            primary.message, secondary.code, secondary.message
        );
    }
    primary
}
