package governeddelegation

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

var errTracePolicy = errors.New("fixture policy error")

type traceTool struct {
	name    string
	effects *atomic.Int32
}

func (t traceTool) Name() string        { return t.name }
func (t traceTool) Description() string { return t.name }
func (t traceTool) Invoke(context.Context, map[string]any) (any, error) {
	t.effects.Add(1)
	return "done", nil
}

func tracePolicy(denied []string, fail bool) policy.Hook {
	return policyFunc(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		if fail {
			return policy.Decision{}, errTracePolicy
		}
		for _, name := range denied {
			if name == action.ToolName {
				return policy.Decision{}, nil
			}
		}
		return policy.Decision{Allowed: true}, nil
	})
}

func traceDecision(err error, success string) string {
	switch {
	case err == nil:
		return success
	case errors.Is(err, errScope):
		return "scope-denied"
	case errors.Is(err, errBudget):
		return "budget-denied"
	case errors.Is(err, errDepth):
		return "depth-denied"
	case errors.Is(err, errPolicy):
		return "policy-denied"
	case errors.Is(err, errTracePolicy):
		return "policy-error"
	case errors.Is(err, errReset):
		return "reset-denied"
	case errors.Is(err, errParent):
		return "parent-denied"
	case errors.Is(err, errReservation):
		return "reservation-denied"
	case errors.Is(err, context.Canceled):
		return "cancelled"
	default:
		return err.Error()
	}
}

type traceStep struct {
	Op, ID, Parent, Unit, Tool, Reservation, Expect string
	Tools                                           []string
	DeniedTools                                     []string
	Depth                                           json.RawMessage
	Limits                                          json.RawMessage
	AllowNoPolicy                                   json.RawMessage
}

type delegationVector struct {
	ID     string
	Root   map[string]json.RawMessage
	Steps  []traceStep
	Expect struct {
		Effects  int32
		Consumed struct{ ChildRuns, ModelCalls, ToolCalls int }
	}
}

type caseTranscript struct {
	ID       string   `json:"id"`
	Outcomes []string `json:"outcomes"`
	Consumed [3]int   `json:"consumed"`
	Effects  int32    `json:"effects"`
}

func loadDelegationManifest() ([]delegationVector, map[string]json.RawMessage, error) {
	_, file, _, _ := runtime.Caller(0)
	path := filepath.Join(filepath.Dir(file), "../../../../../spec/contract-0.4.0/delegation.json")
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, nil, err
	}
	var manifest struct {
		Root  map[string]json.RawMessage
		Cases []delegationVector
	}
	if err := json.Unmarshal(data, &manifest); err != nil {
		return nil, nil, err
	}
	return manifest.Cases, manifest.Root, nil
}

