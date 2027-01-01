package governeddelegation

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type modelFunc func(context.Context, model.Request) (model.Response, error)

func (f modelFunc) Generate(ctx context.Context, req model.Request) (model.Response, error) {
	return f(ctx, req)
}

type policyFunc func(context.Context, policy.Action) (policy.Decision, error)

func (f policyFunc) Authorize(ctx context.Context, a policy.Action) (policy.Decision, error) {
	return f(ctx, a)
}

type effectTool struct {
	effects atomic.Int32
	err     error
}

func (*effectTool) Name() string        { return "read" }
func (*effectTool) Description() string { return "read" }
func (t *effectTool) Invoke(context.Context, map[string]any) (any, error) {
	t.effects.Add(1)
	return "done", t.err
}

func allow(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: true}, nil
}

func root(t *testing.T, source model.Model, hook policy.Hook, limits Limits) (*Node, *effectTool) {
	t.Helper()
	effect := &effectTool{}
	n, err := New(context.Background(), source, []tool.Tool{effect}, []string{"read"}, []string{"read"}, hook, limits)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(n.Cancel)
	return n, effect
}

func complete(context.Context, model.Request) (model.Response, error) {
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

func toolRequest(_ context.Context, req model.Request) (model.Response, error) {
	for _, message := range req.Messages {
		if message.Role == model.RoleTool {
			return complete(context.Background(), req)
		}
	}
	return model.Response{Message: model.Message{
		Role:      model.RoleAssistant,
		ToolCalls: []model.ToolCall{{ID: "call", Name: "read", Arguments: map[string]any{"nested": map[string]any{"value": "original"}}}},
	}}, nil
}

func TestNativeAgentSharedBudget(t *testing.T) {
	var calls atomic.Int32
	source := modelFunc(func(ctx context.Context, req model.Request) (model.Response, error) {
		calls.Add(1)
		return complete(ctx, req)
	})
	n, _ := root(t, source, policyFunc(allow), Limits{ChildRuns: 64, ModelCalls: 1, MaxDepth: 2})
	var wg sync.WaitGroup
	for i := 0; i < 64; i++ {
		child, err := n.Child(nil, nil)
		if err != nil {
			t.Fatal(err)
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, _ = child.Run(context.Background(), agent.Session{ID: "child"}, "run")
		}()
	}
	wg.Wait()
	if calls.Load() != 1 || n.Usage() != [3]int{64, 1, 0} {
		t.Fatalf("calls=%d usage=%v", calls.Load(), n.Usage())
	}
	_, err := n.Run(context.Background(), agent.Session{ID: "root"}, "run")
	if err == nil {
		t.Fatal("root received replenished model budget")
	}
}

func TestConcurrentAdmissionAndDepth(t *testing.T) {
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{ChildRuns: 1, MaxDepth: 1})
	var admitted atomic.Int32
	var child *Node
	var mu sync.Mutex
	var wg sync.WaitGroup
	for i := 0; i < 64; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			c, err := n.Child([]string{"read"}, nil)
			if err == nil {
				admitted.Add(1)
				mu.Lock()
				child = c
				mu.Unlock()
			}
		}()
	}
	wg.Wait()
	if admitted.Load() != 1 {
		t.Fatalf("admissions=%d", admitted.Load())
	}
	if _, err := child.Child(nil, nil); !errors.Is(err, errDepth) {
		t.Fatalf("depth: %v", err)
	}
	child.Cancel()
	if _, err := n.Child(nil, nil); !errors.Is(err, errBudget) {
		t.Fatalf("admission refunded: %v", err)
	}
}

