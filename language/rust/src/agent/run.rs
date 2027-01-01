use std::sync::atomic::{AtomicUsize, Ordering};

use serde_json::{json, Map, Value};

use crate::errors::{PraxoError, Result};
use crate::middleware::ModelCall;
use crate::model::{Message, Request, Response, ROLE_SYSTEM, ROLE_USER, Usage};
use crate::policy::Action;
use crate::stream::{
    STREAM_CHECKPOINT, STREAM_MESSAGES, STREAM_VALUES,
};

use super::lifecycle::{self, LifecycleKind, LifecyclePhase};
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
        let _deadline_scope = crate::execution::enter_deadline(
            std::time::Duration::from_millis(self.options.deadline_ms),
        );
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
        let _correlation_scope =
            crate::execution::enter_correlation(&run_id, &session.id);
        let _lifecycle_scope = lifecycle::enter_run();
        let run_context = lifecycle::current_context();
        let mut messages = session.messages.clone();
        if !self.system_prompt.is_empty() {
            messages.insert(0, Message::text(ROLE_SYSTEM, self.system_prompt.clone()));
        }
        messages.push(Message::text(ROLE_USER, prompt));
        let mut usage = Usage::default();

        let mut entered = Vec::new();
        if let Err(mut error) = self.before_run(&run_id, prompt, &mut entered) {
            if let Some(secondary) = self.after_run_entered(&entered, None, Some(&error)) {
                error.attach_secondary(secondary);
            }
            return Err(error);
        }
            let mut after_run_invoked = false;
            let mut completion_started = false;
        lifecycle::observe(
            self.options.lifecycle.as_ref(),
            run_context.as_ref(),
            LifecycleKind::Run,
            LifecyclePhase::Start,
            None,
        );
        let outcome = (|| -> Result<RunResult> {
            self.emit_stream(
                &run_id,
                &session.id,
                STREAM_VALUES,
                0,
                Some(json!({
                    "prompt": prompt,
                    "messages": messages.len(),
                })),
            )?;
            self.emit("run.started", &session.id, &run_id, None)?;
            for step in 1..=max_steps {
                self.throw_if_cancelled()?;
                let model_action = run_context.as_ref().map(|context| {
                    context.with_action(format!("{run_id}:model:{step}"))
                });
                lifecycle::observe(
                    self.options.lifecycle.as_ref(),
                    model_action.as_ref(),
                    LifecycleKind::ModelAction,
                    LifecyclePhase::Start,
                    None,
                );
                let model_result = {
                    let _action_scope = model_action
                        .clone()
                        .map(lifecycle::enter_context);
                    (|| -> Result<Response> {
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
                        let response = if call.skip {
                            call.response.take().ok_or_else(|| {
                                PraxoError::new(
                                    "AGENT_MIDDLEWARE",
                                    "agent: model middleware skipped without a response",
                                )
                            })?
                        } else {
                            let attempt_context = model_action
                                .as_ref()
                                .map(|context| context.next_attempt("model"));
                            lifecycle::observe(
                                self.options.lifecycle.as_ref(),
                                attempt_context.as_ref(),
                                LifecycleKind::ModelAttempt,
                                LifecyclePhase::Start,
                                None,
                            );
                            let result = if let Some(callback) = on_delta.as_deref_mut() {
                                let mut delta = |value: &str| -> Result<()> {
                                    callback(value)
                                        .map_err(|error| self.classify_stream_error(error))
                                };
                                self.generate_stream(&call.request, &mut delta)
                            } else {
                                self.generate(&call.request)
                            };
                            lifecycle::observe(
                                self.options.lifecycle.as_ref(),
                                attempt_context.as_ref(),
                                LifecycleKind::ModelAttempt,
                                LifecyclePhase::End,
                                result.as_ref().err(),
                            );
                            result?
                        };
                        self.throw_if_cancelled()?;
                        self.after_model(&call, &response)?;
                        Ok(response)
                    })()
                };
                lifecycle::observe(
                    self.options.lifecycle.as_ref(),
                    model_action.as_ref(),
                    LifecycleKind::ModelAction,
                    LifecyclePhase::End,
                    model_result.as_ref().err(),
                );
                let mut response = model_result?;
                let message_data = serde_json::to_value(&response.message)
                    .map_err(|error| PraxoError::new("PRAXO_ERROR", error.to_string()))?;
                self.emit_stream(
                    &run_id,
                    &session.id,
                    STREAM_MESSAGES,
                    step,
                    Some(message_data),
                )?;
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
                    self.emit_stream(
                        &run_id,
                        &session.id,
                        STREAM_CHECKPOINT,
                        result.steps,
                        Some(json!({
                            "runId": result.run_id.clone(),
                            "output": result.output.clone(),
                            "steps": result.steps,
                            "usage": result.usage,
                        })),
                    )?;
                    completion_started = true;
                    self.emit("run.completed", &session.id, &run_id, None)?;
                    return Ok(result);
                }
                let base_messages = messages.len() + 1;
                let (tool_messages, effective_calls) = self.invoke_tools(
                    &response.message.tool_calls,
                    &run_id,
                    &session.id,
                    step,
                    base_messages,
                )?;
                response.message.tool_calls = effective_calls;
                messages.push(response.message);
                messages.extend(tool_messages);
            }
            Err(PraxoError::max_steps())
        })();

        let final_result = match outcome {
            Ok(result) => match self.record_outcome(&run_id, &session.id, "succeeded", "OK") {
                Ok(()) => Ok(result),
                Err(error) => Err(error),
            },
            Err(mut error) => {
                if crate::execution::deadline_expired()
                    && matches!(error.code, "AGENT_CANCELLED" | "AGENT_ABORTED")
                {
                    error = PraxoError::deadline_exceeded().with_secondary_error(error);
                }
                if !after_run_invoked {
                    if let Some(secondary) =
                        self.after_run_entered(&entered, None, Some(&error))
                    {
                        error.attach_secondary(secondary);
                    }
                }
                if !completion_started {
                    if matches!(error.code, "AGENT_CANCELLED" | "AGENT_ABORTED") {
                        let _ = self.emit_stream(
                            &run_id,
                            &session.id,
                            STREAM_VALUES,
                            0,
                            Some(json!({
                                "status": "cancelled",
                                "reason": error.code,
                            })),
                        );
                    }
                    let mut data = Map::new();
                    data.insert("error".to_string(), Value::String(error.message.clone()));
                    let _ = self.emit("run.failed", &session.id, &run_id, Some(data));
                }
                let cancelled = matches!(error.code, "AGENT_CANCELLED" | "AGENT_ABORTED");
                let state = if cancelled { "cancelled" } else { "failed" };
                let reason = if cancelled {
                    error.code.to_string()
                } else {
                    crate::classify::classify_error(&error, "run.execute").code
                };
                if let Err(ledger_error) =
                    self.record_outcome(&run_id, &session.id, state, &reason)
                {
                    error.attach_secondary(ledger_error);
                }
                Err(error)
            }
        };
        lifecycle::observe(
            self.options.lifecycle.as_ref(),
            run_context.as_ref(),
            LifecycleKind::Run,
            LifecyclePhase::End,
            final_result.as_ref().err(),
        );
        final_result
    }

    fn record_outcome(
        &self,
        run_id: &str,
        session_id: &str,
        state: &str,
        reason: &str,
    ) -> Result<()> {
        let Some(ledger) = &self.options.outcome_ledger else {
            return Ok(());
        };
        let record = crate::execution::OutcomeRecord {
            run_id: run_id.to_string(),
            session_id: session_id.to_string(),
            state: state.to_string(),
            reason: reason.to_string(),
            effect_certainty: crate::execution::EffectCertainty::Unknown,
            retry_authorized: false,
        };
        ledger.record_outcome(&record)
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
