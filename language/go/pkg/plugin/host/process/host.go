// Package process implements the Process Plugin Host of the Runtime Plugin
// Plane: it runs a runtime plugin as a child process and mediates typed
// invocations over a local authenticated JSON-Lines channel on the child's
// stdio. The channel is authenticated by a per-process random token
// provisioned to the child via environment, never argv.
//
// The host enforces process containment and resource limits through the
// platform supervisor (a Windows Job Object or POSIX per-process rlimits),
// bounds invocations by the caller context and the configured InvokeTimeout,
// and guarantees cancellation: a canceled or timed-out invocation terminates
// the child process, reaps it, fails sibling calls, and emits terminal
// evidence. The package is stdlib-only apart from the platform supervisor.
//
// Containment guarantees are platform-specific and intentional:
//
//   - Windows (RequireLimits): the child is created suspended and assigned to
//     a kill-on-close Job Object before it runs, so it cannot spawn an
//     unaccounted descendant in the post-spawn window. Assignment or resume
//     failure is a start error.
//   - Linux (RequireLimits): a trusted POSIX shell applies the configured
//     rlimits before exec, so the child and its early descendants inherit them
//     before running untrusted code. The process group (Setpgid) is still only
//     advisory: RLIMIT_NPROC counts processes of the real UID system-wide, and
//     a child that calls setsid(2) leaves the process group. A host that cannot
//     find a POSIX shell fails closed. Linux therefore does not provide the same
//     hard per-tree containment guarantee as the Windows Job Object; see
//     launcher_linux.go and limits_linux.go.
//   - Other platforms: no supervisor; a RequireLimits host fails to start.
package process

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"sync"
	"sync/atomic"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

// Well-known host control channel. The plugin must answer health during
// Start, abandon in-flight work on cancel, and exit cleanly after shutdown.
const (
	ControlService = "host.control"
	MethodHealth   = "health"
	MethodShutdown = "shutdown"
	// MethodCancel asks a plugin to abandon an in-flight invocation. It is best
	// effort: an uncooperative plugin is force-terminated after CancelGrace.
	MethodCancel = "cancel"
)

// CodeCanceled classifies an invocation terminated by caller cancellation,
// keeping it distinct from a deadline (plugin.CodeTimeout). It mirrors the
// WASM host's typed cancellation.
const CodeCanceled plugin.CallErrorCode = "CANCELED"

// tokenEnvVar carries the per-process channel token to the child.
const tokenEnvVar = "PRAXOVELA_PLUGIN_TOKEN"

// Host defaults and bounds.
const (
	DefaultStartTimeout  = 10 * time.Second
	DefaultInvokeTimeout = 30 * time.Second
	DefaultGracePeriod   = 5 * time.Second
	// DefaultCancelGrace bounds the cooperative window between a cancel frame
	// and forced termination of an uncooperative child.
	DefaultCancelGrace = 250 * time.Millisecond
	// DefaultMaxFrame bounds one wire frame (request or response line).
	DefaultMaxFrame = 8 << 20
	// maxStderrCapture bounds captured child stderr for diagnostics.
	maxStderrCapture = 16 << 10
	// forceReapTimeout bounds how long forceTerminate waits for a killed child
	// to be reaped before returning.
	forceReapTimeout = 5 * time.Second
)

// traceTier mirrors sandbox.Tier1 (process isolation) without importing the
// sandbox package from a host implementation.
const traceTier = 1

// ErrLimitsUnsupported reports that the platform has no resource-limit
// supervisor. A RequireLimits host fails to start rather than running
// unconstrained.
var ErrLimitsUnsupported = errors.New("pluginrt/process: resource limits unsupported on this platform")

// ContainmentLevel describes the strength of the platform's plugin isolation
// boundary.
type ContainmentLevel string

const (
	// ContainmentJobObject is a hard per-process-tree boundary (Windows Job
	// Object): descendants cannot escape the containment unit.
	ContainmentJobObject ContainmentLevel = "job-object"
	// ContainmentRlimits is per-process resource limiting without a hard
	// per-tree boundary (Linux rlimits): descendants can escape the process
	// group and RLIMIT_NPROC is UID-wide.
	ContainmentRlimits ContainmentLevel = "rlimits"
	// ContainmentNone means no resource-limit supervisor is available.
	ContainmentNone ContainmentLevel = "none"
)