func TestNativeAgentPolicyInheritanceAndEffects(t *testing.T) {
	for _, deniedAt := range []string{"none", "root", "child", "error", "grandchild"} {
		t.Run(deniedAt, func(t *testing.T) {
			parent := policyFunc(allow)
			restrict := policyFunc(func(context.Context, policy.Action) (policy.Decision, error) {
				if deniedAt == "error" {
					return policy.Decision{}, errors.New("policy unavailable")
				}
				return policy.Decision{Allowed: false}, nil
			})
			if deniedAt == "root" || deniedAt == "error" {
				parent = restrict
			}
			n, effect := root(t, modelFunc(toolRequest), parent, Limits{ChildRuns: 2, ModelCalls: 8, ToolCalls: 1, MaxDepth: 2})
			var childPolicy, grandchildPolicy policy.Hook
			if deniedAt == "child" {
				childPolicy = restrict
			}
			if deniedAt == "grandchild" {
				grandchildPolicy = restrict
			}
			child, err := n.Child([]string{"read"}, childPolicy)
			if err != nil {
				t.Fatal(err)
			}
			grandchild, err := child.Child([]string{"read"}, grandchildPolicy)
			if err != nil {
				t.Fatal(err)
			}
			_, _ = grandchild.Run(context.Background(), agent.Session{ID: "grandchild"}, "read")
			expected := int32(0)
			if deniedAt == "none" {
				expected = 1
			}
			if effect.effects.Load() != expected || n.Usage()[2] != int(expected) {
				t.Fatalf("effects=%d usage=%v", effect.effects.Load(), n.Usage())
			}
		})
	}
}

