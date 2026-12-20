package process

import (
	"context"
	"log"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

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
		log.Printf("pluginrt/process: dropped evidence event: %v", err)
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

// emitTerminal records the single terminal stop/cancel/limit/terminate fact
// with the enforced limits and observed usage attached, so resource evidence is
// complete.
func (h *Host) emitTerminal(kind plugin.EventKind, detail map[string]any, usage plugin.ResourceUsage) {
	ev := plugin.Event{
		Kind:        kind,
		Service:     ControlService,
		SandboxTier: traceTier,
		Limits:      h.cfg.Limits,
		Usage:       usage,
		Detail:      detail,
	}
	_ = h.record(context.Background(), ev)
}
