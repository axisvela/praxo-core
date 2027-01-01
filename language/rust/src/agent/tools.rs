use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use serde_json::{Map, Value};

use crate::errors::{PraxoError, Result};
use crate::middleware::{MiddlewareToolCall, ToolResult};
use crate::model::{Message, ToolCall, ToolSpec};
use crate::policy::Action;
use crate::stream::{STREAM_TASKS, STREAM_UPDATES};
use crate::tool::Tool;

use super::lifecycle::{self, LifecycleContext, LifecycleKind, LifecyclePhase};
use super::Agent;

impl Agent {
    pub(super) fn tool_specs(&self) -> Vec<ToolSpec> {
        if let Some(bindings) = &self.governed_tool_binding {
            let mut specs: Vec<ToolSpec> = bindings.values().map(|tool| tool.spec()).collect();
            specs.sort_by(|left, right| left.name.cmp(&right.name));
            return specs;
        }
        let Some(tools) = &self.options.tools else {
            return Vec::new();
        };
        let specs = tools.specs();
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

    fn resolve_tool(&self, name: &str) -> Result<Arc<dyn Tool>> {
        if let Some(bindings) = &self.governed_tool_binding {
            return bindings
                .get(name)
                .cloned()
                .ok_or_else(|| PraxoError::tool_not_found(format!("tool not found: {name}")));
        }
        let tools = self.options.tools.as_ref().ok_or_else(|| {
            PraxoError::tool_not_found(format!("tool {name} is not registered"))
        })?;
        tools.get(name)
    }

    pub(super) fn invoke_tools(
        &self,
        calls: &[ToolCall],
        run_id: &str,
        session_id: &str,
        step: usize,
        base_messages: usize,
    ) -> Result<(Vec<Message>, Vec<ToolCall>)> {
        let mut prepared = Vec::with_capacity(calls.len());
        for (index, call) in calls.iter().enumerate() {
            let action_id = format!("{run_id}:tool:{step}:{index}");
            prepared.push(
                self.prepare_tool(call, run_id, session_id, step, action_id)?,
            );
        }
        let results: Vec<ToolResult> = if self.options.max_parallel_tools <= 1
            || prepared.len() <= 1
        {
            prepared
                .iter()
                .map(|item| self.execute_prepared(item))
                .collect()
        } else {
            let workers = self.options.max_parallel_tools.min(prepared.len());
            let next = AtomicUsize::new(0);
            let collected: Mutex<Vec<Option<ToolResult>>> =
                Mutex::new((0..prepared.len()).map(|_| None).collect());
            std::thread::scope(|scope| {
                for _ in 0..workers {
                    scope.spawn(|| loop {
                        let index = next.fetch_add(1, Ordering::SeqCst);
                        if index >= prepared.len() {
                            break;
                        }
                        let result = self.execute_prepared(&prepared[index]);
                        collected.lock().expect("tool results")[index] = Some(result);
                    });
                }
            });
            let mut guard = collected.lock().expect("tool results");
            guard
                .iter_mut()
                .map(|slot| slot.take().expect("tool result"))
                .collect()
        };
        let mut out = Vec::new();
        let mut first_error: Option<PraxoError> = None;
        let mut successful = 0usize;
        for (item, result) in prepared.iter().zip(results.into_iter()) {
            match self.finish_tool(item, result, run_id, session_id, step) {
                Ok(message) => {
                    if first_error.is_none() {
                        successful += 1;
                        let data = serde_json::json!({
                            "messages": base_messages + successful,
                            "tool": item.active.name,
                        });
                        match self.emit_stream(
                            run_id,
                            session_id,
                            STREAM_UPDATES,
                            step,
                            Some(data),
                        ) {
                            Ok(()) => out.push(message),
                            Err(error) => {
                                first_error = Some(error);
                            }
                        }
                    }
                }
                Err(error) => {
                    first_error.get_or_insert(error);
                }
            }
        }
        let effective = prepared.iter().map(|item| item.active.clone()).collect();
        first_error.map_or(Ok((out, effective)), Err)
    }

    fn prepare_tool(
        &self,
        call: &ToolCall,
        run_id: &str,
        session_id: &str,
        step: usize,
        action_id: String,
    ) -> Result<PreparedTool> {
        let lifecycle_context = lifecycle::current_context()
            .map(|context| context.with_action(action_id));
        let _action_scope = lifecycle_context
            .clone()
            .map(lifecycle::enter_context);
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
                lifecycle_context,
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
                lifecycle_context,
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
        let tool = self.resolve_tool(&active.name)?;
        let mut data = Map::new();
        data.insert("name".to_string(), Value::String(active.name.clone()));
        data.insert(
            "arguments".to_string(),
            Value::Object(active.arguments.clone()),
        );
        self.emit("tool.call", session_id, run_id, Some(data))?;
        let mut task = Map::new();
        task.insert("status".to_string(), Value::String("start".to_string()));
        task.insert("name".to_string(), Value::String(active.name.clone()));
        task.insert(
            "arguments".to_string(),
            Value::Object(active.arguments.clone()),
        );
        self.emit_stream(
            run_id,
            session_id,
            STREAM_TASKS,
            step,
            Some(Value::Object(task)),
        )?;
        Ok(PreparedTool {
            middleware_call,
            active,
            tool: Some(tool),
            skip: false,
            value: Value::Null,
            error: None,
            lifecycle_context,
        })
    }

    fn execute_prepared(&self, prepared: &PreparedTool) -> ToolResult {
        if let Err(error) = self.throw_if_cancelled() {
            if !prepared.skip {
                let context = prepared.lifecycle_context.as_ref();
                lifecycle::observe(
                    self.options.lifecycle.as_ref(),
                    context,
                    LifecycleKind::ToolAction,
                    LifecyclePhase::Start,
                    None,
                );
                lifecycle::observe(
                    self.options.lifecycle.as_ref(),
                    context,
                    LifecycleKind::ToolAction,
                    LifecyclePhase::End,
                    Some(&error),
                );
            }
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
        let action_context = prepared.lifecycle_context.as_ref();
        lifecycle::observe(
            self.options.lifecycle.as_ref(),
            action_context,
            LifecycleKind::ToolAction,
            LifecyclePhase::Start,
            None,
        );
        let attempt_context = prepared
            .lifecycle_context
            .as_ref()
            .map(|context| context.next_attempt("tool"));
        lifecycle::observe(
            self.options.lifecycle.as_ref(),
            attempt_context.as_ref(),
            LifecycleKind::ToolAttempt,
            LifecyclePhase::Start,
            None,
        );
        let tool = prepared.tool.as_ref().expect("prepared tool");
        let result = match tool.invoke(&prepared.active.arguments) {
            Ok(value) => ToolResult { value, error: None },
            Err(error) => ToolResult {
                value: Value::Null,
                error: Some(error),
            },
        };
        lifecycle::observe(
            self.options.lifecycle.as_ref(),
            attempt_context.as_ref(),
            LifecycleKind::ToolAttempt,
            LifecyclePhase::End,
            result.error.as_ref(),
        );
        lifecycle::observe(
            self.options.lifecycle.as_ref(),
            action_context,
            LifecycleKind::ToolAction,
            LifecyclePhase::End,
            result.error.as_ref(),
        );
        result
    }

    fn finish_tool(
        &self,
        prepared: &PreparedTool,
        mut result: ToolResult,
        run_id: &str,
        session_id: &str,
        step: usize,
    ) -> Result<Message> {
        let observer_error = self.after_tool(&prepared.middleware_call, &mut result).err();
        if observer_error.is_some() {
            if let Some(error) = result.error.take() {
                return Err(with_secondary_diagnostic(error, observer_error));
            }
            return Err(observer_error.expect("observer error"));
        }
        let mut task = Map::new();
        task.insert("status".to_string(), Value::String("end".to_string()));
        task.insert(
            "name".to_string(),
            Value::String(prepared.active.name.clone()),
        );
        task.insert("result".to_string(), result.value.clone());
        if let Some(error) = &result.error {
            task.insert("error".to_string(), Value::String(error.message.clone()));
        }
        self.emit_stream(
            run_id,
            session_id,
            STREAM_TASKS,
            step,
            Some(Value::Object(task)),
        )?;
        if let Some(error) = result.error.take() {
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
    lifecycle_context: Option<LifecycleContext>,
}

fn with_secondary_diagnostic(
    mut primary: PraxoError,
    secondary: Option<PraxoError>,
) -> PraxoError {
    if let Some(secondary) = secondary {
        primary.attach_secondary(secondary.clone());
        primary.message = format!(
            "{}; after_tool observer failed: {}: {}",
            primary.message, secondary.code, secondary.message
        );
    }
    primary
}
