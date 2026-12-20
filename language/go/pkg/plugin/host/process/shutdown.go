package process

import (
	"context"
	"encoding/json"
	"fmt"
	"time"
)

// Stop gracefully shuts the plugin down: it sends the shutdown control
// request, waits up to GracePeriod, then force-terminates an uncooperative
// child and any descendants. Stop is idempotent and reaps all host goroutines
// before returning.
func (h *Host) Stop(ctx context.Context) error {
	h.mu.Lock()
	if h.stopped {
		h.mu.Unlock()
		return nil
	}
	h.stopped = true
	starting := h.starting
	done := h.startDone
	h.mu.Unlock()
	// Wait for an in-flight Start so a child spawned during startup is either
	// published (and torn down below) or abandoned by Start before Stop returns.
	if starting && done != nil {
		<-done
	}
	h.mu.Lock()
	started := h.started
	h.mu.Unlock()
	if !started {
		return nil
	}

	// The terminal stop/crash lifecycle event is emitted exactly once by
	// waitLoop (carrying exit and resource evidence). Stop must not emit a
	// duplicate stop event.
	h.mu.Lock()
	transportFailed := h.transportFailed
	h.mu.Unlock()
	if transportFailed {
		// The reader is gone, so a graceful shutdown round-trip can never be
		// answered. Go straight to bounded termination.
		h.forceTerminate("response_channel_closed")
	} else {
		graceCtx, cancel := context.WithTimeout(ctx, h.cfg.GracePeriod)
		defer cancel()
		_, _ = h.roundtrip(graceCtx, ControlService, MethodShutdown, nil)

		select {
		case <-h.exited:
		case <-graceCtx.Done():
			h.forceTerminate("shutdown_timeout")
		}
	}

	// Ensure no descendant survives Stop (POSIX process group; the Windows Job
	// Object is killed on handle close). waitLoop is the sole owner of
	// resource usage capture and handle release, so Stop does not close the
	// supervisor early (that could race usage capture and lose evidence).
	h.killTree()
	h.wg.Wait()
	return nil
}

// forceTerminate runs the cancellation protocol exactly once: send a cancel
// frame, allow a bounded cooperative grace, then force-kill the process tree
// and wait for it to be reaped. Concurrent callers block until the window
// closes.
func (h *Host) forceTerminate(reason string) {
	h.termOnce.Do(func() {
		h.mu.Lock()
		h.terminating = true
		h.termReason = reason
		h.mu.Unlock()

		h.enqueueCancelFrame()

		select {
		case <-h.exited:
		case <-time.After(h.cfg.CancelGrace):
		}

		// Always contain the tree: a cooperative child may have exited while a
		// descendant survives (POSIX path). Killing an already-exited process
		// is harmless.
		h.killTree()
		h.closeStdin()

		select {
		case <-h.exited:
		case <-time.After(forceReapTimeout):
		}
	})
}

func (h *Host) closeStdin() {
	h.mu.Lock()
	stdin := h.stdin
	h.mu.Unlock()
	if stdin != nil {
		_ = stdin.Close()
	}
}

func (h *Host) enqueueCancelFrame() {
	id := fmt.Sprintf("%s-cancel-%d", h.cfg.PluginID, h.seq.Add(1))
	req := Request{
		ID:       id,
		Version:  ProtocolVersion,
		PluginID: h.cfg.PluginID,
		Service:  ControlService,
		Method:   MethodCancel,
		Token:    h.token,
	}
	frame, err := json.Marshal(req)
	if err != nil {
		return
	}
	frame = append(frame, '\n')
	select {
	case h.writeCh <- outbound{frame: frame, force: true}:
	default:
	}
}
