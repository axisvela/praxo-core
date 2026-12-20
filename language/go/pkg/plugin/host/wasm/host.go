// Package wasm implements the WASM Plugin Host of the Runtime Plugin Plane.
// It runs a runtime plugin as an isolated wazero WASM/WASI module and
// mediates typed invocations over JSON-Lines frames exchanged through the
// guest's linear memory.
//
// Guest ABI contract (fail-closed if unmet):
//
//	export memory            – linear memory shared with the host
//	export alloc(len i32) i32 – bump allocator returning a pointer
//	export prax_request(ptr, len i32) – processes one request frame; MUST
//	    deliver exactly one reply by calling the imported host function below
//	import env.prax_respond(ptr, len i32) – host-provided reply channel;
//	    payload is one JSON Response frame terminated by '\n' (optional)
package wasm

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
	"github.com/tetratelabs/wazero"
	"github.com/tetratelabs/wazero/api"
)

// Well-known host control channel.
const (
	ControlService = "host.control"
	MethodHealth   = "health"
	MethodShutdown = "shutdown"

	// Guest ABI symbols.
	guestAllocFn   = "alloc"
	guestRequestFn = "prax_request"
	hostRespondFn  = "prax_respond"
	hostModuleName = "env"

	// traceTier mirrors sandbox.Tier2 (WASM isolation) without importing the
	// sandbox package from a host implementation.
	traceTier = 2
)

// CodeCanceled classifies an invocation terminated by caller or host
// cancellation, keeping it distinct from a deadline (CodeTimeout).
const CodeCanceled plugin.CallErrorCode = "CANCELED"

// Host defaults and bounds.
const (
	DefaultStartTimeout  = 10 * time.Second
	DefaultInvokeTimeout = 30 * time.Second
	DefaultGracePeriod   = 5 * time.Second
	DefaultMaxFrame      = 8 << 20
	// DefaultMaxMemoryPages bounds guest linear memory at 16MiB (64KiB pages).
	DefaultMaxMemoryPages uint32 = 256
	// DefaultMaxConcurrency bounds simultaneous invocations. A single WASM
	// module is single-threaded, so the default serializes guest execution.
	DefaultMaxConcurrency = 1
)

// Config describes one WASM plugin to host.
type Config struct {
	// PluginID is the runtime plugin instance identity.
	PluginID string
	// Provider identifies the selected provider, carried on every event so
	// evidence names the authority behind an invocation (G2-9/G2-10).
	Provider plugin.ProviderIdentity
	// Sink receives structured telemetry; nil disables emission in
	// development. A production host must set Sink (see RequireEvidence).
	Sink plugin.TelemetrySink
	// RequireEvidence makes a nil Sink a construction error, so a production
	// host can never silently drop security evidence.
	RequireEvidence bool
	// OnEvidenceError is invoked whenever the durable sink rejects an event.
	// Terminal/containment evidence cannot fail the caller (the guest is
	// already gone), so this hook makes a dropped fact observable instead of
	// silently lost. In a RequireEvidence host with no hook, the failure is
	// logged.
	OnEvidenceError func(error)
	// ModuleBinary is the raw .wasm image.
	ModuleBinary []byte
	// Token overrides the channel token; empty generates a random one.
	Token string
	// StartTimeout bounds compile + instantiate + health handshake.
	StartTimeout time.Duration
	// InvokeTimeout is the default per-call bound.
	InvokeTimeout time.Duration
	// GracePeriod bounds graceful shutdown before Stop force-closes.
	GracePeriod time.Duration
	// MaxFrame bounds one wire frame in bytes.
	MaxFrame int
	// MaxMemoryPages bounds guest linear memory (64KiB pages). Zero applies
	// DefaultMaxMemoryPages.
	MaxMemoryPages uint32
	// MaxConcurrency bounds simultaneous invocations. Zero (or negative)
	// applies DefaultMaxConcurrency.
	MaxConcurrency int
}

func (c Config) withDefaults() Config {
	if c.StartTimeout <= 0 {
		c.StartTimeout = DefaultStartTimeout
	}
	if c.InvokeTimeout <= 0 {
		c.InvokeTimeout = DefaultInvokeTimeout
	}
	if c.GracePeriod <= 0 {
		c.GracePeriod = DefaultGracePeriod
	}
	if c.MaxFrame <= 0 {
		c.MaxFrame = DefaultMaxFrame
	}
	if c.MaxMemoryPages == 0 {
		c.MaxMemoryPages = DefaultMaxMemoryPages
	}
	if c.MaxConcurrency <= 0 {
		c.MaxConcurrency = DefaultMaxConcurrency
	}
	return c
}

// Host owns one WASM plugin instance and mediates invocations over the
// guest-memory frame bridge.
type Host struct {
	cfg   Config
	token string

	// runtime and module are guarded by mu; they are assigned during Start and
	// cleared by closeModule.
	runtime wazero.Runtime
	module  api.Module

	// writeCh is a capacity-1 lock serializing guest execution. It is
	// acquired through a context-aware select so a grace-bounded Stop can
	// return even while a CPU-bound guest holds it.
	writeCh chan struct{}

	mu          sync.Mutex
	pending     map[string]chan Response
	started     bool
	starting    bool
	startDone   chan struct{}
	startCancel context.CancelFunc
	ready       bool
	stopped     bool
	done        bool
	exitErr     error

	sem chan struct{}

	seq          atomic.Uint64
	inflight     atomic.Int64
	peakInflight atomic.Int64

	// hostCtx is cancelled by Stop to force-terminate any in-flight guest;
	// because the runtime sets CloseOnContextDone, cancelling it interrupts
	// the guest and releases writeCh.
	hostCtx    context.Context
	hostCancel context.CancelFunc

	// memoryEnforced records whether the caller explicitly configured a memory
	// bound (MaxMemoryPages > 0). A guest trap under an explicit bound is
	// attributed to that resource limit, because the guest ABI cannot
	// distinguish a memory-limit rejection from an arbitrary guest fault after
	// memory.grow returns -1 (the guest itself raises the trap).
	memoryEnforced bool

	exited chan struct{}
}

