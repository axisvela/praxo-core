package praxohost

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type govStep struct {
	ToolCalls []struct {
		ID        string         `json:"id"`
		Name      string         `json:"name"`
		Arguments map[string]any `json:"arguments"`
	} `json:"toolCalls"`
	Content string `json:"content"`
}

type govModel struct{ steps []govStep }

func (m *govModel) Generate(_ context.Context, _ model.Request) (model.Response, error) {
	if len(m.steps) == 0 {
		return model.Response{}, errors.New("script exhausted")
	}
	step := m.steps[0]
	m.steps = m.steps[1:]
	var calls []model.ToolCall
	for _, item := range step.ToolCalls {
		args := item.Arguments
		if args == nil {
			args = map[string]any{}
		}
		calls = append(calls, model.ToolCall{ID: item.ID, Name: item.Name, Arguments: args})
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: step.Content, ToolCalls: calls}}, nil
}

type govTool struct {
	name    string
	invoked *[]map[string]any
	names   *[]string
}

func (t *govTool) Name() string        { return t.name }
func (t *govTool) Description() string { return t.name }
func (t *govTool) Invoke(_ context.Context, args map[string]any) (any, error) {
	*t.invoked = append(*t.invoked, args)
	*t.names = append(*t.names, t.name)
	return args, nil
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

func runGovVector(t *testing.T, vector map[string]any) {
	t.Helper()
	var invoked []map[string]any
	var names []string
	registry := tool.NewRegistry()
	for _, item := range vector["tools"].([]any) {
		registry.Register(&govTool{name: item.(string), invoked: &invoked, names: &names})
	}
	rawScript, _ := json.Marshal(vector["script"])
	var steps []govStep
	if err := json.Unmarshal(rawScript, &steps); err != nil {
		t.Fatal(err)
	}
	polSpec, _ := vector["policy"].(map[string]any)
	errorTool, _ := vector["policyErrorOnTool"].(string)
	var lastTool string
	hook := policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		if action.Kind == "model.generate" {
			return policy.Decision{Allowed: true}, nil
		}
		lastTool = action.ToolName
		if errorTool != "" && action.ToolName == errorTool {
			return policy.Decision{}, errors.New("policy backend unavailable")
		}
		if deniedAny, ok := polSpec["denyTools"].([]any); ok {
			for _, item := range deniedAny {
				if item == action.ToolName {
					return policy.Decision{Allowed: false, Reason: "candidate deny"}, nil
				}
			}
		}
		contains := func(value string) bool {
			for _, item := range polSpec["allowValues"].([]any) {
				if item == value {
					return true
				}
			}
			return false
		}
		if path, ok := polSpec["allowNestedPath"].(string); ok && path != "" {
			current := any(action.Arguments)
			for _, part := range strings.Split(path, ".") {
				mapping, ok := current.(map[string]any)
				if !ok {
					return policy.Decision{Allowed: false, Reason: "nested value denied"}, nil
				}
				current = mapping[part]
			}
			text, _ := current.(string)
			if contains(text) {
				return policy.Decision{Allowed: true}, nil
			}
			return policy.Decision{Allowed: false, Reason: "candidate nested value denied"}, nil
		}
		if key, ok := polSpec["allowArgument"].(string); ok && key != "" {
			text, _ := action.Arguments[key].(string)
			if contains(text) {
				return policy.Decision{Allowed: true}, nil
			}
			return policy.Decision{Allowed: false, Reason: "candidate value denied"}, nil
		}
		return policy.Decision{Allowed: true}, nil
	})
	options := agent.Options{
		Model: &govModel{steps: steps}, Tools: registry, Policy: hook, MaxSteps: 8,
	}
	patch, _ := vector["beforeToolPatch"].(map[string]any)
	deepPatch, _ := vector["beforeToolDeepPatch"].(map[string]any)
	rename, _ := vector["beforeToolRename"].(string)
	if patch != nil || deepPatch != nil || rename != "" {
		options.Middleware = append(options.Middleware, agent.Middleware{
			Name: "patch",
			BeforeTool: func(_ context.Context, call *agent.ToolCall) error {
				for key, value := range patch {
					call.Call.Arguments[key] = value
				}
				if deepPatch != nil {
					deepMergeArgs(call.Call.Arguments, deepPatch)
				}
				if rename != "" {
					call.Call.Name = rename
				}
				return nil
			},
		})
	}
	if interrupt, ok := vector["interrupt"].(string); ok && interrupt != "" {
		toolName := vector["tools"].([]any)[0].(string)
		if specified, ok := vector["interruptTool"].(string); ok && specified != "" {
			toolName = specified
		}
		options.InterruptOn = map[string]bool{toolName: true}
		args, _ := vector["interruptArguments"].(map[string]any)
		cbPatch, _ := vector["approvalCallbackPatch"].(map[string]any)
		options.OnInterruptDecision = func(_ context.Context, intr agent.Interrupt) (agent.InterruptDecision, error) {
			if cbPatch != nil {
				for key, value := range cbPatch {
					intr.Call.Arguments[key] = value
				}
			}
			switch interrupt {
			case "approve":
				return agent.InterruptDecision{Action: agent.InterruptApprove}, nil
			case "edit":
				return agent.InterruptDecision{Action: agent.InterruptEdit, Arguments: args}, nil
			case "reject":
				return agent.InterruptDecision{Action: agent.InterruptReject, Reason: "candidate reject"}, nil
			}
			return agent.InterruptDecision{}, errors.New("unknown interrupt")
		}
	}
	instance, err := agent.NewLegacy(options)
	if err != nil {
		t.Fatal(err)
	}
	result, runErr := instance.Run(context.Background(), agent.Session{ID: "s1"}, "go")
	expect := vector["expect"].(map[string]any)
	if accepted, ok := expect["acceptedOutcomes"].([]any); ok {
		for _, item := range accepted {
			acc := item.(map[string]any)
			wantErr := acc["error"] == true
			if wantErr {
				if runErr == nil || int(acc["toolInvocations"].(float64)) != len(invoked) {
					continue
				}
				return
			}
			if runErr == nil && result != nil && acc["output"] == result.Output && int(acc["toolInvocations"].(float64)) == len(invoked) {
				return
			}
		}
		t.Fatalf("no accepted outcome matched: err=%v invoked=%v", runErr, invoked)
	}
	if wantErr := expect["error"] == true; wantErr != (runErr != nil) {
		t.Fatalf("error mismatch: err=%v want=%v", runErr, wantErr)
	}
	if code, ok := expect["errorCode"].(string); ok && code != "" && runErr != nil {
		if got := agent.ClassifyError(runErr, "policy.authorize").Code; got != code {
			t.Fatalf("error code=%s want=%s (%v)", got, code, runErr)
		}
	}
	if want, ok := expect["output"].(string); ok && want != "" && (result == nil || result.Output != want) {
		t.Fatalf("output=%v want=%s", result, want)
	}
	if want := int(expect["toolInvocations"].(float64)); len(invoked) != want {
		t.Fatalf("invocations=%d want=%d", len(invoked), want)
	}
	if raw, ok := expect["invokedArguments"].([]any); ok {
		gotJSON, _ := json.Marshal(invoked)
		wantJSON, _ := json.Marshal(raw)
		if string(gotJSON) != string(wantJSON) {
			t.Fatalf("args=%s want=%s", gotJSON, wantJSON)
		}
	}
	if raw, ok := expect["invokedToolNames"].([]any); ok {
		want := []string{}
		for _, item := range raw {
			want = append(want, item.(string))
		}
		if !reflect.DeepEqual(names, want) {
			t.Fatalf("names=%v want=%v", names, want)
		}
	}
	if last, ok := expect["lastAuthorizedToolName"].(string); ok && lastTool != last {
		t.Fatalf("last authorized tool=%s want=%s", lastTool, last)
	}
}

func TestPraxoCoreHostNativeGovernanceCommonVectors(t *testing.T) {
	_, file, _, _ := runtime.Caller(0)
	data, err := os.ReadFile(filepath.Join(filepath.Dir(file), "../../../../spec/proposals/governance/v1.json"))
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		Vectors []map[string]any `json:"vectors"`
	}
	if err := json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	common := 0
	for _, vector := range fixture.Vectors {
		if vector["scope"] != "common" {
			continue
		}
		common++
		t.Run(vector["id"].(string), func(t *testing.T) { runGovVector(t, vector) })
	}
	if common != 11 {
		t.Fatalf("common vectors = %d, want 11", common)
	}
}
