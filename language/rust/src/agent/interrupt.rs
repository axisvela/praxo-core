use serde_json::{Map, Value};

use crate::errors::{PraxoError, Result};
use crate::hitl::{Interrupt, InterruptAction};
use crate::model::ToolCall;

use super::Agent;

impl Agent {
    pub(super) fn apply_interrupt(
        &self,
        call: &mut ToolCall,
        run_id: &str,
        session_id: &str,
    ) -> Result<Option<Value>> {
        if !self
            .options
            .interrupt_on
            .iter()
            .any(|name| name == &call.name)
        {
            return Ok(None);
        }
        if self.options.on_interrupt_decision.is_none() && self.options.on_interrupt.is_none() {
            return Err(PraxoError::interrupt_unhandled());
        }
        let mut data = Map::new();
        data.insert("name".to_string(), Value::String(call.name.clone()));
        data.insert(
            "arguments".to_string(),
            Value::Object(call.arguments.clone()),
        );
        self.emit("tool.interrupt", session_id, run_id, Some(data))?;
        let interrupt = Interrupt {
            run_id: run_id.to_string(),
            session_id: session_id.to_string(),
            call: call.clone(),
        };
        if let Some(handler) = &self.options.on_interrupt_decision {
            let decision = handler(&interrupt)?;
            match decision.action {
                InterruptAction::Approve => Ok(None),
                InterruptAction::Edit => {
                    let arguments = decision.arguments.ok_or_else(|| {
                        PraxoError::interrupt_decision_invalid("agent: edit requires arguments")
                    })?;
                    call.arguments = arguments;
                    Ok(None)
                }
                InterruptAction::Reject => Err(PraxoError::approval_denied(format!(
                    "agent: tool call denied by approval: {}: {}",
                    call.name, decision.reason
                ))),
                InterruptAction::Respond => Ok(Some(Value::String(decision.response))),
            }
        } else {
            let approval = self
                .options
                .on_interrupt
                .as_ref()
                .expect("approval handler checked");
            if !approval(&interrupt)? {
                return Err(PraxoError::approval_denied(format!(
                    "agent: tool call denied by approval: {}",
                    call.name
                )));
            }
            Ok(None)
        }
    }
}
