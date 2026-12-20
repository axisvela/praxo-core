package process

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

// Invoke sends one typed request and awaits the response, bounded by the
// host's InvokeTimeout and the caller's context. A deadline or cancellation is
// terminal: the child is terminated and reaped, and sibling calls fail.
// Failures are typed plugin.CallError values.
func (h *Host) Invoke(ctx context.Context, service, method string, payload []byte) ([]byte, error) {
	if !h.active() {
		err := plugin.NewCallError(plugin.CodeNotActive, h.cfg.PluginID, service, method, "host not active")
		_ = h.emit(ctx, plugin.EventFailure, service, method,
			"", map[string]interface{}{"code": string(plugin.CodeNotActive)}, traceTier)
		return nil, err
	}

	start := time.Now()
	callCtx, cancel := context.WithTimeout(ctx, h.cfg.InvokeTimeout)
	defer cancel()
	resp, err := h.roundtrip(callCtx, service, method, payload)
	if err != nil {
		if errors.Is(err, errInvokeNotSent) {
			callErr := h.contextError(ctx, service, method)
			code := string(plugin.CodeInternal)
			var ce *plugin.CallError
			if errors.As(callErr, &ce) {
				code = string(ce.Code())
			}
			_ = h.emit(callCtx, plugin.EventFailure, service, method,
				"", map[string]interface{}{"code": code}, traceTier)
			return nil, callErr
		}
		code := string(plugin.CodeInternal)
		var ce *plugin.CallError
		if errors.As(err, &ce) {
			code = string(ce.Code())
			switch ce.Code() {
			case plugin.CodeTimeout:
				h.forceTerminate("invoke_timeout")
			case CodeCanceled:
				h.forceTerminate("invoke_canceled")
			}
		}
		_ = h.emit(callCtx, plugin.EventFailure, service, method,
			"", map[string]interface{}{"code": code, "duration_ms": time.Since(start).Milliseconds()}, traceTier)
		return nil, err
	}
	_ = h.emit(callCtx, plugin.EventSuccess, service, method,
		"", map[string]interface{}{"duration_ms": time.Since(start).Milliseconds()}, traceTier)
	return resp.Payload, nil
}

// roundtrip performs one request/response exchange without lifecycle gating.
// A done context yields a typed CallError but does not itself terminate the
// child; callers decide whether the failure is terminal.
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
	if h.exitErr != nil || h.transportFailed {
		h.mu.Unlock()
		return Response{}, plugin.NewCallError(plugin.CodeNotActive, h.cfg.PluginID, service, method, "plugin process not running")
	}
	h.pending[id] = ch
	h.mu.Unlock()
	defer h.unregister(id)

	if err := ctx.Err(); err != nil {
		return Response{}, errInvokeNotSent
	}
	out := outbound{frame: frame, err: make(chan error, 1), ctx: ctx}
	select {
	case h.writeCh <- out:
	case <-h.exited:
		return Response{}, plugin.NewCallError(plugin.CodeNotActive, h.cfg.PluginID, service, method, "plugin process not running")
	case <-ctx.Done():
		return Response{}, errInvokeNotSent
	}

	select {
	case werr := <-out.err:
		if werr != nil {
			if errors.Is(werr, errInvokeNotSent) {
				return Response{}, errInvokeNotSent
			}
			return Response{}, plugin.NewCallError(plugin.CodeInternal, h.cfg.PluginID, service, method, "write: "+werr.Error())
		}
	case <-h.exited:
		return Response{}, plugin.NewCallError(plugin.CodeInternal, h.cfg.PluginID, service, method, "plugin process exited")
	case <-ctx.Done():
		return Response{}, h.contextError(ctx, service, method)
	}

	select {
	case resp := <-ch:
		if !resp.OK {
			return Response{}, resp.callError(h.cfg.PluginID, service, method)
		}
		return resp, nil
	case <-h.exited:
		return Response{}, plugin.NewCallError(plugin.CodeInternal, h.cfg.PluginID, service, method, "plugin process exited")
	case <-ctx.Done():
		return Response{}, h.contextError(ctx, service, method)
	}
}

func (h *Host) contextError(ctx context.Context, service, method string) error {
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return plugin.NewCallError(plugin.CodeTimeout, h.cfg.PluginID, service, method, "invoke deadline exceeded")
	}
	return plugin.NewCallError(CodeCanceled, h.cfg.PluginID, service, method, "invoke canceled")
}
