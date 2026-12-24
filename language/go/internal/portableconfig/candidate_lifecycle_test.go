package portableconfig

import (
	"context"
	"encoding/json"
	"errors"
	"reflect"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

type closeFunc func(context.Context) error

func (f closeFunc) Close(ctx context.Context) error { return f(ctx) }

type lifecycleHost struct {
	*planInstaller
	plans          map[string]MCPServerPlan
	planErrors     map[string]error
	cleanup        func(context.Context, any) error
	partialInstall string
	logMu          sync.Mutex
	log            []string
}

func (h *lifecycleHost) record(event string) {
	h.logMu.Lock()
	defer h.logMu.Unlock()
	h.log = append(h.log, event)
}

func (h *lifecycleHost) events() []string {
	h.logMu.Lock()
	defer h.logMu.Unlock()
	return append([]string(nil), h.log...)
}

func (h *lifecycleHost) PlanMCPServer(_, binding string) (MCPServerPlan, error) {
	h.record("plan:" + binding)
	if err := h.planErrors[binding]; err != nil {
		return MCPServerPlan{}, err
	}
	plan, ok := h.plans[binding]
	if !ok {
		return MCPServerPlan{}, ErrMCPBindingAbsent
	}
	return plan, nil
}

func (h *lifecycleHost) Install(plan ExtensionPlan) (any, error) {
	if plan.ID == h.partialInstall {
		return plan.ID, errors.New("partial install")
	}
	return h.planInstaller.Install(plan)
}

func (h *lifecycleHost) CleanupContext(ctx context.Context, value any) error {
	h.record("cleanup:" + value.(string))
	if h.cleanup != nil {
		return h.cleanup(ctx, value)
	}
	return h.planInstaller.Cleanup(value)
}

func lifecycleData(t *testing.T, extensions bool, servers int) []byte {
	t.Helper()
	var document map[string]any
	if err := json.Unmarshal(candidateData(t, "valid/with-mcp-servers.json"), &document); err != nil {
		t.Fatal(err)
	}
	if servers == 2 {
		document["mcpServers"] = append(document["mcpServers"].([]any), map[string]any{
			"id": "calendar.secondary.v1", "transport": "host-bound", "binding": "calendar.other.v1",
			"capabilities": []string{"tools.list"},
		})
	}
	if extensions {
		var extended map[string]any
		if err := json.Unmarshal(candidateData(t, "valid/with-extensions.json"), &extended); err != nil {
			t.Fatal(err)
		}
		document["extensions"] = extended["extensions"]
		for _, extension := range document["extensions"].([]any) {
			extension.(map[string]any)["required"] = true
		}
	}
	data, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func newLifecycleHost(t *testing.T, opens, closes *atomic.Int32) *lifecycleHost {
	t.Helper()
	registry := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1")
	if err := registry.AddCapability("final-tool-reauthorization"); err != nil {
		t.Fatal(err)
	}
	h := &lifecycleHost{
		planInstaller: &planInstaller{Binder: registry.Binder()},
		plans:         map[string]MCPServerPlan{}, planErrors: map[string]error{},
	}
	for _, entry := range []struct{ id, binding string }{
		{"calendar.calendar-read.v1", "calendar.remote.v1"}, {"calendar.secondary.v1", "calendar.other.v1"},
	} {
		h.plans[entry.binding] = MCPServerPlan{
			Binding: MCPServerBinding{ID: entry.id, Binding: entry.binding, Capabilities: []string{"tools.list", "tools.call"}},
			Open: func(context.Context) (MCPTransport, error) {
				opens.Add(1)
				h.record("open:" + entry.binding)
				return closeFunc(func(context.Context) error {
					closes.Add(1)
					h.record("close:" + entry.binding)
					return nil
				}), nil
			},
		}
	}
	return h
}

func waitSignal(t *testing.T, signal <-chan struct{}) {
	t.Helper()
	select {
	case <-signal:
	case <-time.After(5 * time.Second):
		t.Fatal("lifecycle signal timed out")
	}
}

func TestCandidateAllDependenciesPreflightBeforeTransportOpen(t *testing.T) {
	for _, failure := range []string{"server", "identity", "capability", "model", "tool", "policy", "extension-plan", "extension-verify"} {
		t.Run(failure, func(t *testing.T) {
			var opens, closes atomic.Int32
			host := newLifecycleHost(t, &opens, &closes)
			switch failure {
			case "server":
				delete(host.plans, "calendar.other.v1")
			case "identity", "capability":
				plan := host.plans["calendar.other.v1"]
				if failure == "identity" {
					plan.Binding.ID = "wrong.v1"
				} else {
					plan.Binding.Capabilities = nil
				}
				host.plans["calendar.other.v1"] = plan
			case "model", "tool", "policy":
				host.Binder = missingBinding{Binder: host.Binder, kind: failure}
			case "extension-plan":
				host.failPlan = "memory.vector.v1"
			case "extension-verify":
				host.failVerify = "memory.vector.v1"
			}
			created, report, diagnostics := AssembleCandidateWithReport(lifecycleData(t, true, 2), host, false, 0)
			if created != nil || len(diagnostics) == 0 || opens.Load() != 0 || closes.Load() != 0 || report.Release != nil {
				t.Fatalf("effects before preflight: opens=%d closes=%d diagnostics=%+v", opens.Load(), closes.Load(), diagnostics)
			}
		})
	}
}

func TestCandidateOwnedResourcesReleaseOnceInReverseOrder(t *testing.T) {
	var opens, closes atomic.Int32
	host := newLifecycleHost(t, &opens, &closes)
	created, report, diagnostics := AssembleCandidateWithReport(lifecycleData(t, true, 2), host, false, 0)
	if created == nil || len(diagnostics) != 0 || report.ReleaseContext == nil {
		t.Fatalf("assembly failed: %+v", diagnostics)
	}
	if opens.Load() != 2 || closes.Load() != 0 {
		t.Fatal("transport ownership not retained")
	}
	var wg sync.WaitGroup
	for i := 0; i < 32; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if diagnostics := report.ReleaseContext(context.Background()); len(diagnostics) != 0 {
				t.Error(diagnostics)
			}
		}()
	}
	wg.Wait()
	report.Release()
	want := []string{
		"plan:calendar.remote.v1", "plan:calendar.other.v1", "open:calendar.remote.v1", "open:calendar.other.v1",
		"cleanup:memory.vector.v1", "cleanup:middleware.pii-redaction.v1",
		"close:calendar.other.v1", "close:calendar.remote.v1",
	}
	if !reflect.DeepEqual(host.events(), want) || closes.Load() != 2 {
		t.Fatalf("events=%v closes=%d", host.events(), closes.Load())
	}
}

