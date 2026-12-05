package governance

import (
	"context"
	"errors"

	"github.com/axisvela/praxo-core/v2/pkg/agent"
)

type ErrorClass struct {
	Code      string
	Category  string
	Operation string
}

func ClassifyError(err error, operation string) ErrorClass {
	switch {
	case errors.Is(err, agent.ErrMaxSteps):
		return ErrorClass{Code: "AGENT_MAX_STEPS", Category: "resource", Operation: "run.execute"}
	case errors.Is(err, agent.ErrMaxTokens):
		return ErrorClass{Code: "AGENT_MAX_TOKENS", Category: "resource", Operation: "run.execute"}
	case errors.Is(err, agent.ErrApprovalDenied):
		return ErrorClass{Code: "AGENT_APPROVAL_DENIED", Category: "governance", Operation: "approval.decide"}
	case errors.Is(err, agent.ErrInterruptUnhandled):
		return ErrorClass{Code: "AGENT_INTERRUPT_UNHANDLED", Category: "configuration", Operation: "approval.decide"}
	case errors.Is(err, context.Canceled):
		if cancellableOperation(operation) {
			return ErrorClass{Code: "AGENT_CANCELLED", Category: "lifecycle", Operation: operation}
		}
	case errors.Is(err, context.DeadlineExceeded):
		if cancellableOperation(operation) {
			return ErrorClass{Code: "AGENT_DEADLINE_EXCEEDED", Category: "lifecycle", Operation: operation}
		}
	}
	return boundaryClass(operation)
}

func cancellableOperation(operation string) bool {
	switch operation {
	case "run.execute", "model.generate", "model.stream", "tool.invoke":
		return true
	default:
		return false
	}
}

func boundaryClass(operation string) ErrorClass {
	switch operation {
	case "policy.authorize":
		return ErrorClass{Code: "AGENT_POLICY_FAILED", Category: "governance", Operation: operation}
	case "tool.resolve":
		return ErrorClass{Code: "TOOL_NOT_FOUND", Category: "tool", Operation: operation}
	case "tool.validate":
		return ErrorClass{Code: "TOOL_ARGUMENTS_INVALID", Category: "tool", Operation: operation}
	case "tool.invoke":
		return ErrorClass{Code: "TOOL_INVOCATION_FAILED", Category: "tool", Operation: operation}
	case "tool.result":
		return ErrorClass{Code: "TOOL_RESULT", Category: "tool", Operation: operation}
	case "model.generate", "model.stream":
		return ErrorClass{Code: "AGENT_MODEL_FAILED", Category: "model", Operation: operation}
	case "middleware.invoke":
		return ErrorClass{Code: "MIDDLEWARE_FAILED", Category: "internal", Operation: operation}
	case "hook.invoke":
		return ErrorClass{Code: "HOOK_FAILED", Category: "internal", Operation: operation}
	case "sink.emit":
		return ErrorClass{Code: "SINK_DELIVERY_FAILED", Category: "transport", Operation: operation}
	case "stream.deliver":
		return ErrorClass{Code: "STREAM_DELIVERY_FAILED", Category: "transport", Operation: operation}
	case "run.cleanup":
		return ErrorClass{Code: "EXECUTION_CLEANUP_FAILED", Category: "lifecycle", Operation: operation}
	default:
		return ErrorClass{Code: "EXECUTION_INTERNAL", Category: "internal", Operation: "run.execute"}
	}
}
