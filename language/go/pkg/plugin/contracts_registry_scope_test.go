package plugin

import (
	"context"
	"errors"
	"reflect"
	"strings"
	"testing"
)

func TestCallError(t *testing.T) {
	ce := NewCallError(CodeNotActive, "p", "s", "m", "boom")
	if ce.Code() != CodeNotActive {
		t.Fatalf("Code = %s", ce.Code())
	}
	if !errors.Is(ce, ErrNotActive) {
		t.Fatal("CodeNotActive CallError should match ErrNotActive")
	}
	if errors.Is(NewCallError(CodeInternal, "p", "s", "m", "x"), ErrNotActive) {
		t.Fatal("CodeInternal CallError must not match ErrNotActive")
	}
	var nilErr *CallError
	if nilErr.Is(ErrNotActive) {
		t.Fatal("nil CallError must not match")
	}
	if msg := ce.Error(); !strings.Contains(msg, "NOT_ACTIVE") || !strings.Contains(msg, "boom") {
		t.Fatalf("Error() = %q", msg)
	}
}

func TestInvokeFuncInvoke(t *testing.T) {
	var f InvokeFunc = func(ctx context.Context, pluginID, service, method string, payload []byte) ([]byte, error) {
		return []byte(pluginID + service + method), nil
	}
	out, err := f.Invoke(context.Background(), "p", "s", "m", nil)
	if err != nil || string(out) != "psm" {
		t.Fatalf("out = %q, err = %v", out, err)
	}
}

func TestResourceLimitsIsZero(t *testing.T) {
	if !(ResourceLimits{}).IsZero() {
		t.Fatal("empty limits should be zero")
	}
	if (ResourceLimits{MemoryMB: 1}).IsZero() || (ResourceLimits{CPUSeconds: 1}).IsZero() || (ResourceLimits{MaxProcesses: 1}).IsZero() {
		t.Fatal("bounded limits should not be zero")
	}
}

func TestServiceRefStringAndRequirementFor(t *testing.T) {
	if got := (ServiceRef{Service: "tool.provider", Version: "v1"}).String(); got != "tool.provider.v1" {
		t.Fatalf("String() = %q", got)
	}
	if _, ok := requirementFor(Kind("unknown.kind")); ok {
		t.Fatal("unknown kind should not be a requirement")
	}
	req, ok := requirementFor(KindToolProvider)
	if !ok || !req.policy || !req.trace || !req.sandbox {
		t.Fatalf("tool provider requirement = %+v, ok=%v", req, ok)
	}
	req, ok = requirementFor(KindPolicyProvider)
	if !ok || req.policy || req.sandbox || !req.trace {
		t.Fatalf("policy provider requirement = %+v, ok=%v", req, ok)
	}
}

func noopMiddleware(label string, order *[]string) Middleware {
	return func(next AdapterInvoke) AdapterInvoke {
		return func(ctx context.Context, payload []byte) ([]byte, error) {
			*order = append(*order, label)
			return next(ctx, payload)
		}
	}
}

func testAdapter() Adapter {
	return Adapter{
		Contract: ServiceRef{Service: "tool.provider", Version: "v1"},
		Name:     "test",
		Provider: ProviderIdentity{ID: "acme", Kind: string(KindToolProvider), Version: "1.0"},
		Invoke:   func(context.Context, []byte) ([]byte, error) { return nil, nil },
	}
}

func fullGuards(order *[]string) GuardSet {
	return GuardSet{
		Policy:  noopMiddleware("policy", order),
		Trace:   noopMiddleware("trace", order),
		Network: noopMiddleware("network", order),
		Sandbox: noopMiddleware("sandbox", order),
	}
}

func TestAdapterRegistryRegisterGuardOrderAndBind(t *testing.T) {
	r := NewAdapterRegistry()
	order := []string{}
	a := testAdapter()
	a.Invoke = func(ctx context.Context, p []byte) ([]byte, error) {
		order = append(order, "base")
		return p, nil
	}
	if err := r.Register(a, fullGuards(&order)); err != nil {
		t.Fatalf("Register: %v", err)
	}
	bound, ok := r.Bind("tool.provider", "v1")
	if !ok {
		t.Fatal("Bind found no adapter")
	}
	if _, err := bound.Invoke(context.Background(), nil); err != nil {
		t.Fatalf("Invoke: %v", err)
	}
	want := []string{"policy", "trace", "network", "sandbox", "base"}
	if !reflect.DeepEqual(order, want) {
		t.Fatalf("guard order = %v, want %v", order, want)
	}
	if _, ok := r.Bind("tool.provider", "v2"); ok {
		t.Fatal("Bind should not resolve versions")
	}
}

