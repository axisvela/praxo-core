use crate::errors::PraxoError;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ErrorClass {
    pub code: String,
    pub category: String,
    pub operation: String,
}

fn cancellable(operation: &str) -> bool {
    matches!(
        operation,
        "run.execute" | "model.generate" | "model.stream" | "tool.invoke"
    )
}

fn known(code: &str) -> Option<(&'static str, &'static str)> {
    let entry = match code {
        "AGENT_ABORTED" => ("lifecycle", "run.execute"),
        "AGENT_CORRELATION_INVALID" => ("configuration", "correlation.validate"),
        "AGENT_CORRELATION_CONFLICT" => ("configuration", "correlation.validate"),
        "AGENT_DEADLINE_EXCEEDED" => ("lifecycle", "run.execute"),
        "AGENT_MAX_STEPS" => ("resource", "run.execute"),
        "AGENT_MAX_TOKENS" => ("resource", "run.execute"),
        "AGENT_CONTEXT_BUDGET" => ("resource", "context.prepare"),
        "AGENT_MODEL_CALL_LIMIT" => ("resource", "model.generate"),
        "AGENT_TOOL_CALL_LIMIT" => ("resource", "tool.invoke"),
        "AGENT_TOOL_NOT_SELECTED" => ("governance", "tool.authorize"),
        "AGENT_APPROVAL_DENIED" => ("governance", "approval.decide"),
        "AGENT_INTERRUPT_UNHANDLED" => ("configuration", "approval.decide"),
        "AGENT_INTERRUPT_DECISION_INVALID" => ("governance", "approval.decide"),
        "AGENT_STRUCTURED_OUTPUT" => ("model", "model.generate"),
        "AGENT_INVALID_OPTIONS" => ("configuration", "run.validate"),
        "AGENT_POLICY_DENIED" => ("governance", "policy.authorize"),
        "AGENT_TOOL_NOT_ALLOWED" => ("governance", "tool.authorize"),
        "POLICY_ERROR" => ("governance", "policy.authorize"),
        "TOOL_NOT_FOUND" => ("tool", "tool.resolve"),
        "AGENT_MIDDLEWARE" => ("internal", "middleware.invoke"),
        "AGENT_STREAM" => ("lifecycle", "model.stream"),
        "MODEL_CONFIG" => ("configuration", "run.validate"),
        "MODEL_HTTP" => ("transport", "model.generate"),
        "MODEL_RESPONSE" => ("model", "model.generate"),
        "MODEL_STREAM" => ("model", "model.stream"),
        "TOOL_RESULT" => ("tool", "tool.result"),
        "AGENT_OFFLOAD" => ("internal", "tool.result"),
        "PRAXO_ERROR" => ("internal", "run.execute"),
        "CHECKPOINT_ERROR" => ("lifecycle", "checkpoint.store"),
        "PLUGIN_INVALID_MANIFEST" => ("configuration", "plugin.validate"),
        "MCP_ERROR" | "MCP_PROTOCOL" | "MCP_TRANSPORT" | "MCP_HANDSHAKE" | "MCP_PAGINATION"
        | "MCP_RPC" | "MCP_TIMEOUT" => ("transport", "mcp.call"),
        "MCP_DUPLICATE_TOOL" => ("configuration", "mcp.call"),
        "MCP_TOOL_ERROR" => ("tool", "mcp.call"),
        "MCP_CLOSED" | "MCP_CANCELLED" => ("lifecycle", "mcp.call"),
        _ => return None,
    };
    Some(entry)
}

fn boundary(operation: &str) -> ErrorClass {
    let entry = match operation {
        "policy.authorize" => ("AGENT_POLICY_FAILED", "governance"),
        "tool.resolve" => ("TOOL_NOT_FOUND", "tool"),
        "tool.validate" => ("TOOL_ARGUMENTS_INVALID", "tool"),
        "tool.invoke" => ("TOOL_INVOCATION_FAILED", "tool"),
        "tool.result" => ("TOOL_RESULT", "tool"),
        "model.generate" | "model.stream" => ("AGENT_MODEL_FAILED", "model"),
        "middleware.invoke" => ("MIDDLEWARE_FAILED", "internal"),
        "hook.invoke" => ("HOOK_FAILED", "internal"),
        "sink.emit" => ("SINK_DELIVERY_FAILED", "transport"),
        "stream.deliver" => ("STREAM_DELIVERY_FAILED", "transport"),
        "run.cleanup" => ("EXECUTION_CLEANUP_FAILED", "lifecycle"),
        _ => ("EXECUTION_INTERNAL", "internal"),
    };
    ErrorClass {
        code: entry.0.to_string(),
        category: entry.1.to_string(),
        operation: if entry.0 == "EXECUTION_INTERNAL" {
            "run.execute".to_string()
        } else {
            operation.to_string()
        },
    }
}

pub fn classify_error(error: &PraxoError, operation: &str) -> ErrorClass {
    if error.code == "AGENT_CANCELLED" && cancellable(operation) {
        return ErrorClass {
            code: "AGENT_CANCELLED".to_string(),
            category: "lifecycle".to_string(),
            operation: operation.to_string(),
        };
    }
    if let Some((category, operation)) = known(error.code) {
        return ErrorClass {
            code: error.code.to_string(),
            category: category.to_string(),
            operation: operation.to_string(),
        };
    }
    boundary(operation)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn class(code: &'static str, operation: &str) -> ErrorClass {
        classify_error(&PraxoError::new(code, "test"), operation)
    }

    #[test]
    fn known_codes_preserved() {
        assert_eq!(class("AGENT_MAX_STEPS", "run.execute").code, "AGENT_MAX_STEPS");
        assert_eq!(class("AGENT_ABORTED", "run.execute").code, "AGENT_ABORTED");
        assert_eq!(class("TOOL_NOT_FOUND", "tool.invoke").operation, "tool.resolve");
        assert_eq!(class("MCP_TIMEOUT", "run.execute").operation, "mcp.call");
        assert_eq!(class("AGENT_INVALID_OPTIONS", "run.execute").operation, "run.validate");
    }

    #[test]
    fn cancellation_is_conditional() {
        let accepted = class("AGENT_CANCELLED", "tool.invoke");
        assert_eq!(accepted.code, "AGENT_CANCELLED");
        assert_eq!(accepted.operation, "tool.invoke");
        let unowned = class("AGENT_CANCELLED", "policy.authorize");
        assert_eq!(unowned.code, "AGENT_POLICY_FAILED");
    }

    #[test]
    fn boundary_fallback() {
        let cases = [
            ("policy.authorize", "AGENT_POLICY_FAILED"),
            ("tool.validate", "TOOL_ARGUMENTS_INVALID"),
            ("tool.invoke", "TOOL_INVOCATION_FAILED"),
            ("model.generate", "AGENT_MODEL_FAILED"),
            ("middleware.invoke", "MIDDLEWARE_FAILED"),
            ("sink.emit", "SINK_DELIVERY_FAILED"),
            ("run.cleanup", "EXECUTION_CLEANUP_FAILED"),
            ("unknown", "EXECUTION_INTERNAL"),
        ];
        for (operation, code) in cases {
            assert_eq!(class("UNKNOWN", operation).code, code);
        }
    }
}
