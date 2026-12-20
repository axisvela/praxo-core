package wasm

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
	"github.com/tetratelabs/wazero/api"
)

// Invoke sends one typed request and awaits the response, bounded by the
// host's InvokeTimeout, the caller's context, and the configured concurrency
// limit.
func (h *Host) Invoke(ctx context.Context, service, method string, payload []byte) ([]byte, error) {
	if !h.active() {
		return nil, h.notActive(ctx, service, method)
	}

	// Start the invocation deadline before waiting for capacity so queue time
	// counts against InvokeTimeout instead of letting callers accumulate behind
	// a busy guest for a multiple of the configured bound.
	callCtx, cancel := context.WithTimeout(ctx, h.cfg.InvokeTimeout)
	defer cancel()
	// Propagate a host-level Stop cancellation into the guest call so the
	// runtime's CloseOnContextDone terminates the guest immediately instead of
	// letting it run until InvokeTimeout.
	stopHost := context.AfterFunc(h.hostCtx, cancel)
	defer stopHost()

	// Bound the number of simultaneous invocations. A cancelled caller — or a
	// host shutdown — waiting for capacity is released rather than parked.
	select {
	case h.sem <- struct{}{}:
		defer func() { <-h.sem }()
	case <-callCtx.Done():
		return nil, contextCallError(callCtx, h.cfg.PluginID, service, method)
	case <-h.hostCtx.Done():
		return nil, h.notActive(ctx, service, method)
	case <-h.exited:
		return nil, h.notActive(ctx, service, method)
	}

	if !h.active() {
		return nil, h.notActive(ctx, service, method)
	}

	cur := h.inflight.Add(1)
	defer h.inflight.Add(-1)
	for {
		peak := h.peakInflight.Load()
		if cur <= peak || h.peakInflight.CompareAndSwap(peak, cur) {
			break
		}
	}

	start := time.Now()
	resp, err := h.roundtrip(callCtx, service, method, payload)
	if err != nil {
		code := string(plugin.CodeInternal)
		if ce, ok := err.(*plugin.CallError); ok {
			code = string(ce.Code())
		}
		_ = h.emit(callCtx, plugin.EventFailure, service, method,
			"", map[string]interface{}{"code": code, "duration_ms": time.Since(start).Milliseconds()}, traceTier)
		return nil, err
	}
	_ = h.emit(callCtx, plugin.EventSuccess, service, method,
		"", map[string]interface{}{"duration_ms": time.Since(start).Milliseconds()}, traceTier)
	return resp.Payload, nil
}

// active reports whether the host can execute guest calls: it is started, not
// stopping, not terminal, and its module is present.
func (h *Host) active() bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.started && h.ready && !h.stopped && h.exitErr == nil && h.module != nil
}

func (h *Host) notActive(ctx context.Context, service, method string) error {
	err := plugin.NewCallError(plugin.CodeNotActive, h.cfg.PluginID, service, method, "host not active")
	_ = h.emit(ctx, plugin.EventFailure, service, method,
		"", map[string]interface{}{"code": string(plugin.CodeNotActive)}, traceTier)
	return err
}

// roundtrip performs one request/response exchange through guest memory.
func (h *Host) roundtrip(ctx context.Context, service, method string, payload []byte) (Response, error) {
	id := fmt.Sprintf("%s-%d", h.cfg.PluginID, h.seq.Add(1))
	req := Request{
		ID:       id,
		Version:  ProtocolVersion,
		PluginID: h.cfg.PluginID,
		Service:  service,
		Method:   method,
		Token:    h.token,
		Payload:  payload,
	}
	frame, err := json.Marshal(req)
	if err != nil {
		return Response{}, plugin.NewCallError(plugin.CodeInvalidRequest, h.cfg.PluginID, service, method, "marshal: "+err.Error())
	}
	frame = append(frame, '\n')
	if len(frame) > h.cfg.MaxFrame {
		return Response{}, plugin.NewCallError(plugin.CodeInvalidRequest, h.cfg.PluginID, service, method, "request frame exceeds MaxFrame")
	}

	ch := make(chan Response, 1)
	h.mu.Lock()
	if h.exitErr != nil {
		h.mu.Unlock()
		return Response{}, plugin.NewCallError(plugin.CodeNotActive, h.cfg.PluginID, service, method, "plugin not running")
	}
	h.pending[id] = ch
	h.mu.Unlock()
	defer h.unregister(id)

	// Acquire the single-writer lock. Acquisition is context-aware so a
	// grace-bounded Stop returns at its deadline even if a guest holds it.
	select {
	case h.writeCh <- struct{}{}:
	case <-ctx.Done():
		return Response{}, contextCallError(ctx, h.cfg.PluginID, service, method)
	case <-h.exited:
		return Response{}, plugin.NewCallError(plugin.CodeNotActive, h.cfg.PluginID, service, method, "plugin exited")
	}
	defer func() { <-h.writeCh }()

	// Deliberately exclude the "stopped" flag here: Stop itself sends the
	// shutdown frame after setting stopped, and must still reach the guest.
	h.mu.Lock()
	mod := h.module
	exitErr := h.exitErr
	h.mu.Unlock()
	if mod == nil || exitErr != nil {
		return Response{}, plugin.NewCallError(plugin.CodeNotActive, h.cfg.PluginID, service, method, "plugin not running")
	}

	werr := h.writeGuestFrame(ctx, mod, frame)
	if werr != nil {
		return Response{}, h.classifyGuestError(ctx, service, method, werr)
	}

	select {
	case resp := <-ch:
		if !resp.OK {
			return Response{}, resp.callError(h.cfg.PluginID, service, method)
		}
		return resp, nil
	case <-h.exited:
		return Response{}, plugin.NewCallError(plugin.CodeInternal, h.cfg.PluginID, service, method, "plugin exited")
	case <-ctx.Done():
		// The guest accepted the frame but produced no response before the
		// deadline. A missing response violates the ABI, so treat the guest as
		// terminal rather than re-admitting it for later calls.
		return Response{}, h.classifyGuestError(ctx, service, method, ctx.Err())
	}
}

