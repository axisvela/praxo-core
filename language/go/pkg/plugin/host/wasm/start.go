package wasm

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
	"github.com/tetratelabs/wazero"
	"github.com/tetratelabs/wazero/api"
)

// Start instantiates the module, verifies the guest ABI, and completes the
// health handshake. Compilation, instantiation and the handshake are all
// bounded by StartTimeout, and the runtime is configured to enforce the
// memory limit and to terminate guest calls when a context is done.
func (h *Host) Start(ctx context.Context) error {
	h.mu.Lock()
	if h.started {
		h.mu.Unlock()
		return errors.New("pluginrt/wasm: host already started")
	}
	if h.starting {
		h.mu.Unlock()
		return errors.New("pluginrt/wasm: host is already starting")
	}
	if h.stopped {
		h.mu.Unlock()
		return errors.New("pluginrt/wasm: host is stopped")
	}
	h.starting = true
	h.startDone = make(chan struct{})
	done := h.startDone
	h.mu.Unlock()
	defer func() {
		h.mu.Lock()
		h.starting = false
		h.startDone = nil
		h.mu.Unlock()
		close(done)
	}()

	startCtx, cancel := context.WithTimeout(ctx, h.cfg.StartTimeout)
	defer cancel()
	h.mu.Lock()
	if h.stopped {
		h.mu.Unlock()
		return errors.New("pluginrt/wasm: stopped during start")
	}
	h.startCancel = cancel
	h.mu.Unlock()
	defer func() {
		h.mu.Lock()
		h.startCancel = nil
		h.mu.Unlock()
	}()

	rt := wazero.NewRuntimeWithConfig(ctx,
		wazero.NewRuntimeConfig().
			WithMemoryLimitPages(h.cfg.MaxMemoryPages).
			WithCloseOnContextDone(true))
	h.mu.Lock()
	if h.stopped {
		h.mu.Unlock()
		_ = rt.Close(ctx)
		return errors.New("pluginrt/wasm: stopped during start")
	}
	h.runtime = rt
	h.started = true
	h.mu.Unlock()

	// Host-provided reply channel; the guest calls back into it.
	_, err := rt.NewHostModuleBuilder(hostModuleName).
		NewFunctionBuilder().
		WithGoModuleFunction(api.GoModuleFunc(h.guestRespond),
			[]api.ValueType{api.ValueTypeI32, api.ValueTypeI32}, nil).
		Export(hostRespondFn).
		Instantiate(startCtx)
	if err != nil {
		h.failStart(err, "start_failed")
		return fmt.Errorf("pluginrt/wasm: host module: %w", err)
	}

	mod, err := rt.InstantiateWithConfig(startCtx, h.cfg.ModuleBinary,
		wazero.NewModuleConfig().WithName(h.cfg.PluginID))
	if err != nil {
		h.failStart(err, "start_failed")
		return fmt.Errorf("pluginrt/wasm: instantiate: %w", err)
	}
	h.mu.Lock()
	stopped := h.stopped
	if !stopped {
		h.module = mod
	}
	h.mu.Unlock()
	if stopped || startCtx.Err() != nil {
		err := errors.New("pluginrt/wasm: stopped during start")
		if startCtx.Err() != nil {
			err = startCtx.Err()
		}
		h.failStart(err, "start_canceled")
		return err
	}

	// Fail closed if the guest does not implement the frame bridge with the
	// exact ABI. Checking only for exported names is insufficient: a function
	// with the right name but an incompatible signature would let the host
	// index an empty result slice and panic instead of returning an error.
	if abiErr := validateGuestABI(mod); abiErr != nil {
		h.failStart(abiErr, "abi_mismatch")
		return abiErr
	}

	_ = h.emit(ctx, plugin.EventStart, ControlService, MethodHealth,
		"", nil, traceTier)

	if _, err := h.roundtrip(startCtx, ControlService, MethodHealth, nil); err != nil {
		reason := "start_failed"
		if errors.Is(startCtx.Err(), context.DeadlineExceeded) {
			reason = "start_timeout"
		}
		h.failStart(err, reason)
		return fmt.Errorf("pluginrt/wasm: health handshake: %w", err)
	}
	h.mu.Lock()
	if h.stopped {
		h.mu.Unlock()
		err := errors.New("pluginrt/wasm: stopped during start")
		h.failStart(err, "start_canceled")
		return err
	}
	h.ready = true
	h.mu.Unlock()
	return nil
}

// validateGuestABI requires the guest to export memory, alloc and prax_request
// with the exact signatures declared by the package ABI.
func validateGuestABI(mod api.Module) error {
	alloc := mod.ExportedFunction(guestAllocFn)
	entry := mod.ExportedFunction(guestRequestFn)
	if alloc == nil || entry == nil || mod.Memory() == nil {
		return fmt.Errorf("pluginrt/wasm: guest must export %s, %s and memory", guestAllocFn, guestRequestFn)
	}
	if err := requireSignature(alloc, guestAllocFn,
		[]api.ValueType{api.ValueTypeI32}, []api.ValueType{api.ValueTypeI32}); err != nil {
		return err
	}
	return requireSignature(entry, guestRequestFn,
		[]api.ValueType{api.ValueTypeI32, api.ValueTypeI32}, nil)
}

func requireSignature(fn api.Function, name string, wantParams, wantResults []api.ValueType) error {
	def := fn.Definition()
	if !equalValueTypes(def.ParamTypes(), wantParams) || !equalValueTypes(def.ResultTypes(), wantResults) {
		return fmt.Errorf("pluginrt/wasm: guest export %q has signature (%s)->(%s), want (%s)->(%s)",
			name, typeList(def.ParamTypes()), typeList(def.ResultTypes()),
			typeList(wantParams), typeList(wantResults))
	}
	return nil
}

func equalValueTypes(got, want []api.ValueType) bool {
	if len(got) != len(want) {
		return false
	}
	for i := range got {
		if got[i] != want[i] {
			return false
		}
	}
	return true
}

func typeList(types []api.ValueType) string {
	parts := make([]string, len(types))
	for i, t := range types {
		switch t {
		case api.ValueTypeI32:
			parts[i] = "i32"
		case api.ValueTypeI64:
			parts[i] = "i64"
		case api.ValueTypeF32:
			parts[i] = "f32"
		case api.ValueTypeF64:
			parts[i] = "f64"
		default:
			parts[i] = fmt.Sprintf("0x%x", byte(t))
		}
	}
	return strings.Join(parts, ",")
}

// failStart force-closes a partially started host and records terminal
// evidence. markExited is idempotent; the crash event is always emitted so a
// start/health deadline is observable even if the call path already recorded
// its own termination reason.
func (h *Host) failStart(err error, reason string) {
	h.markExited(err)
	if err != nil {
		_ = h.emit(context.Background(), plugin.EventTerminated, ControlService, MethodHealth,
			"", map[string]any{"reason": reason, "error": err.Error()}, traceTier)
	}
	h.closeModule(context.Background())
}
