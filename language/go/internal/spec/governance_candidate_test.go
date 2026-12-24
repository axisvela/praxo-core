package spec

import (
	"context"
	"encoding/json"
	"errors"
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
	AllowArgument   string   `json:"allowArgument"`
	AllowNestedPath string   `json:"allowNestedPath"`
	AllowValues     []string `json:"allowValues"`
	DenyTools       []string `json:"denyTools"`
}

type governanceOutcome struct {
	Name                   string           `json:"name"`
	Error                  bool             `json:"error"`
	ErrorContains          string           `json:"errorContains"`
	ErrorCode              string           `json:"errorCode"`
	Output                 string           `json:"output"`
	ToolInvocations        int              `json:"toolInvocations"`
	InvokedArguments       []map[string]any `json:"invokedArguments"`
	Events                 []string         `json:"events"`
	InvokedToolNames       []string         `json:"invokedToolNames"`
	LastAuthorizedToolName *string          `json:"lastAuthorizedToolName"`
}

type governanceExpect struct {
	governanceOutcome
	AcceptedOutcomes []governanceOutcome `json:"acceptedOutcomes"`
}

type governanceVector struct {
	ID                    string            `json:"id"`
	Scope                 string            `json:"scope"`
	Tools                 []string          `json:"tools"`
	Script                []agentScriptStep `json:"script"`
	Policy                governancePolicy  `json:"policy"`
	PolicyErrorOnTool     string            `json:"policyErrorOnTool"`
	BeforeToolPatch       map[string]any    `json:"beforeToolPatch"`
	BeforeToolDeepPatch   map[string]any    `json:"beforeToolDeepPatch"`
	BeforeToolRename      string            `json:"beforeToolRename"`
	AfterApprovalPatch    map[string]any    `json:"afterApprovalPatch"`
	ApprovalCallbackPatch map[string]any    `json:"approvalCallbackPatch"`
	RequiresSeam          string            `json:"requiresSeam"`
	Interrupt             string            `json:"interrupt"`
	InterruptTool         string            `json:"interruptTool"`
	InterruptArguments    map[string]any    `json:"interruptArguments"`
	MaxSteps              int               `json:"maxSteps"`
	Expect                governanceExpect  `json:"expect"`
}

func deepMergeArgs(dst, patch map[string]any) {
	for key, value := range patch {
		if nested, ok := value.(map[string]any); ok {
			if existing, ok := dst[key].(map[string]any); ok {
				deepMergeArgs(existing, nested)
				continue
			}
		}
		dst[key] = value
	}
}

func nestedArgValue(arguments map[string]any, path string) (any, bool) {
	current := any(arguments)
	for _, part := range strings.Split(path, ".") {
		mapping, ok := current.(map[string]any)
		if !ok {
			return nil, false
		}
		current, ok = mapping[part]
		if !ok {
			return nil, false
		}
	}
	return current, true
}

func governanceFixture(t *testing.T, path string) []governanceVector {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(repoRoot(t), filepath.FromSlash(path)))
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
		t.Fatalf("no governance vectors in %s", path)
	}
	return fixture.Vectors
}

func TestGovernanceCandidateVectors(t *testing.T) {
	for _, vector := range governanceFixture(t, "spec/testdata/governance-candidate.json") {
		t.Run(vector.ID, func(t *testing.T) {
			runGovernanceCandidate(t, vector)
		})
	}
}

type governanceTool struct {
	name        string
	calls       int
	invocations []map[string]any
	executed    *[]string
}

func (t *governanceTool) Name() string        { return t.name }
func (t *governanceTool) Description() string { return t.name }

func (t *governanceTool) Invoke(_ context.Context, args map[string]any) (any, error) {
	t.calls++
	copied := make(map[string]any, len(args))
	for key, value := range args {
		copied[key] = value
	}
	t.invocations = append(t.invocations, copied)
	if t.executed != nil {
		*t.executed = append(*t.executed, t.name)
	}
	return args, nil
}