func TestScopeFrozenAndEmpty(t *testing.T) {
	n, effect := root(t, modelFunc(toolRequest), policyFunc(allow), Limits{ChildRuns: 2, ModelCalls: 4, ToolCalls: 2, MaxDepth: 2})
	if _, err := n.Child([]string{"write"}, nil); !errors.Is(err, errScope) {
		t.Fatalf("widening: %v", err)
	}
	names := []string{"read"}
	child, err := n.Child(names, nil)
	if err != nil {
		t.Fatal(err)
	}
	names[0] = "write"
	if child.scope["read"] != effect || child.scope["write"] != nil {
		t.Fatal("scope not frozen")
	}
	empty, err := child.Child(nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = empty.Run(context.Background(), agent.Session{ID: "empty"}, "read")
	if effect.effects.Load() != 0 || n.Usage()[2] != 0 {
		t.Fatal("empty scope invoked tool")
	}
}

func TestReservationsAndCancellation(t *testing.T) {
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{ChildRuns: 1, ModelCalls: 1, MaxDepth: 1})
	child, err := n.Child(nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	r, err := child.reserve(1)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := n.reserve(1); !errors.Is(err, errBudget) {
		t.Fatalf("oversubscribed reservation: %v", err)
	}
	child.Cancel()
	if err := r.dispatch(context.Background()); !errors.Is(err, errReservation) {
		t.Fatalf("cancelled dispatch: %v", err)
	}
	r, err = n.reserve(1)
	if err != nil {
		t.Fatal(err)
	}
	if err := r.release(); err != nil {
		t.Fatal(err)
	}
	r, err = n.reserve(1)
	if err != nil {
		t.Fatal(err)
	}
	if err := r.dispatch(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := r.release(); !errors.Is(err, errReservation) {
		t.Fatalf("started refund: %v", err)
	}
	if n.Usage() != [3]int{1, 1, 0} {
		t.Fatalf("usage=%v", n.Usage())
	}
}

func TestCancellationPreventsEntryAndPropagates(t *testing.T) {
	entered := make(chan struct{})
	source := modelFunc(func(ctx context.Context, _ model.Request) (model.Response, error) {
		close(entered)
		<-ctx.Done()
		return model.Response{}, ctx.Err()
	})
	n, _ := root(t, source, policyFunc(allow), Limits{ChildRuns: 2, ModelCalls: 1, MaxDepth: 2})
	child, err := n.Child(nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	grandchild, err := child.Child(nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() {
		_, err := grandchild.Run(context.Background(), agent.Session{ID: "grandchild"}, "run")
		done <- err
	}()
	<-entered
	child.Cancel()
	if err := <-done; err == nil {
		t.Fatal("in-flight cancellation lost")
	}
	if n.Usage() != [3]int{2, 1, 0} {
		t.Fatalf("started call refunded: %v", n.Usage())
	}
	_, err = grandchild.Run(context.Background(), agent.Session{ID: "queued"}, "run")
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("queued child: %v", err)
	}
}

func TestFailedModelAndToolAreNotRefunded(t *testing.T) {
	n, effect := root(t, modelFunc(toolRequest), policyFunc(allow), Limits{ModelCalls: 4, ToolCalls: 1})
	effect.err = errors.New("effect unknown")
	_, _ = n.Run(context.Background(), agent.Session{ID: "first"}, "run")
	_, _ = n.Run(context.Background(), agent.Session{ID: "second"}, "run")
	if effect.effects.Load() != 1 || n.Usage()[2] != 1 {
		t.Fatalf("tool refunded: %v", n.Usage())
	}
	fail, _ := root(t, modelFunc(func(context.Context, model.Request) (model.Response, error) {
		return model.Response{}, errors.New("provider failed")
	}), policyFunc(allow), Limits{ModelCalls: 1})
	_, _ = fail.Run(context.Background(), agent.Session{ID: "failed"}, "run")
	if fail.Usage()[1] != 1 {
		t.Fatal("failed model refunded")
	}
}

func TestAncestorPoliciesReceiveIndependentArguments(t *testing.T) {
	parent := policyFunc(func(_ context.Context, a policy.Action) (policy.Decision, error) {
		a.Arguments["nested"].(map[string]any)["value"] = "mutated"
		return policy.Decision{Allowed: true}, nil
	})
	n, _ := root(t, modelFunc(complete), parent, Limits{ChildRuns: 1, MaxDepth: 1})
	child, err := n.Child([]string{"read"}, policyFunc(func(_ context.Context, a policy.Action) (policy.Decision, error) {
		return policy.Decision{Allowed: a.Arguments["nested"].(map[string]any)["value"] == "original"}, nil
	}))
	if err != nil {
		t.Fatal(err)
	}
	decision, err := child.Authorize(context.Background(), policy.Action{Kind: "tool.invoke", ToolName: "read", Arguments: map[string]any{"nested": map[string]any{"value": "original"}}})
	if err != nil || !decision.Allowed {
		t.Fatalf("policy mutation leaked: %v %v", decision, err)
	}
}

func TestConcurrentNativeToolBudget(t *testing.T) {
	n, effect := root(t, modelFunc(toolRequest), policyFunc(allow), Limits{ChildRuns: 64, ModelCalls: 128, ToolCalls: 1, MaxDepth: 1})
	var wg sync.WaitGroup
	for i := 0; i < 64; i++ {
		child, err := n.Child([]string{"read"}, nil)
		if err != nil {
			t.Fatal(err)
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, _ = child.Run(context.Background(), agent.Session{ID: "concurrent"}, "read")
		}()
	}
	wg.Wait()
	if effect.effects.Load() != 1 || n.Usage() != [3]int{64, 65, 1} {
		t.Fatalf("effects=%d usage=%v", effect.effects.Load(), n.Usage())
	}
}

func TestInvalidHostInputsAndZeroLimits(t *testing.T) {
	var nilModel modelFunc
	var nilPolicy policyFunc
	for _, limits := range []Limits{{ChildRuns: -1}, {ModelCalls: -1}, {ToolCalls: -1}, {MaxDepth: -1}, {ModelCalls: 2147483648}} {
		if _, err := New(context.Background(), modelFunc(complete), nil, nil, nil, policyFunc(allow), limits); err == nil {
			t.Fatalf("invalid limits accepted: %+v", limits)
		}
	}
	if _, err := New(context.Background(), nilModel, nil, nil, nil, policyFunc(allow), Limits{}); err == nil {
		t.Fatal("typed nil model accepted")
	}
	if _, err := New(context.Background(), modelFunc(complete), nil, nil, nil, nilPolicy, Limits{}); err == nil {
		t.Fatal("typed nil policy accepted")
	}
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{})
	if _, err := n.Child(nil, nil); !errors.Is(err, errDepth) {
		t.Fatalf("zero depth: %v", err)
	}
	_, err := n.Run(context.Background(), agent.Session{ID: "zero"}, "run")
	if err == nil || n.Usage() != [3]int{} {
		t.Fatalf("zero budget: %v usage=%v", err, n.Usage())
	}
}

func TestPolicySnapshotPreservesIntegerIdentity(t *testing.T) {
	const exact int64 = 9007199254740993
	n, _ := root(t, modelFunc(complete), policyFunc(func(_ context.Context, a policy.Action) (policy.Decision, error) {
		actual, ok := a.Arguments["number"].(int64)
		return policy.Decision{Allowed: ok && actual == exact}, nil
	}), Limits{})
	decision, err := n.Authorize(context.Background(), policy.Action{Arguments: map[string]any{"number": exact}})
	if err != nil || !decision.Allowed {
		t.Fatalf("numeric authorization identity changed: %+v %v", decision, err)
	}
}