func replayNativeDelegation(rootFields map[string]json.RawMessage, vector delegationVector) (caseTranscript, error) {
	merged := map[string]json.RawMessage{}
	for key, value := range rootFields {
		merged[key] = value
	}
	for key, value := range vector.Root {
		merged[key] = value
	}
	data, err := json.Marshal(merged)
	if err != nil {
		return caseTranscript{}, err
	}
	var config struct {
		Tools, Delegable, Ceiling, DeniedTools []string
		Limits                                 Limits
		MaxDepth                               int
		PolicyError                            bool
	}
	if err := json.Unmarshal(data, &config); err != nil {
		return caseTranscript{}, err
	}
	config.Limits.MaxDepth = config.MaxDepth
	var effects atomic.Int32
	var tools []tool.Tool
	for _, name := range config.Tools {
		tools = append(tools, traceTool{name: name, effects: &effects})
	}
	node, err := New(context.Background(), modelFunc(complete), tools,
		config.Delegable, config.Ceiling, tracePolicy(config.DeniedTools, config.PolicyError), config.Limits)
	if err != nil {
		return caseTranscript{}, err
	}
	gate := make(chan struct{})
	m, err := newManager(node, 1, 32, nativeRunner{}, func() { <-gate })
	if err != nil {
		node.Cancel()
		return caseTranscript{}, err
	}
	defer func() {
		m.shutdown()
		close(gate)
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = m.Close(ctx)
	}()
	result := caseTranscript{ID: vector.ID, Outcomes: []string{}}
	handles := map[string]*Handle{"root": m.Root()}
	reservations := map[string]*preparedCall{}
	for _, step := range vector.Steps {
		var err error
		success := ""
		switch step.Op {
		case "launch":
			scope := step.Tools
			if scope == nil {
				scope = []string{}
			}
			request := map[string]any{"prompt": "fixture", "tools": scope}
			for key, value := range map[string]json.RawMessage{"depth": step.Depth, "limits": step.Limits, "allowNoPolicy": step.AllowNoPolicy} {
				if value != nil {
					request[key] = value
				}
			}
			raw, marshalErr := json.Marshal(request)
			if marshalErr != nil {
				return result, marshalErr
			}
			if len(step.DeniedTools) > 0 {
				prompt, parsedScope, parseErr := parseLaunch(raw)
				err = parseErr
				if err == nil {
					handles[step.ID], err = m.Launch(handles[step.Parent], prompt, parsedScope, tracePolicy(step.DeniedTools, false))
				}
			} else {
				handles[step.ID], err = m.LaunchJSON(handles[step.Parent], raw)
			}
			success = "admitted"
		case "cancel":
			err = m.Cancel(handles[step.ID])
			success = "cancelled"
		case "reserve", "call":
			n := handles[step.ID].node
			var call *preparedCall
			switch step.Unit {
			case "modelCalls":
				call, err = n.prepareModel(model.Request{})
			case "toolCalls":
				call, err = n.prepareTool(context.Background(), step.Tool, nil)
			default:
				return result, errors.New("unhandled unit " + step.Unit)
			}
			if err == nil {
				if step.Op == "reserve" {
					reservations[step.Reservation] = call
				} else {
					_, err = call.dispatch(context.Background())
				}
			}
			success = "reserved"
			if step.Op == "call" {
				success = "dispatched"
			}
		case "dispatch":
			_, err = reservations[step.Reservation].dispatch(context.Background())
			success = "dispatched"
		case "release":
			err = reservations[step.Reservation].reservation.release()
			success = "released"
		default:
			return result, errors.New("unhandled operation " + step.Op)
		}
		result.Outcomes = append(result.Outcomes, traceDecision(err, success))
	}
	result.Consumed = node.Usage()
	result.Effects = effects.Load()
	return result, nil
}

func TestSharedDelegationTracesThroughNativeBoundaries(t *testing.T) {
	cases, root, err := loadDelegationManifest()
	if err != nil {
		t.Fatal(err)
	}
	if len(cases) != 17 {
		t.Fatalf("review new native cases: %d", len(cases))
	}
	for _, vector := range cases {
		t.Run(vector.ID, func(t *testing.T) {
			actual, err := replayNativeDelegation(root, vector)
			if err != nil {
				t.Fatal(err)
			}
			for i, step := range vector.Steps {
				if actual.Outcomes[i] != step.Expect {
					t.Fatalf("step %d %s: got %s want %s", i, step.Op, actual.Outcomes[i], step.Expect)
				}
			}
			want := [3]int{vector.Expect.Consumed.ChildRuns, vector.Expect.Consumed.ModelCalls, vector.Expect.Consumed.ToolCalls}
			if actual.Consumed != want || actual.Effects != vector.Expect.Effects {
				t.Fatalf("usage=%v effects=%d", actual.Consumed, actual.Effects)
			}
		})
	}
}

func TestExportNativeDelegationTranscript(t *testing.T) {
	target := os.Getenv("PRAXO_SPEC04_TRANSCRIPT")
	if target == "" {
		return
	}
	cases, root, err := loadDelegationManifest()
	if err != nil {
		t.Fatal(err)
	}
	out := make([]caseTranscript, 0, len(cases))
	for _, vector := range cases {
		actual, err := replayNativeDelegation(root, vector)
		if err != nil {
			t.Fatal(err)
		}
		out = append(out, actual)
	}
	data, err := json.Marshal(out)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(target, data, 0o600); err != nil {
		t.Fatal(err)
	}
}