// New validates cfg and returns a host ready to Start.
func New(cfg Config) (*Host, error) {
	if cfg.PluginID == "" {
		return nil, errors.New("pluginrt/wasm: PluginID is required")
	}
	if len(cfg.ModuleBinary) == 0 {
		return nil, errors.New("pluginrt/wasm: ModuleBinary is required")
	}
	if cfg.RequireEvidence && cfg.Sink == nil {
		return nil, errors.New("pluginrt/wasm: evidence sink is required in production")
	}
	token := cfg.Token
	if token == "" {
		buf := make([]byte, 32)
		if _, err := rand.Read(buf); err != nil {
			return nil, fmt.Errorf("pluginrt/wasm: generate token: %w", err)
		}
		token = hex.EncodeToString(buf)
	}
	resolved := cfg.withDefaults()
	hostCtx, hostCancel := context.WithCancel(context.Background())
	return &Host{
		cfg:            resolved,
		token:          token,
		pending:        make(map[string]chan Response),
		sem:            make(chan struct{}, resolved.MaxConcurrency),
		writeCh:        make(chan struct{}, 1),
		hostCtx:        hostCtx,
		hostCancel:     hostCancel,
		memoryEnforced: cfg.MaxMemoryPages > 0,
		exited:         make(chan struct{}),
	}, nil
}

// Stop sends shutdown, waits up to GracePeriod for the guest to complete it,
// then force-closes the runtime. It returns as soon as shutdown completes — it
// does not deliberately burn the whole grace window — and at the grace
// deadline it cancels the host context so an uncooperative or CPU-bound guest
// is terminated rather than waited on. Idempotent.
func (h *Host) Stop(ctx context.Context) error {
	h.mu.Lock()
	if h.stopped {
		h.mu.Unlock()
		return nil
	}
	h.stopped = true
	starting := h.starting
	done := h.startDone
	cancelStart := h.startCancel
	h.mu.Unlock()
	if starting && done != nil {
		if cancelStart != nil {
			cancelStart()
		}
		<-done
	}
	h.mu.Lock()
	started := h.started
	ready := h.ready
	h.mu.Unlock()
	if !started {
		h.hostCancel()
		h.markExited(nil)
		return nil
	}
	if !ready {
		h.hostCancel()
		h.failPending("plugin stopped")
		h.closeModule(ctx)
		h.markExited(nil)
		return nil
	}

	graceCtx, cancel := context.WithTimeout(ctx, h.cfg.GracePeriod)
	defer cancel()

	// Cooperative shutdown attempt. write-lock acquisition is context-aware,
	// so this returns at the grace deadline even if a guest is busy.
	_, _ = h.roundtrip(graceCtx, ControlService, MethodShutdown, nil)

	// Force-terminate any guest still running (CloseOnContextDone).
	h.hostCancel()

	h.failPending("plugin stopped")
	h.closeModule(ctx)
	h.markExited(nil)

	_ = h.emit(ctx, plugin.EventStop, ControlService, MethodShutdown,
		"", map[string]interface{}{
			"exit_clean":      true,
			"grace_period_ms": h.cfg.GracePeriod.Milliseconds(),
		}, traceTier)
	return nil
}

func (h *Host) closeModule(ctx context.Context) {
	h.mu.Lock()
	mod := h.module
	rt := h.runtime
	h.module = nil
	h.runtime = nil
	h.mu.Unlock()
	if mod != nil {
		_ = mod.Close(ctx)
	}
	if rt != nil {
		_ = rt.Close(ctx)
	}
}

// markExited records terminal state exactly once and releases waiters by
// closing the stable Exited channel. A later non-nil error is retained if the
// first termination carried none.
func (h *Host) markExited(err error) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.done {
		if h.exitErr == nil && err != nil {
			h.exitErr = err
		}
		return false
	}
	h.done = true
	h.exitErr = err
	close(h.exited)
	return true
}

// Exited returns a channel closed when the host reaches terminal state. The
// channel is stable across calls and never nil.
func (h *Host) Exited() <-chan struct{} {
	return h.exited
}

// ExitError reports how the plugin terminated, or nil while active.
func (h *Host) ExitError() error {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.exitErr
}

// Healthy is the live health probe the production assembly gates activation on.
// It returns nil only while the host is active AND the guest answers a health
// round-trip; a terminal host or a guest that fails to respond is unhealthy, so
// an assembly can never activate (or keep ACTIVE) a dead/unresponsive guest.
// Start already performs the initial handshake; Healthy re-verifies liveness at
// the assembly's activation gate and can be polled for ongoing health.
func (h *Host) Healthy(ctx context.Context) error {
	if !h.active() {
		if err := h.ExitError(); err != nil {
			return fmt.Errorf("pluginrt/wasm: unhealthy: host exited: %w", err)
		}
		return errors.New("pluginrt/wasm: unhealthy: host not active")
	}
	if _, err := h.roundtrip(ctx, ControlService, MethodHealth, nil); err != nil {
		return fmt.Errorf("pluginrt/wasm: unhealthy: %w", err)
	}
	return nil
}