func runGovernanceCandidate(t *testing.T, vector governanceVector) {
	t.Helper()
	registry := tool.NewRegistry()
	toolsByName := map[string]*governanceTool{}
	var executedNames []string
	lastAuthorizedTool := ""
	policyFailed := false
	for _, name := range vector.Tools {
		entry := &governanceTool{name: name, executed: &executedNames}
		toolsByName[name] = entry
		registry.Register(entry)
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
				lastAuthorizedTool = action.ToolName
				if vector.PolicyErrorOnTool != "" && action.ToolName == vector.PolicyErrorOnTool {
					policyFailed = true
					return policy.Decision{}, errors.New("policy backend unavailable")
				}
				for _, denied := range vector.Policy.DenyTools {
					if action.ToolName == denied {
						return policy.Decision{Allowed: false, Reason: "candidate deny"}, nil
					}
				}
				if vector.Policy.AllowNestedPath != "" {
					value, ok := nestedArgValue(action.Arguments, vector.Policy.AllowNestedPath)
					if ok {
						for _, allowed := range vector.Policy.AllowValues {
							if reflect.DeepEqual(value, allowed) {
								return policy.Decision{Allowed: true}, nil
							}
						}
					}
					return policy.Decision{Allowed: false, Reason: "candidate nested value denied"}, nil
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
	if vector.BeforeToolPatch != nil || vector.BeforeToolDeepPatch != nil || vector.BeforeToolRename != "" {
		options.Middleware = append(options.Middleware, agent.Middleware{
			Name: "candidate-before-tool-patch",
			BeforeTool: func(_ context.Context, call *agent.ToolCall) error {
				for key, value := range vector.BeforeToolPatch {
					call.Call.Arguments[key] = value
				}
				if vector.BeforeToolDeepPatch != nil {
					deepMergeArgs(call.Call.Arguments, vector.BeforeToolDeepPatch)
				}
				if vector.BeforeToolRename != "" {
					call.Call.Name = vector.BeforeToolRename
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
		options.OnInterruptDecision = func(_ context.Context, interrupt agent.Interrupt) (agent.InterruptDecision, error) {
			if vector.ApprovalCallbackPatch != nil {
				for key, value := range vector.ApprovalCallbackPatch {
					interrupt.Call.Arguments[key] = value
				}
			}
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
	var invocations []map[string]any
	for _, name := range vector.Tools {
		invocations = append(invocations, toolsByName[name].invocations...)
	}
	operation := "run.execute"
	if policyFailed {
		operation = "policy.authorize"
	}
	if len(vector.Expect.AcceptedOutcomes) > 0 {
		var mismatches []string
		for _, outcome := range vector.Expect.AcceptedOutcomes {
			if problem := governanceOutcomeProblem(outcome, runErr, result, invocations, sink.types, operation); problem == "" {
				return
			} else {
				mismatches = append(mismatches, outcome.Name+": "+problem)
			}
		}
		t.Fatalf("no accepted outcome matched: %s", strings.Join(mismatches, "; "))
	}
	if problem := governanceOutcomeProblem(vector.Expect.governanceOutcome, runErr, result, invocations, sink.types, operation); problem != "" {
		t.Fatal(problem)
	}
	if vector.Expect.InvokedToolNames != nil && !reflect.DeepEqual(executedNames, vector.Expect.InvokedToolNames) {
		t.Fatalf("invoked tool names = %v, want %v", executedNames, vector.Expect.InvokedToolNames)
	}
	if vector.Expect.LastAuthorizedToolName != nil {
		if len(executedNames) == 0 && runErr == nil {
			t.Fatal("missing authorization")
		}
		want := *vector.Expect.LastAuthorizedToolName
		if lastAuthorizedTool != want {
			t.Fatalf("last authorized tool = %q, want %q", lastAuthorizedTool, want)
		}
	}
}

func governanceOutcomeProblem(outcome governanceOutcome, runErr error, result *agent.Result, invocations []map[string]any, events []string, operation string) string {
	if outcome.Error {
		if runErr == nil {
			return "expected an error"
		}
		if outcome.ErrorContains != "" && !strings.Contains(runErr.Error(), outcome.ErrorContains) {
			return fmt.Sprintf("error = %v, want substring %q", runErr, outcome.ErrorContains)
		}
		if outcome.ErrorCode != "" {
			class := agent.ClassifyError(runErr, operation)
			if class.Code != outcome.ErrorCode {
				return fmt.Sprintf("error code = %s, want %s (error %v)", class.Code, outcome.ErrorCode, runErr)
			}
		}
	} else if runErr != nil {
		return runErr.Error()
	}
	if outcome.Output != "" && (result == nil || result.Output != outcome.Output) {
		return fmt.Sprintf("output = %#v, want %q", result, outcome.Output)
	}
	if len(invocations) != outcome.ToolInvocations {
		return fmt.Sprintf("tool invocations = %d, want %d", len(invocations), outcome.ToolInvocations)
	}
	if len(outcome.InvokedArguments) > 0 && !reflect.DeepEqual(invocations, outcome.InvokedArguments) {
		return fmt.Sprintf("invoked arguments = %v, want %v", invocations, outcome.InvokedArguments)
	}
	if outcome.Events != nil && !reflect.DeepEqual(events, outcome.Events) {
		return fmt.Sprintf("events = %v, want %v", events, outcome.Events)
	}
	return ""
}