// classifyGuestError converts a bridge failure into a typed error and, for
// deadline/cancellation/guest faults, records terminal evidence. A guest that
// is terminated by a context becomes terminal: no further invocations run.
func (h *Host) classifyGuestError(ctx context.Context, service, method string, werr error) error {
	switch {
	case errors.Is(ctx.Err(), context.DeadlineExceeded):
		h.terminate(ctx.Err(), "invoke_timeout")
		return plugin.NewCallError(plugin.CodeTimeout, h.cfg.PluginID, service, method, "invoke deadline exceeded")
	case errors.Is(ctx.Err(), context.Canceled):
		h.terminate(ctx.Err(), "invoke_canceled")
		return plugin.NewCallError(CodeCanceled, h.cfg.PluginID, service, method, "invoke canceled")
	default:
		h.terminate(werr, "guest_trap")
		return plugin.NewCallError(plugin.CodeInternal, h.cfg.PluginID, service, method, "bridge: "+werr.Error())
	}
}

// contextCallError maps a done context to a typed call error, mirroring the
// timeout classification for cancellation.
func contextCallError(ctx context.Context, pluginID, service, method string) error {
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return plugin.NewCallError(plugin.CodeTimeout, pluginID, service, method, "invoke deadline exceeded")
	}
	return plugin.NewCallError(CodeCanceled, pluginID, service, method, "invoke canceled")
}

// writeGuestFrame copies the request frame into guest memory and invokes the
// guest entrypoint under the caller's context so that a done context (or a
// runtime configured with CloseOnContextDone) terminates the guest.
func (h *Host) writeGuestFrame(ctx context.Context, mod api.Module, frame []byte) error {
	alloc := mod.ExportedFunction(guestAllocFn)
	entry := mod.ExportedFunction(guestRequestFn)
	mem := mod.Memory()
	ptr, err := alloc.Call(ctx, uint64(len(frame)))
	if err != nil {
		return fmt.Errorf("alloc(%d): %w", len(frame), err)
	}
	if len(ptr) < 1 {
		return fmt.Errorf("alloc(%d): guest returned no pointer", len(frame))
	}
	if !mem.Write(uint32(ptr[0]), frame) {
		return fmt.Errorf("memory write at %d failed", ptr[0])
	}
	if _, err := entry.Call(ctx, uint64(ptr[0]), uint64(len(frame))); err != nil {
		return fmt.Errorf("guest trap: %w", err)
	}
	return nil
}

// guestRespond is the host-imported reply channel invoked by the guest.
func (h *Host) guestRespond(ctx context.Context, m api.Module, stack []uint64) {
	if len(stack) < 2 {
		return
	}
	ptr, size := uint32(stack[0]), uint32(stack[1])
	if size == 0 || size > uint32(h.cfg.MaxFrame) {
		return
	}
	data, ok := m.Memory().Read(ptr, size)
	if !ok {
		return
	}
	var resp Response
	if json.Unmarshal(data, &resp) != nil {
		return
	}
	h.mu.Lock()
	ch, ok := h.pending[resp.ID]
	if ok {
		delete(h.pending, resp.ID)
	}
	h.mu.Unlock()
	if ok {
		ch <- resp
	}
}

// failPending terminates every outstanding call with an internal error.
func (h *Host) failPending(message string) {
	h.mu.Lock()
	orphans := h.pending
	h.pending = make(map[string]chan Response)
	h.mu.Unlock()
	for id, ch := range orphans {
		ch <- Response{ID: id, Version: ProtocolVersion, OK: false,
			Code: string(plugin.CodeInternal), Message: message}
	}
}

// unregister removes id from pending if the reply path has not delivered.
func (h *Host) unregister(id string) {
	h.mu.Lock()
	delete(h.pending, id)
	h.mu.Unlock()
}
