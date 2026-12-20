package process

import (
	"context"
	"errors"
	"fmt"
	"os/exec"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

// Start spawns the plugin process, installs the platform resource supervisor,
// provisions the channel token via environment, and completes the health
// handshake within StartTimeout. When RequireLimits is set, an uninstallable
// supervisor is a start error and the child is reaped.
func (h *Host) Start(ctx context.Context) error {
	h.mu.Lock()
	if h.started {
		h.mu.Unlock()
		return errors.New("pluginrt/process: host already started")
	}
	if h.starting {
		h.mu.Unlock()
		return errors.New("pluginrt/process: host is already starting")
	}
	if h.stopped {
		h.mu.Unlock()
		return errors.New("pluginrt/process: host is stopped")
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

	if h.cfg.NetworkPolicy != nil && len(h.cfg.NetworkPermissions) > 0 {
		if err := h.cfg.NetworkPolicy.Authorize(ctx, h.cfg.NetworkPermissions); err != nil {
			return fmt.Errorf("pluginrt/process: network policy: %w", err)
		}
	}

	cmdPath, cmdArgs, preLimited, preErr := preExecCommand(
		h.cfg.Path, h.cfg.Args, h.cfg.Limits, h.cfg.RequireLimits,
		h.cfg.limitInstaller != nil,
	)
	if preErr != nil {
		return preErr
	}
	cmd := exec.Command(cmdPath, cmdArgs...)
	cmd.Dir = h.cfg.Dir
	// When limits are required, spawn the child suspended on Windows so it is
	// bound to the Job Object before it executes a single instruction; this
	// closes the post-spawn window in which a descendant could escape
	// containment. Linux applies rlimits in a trusted pre-exec launcher, so it
	// needs neither suspension nor a post-start assignment.
	suspend := h.cfg.RequireLimits && !preLimited
	configureProcess(cmd, suspend)
	envVar := h.cfg.TokenEnvVar
	if envVar == "" {
		envVar = tokenEnvVar
	}
	cmd.Env = append([]string(nil), h.cfg.Env...)
	cmd.Env = append(cmd.Env, envVar+"="+h.token)

	stdin, err := cmd.StdinPipe()
	if err != nil {
		return fmt.Errorf("pluginrt/process: stdin pipe: %w", err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return fmt.Errorf("pluginrt/process: stdout pipe: %w", err)
	}
	h.stderr = &boundedBuffer{max: maxStderrCapture}
	cmd.Stderr = h.stderr
	cmd.WaitDelay = h.cfg.GracePeriod

	if err := cmd.Start(); err != nil {
		return fmt.Errorf("pluginrt/process: spawn %s: %w", h.cfg.Path, err)
	}

	if preLimited {
		// The pre-exec launcher already enforced the limits. Keep a usage
		// handle so termination evidence still reports /proc observations.
		h.resMu.Lock()
		h.resources = preExecHandle(cmd.Process.Pid)
		h.resMu.Unlock()
	} else {
		// Install the containment/limit supervisor before the child runs (it is
		// suspended when required) so no invocation, and no descendant, can run
		// unconstrained. Assignment failure is fatal in production
		// (RequireLimits) and degrades to an unconstrained dev host otherwise.
		handle, lerr := h.applyLimits(cmd.Process.Pid)
		if lerr != nil {
			if h.cfg.RequireLimits {
				_ = cmd.Process.Kill()
				_ = cmd.Wait()
				h.markExited(lerr)
				// A production host that cannot install containment fails closed;
				// record why so the failure is a durable fact, not just an error
				// returned to the caller.
				h.emitTerminal(plugin.EventResourceLimit, map[string]any{
					"reason": "limits_install_failed",
					"error":  lerr.Error(),
				}, plugin.ResourceUsage{})
				h.closeResources()
				return fmt.Errorf("pluginrt/process: apply resource limits: %w", lerr)
			}
			// Development host: continue unconstrained rather than fail. The
			// production assembly sets RequireLimits so this path is unreachable.
		} else {
			h.resMu.Lock()
			h.resources = handle
			h.resMu.Unlock()
		}
	}

	// Resume the suspended child only after it is contained. Assignment must
	// complete first; the ordering is pinned by tests via resumeInstaller.
	if suspend {
		resume := resumeProcess
		if h.cfg.resumeInstaller != nil {
			resume = h.cfg.resumeInstaller
		}
		if rerr := resume(cmd.Process.Pid); rerr != nil {
			_ = cmd.Process.Kill()
			_ = cmd.Wait()
			h.markExited(rerr)
			h.emitTerminal(plugin.EventTerminated, map[string]any{
				"reason": "resume_failed",
				"error":  rerr.Error(),
			}, plugin.ResourceUsage{})
			h.closeResources()
			return fmt.Errorf("pluginrt/process: resume suspended child: %w", rerr)
		}
	}

	// A Stop that raced with startup must not leave a live child behind. Stop
	// waits for this Start to finish, so if it already set stopped, abandon the
	// process just spawned instead of publishing it.
	h.mu.Lock()
	stopped := h.stopped
	h.mu.Unlock()
	if stopped {
		_ = stdin.Close()
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		h.closeResources()
		err := errors.New("pluginrt/process: stopped during start")
		h.markExited(err)
		return err
	}

	h.mu.Lock()
	h.cmd = cmd
	h.stdin = stdin
	h.mu.Unlock()

	h.wg.Add(3)
	go h.waitLoop()
	go h.readLoop(stdout)
	go h.writeLoop(stdin)

	h.mu.Lock()
	h.started = true
	h.mu.Unlock()

	// Emit start lifecycle event
	_ = h.emit(ctx, plugin.EventStart, ControlService, MethodHealth,
		"", nil, traceTier)

	healthCtx, cancel := context.WithTimeout(ctx, h.cfg.StartTimeout)
	defer cancel()
	if _, err := h.roundtrip(healthCtx, ControlService, MethodHealth, nil); err != nil {
		reason := "start_failed"
		var ce *plugin.CallError
		if errors.As(err, &ce) && ce.Code() == plugin.CodeTimeout {
			reason = "start_timeout"
		}
		h.forceTerminate(reason)
		h.wg.Wait()
		return fmt.Errorf("pluginrt/process: health handshake: %w", err)
	}
	return nil
}
