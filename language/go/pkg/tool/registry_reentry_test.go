package tool

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

type plainTool string

func (t plainTool) Name() string                                        { return string(t) }
func (t plainTool) Description() string                                 { return string(t) }
func (t plainTool) Invoke(context.Context, map[string]any) (any, error) { return nil, nil }

type reentrantTool struct {
	registry *Registry
	other    Tool
	once     sync.Once
}

func (t *reentrantTool) Name() string { return "reentrant" }
func (t *reentrantTool) Description() string {
	t.once.Do(func() { t.registry.Register(t.other) })
	return "reentrant"
}
func (t *reentrantTool) Invoke(context.Context, map[string]any) (any, error) {
	return nil, nil
}

func TestRegistrySpecsDoesNotHoldLockDuringCallbacks(t *testing.T) {
	registry := NewRegistry()
	registry.Register(&reentrantTool{registry: registry, other: plainTool("added")})

	done := make(chan []model.ToolSpec, 1)
	go func() { done <- registry.Specs() }()

	select {
	case specs := <-done:
		if len(specs) != 1 || specs[0].Name != "reentrant" {
			t.Fatalf("specs = %+v", specs)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("Specs held the registry lock while calling a tool callback")
	}
	if _, err := registry.Get("added"); err != nil {
		t.Fatalf("reentrant registration did not apply: %v", err)
	}
}
