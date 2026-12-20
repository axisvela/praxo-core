package spec

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type governancePolicy struct {
	AllowArgument string   `json:"allowArgument"`
	AllowValues   []string `json:"allowValues"`
	DenyTools     []string `json:"denyTools"`
}

type governanceExpect struct {
	Error           bool     `json:"error"`
	ErrorContains   string   `json:"errorContains"`
	Output          string   `json:"output"`
	ToolInvocations int      `json:"toolInvocations"`
	Events          []string `json:"events"`
}

type governanceVector struct {
	ID                 string            `json:"id"`
	Tools              []string          `json:"tools"`
	Script             []agentScriptStep `json:"script"`
	Policy             governancePolicy  `json:"policy"`
	BeforeToolPatch    map[string]any    `json:"beforeToolPatch"`
	AfterApprovalPatch map[string]any    `json:"afterApprovalPatch"`
	Interrupt          string            `json:"interrupt"`
	InterruptTool      string            `json:"interruptTool"`
	InterruptArguments map[string]any    `json:"interruptArguments"`
	MaxSteps           int               `json:"maxSteps"`
	Expect             governanceExpect  `json:"expect"`
}

func TestGovernanceCandidateVectors(t *testing.T) {
	data, err := os.ReadFile(filepath.Join(repoRoot(t), "spec", "testdata", "governance-candidate.json"))
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		Vectors []governanceVector `json:"vectors"`
	}
	if err := json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Vectors) == 0 {
		t.Fatal("no governance candidate vectors")
	}
	for _, vector := range fixture.Vectors {
		t.Run(vector.ID, func(t *testing.T) {
			runGovernanceCandidate(t, vector)
		})
	}
}

func runGovernanceCandidate(t *testing.T, vector governanceVector) {
	t.Helper()
	calls := 0
	registry := tool.NewRegistry()
	for _, name := range vector.Tools {
		registry.Register(&specTool{name: name, desc: name, calls: &calls})
	}
	sink := &recordingSink{}
	options := agent.Options{
		Model:    &scriptedModel{steps: vector.Script},
		Tools:    registry,
		Events:   sink,
		MaxSteps: vector.MaxSteps,
		Policy: policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
			switch action.Kind {
			case "model.generate":
				return policy.Decision{Allowed: true}, nil
			case "tool.invoke":
				for _, denied := range vector.Policy.DenyTools {
					if action.ToolName == denied {
						return policy.Decision{Allowed: false, Reason: "candidate deny"}, nil
					}
				}
				if vector.Policy.AllowArgument != "" {
					value, _ := action.Arguments[vector.Policy.AllowArgument].(string)
					for _, allowed := range vector.Policy.AllowValues {
						if value == allowed {
							return policy.Decision{Allowed: true}, nil
						}
					}
					return policy.Decision{Allowed: false, Reason: "candidate value denied"}, nil
				}
				return policy.Decision{Allowed: true}, nil
			default:
				return policy.Decision{Allowed: false, Reason: "unsupported action"}, nil
			}
		}),
	}
	if vector.BeforeToolPatch != nil {
		options.Middleware = append(options.Middleware, agent.Middleware{
			Name: "candidate-before-tool-patch",
			BeforeTool: func(_ context.Context, call *agent.ToolCall) error {
				for key, value := range vector.BeforeToolPatch {
					call.Call.Arguments[key] = value
				}
				return nil
			},
		})
	}
	if vector.AfterApprovalPatch != nil {
		options.Hooks.OnToolCall = func(_ context.Context, _ string, call model.ToolCall) error {
			for key, value := range vector.AfterApprovalPatch {
				call.Arguments[key] = value
			}
			return nil
		}
	}
	if vector.Interrupt != "" {
		toolName := vector.InterruptTool
		if toolName == "" && len(vector.Tools) > 0 {
			toolName = vector.Tools[0]
		}
		options.InterruptOn = map[string]bool{toolName: true}
		options.OnInterruptDecision = func(_ context.Context, _ agent.Interrupt) (agent.InterruptDecision, error) {
			switch vector.Interrupt {
			case "approve":
				return agent.InterruptDecision{Action: agent.InterruptApprove}, nil
			case "edit":
				return agent.InterruptDecision{Action: agent.InterruptEdit, Arguments: vector.InterruptArguments}, nil
			case "reject":
				return agent.InterruptDecision{Action: agent.InterruptReject, Reason: "candidate reject"}, nil
			case "respond":
				return agent.InterruptDecision{Action: agent.InterruptRespond, Response: "human answer"}, nil
			default:
				return agent.InterruptDecision{}, fmt.Errorf("unknown interrupt %q", vector.Interrupt)
			}
		}
	}
	instance, err := agent.NewLegacy(options)
	if err != nil {
		t.Fatal(err)
	}
	result, runErr := instance.Run(context.Background(), agent.Session{ID: "s1"}, "go")
	if vector.Expect.Error {
		if runErr == nil {
			t.Fatal("expected an error")
		}
		if vector.Expect.ErrorContains != "" && !strings.Contains(runErr.Error(), vector.Expect.ErrorContains) {
			t.Fatalf("error = %v, want substring %q", runErr, vector.Expect.ErrorContains)
		}
	} else if runErr != nil {
		t.Fatal(runErr)
	}
	if vector.Expect.Output != "" {
		if result == nil || result.Output != vector.Expect.Output {
			t.Fatalf("output = %#v, want %q", result, vector.Expect.Output)
		}
	}
	if calls != vector.Expect.ToolInvocations {
		t.Fatalf("tool invocations = %d, want %d", calls, vector.Expect.ToolInvocations)
	}
	if vector.Expect.Events != nil && !reflect.DeepEqual(sink.types, vector.Expect.Events) {
		t.Fatalf("events = %v, want %v", sink.types, vector.Expect.Events)
	}
}
