use crate::errors::{PraxoError, Result};
use crate::middleware::{MiddlewareToolCall, ModelCall, RunState, ToolResult};
use crate::model::Response;

use super::types::RunResult;
use super::Agent;

impl Agent {
    pub(super) fn before_run(
        &self,
        run_id: &str,
        prompt: &str,
        entered: &mut Vec<usize>,
    ) -> Result<()> {
        let state = RunState {
            run_id: run_id.to_string(),
            prompt: prompt.to_string(),
        };
        for (index, middleware) in self.middleware.iter().enumerate() {
            entered.push(index);
            middleware.before_run(&state)?;
        }
        Ok(())
    }

    pub(super) fn before_model(&self, call: &mut ModelCall) -> Result<()> {
        for middleware in &self.middleware {
            middleware.before_model(call)?;
            if call.skip {
                break;
            }
        }
        Ok(())
    }

    pub(super) fn after_model(&self, call: &ModelCall, response: &Response) -> Result<()> {
        for middleware in &self.middleware {
            middleware.after_model(call, response)?;
        }
        Ok(())
    }

    pub(super) fn before_tool(&self, call: &mut MiddlewareToolCall) -> Result<()> {
        for middleware in &self.middleware {
            middleware.before_tool(call)?;
            if call.skip {
                break;
            }
        }
        Ok(())
    }

    pub(super) fn after_tool(&self, call: &MiddlewareToolCall, result: &mut ToolResult) -> Result<()> {
        for middleware in &self.middleware {
            middleware.after_tool(call, result)?;
        }
        Ok(())
    }

    pub(super) fn after_run_entered(
        &self,
        entered: &[usize],
        mut result: Option<&mut RunResult>,
        error: Option<&PraxoError>,
    ) -> Option<PraxoError> {
        let mut first_error: Option<PraxoError> = None;
        for index in entered {
            let Some(middleware) = self.middleware.get(*index) else {
                continue;
            };
            if let Err(caught) = middleware.after_run(result.as_deref_mut(), error) {
                if let Some(existing) = &mut first_error {
                    existing.attach_secondary(caught);
                } else {
                    first_error = Some(caught);
                }
            }
        }
        first_error
    }
}
