package wasm

import (
	"context"
	"log"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

// terminate records terminal state exactly once and emits containment evidence.
// A caller/host cancellation is a distinct EventCanceled. A guest trap under an
// explicitly configured memory bound is attributed to EventResourceLimit (with
// the enforced limit and observed usage attached); every other forced
// termination is EventTerminated.
func (h *Host) terminate(err error, reason string) {
	if !h.markExited(err) {
		return
	}
	outcome := map[string]any{"reason": reason}
	if err != nil {
		outcome["error"] = err.Error()
	}
	ev := plugin.Event{
		Kind:        plugin.EventTerminated,
		Service:     ControlService,
		SandboxTier: traceTier,
		Detail:      outcome,
	}
	switch {
	case reason == "invoke_canceled":
		ev.Kind = plugin.EventCanceled
	case reason == "guest_trap" && h.memoryEnforced:
		ev.Kind = plugin.EventResourceLimit
		ev.Limits = h.memoryLimits()
		ev.Usage = h.memoryUsage()
		outcome["limit"] = "memory"
		outcome["max_memory_pages"] = h.cfg.MaxMemoryPages
	}
	_ = h.record(context.Background(), ev)
}

// memoryLimits expresses the configured page bound as a ResourceLimits fact.
func (h *Host) memoryLimits() plugin.ResourceLimits {
	bytes := uint64(h.cfg.MaxMemoryPages) * 64 * 1024
	return plugin.ResourceLimits{MemoryMB: int((bytes + (1 << 20) - 1) >> 20)}
}

// memoryUsage reports the guest's linear-memory footprint at termination.
func (h *Host) memoryUsage() plugin.ResourceUsage {
	h.mu.Lock()
	mod := h.module
	h.mu.Unlock()
	if mod == nil || mod.Memory() == nil {
		return plugin.ResourceUsage{}
	}
	bytes := uint64(mod.Memory().Size())
	return plugin.ResourceUsage{PeakMemoryMB: int((bytes + (1 << 20) - 1) >> 20)}
}

// record stamps the host identity onto ev and writes it to the sink. A rejected
// event is surfaced through OnEvidenceError (logged in a RequireEvidence host
// with no hook) so terminal evidence is never silently lost; the error is still
// returned so a denial caller can fail closed.
func (h *Host) record(ctx context.Context, ev plugin.Event) error {
	if h.cfg.Sink == nil {
		return nil
	}
	if ev.PluginID == "" {
		ev.PluginID = h.cfg.PluginID
	}
	if ev.Provider.ID == "" {
		ev.Provider = h.cfg.Provider
	}
	if err := h.cfg.Sink.RecordPluginEvent(ctx, ev); err != nil {
		h.reportEvidenceError(err)
		return err
	}
	return nil
}

// reportEvidenceError makes a dropped evidence fact observable.
func (h *Host) reportEvidenceError(err error) {
	if h.cfg.OnEvidenceError != nil {
		h.cfg.OnEvidenceError(err)
		return
	}
	if h.cfg.RequireEvidence {
		log.Printf("pluginrt/wasm: dropped evidence event: %v", err)
	}
}

// emit builds a structured event from the positional host call sites and
// records it. The error is returned so a caller recording a security-relevant
// fact can fail closed; lifecycle call sites without a stronger error path
// discard it (the hook still surfaces it).
func (h *Host) emit(ctx context.Context, kind plugin.EventKind, service, method, requestID string, detail map[string]any, sandboxTier int) error {
	ev := plugin.Event{
		Kind:        kind,
		Service:     service,
		Method:      method,
		RequestID:   requestID,
		SandboxTier: sandboxTier,
		Detail:      detail,
	}
	if c, ok := detail["code"].(string); ok {
		ev.Code = c
	}
	return h.record(ctx, ev)
}