func TestAdapterRegistryRegisterRejections(t *testing.T) {
	r := NewAdapterRegistry()
	base := testAdapter()
	cases := []struct {
		name    string
		adapter Adapter
		guards  GuardSet
	}{
		{"unknown-contract", Adapter{Contract: ServiceRef{Service: "unknown", Version: "v1"}, Provider: base.Provider, Invoke: base.Invoke}, GuardSet{}},
		{"noncanonical", Adapter{Contract: ServiceRef{Service: "tool.provider", Version: "v2"}, Provider: base.Provider, Invoke: base.Invoke}, GuardSet{}},
		{"empty-provider", Adapter{Contract: base.Contract, Provider: ProviderIdentity{}, Invoke: base.Invoke}, GuardSet{}},
		{"kind-mismatch", Adapter{Contract: base.Contract, Provider: ProviderIdentity{ID: "a", Kind: "other", Version: "1"}, Invoke: base.Invoke}, GuardSet{}},
		{"missing-guards", base, GuardSet{}},
		{"nil-invoke", Adapter{Contract: base.Contract, Provider: base.Provider, Invoke: nil}, GuardSet{}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if err := r.Register(tc.adapter, tc.guards); err == nil {
				t.Fatal("Register accepted invalid adapter")
			}
		})
	}
	// duplicate binding after a successful register.
	if err := r.Register(base, GuardSet{Policy: noopMiddleware("p", &[]string{}), Trace: noopMiddleware("t", &[]string{}), Sandbox: noopMiddleware("s", &[]string{})}); err != nil {
		t.Fatalf("initial Register: %v", err)
	}
	if err := r.Register(base, GuardSet{Policy: noopMiddleware("p", &[]string{}), Trace: noopMiddleware("t", &[]string{}), Sandbox: noopMiddleware("s", &[]string{})}); err == nil {
		t.Fatal("duplicate Register accepted")
	}
}

func TestAdapterRegistryListAndUnregister(t *testing.T) {
	r := NewAdapterRegistry()
	order := []string{}
	if err := r.Register(testAdapter(), fullGuards(&order)); err != nil {
		t.Fatal(err)
	}
	list := r.List()
	if len(list) != 1 || list[0].String() != "tool.provider.v1" {
		t.Fatalf("List() = %v", list)
	}
	if len(r.List("other")) != 0 {
		t.Fatal("filtered List should be empty")
	}
	if !r.Unregister("tool.provider", "v1") {
		t.Fatal("Unregister should report present binding")
	}
	if r.Unregister("tool.provider", "v1") {
		t.Fatal("second Unregister should report absent binding")
	}
	if len(r.List()) != 0 {
		t.Fatal("List after unregister should be empty")
	}
}

func TestScopeDisposeLIFOAndIdempotent(t *testing.T) {
	s := NewScope("p1")
	if s.PluginID() != "p1" {
		t.Fatalf("PluginID = %q", s.PluginID())
	}
	var order []string
	for _, name := range []string{"a", "b", "c"} {
		n := name
		s.Add(func() { order = append(order, n) })
	}
	if err := s.Dispose(); err != nil {
		t.Fatalf("Dispose: %v", err)
	}
	if !reflect.DeepEqual(order, []string{"c", "b", "a"}) {
		t.Fatalf("dispose order = %v, want [c b a]", order)
	}
	if !s.Disposed() {
		t.Fatal("Disposed = false after Dispose")
	}
	if err := s.Dispose(); err != nil {
		t.Fatalf("second Dispose: %v", err)
	}
	called := false
	s.Add(func() { called = true })
	if !called {
		t.Fatal("Add after dispose should invoke immediately")
	}
}

func TestScopeDisposePanicContained(t *testing.T) {
	s := NewScope("p")
	s.Add(func() { panic("boom") })
	ran := false
	s.Add(func() { ran = true })
	if err := s.Dispose(); err == nil {
		t.Fatal("Dispose should surface the panic")
	}
	if !ran {
		t.Fatal("remaining disposer did not run after a panic")
	}
}

func TestAcceptsNewInvocations(t *testing.T) {
	if !AcceptsNewInvocations(StateActive) {
		t.Fatal("ACTIVE should accept new invocations")
	}
	if AcceptsNewInvocations(StateDraining) || AcceptsNewInvocations(StateStopped) {
		t.Fatal("non-ACTIVE states must not accept new invocations")
	}
}

func TestLifecycleRevoke(t *testing.T) {
	l := NewLifecycle()
	for _, s := range []State{StateValidated, StateLoaded, StateActive} {
		if err := l.Transit(s); err != nil {
			t.Fatalf("Transit(%s): %v", s, err)
		}
	}
	if err := l.Revoke(context.Background()); err != nil {
		t.Fatalf("Revoke: %v", err)
	}
	if l.State() != StateUnloaded {
		t.Fatalf("state = %s, want UNLOADED", l.State())
	}
	if err := l.Revoke(context.Background()); err != nil {
		t.Fatalf("second Revoke: %v", err)
	}
}