func TestCandidateBorrowedResourcesAreNeverClosed(t *testing.T) {
	var opens, ownedCloses, borrowedCloses atomic.Int32
	host := newLifecycleHost(t, &opens, &ownedCloses)
	plan := host.plans["calendar.remote.v1"]
	plan.Open = nil
	plan.Binding.Value = closeFunc(func(context.Context) error { borrowedCloses.Add(1); return nil })
	host.plans["calendar.remote.v1"] = plan
	_, report, diagnostics := AssembleCandidateWithReport(lifecycleData(t, false, 2), host, false, 0)
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	if diagnostics := report.ReleaseContext(context.Background()); len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	if opens.Load() != 1 || ownedCloses.Load() != 1 || borrowedCloses.Load() != 0 {
		t.Fatalf("borrowed resource closed: opens=%d owned=%d borrowed=%d", opens.Load(), ownedCloses.Load(), borrowedCloses.Load())
	}
}

func TestCandidatePartialOpenAndInstallFailuresCleanOwnedResources(t *testing.T) {
	for _, failure := range []string{"open", "partial-install", "activate"} {
		t.Run(failure, func(t *testing.T) {
			var opens, closes atomic.Int32
			host := newLifecycleHost(t, &opens, &closes)
			if failure == "open" {
				plan := host.plans["calendar.other.v1"]
				original := plan.Open
				plan.Open = func(ctx context.Context) (MCPTransport, error) {
					resource, _ := original(ctx)
					return resource, errors.New("partial transport")
				}
				host.plans["calendar.other.v1"] = plan
			} else if failure == "partial-install" {
				host.partialInstall = "memory.vector.v1"
			} else {
				host.failActivate = "memory.vector.v1"
			}
			created, report, diagnostics := AssembleCandidateWithReport(lifecycleData(t, true, 2), host, false, 0)
			if created != nil || len(diagnostics) == 0 || opens.Load() != 2 || closes.Load() != 2 {
				t.Fatalf("partial resource leaked: opens=%d closes=%d diagnostics=%+v", opens.Load(), closes.Load(), diagnostics)
			}
			if failure != "open" && (!contains(host.events(), "cleanup:memory.vector.v1") || !contains(host.events(), "cleanup:middleware.pii-redaction.v1")) {
				t.Fatalf("partial extension not cleaned: %v", host.events())
			}
			report.Release()
			if closes.Load() != 2 {
				t.Fatal("failure cleanup repeated")
			}
		})
	}
}