var errHostTerminating = errors.New("pluginrt/process: host terminating")

var errInvokeNotSent = errors.New("pluginrt/process: invocation canceled before send")

// resourceHandle is the platform supervisor bound to one plugin process. Its
// Usage must be read before Close; Close releases the containment and (on
// Windows) kills any surviving descendant.
type resourceHandle interface {
	Close() error
	Usage() (plugin.ResourceUsage, error)
}

// NetworkPolicy is a product-owned seam for egress enforcement. The process
// host does not enforce network access; a production host must bind a policy
// when the plugin declares network permissions and RequireNetwork is set.
type NetworkPolicy interface {
	Authorize(ctx context.Context, permissions []plugin.NetworkPermission) error
}

// Config describes one process plugin to host.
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
	// Terminal/containment evidence cannot fail the caller (the child is
	// already gone), so this hook makes a dropped fact observable instead of
	// silently lost. In a RequireEvidence host with no hook, the failure is
	// logged.
	OnEvidenceError func(error)
	// Path is the plugin executable; Args and Dir are child argv/cwd.
	Path string
	Args []string
	Dir  string
	// Env is the complete child environment base; nil or empty starts with no
	// parent variables. The channel token is always appended by the host.
	Env []string
	// Token overrides the channel token; empty generates a random one.
	Token string
	// TokenEnvVar overrides the environment variable that carries the channel
	// token to the child. Empty applies the v1 default.
	TokenEnvVar string
	// StartTimeout bounds spawn + health handshake.
	StartTimeout time.Duration
	// InvokeTimeout is the default per-call bound when the caller's context
	// has no earlier deadline.
	InvokeTimeout time.Duration
	// GracePeriod bounds graceful shutdown before Stop escalates to Kill.
	GracePeriod time.Duration
	// CancelGrace bounds the cooperative window between a cancel frame and
	// forced termination. Zero applies DefaultCancelGrace.
	CancelGrace time.Duration
	// MaxFrame bounds one wire frame in bytes.
	MaxFrame int
	// Limits bounds the plugin process's resource consumption. On Windows the
	// limits are applied to a kill-on-close Job Object; on Linux as
	// per-process rlimits.
	Limits plugin.ResourceLimits
	// RequireLimits, when true, makes failure to install the platform
	// supervisor a Start error. It must be true in production so limits can
	// never silently degrade to a no-op.
	RequireLimits bool

	// NetworkPermissions is the plugin's declared egress grant set from its
	// manifest. NetworkPolicy is the product's egress enforcer. When
	// NetworkPermissions is non-empty and RequireNetwork is true, NetworkPolicy
	// must be non-nil or New fails closed.
	NetworkPermissions []plugin.NetworkPermission
	NetworkPolicy      NetworkPolicy
	RequireNetwork     bool

	// limitInstaller, when non-nil, replaces the platform limit installer for
	// this host only. It is a test seam for injecting assignment outcomes;
	// nil uses the platform implementation. Keeping it per-Config (rather than
	// a package global) makes hosts independent and race-free under parallel
	// tests.
	limitInstaller func(pid int, limits plugin.ResourceLimits) (resourceHandle, error)

	// resumeInstaller, when non-nil, replaces the resume step that releases a
	// suspended child after containment is installed. It is a test seam for
	// deterministically asserting the assign-before-resume ordering; nil uses
	// the platform implementation.
	resumeInstaller func(pid int) error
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
	if c.CancelGrace <= 0 {
		c.CancelGrace = DefaultCancelGrace
	}
	if c.MaxFrame <= 0 {
		c.MaxFrame = DefaultMaxFrame
	}
	return c
}

type outbound struct {
	frame []byte
	err   chan error
	ctx   context.Context
	force bool
}

