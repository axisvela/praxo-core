package contract04_test

import (
	"context"
	"encoding/json"
	"sync/atomic"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/contract04"
)

type ownedTransport struct{ closes atomic.Int32 }

func (t *ownedTransport) Close(context.Context) error {
	t.closes.Add(1)
	return nil
}

type plannedBinder struct {
	fixtureBinder
	transport *ownedTransport
	opens     atomic.Int32
	mismatch  bool
	absent    bool
}

func (b *plannedBinder) PlanMCPServer(id, binding string) (contract04.MCPServerPlan, error) {
	if b.absent {
		return contract04.MCPServerPlan{}, contract04.ErrMCPBindingAbsent
	}
	if b.mismatch {
		id = "wrong.server.v1"
	}
	return contract04.MCPServerPlan{
		Binding: contract04.MCPServerBinding{
			ID: id, Binding: binding, Capabilities: []string{"tools.list", "tools.call"},
		},
		Open: func(context.Context) (contract04.MCPTransport, error) {
			b.opens.Add(1)
			return b.transport, nil
		},
	}, nil
}

func mcpDefinition(t *testing.T, required bool) []byte {
	t.Helper()
	var doc map[string]any
	if err := json.Unmarshal(definition(), &doc); err != nil {
		t.Fatal(err)
	}
	doc["mcpServers"] = []any{map[string]any{
		"id": "calendar.read.v1", "binding": "calendar.remote.v1", "transport": "host-bound",
		"required": required, "capabilities": []string{"tools.list", "tools.call"},
	}}
	raw, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func TestPublicMCPPreflightAndOwnedCleanup(t *testing.T) {
	for _, mode := range []string{"owned", "mismatch", "optional-absent", "required-absent"} {
		t.Run(mode, func(t *testing.T) {
			ctx := context.Background()
			binder := &plannedBinder{
				fixtureBinder: fixtureBinder{&fixtureModel{}, &fixtureTool{}, true},
				transport:     &ownedTransport{},
				mismatch:      mode == "mismatch", absent: mode == "optional-absent" || mode == "required-absent",
			}
			built, report, diagnostics := contract04.Assemble(ctx, mcpDefinition(t, mode == "required-absent"), binder, false, 8)
			if mode == "mismatch" || mode == "required-absent" {
				if built != nil || len(diagnostics) == 0 || binder.opens.Load() != 0 {
					t.Fatalf("invalid binding opened: diagnostics=%v opens=%d", diagnostics, binder.opens.Load())
				}
				return
			}
			if built == nil || len(diagnostics) != 0 {
				t.Fatalf("valid assembly rejected: %v", diagnostics)
			}
			if mode == "optional-absent" {
				if len(report.SkippedMCPServers) != 1 || binder.opens.Load() != 0 {
					t.Fatalf("absence not skipped: %+v", report)
				}
				return
			}
			if report.ReleaseContext == nil {
				t.Fatal("owned transport has no cleanup hook")
			}
			for i := 0; i < 2; i++ {
				if diagnostics := report.ReleaseContext(ctx); len(diagnostics) != 0 {
					t.Fatal(diagnostics)
				}
			}
			if binder.opens.Load() != 1 || binder.transport.closes.Load() != 1 {
				t.Fatal("owned transport was not opened/closed exactly once")
			}
		})
	}
}

func TestPublicHostCancelledPreparationDoesNotOpenTransports(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	binder := &plannedBinder{
		fixtureBinder: fixtureBinder{&fixtureModel{}, &fixtureTool{}, true},
		transport:     &ownedTransport{},
	}
	host, err := contract04.Build(ctx, mcpDefinition(t, true), binder, false, 8,
		contract04.DelegationConfig{
			Limits:    contract04.Limits{ChildRuns: 1, ModelCalls: 4, ToolCalls: 1, MaxDepth: 1},
			Delegable: []string{"read"}, Ceiling: []string{"read"},
		}, 1, 4)
	if host != nil || err == nil || binder.opens.Load() != 0 {
		t.Fatalf("cancelled host performed preparation: host=%v error=%v opens=%d",
			host, err, binder.opens.Load())
	}
}
