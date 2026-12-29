package agent

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
)

type EffectCertainty string

const (
	EffectCommitted EffectCertainty = "committed"
	EffectNoEffect  EffectCertainty = "no-effect"
	EffectUnknown   EffectCertainty = "unknown"
)

var MetricLabelFields = []string{"code", "category", "operation"}

type EffectAssessment struct {
	EffectCertainty EffectCertainty `json:"effect_certainty"`
	RetryAuthorized bool            `json:"retry_authorized"`
}

type ExecutionOutcome struct {
	State           string          `json:"state"`
	Reason          string          `json:"reason"`
	EffectCertainty EffectCertainty `json:"effect_certainty"`
	RetryAuthorized bool            `json:"retry_authorized"`
}

func AssessEffects(effectVerified, preEffectVerified, retrySafe bool) (EffectAssessment, error) {
	if effectVerified && preEffectVerified {
		return EffectAssessment{}, errors.New("execution: contradictory effect evidence")
	}
	certainty := EffectUnknown
	if effectVerified {
		certainty = EffectCommitted
	} else if preEffectVerified {
		certainty = EffectNoEffect
	}
	return EffectAssessment{
		EffectCertainty: certainty,
		RetryAuthorized: retrySafe && certainty != EffectUnknown,
	}, nil
}

func NewExecutionOutcome(state, reason string, effectVerified, preEffectVerified, retrySafe bool) (ExecutionOutcome, error) {
	if state != "succeeded" && state != "failed" && state != "cancelled" {
		return ExecutionOutcome{}, fmt.Errorf("execution: invalid state: %s", state)
	}
	if strings.TrimSpace(reason) == "" {
		return ExecutionOutcome{}, errors.New("execution: reason code required")
	}
	assessment, err := AssessEffects(effectVerified, preEffectVerified, retrySafe)
	if err != nil {
		return ExecutionOutcome{}, err
	}
	return ExecutionOutcome{
		State:           state,
		Reason:          reason,
		EffectCertainty: assessment.EffectCertainty,
		RetryAuthorized: assessment.RetryAuthorized,
	}, nil
}

func MetricLabels(labels map[string]string) (map[string]string, error) {
	for key := range labels {
		found := false
		for _, field := range MetricLabelFields {
			if key == field {
				found = true
				break
			}
		}
		if !found {
			return nil, fmt.Errorf("execution: unbounded metric label: %s", key)
		}
	}
	out := make(map[string]string, len(MetricLabelFields))
	for _, field := range MetricLabelFields {
		value := labels[field]
		if value == "" {
			return nil, fmt.Errorf("execution: missing metric label: %s", field)
		}
		out[field] = value
	}
	return out, nil
}

func MetricLabelsFromError(class ErrorClass) (map[string]string, error) {
	return MetricLabels(map[string]string{
		"code":      class.Code,
		"category":  class.Category,
		"operation": class.Operation,
	})
}

type ErrorClass struct {
	Code      string `json:"code"`
	Category  string `json:"category"`
	Operation string `json:"operation"`
}

func cancellableOperation(operation string) bool {
	switch operation {
	case "run.execute", "model.generate", "model.stream", "tool.invoke":
		return true
	default:
		return false
	}
}

func ClassifyError(err error, operation string) ErrorClass {
	switch {
	case errors.Is(err, ErrMaxSteps):
		return ErrorClass{Code: "AGENT_MAX_STEPS", Category: "resource", Operation: "run.execute"}
	case errors.Is(err, ErrMaxTokens):
		return ErrorClass{Code: "AGENT_MAX_TOKENS", Category: "resource", Operation: "run.execute"}
	case errors.Is(err, ErrApprovalDenied):
		return ErrorClass{Code: "AGENT_APPROVAL_DENIED", Category: "governance", Operation: "approval.decide"}
	case errors.Is(err, ErrPolicyDenied):
		return ErrorClass{Code: "AGENT_POLICY_DENIED", Category: "governance", Operation: "policy.authorize"}
	case errors.Is(err, errPolicyFailed):
		return ErrorClass{Code: "AGENT_POLICY_FAILED", Category: "governance", Operation: "policy.authorize"}
	case errors.Is(err, ErrInterruptUnhandled):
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

type ExecutionError struct {
	Primary   error
	Secondary []error
}

func (e *ExecutionError) Error() string {
	if e == nil || e.Primary == nil {
		return "execution error"
	}
	if len(e.Secondary) == 0 {
		return e.Primary.Error()
	}
	var b strings.Builder
	b.WriteString(e.Primary.Error())
	for _, secondary := range e.Secondary {
		if secondary != nil {
			b.WriteString("; secondary: ")
			b.WriteString(secondary.Error())
		}
	}
	return b.String()
}

func (e *ExecutionError) Unwrap() error {
	if e == nil {
		return nil
	}
	return e.Primary
}

func (e *ExecutionError) SecondaryErrors() []error {
	if e == nil {
		return nil
	}
	out := make([]error, len(e.Secondary))
	copy(out, e.Secondary)
	return out
}

func WithSecondary(primary, secondary error) error {
	if secondary == nil {
		return primary
	}
	if primary == nil {
		return secondary
	}
	if primary == secondary {
		return primary
	}
	if existing, ok := primary.(*ExecutionError); ok {
		for _, item := range existing.Secondary {
			if item == secondary {
				return existing
			}
		}
		combined := &ExecutionError{Primary: existing.Primary, Secondary: make([]error, 0, len(existing.Secondary)+1)}
		combined.Secondary = append(combined.Secondary, existing.Secondary...)
		combined.Secondary = append(combined.Secondary, secondary)
		return combined
	}
	return &ExecutionError{Primary: primary, Secondary: []error{secondary}}
}

func SecondaryErrors(err error) []error {
	var executionError *ExecutionError
	if errors.As(err, &executionError) {
		return executionError.SecondaryErrors()
	}
	return nil
}

type executionDeadlineKey struct{}
type executionDeadline struct {
	at    time.Time
	owned bool
}

func WithExecutionDeadline(ctx context.Context, timeout time.Duration) (context.Context, context.CancelFunc) {
	if timeout <= 0 {
		return ctx, func() {}
	}
	child, cancel := context.WithTimeout(ctx, timeout)
	return context.WithValue(child, executionDeadlineKey{}, executionDeadline{
		at:    time.Now().Add(timeout),
		owned: true,
	}), cancel
}

func ExecutionDeadlineFrom(ctx context.Context) (time.Time, bool) {
	if ctx == nil {
		return time.Time{}, false
	}
	value, ok := ctx.Value(executionDeadlineKey{}).(executionDeadline)
	if !ok {
		deadline, has := ctx.Deadline()
		return deadline, has
	}
	return value.at, true
}

func ExecutionDeadlineOwned(ctx context.Context) bool {
	if ctx == nil {
		return false
	}
	value, ok := ctx.Value(executionDeadlineKey{}).(executionDeadline)
	return ok && value.owned
}