// Host owns one plugin child process and its authenticated RPC channel.
type Host struct {
	cfg   Config
	token string

	cmd    *exec.Cmd
	stdin  io.WriteCloser
	stderr *boundedBuffer

	resMu     sync.Mutex
	resources resourceHandle
	resOnce   sync.Once

	writeCh chan outbound

	termOnce   sync.Once
	termReason string

	mu              sync.Mutex
	pending         map[string]chan Response
	started         bool
	starting        bool
	startDone       chan struct{}
	stopped         bool
	terminating     bool
	done            bool
	transportFailed bool
	exitErr         error

	seq    atomic.Uint64
	exited chan struct{}
	wg     sync.WaitGroup
}

// New validates cfg and returns a host ready to Start.
func New(cfg Config) (*Host, error) {
	if cfg.PluginID == "" {
		return nil, errors.New("pluginrt/process: PluginID is required")
	}
	if cfg.Path == "" {
		return nil, errors.New("pluginrt/process: Path is required")
	}
	if cfg.RequireEvidence && cfg.Sink == nil {
		return nil, errors.New("pluginrt/process: evidence sink is required in production")
	}
	if cfg.RequireNetwork && len(cfg.NetworkPermissions) > 0 && cfg.NetworkPolicy == nil {
		return nil, errors.New("pluginrt/process: network permissions declared but no network policy bound")
	}
	token := cfg.Token
	if token == "" {
		buf := make([]byte, 32)
		if _, err := rand.Read(buf); err != nil {
			return nil, fmt.Errorf("pluginrt/process: generate token: %w", err)
		}
		token = hex.EncodeToString(buf)
	}
	return &Host{
		cfg:     cfg.withDefaults(),
		token:   token,
		pending: make(map[string]chan Response),
		exited:  make(chan struct{}),
		writeCh: make(chan outbound, 16),
	}, nil
}

// applyLimits installs the platform supervisor, honoring the per-host
// injection seam.
func (h *Host) applyLimits(pid int) (resourceHandle, error) {
	if h.cfg.limitInstaller != nil {
		return h.cfg.limitInstaller(pid, h.cfg.Limits)
	}
	return assignLimits(pid, h.cfg.Limits)
}

// active reports whether the host can execute calls.
func (h *Host) active() bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.started && !h.stopped && !h.terminating && !h.done &&
		!h.transportFailed
}

func (h *Host) isTerminating() bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.terminating
}

// killTree force-kills the plugin process tree using the platform supervisor.
func (h *Host) killTree() {
	h.resMu.Lock()
	rh := h.resources
	h.resMu.Unlock()
	killProcessTree(rh, h.cmd)
}

// resourceUsage reads supervisor usage before the handle is released.
func (h *Host) resourceUsage() plugin.ResourceUsage {
	h.resMu.Lock()
	rh := h.resources
	h.resMu.Unlock()
	if rh == nil {
		return plugin.ResourceUsage{}
	}
	u, err := rh.Usage()
	if err != nil {
		return plugin.ResourceUsage{}
	}
	return u
}

// closeResources releases the supervisor handle exactly once.
func (h *Host) closeResources() {
	h.resOnce.Do(func() {
		h.resMu.Lock()
		rh := h.resources
		h.resources = nil
		h.resMu.Unlock()
		if rh != nil {
			_ = rh.Close()
		}
	})
}

// Exited returns a channel closed when the plugin process exits, enabling
// crash detection by the caller.
func (h *Host) Exited() <-chan struct{} {
	return h.exited
}

// ExitError reports how the plugin process exited, or nil if it exited
// cleanly or is still running.
func (h *Host) ExitError() error {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.exitErr
}

// Healthy is the health probe the production assembly gates activation on. A
// process host is healthy while the child is running and has not exited; a
// dead/exited/reaped child is unhealthy, so the assembly never activates (or
// keeps ACTIVE) a host whose controlled execution is gone.
func (h *Host) Healthy(context.Context) error {
	if h.active() {
		return nil
	}
	if err := h.ExitError(); err != nil {
		return fmt.Errorf("pluginrt/process: unhealthy: process exited: %w", err)
	}
	return errors.New("pluginrt/process: unhealthy: process not active")
}