type unownedInstaller struct {
	Binder
	installer *planInstaller
}

func (u unownedInstaller) Plan(id string, data json.RawMessage) (ExtensionPlan, error) {
	return u.installer.Plan(id, data)
}
func (u unownedInstaller) Verify(plan ExtensionPlan) error         { return u.installer.Verify(plan) }
func (u unownedInstaller) Install(plan ExtensionPlan) (any, error) { return u.installer.Install(plan) }
func (u unownedInstaller) Activate(value any) error                { return u.installer.Activate(value) }

func TestCandidateRequiresExtensionOwnershipBeforeInstallation(t *testing.T) {
	for _, installer := range []bool{false, true} {
		base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
		recording := &planInstaller{Binder: base}
		var binder Binder = base
		if installer {
			binder = unownedInstaller{Binder: base, installer: recording}
		}
		created, _, diagnostics := AssembleCandidateWithReport(candidateData(t, "valid/with-extensions.json"), binder, false, 0)
		if created != nil || !codes(diagnostics)["binding/CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED"] || len(recording.events) != 0 {
			t.Fatalf("candidate activated without owned cleanup: %+v events=%v", diagnostics, recording.events)
		}
	}
	base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
	if _, _, diagnostics := AssembleWithReport(readProposal(t, "valid/with-extensions.json"), base, false, 0); len(diagnostics) != 0 {
		t.Fatalf("candidate ownership rules changed the historical loader: %+v", diagnostics)
	}
}

func TestCandidateRejectsMissingOrTypedNilOpenedTransport(t *testing.T) {
	var nilCloser closeFunc
	for _, missing := range []MCPTransport{nil, nilCloser} {
		var opens, closes atomic.Int32
		host := newLifecycleHost(t, &opens, &closes)
		plan := host.plans["calendar.remote.v1"]
		plan.Open = func(context.Context) (MCPTransport, error) { return missing, nil }
		host.plans["calendar.remote.v1"] = plan
		created, report, diagnostics := AssembleCandidateWithReport(lifecycleData(t, false, 1), host, false, 0)
		if created != nil || len(diagnostics) != 1 || diagnostics[0].Code != "CONFIG_BINDING_UNRESOLVED" {
			t.Fatalf("nil transport accepted: %+v", diagnostics)
		}
		if result := report.ReleaseContext(context.Background()); len(result) != 0 {
			t.Fatal(result)
		}
	}
}
