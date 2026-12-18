use std::sync::atomic::{AtomicUsize, Ordering};

use serde_json::{Map, Value};

use crate::errors::{PraxoError, Result};
use crate::middleware::ModelCall;
use crate::model::{Message, Request, ROLE_SYSTEM, ROLE_USER, Usage};
use crate::policy::Action;

use super::types::{RunResult, Session};
use super::Agent;

static RUN_SEQUENCE: AtomicUsize = AtomicUsize::new(0);

impl Agent {
    pub fn run(&self, session: &Session, prompt: &str) -> Result<RunResult> {
        self.run_internal(session, prompt, None)
    }

    pub fn run_stream(
        &self,
        session: &Session,
        prompt: &str,
        on_delta: &mut dyn FnMut(&str) -> Result<()>,
    ) -> Result<RunResult> {
        self.run_internal(session, prompt, Some(on_delta))
    }

    fn run_internal(
        &self,
        session: &Session,
        prompt: &str,
        mut on_delta: Option<&mut dyn FnMut(&str) -> Result<()>>,
    ) -> Result<RunResult> {
        self.throw_if_cancelled()?;
        let max_steps = if self.options.max_steps > 0 {
            self.options.max_steps
        } else {
            8
        };
        let run_id = format!(
            "run-{}-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default()
                .as_nanos(),
            RUN_SEQUENCE.fetch_add(1, Ordering::Relaxed) + 1
        );
        let mut messages = session.messages.clone();
        if !self.system_prompt.is_empty() {
            messages.insert(0, Message::text(ROLE_SYSTEM, self.system_prompt.clone()));
        }
        messages.push(Message::text(ROLE_USER, prompt));
        let mut usage = Usage::default();

        let mut entered = Vec::new();
        if let Err(error) = self.before_run(&run_id, prompt, &mut entered) {
            let _ = self.after_run_entered(&entered, None, Some(&error));
            return Err(error);
        }
            let mut after_run_invoked = false;
            let mut completion_started = false;
        let outcome = (|| -> Result<RunResult> {
            self.emit("run.started", &session.id, &run_id, None)?;
            for step in 1..=max_steps {
                self.throw_if_cancelled()?;
                self.authorize(&Action {
                    kind: "model.generate".to_string(),
                    session_id: session.id.clone(),
                    tool_name: None,
                    arguments: None,
                })?;
                messages = self.compact(&messages)?;
                let request = Request {
                    messages: messages.clone(),
                    tools: self.tool_specs(),
                    tool_choice: self.options.tool_choice.clone(),
                    response_format: self.options.response_format.clone(),
                    ..Request::default()
                };
                let mut call = ModelCall {
                    run_id: run_id.clone(),
                    session_id: session.id.clone(),
                    request,
                    skip: false,
                    response: None,
                };
                self.before_model(&mut call)?;
                let mut response = if call.skip {
                    call.response.take().ok_or_else(|| {
                        PraxoError::new(
                            "AGENT_MIDDLEWARE",
                            "agent: model middleware skipped without a response",
                        )
                    })?
                } else if let Some(callback) = on_delta.as_deref_mut() {
                    self.generate_stream(&call.request, callback)?
                } else {
                    self.generate(&call.request)?
                };
                self.throw_if_cancelled()?;
                self.after_model(&call, &response)?;
                usage = usage.plus(response.usage);
                if self.options.max_tokens > 0 {
                    if !usage.measured {
                        return Err(PraxoError::new(
                            "AGENT_MAX_TOKENS",
                            "agent: max tokens exceeded: usage unavailable",
                        ));
                    }
                    if usage.input_tokens + usage.output_tokens > self.options.max_tokens {
                        return Err(PraxoError::max_tokens());
                    }
                }
                if response.message.tool_calls.is_empty() {
                    messages.push(response.message.clone());
                    let mut result = RunResult {
                        run_id: run_id.clone(),
                        output: response.message.content.unwrap_or_default(),
                        steps: step,
                        usage,
                    };
                    after_run_invoked = true;
                    if let Some(error) = self.after_run_entered(&entered, Some(&mut result), None) {
                        return Err(error);
                    }
                    self.throw_if_cancelled()?;
                    completion_started = true;
                    self.emit("run.completed", &session.id, &run_id, None)?;
                    return Ok(result);
                }
                let (tool_messages, effective_calls) = self.invoke_tools(
                    &response.message.tool_calls,
                    &run_id,
                    &session.id,
                )?;
                response.message.tool_calls = effective_calls;
                messages.push(response.message);
                messages.extend(tool_messages);
            }
            Err(PraxoError::max_steps())
        })();

        match outcome {
            Ok(result) => Ok(result),
            Err(error) => {
                if !after_run_invoked {
                    let _ = self.after_run_entered(&entered, None, Some(&error));
                }
                if !completion_started {
                    let mut data = Map::new();
                    data.insert("error".to_string(), Value::String(error.message.clone()));
                    let _ = self.emit("run.failed", &session.id, &run_id, Some(data));
                }
                Err(error)
            }
        }
    }

    fn compact(&self, messages: &[Message]) -> Result<Vec<Message>> {
        let Some(budget) = self.options.context else {
            return Ok(messages.to_vec());
        };
        if budget.max_tokens == 0 {
            return Ok(messages.to_vec());
        }
        let mut current = messages.to_vec();
        if let Some(compactor) = &self.options.compactor {
            if crate::context::estimate_tokens(&current) > budget.max_tokens {
                current = compactor.compact(&current, &budget)?;
            }
        }
        let (out, ok) = budget.compact(&current);
        if !ok {
            return Err(PraxoError::context_budget());
        }
        Ok(out)
    }
}
