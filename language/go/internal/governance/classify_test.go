package governance

import (
	"context"
	"errors"
	"fmt"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
)

func TestClassifyKnownSentinels(t *testing.T) {
	cases := []struct {
		err  error
		code string
	}{
		{agent.ErrMaxSteps, "AGENT_MAX_STEPS"},
		{fmt.Errorf("wrapped: %w", agent.ErrMaxTokens), "AGENT_MAX_TOKENS"},
		{agent.ErrApprovalDenied, "AGENT_APPROVAL_DENIED"},
		{agent.ErrInterruptUnhandled, "AGENT_INTERRUPT_UNHANDLED"},
	}
	for _, tc := range cases {
		got := ClassifyError(tc.err, "run.execute")
		if got.Code != tc.code {
			t.Fatalf("%v => %q, want %q", tc.err, got.Code, tc.code)
		}
	}
}

func TestClassifyCancellationAndDeadline(t *testing.T) {
	cancelled := ClassifyError(fmt.Errorf("wrap: %w", context.Canceled), "tool.invoke")
	if cancelled.Code != "AGENT_CANCELLED" || cancelled.Operation != "tool.invoke" {
		t.Fatalf("cancel = %+v", cancelled)
	}
	deadline := ClassifyError(context.DeadlineExceeded, "model.generate")
	if deadline.Code != "AGENT_DEADLINE_EXCEEDED" || deadline.Operation != "model.generate" {
		t.Fatalf("deadline = %+v", deadline)
	}
	unowned := ClassifyError(context.Canceled, "policy.authorize")
	if unowned.Code != "AGENT_POLICY_FAILED" {
		t.Fatalf("unowned cancel = %+v", unowned)
	}
}

func TestClassifyBoundaryFallback(t *testing.T) {
	cases := map[string]string{
		"policy.authorize":  "AGENT_POLICY_FAILED",
		"tool.resolve":      "TOOL_NOT_FOUND",
		"tool.validate":     "TOOL_ARGUMENTS_INVALID",
		"tool.invoke":       "TOOL_INVOCATION_FAILED",
		"tool.result":       "TOOL_RESULT",
		"model.generate":    "AGENT_MODEL_FAILED",
		"model.stream":      "AGENT_MODEL_FAILED",
		"middleware.invoke": "MIDDLEWARE_FAILED",
		"hook.invoke":       "HOOK_FAILED",
		"sink.emit":         "SINK_DELIVERY_FAILED",
		"stream.deliver":    "STREAM_DELIVERY_FAILED",
		"run.cleanup":       "EXECUTION_CLEANUP_FAILED",
		"unknown":           "EXECUTION_INTERNAL",
	}
	for operation, code := range cases {
		got := ClassifyError(errors.New("boom"), operation)
		if got.Code != code {
			t.Fatalf("%s => %q, want %q", operation, got.Code, code)
		}
	}
}
