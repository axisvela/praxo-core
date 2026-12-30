package governeddelegation

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type argumentTool struct {
	value any
}

func (*argumentTool) Name() string        { return "read" }
func (*argumentTool) Description() string { return "read" }
func (t *argumentTool) Invoke(_ context.Context, args map[string]any) (any, error) {
	t.value = args["nested"].(map[string]any)["value"]
	return "done", nil
}

func TestPreparedToolPinsArgumentsAndReauthorizes(t *testing.T) {
	var permitted atomic.Bool
	permitted.Store(true)
	hook := policyFunc(func(context.Context, policy.Action) (policy.Decision, error) {
		return policy.Decision{Allowed: permitted.Load()}, nil
	})
	effect := &argumentTool{}
	n, err := New(context.Background(), modelFunc(complete), []tool.Tool{effect}, nil, nil, hook, Limits{ToolCalls: 1})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(n.Cancel)
	args := map[string]any{"nested": map[string]any{"value": "original"}}
	call, err := n.prepareTool(context.Background(), "read", args)
	if err != nil {
		t.Fatal(err)
	}
	permitted.Store(false)
	if _, err := call.dispatch(context.Background()); !errors.Is(err, errPolicy) {
		t.Fatalf("final denial bypassed: %v", err)
	}
	if effect.value != nil || n.Usage()[2] != 0 {
		t.Fatal("final denial caused an effect or debit")
	}
	permitted.Store(true)
	call, err = n.prepareTool(context.Background(), "read", args)
	if err != nil {
		t.Fatal(err)
	}
	args["nested"].(map[string]any)["value"] = "changed"
	if _, err := call.dispatch(context.Background()); err != nil {
		t.Fatal(err)
	}
	if effect.value != "original" || n.Usage()[2] != 1 {
		t.Fatalf("prepared arguments changed: value=%v usage=%v", effect.value, n.Usage())
	}
}

func TestBudgetBoundaryRetainsNativeSessionIdentity(t *testing.T) {
	n, effect := root(t, modelFunc(toolRequest), policyFunc(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		return policy.Decision{Allowed: action.SessionID == "child-session"}, nil
	}), Limits{ModelCalls: 2, ToolCalls: 1})
	if _, err := n.Run(context.Background(), agent.Session{ID: "child-session"}, "read"); err != nil {
		t.Fatal(err)
	}
	if effect.effects.Load() != 1 {
		t.Fatalf("session identity lost at budget boundary: %v", n.Usage())
	}
}

func TestPreparedCallCannotDispatchTwiceConcurrently(t *testing.T) {
	n, effect := root(t, modelFunc(complete), policyFunc(allow), Limits{ToolCalls: 1})
	call, err := n.prepareTool(context.Background(), "read", nil)
	if err != nil {
		t.Fatal(err)
	}
	var dispatched atomic.Int32
	var wg sync.WaitGroup
	for i := 0; i < 64; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := call.dispatch(context.Background()); err == nil {
				dispatched.Add(1)
			}
		}()
	}
	wg.Wait()
	if dispatched.Load() != 1 || effect.effects.Load() != 1 || n.Usage()[2] != 1 {
		t.Fatalf("duplicate dispatch: successes=%d effects=%d usage=%v", dispatched.Load(), effect.effects.Load(), n.Usage())
	}
}

func TestCanceledDispatchReleasesReservation(t *testing.T) {
	n, effect := root(t, modelFunc(complete), policyFunc(allow), Limits{ToolCalls: 1})
	call, err := n.prepareTool(context.Background(), "read", nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := call.dispatch(ctx); !errors.Is(err, context.Canceled) {
		t.Fatalf("canceled dispatch: %v", err)
	}
	next, err := n.prepareTool(context.Background(), "read", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := next.dispatch(context.Background()); err != nil {
		t.Fatal(err)
	}
	if effect.effects.Load() != 1 || n.Usage()[2] != 1 {
		t.Fatalf("pre-dispatch cancellation consumed budget: %v", n.Usage())
	}
}
