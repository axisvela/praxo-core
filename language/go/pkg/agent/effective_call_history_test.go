package agent

import (
	"context"
	"fmt"
	"reflect"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type effectiveCallHistoryModel struct {
	proposal model.Message
	requests []model.Request
}

func (m *effectiveCallHistoryModel) Generate(_ context.Context, req model.Request) (model.Response, error) {
	m.requests = append(m.requests, req)
	if len(m.requests) == 1 {
		return model.Response{Message: m.proposal}, nil
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "final"}}, nil
}

func TestEffectiveCallHistory(t *testing.T) {
	for _, parallel := range []int{1, 2} {
		for _, mode := range []string{"hitl-edit", "middleware-replace", "middleware-in-place", "middleware-skip", "hitl-respond"} {
			t.Run(fmt.Sprintf("%s/parallel-%d", mode, parallel), func(t *testing.T) {
				original := model.Message{
					Role: model.RoleAssistant, Content: "tool proposal",
					ToolCalls: []model.ToolCall{
						{ID: "original-id", Name: "echo", Arguments: map[string]any{"value": map[string]any{"text": "original"}}},
						{ID: "untouched-id", Name: "untouched", Arguments: map[string]any{"value": "untouched"}},
					},
				}
				m := &effectiveCallHistoryModel{proposal: original}
				wantOriginal := []model.ToolCall{cloneToolCall(original.ToolCalls[0]), cloneToolCall(original.ToolCalls[1])}
				effective := cloneToolCall(original.ToolCalls[0])
				if mode != "hitl-respond" {
					effective.Arguments = map[string]any{"value": map[string]any{"text": "edited"}}
				}
				if mode != "hitl-edit" && mode != "hitl-respond" {
					effective.ID, effective.Name = "replacement-id", "replacement"
				}
				originalTool, replacementTool, untouchedTool := &recordingTool{}, &recordingTool{}, &recordingTool{}
				registry := tool.NewRegistry()
				registry.Register(originalTool)
				registry.Register(renamedRecordingTool{recordingTool: replacementTool, name: "replacement"})
				registry.Register(renamedRecordingTool{recordingTool: untouchedTool, name: "untouched"})
				ag := &Agent{validated: true, Model: m, Tools: registry, MaxParallelTools: parallel}
				var observedProposal model.Message
				ag.Hooks.OnModelResult = func(_ context.Context, _ string, resp model.Response) error {
					if len(resp.Message.ToolCalls) > 0 {
						observedProposal = resp.Message
					}
					return nil
				}
				if mode == "hitl-edit" || mode == "hitl-respond" {
					ag.InterruptOn = map[string]bool{"echo": true}
					ag.OnInterruptDecision = func(_ context.Context, interrupt Interrupt) (InterruptDecision, error) {
						if !reflect.DeepEqual(interrupt.Call, wantOriginal[0]) {
							t.Fatalf("interrupt call = %+v", interrupt.Call)
						}
						if mode == "hitl-respond" {
							return InterruptDecision{Action: InterruptRespond, Response: "synthetic"}, nil
						}
						return InterruptDecision{Action: InterruptEdit, Arguments: effective.Arguments}, nil
					}
				} else {
					ag.Middleware = []Middleware{{BeforeTool: func(_ context.Context, call *ToolCall) error {
						if call.Call.ID != "original-id" {
							return nil
						}
						if mode == "middleware-in-place" {
							call.Call.ID, call.Call.Name = effective.ID, effective.Name
							call.Call.Arguments["value"].(map[string]any)["text"] = "edited"
						} else {
							replacement := cloneToolCall(effective)
							call.Call = &replacement
						}
						call.Skip = mode == "middleware-skip"
						call.Result = "synthetic"
						return nil
					}}}
				}
				result, err := ag.Run(context.Background(), Session{}, "go")
				if err != nil {
					t.Fatal(err)
				}
				if result.Output != "final" || len(m.requests) != 2 {
					t.Fatalf("result = %+v, requests = %d", result, len(m.requests))
				}
				wantContent := `{"text":"edited"}`
				if mode == "middleware-skip" || mode == "hitl-respond" {
					wantContent = `"synthetic"`
					if originalTool.args != nil || replacementTool.args != nil {
						t.Fatal("skipped tool executed")
					}
				} else {
					executed, unused := replacementTool, originalTool
					if mode == "hitl-edit" {
						executed, unused = originalTool, replacementTool
					}
					if !reflect.DeepEqual(executed.args, effective.Arguments) || unused.args != nil {
						t.Fatalf("executed arguments = %v, unused arguments = %v", executed.args, unused.args)
					}
				}
				if !reflect.DeepEqual(untouchedTool.args, wantOriginal[1].Arguments) {
					t.Fatalf("untouched arguments = %v", untouchedTool.args)
				}
				wantHistory := []model.Message{
					{Role: model.RoleUser, Content: "go"},
					{Role: original.Role, Content: original.Content, ToolCalls: []model.ToolCall{effective, wantOriginal[1]}},
					{Role: model.RoleTool, ToolID: effective.ID, Content: wantContent},
					{Role: model.RoleTool, ToolID: "untouched-id", Content: `"untouched"`},
				}
				if !reflect.DeepEqual(m.requests[1].Messages, wantHistory) {
					t.Fatalf("next request messages = %+v, want %+v", m.requests[1].Messages, wantHistory)
				}
				for _, proposal := range []model.Message{m.proposal, observedProposal} {
					if !reflect.DeepEqual(proposal.ToolCalls, wantOriginal) || proposal.Content != original.Content {
						t.Fatalf("original proposal mutated: %+v", proposal)
					}
				}
			})
		}
	}
}
