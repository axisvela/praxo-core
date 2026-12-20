package process

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os/exec"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

func (h *Host) writeLoop(stdin io.WriteCloser) {
	defer h.wg.Done()
	for {
		select {
		case <-h.exited:
			return
		case out := <-h.writeCh:
			if !out.force {
				if out.ctx != nil && out.ctx.Err() != nil {
					if out.err != nil {
						out.err <- errInvokeNotSent
						close(out.err)
					}
					continue
				}
				if h.isTerminating() {
					if out.err != nil {
						out.err <- errHostTerminating
						close(out.err)
					}
					continue
				}
			}
			_, err := stdin.Write(out.frame)
			if out.err != nil {
				out.err <- err
				close(out.err)
			}
		}
	}
}

// waitLoop is the sole owner of the child's terminal bookkeeping: it reaps the
// process, captures resource usage while the supervisor handle is still open,
// emits terminal evidence (crash for an abnormal exit, stop for a clean one),
// then releases the supervisor.
func (h *Host) waitLoop() {
	defer h.wg.Done()
	err := h.cmd.Wait()
	h.markExited(err)

	usage := h.resourceUsage()
	h.closeResources()

	h.mu.Lock()
	reason := h.termReason
	h.mu.Unlock()

	outcome := map[string]interface{}{
		"exit_clean": err == nil,
		"exit_code":  exitCodeOf(err),
	}
	if err != nil {
		outcome["exit_error"] = err.Error()
	}
	if reason != "" {
		outcome["reason"] = reason
	}
	// A clean exit is a stop, not a crash. A cancellation is a distinct
	// EventCanceled; an invocation time-limit hit is a distinct
	// EventResourceLimit; any other abnormal exit or forced termination is
	// EventTerminated. All terminal facts carry the enforced limits and
	// observed usage.
	kind := plugin.EventStop
	switch {
	case reason == "invoke_canceled":
		kind = plugin.EventCanceled
	case reason == "invoke_timeout":
		kind = plugin.EventResourceLimit
	case err == nil && reason == "response_channel_closed":
		kind = plugin.EventStop
	case err != nil || reason != "":
		kind = plugin.EventTerminated
	}
	h.emitTerminal(kind, outcome, usage)
	h.failPending("plugin process exited")
}

// exitCodeOf extracts a process exit code from a Wait error.
func exitCodeOf(err error) int {
	if err == nil {
		return 0
	}
	var ee *exec.ExitError
	if errors.As(err, &ee) {
		return ee.ExitCode()
	}
	return -1
}

// markExited records terminal state exactly once and closes the stable Exited
// channel. A later non-nil error is retained if the first carried none.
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

// readLoop decodes response frames and dispatches by request ID.
func (h *Host) readLoop(stdout io.Reader) {
	defer h.wg.Done()
	initial := 64 << 10
	if h.cfg.MaxFrame < initial {
		initial = h.cfg.MaxFrame
	}
	scanner := bufio.NewScanner(stdout)
	scanner.Buffer(make([]byte, initial), h.cfg.MaxFrame)
	for scanner.Scan() {
		var resp Response
		if json.Unmarshal(scanner.Bytes(), &resp) != nil {
			continue
		}
		if resp.Version != ProtocolVersion {
			continue
		}
		h.mu.Lock()
		ch, ok := h.pending[resp.ID]
		if ok {
			delete(h.pending, resp.ID)
		}
		h.mu.Unlock()
		if ok {
			// Emit success event when a response is delivered
			_ = h.emit(context.Background(), plugin.EventSuccess,
				"", "", resp.ID, map[string]interface{}{"status": "delivered"}, traceTier)
			ch <- resp
		}
	}
	// The response channel is permanently unusable. Stop admitting calls, fail
	// everything pending, and force a bounded shutdown if the child is still
	// alive. A host must never report healthy after losing its reader.
	h.mu.Lock()
	if !h.stopped {
		h.transportFailed = true
	}
	wasActive := h.started && !h.stopped && !h.terminating && !h.done
	stopping := h.stopped || h.done
	h.mu.Unlock()
	if !stopping {
		_ = h.emit(context.Background(), plugin.EventFailure,
			"", "", "channel_closed", map[string]interface{}{"reason": "plugin channel closed"}, traceTier)
	}
	h.failPending("plugin channel closed")
	if wasActive {
		h.forceTerminate("response_channel_closed")
	}
}

// failPending terminates every outstanding call with an internal error.
func (h *Host) failPending(message string) {
	h.mu.Lock()
	orphans := h.pending
	h.pending = make(map[string]chan Response)
	h.mu.Unlock()
	for id, ch := range orphans {
		ch <- Response{
			ID:      id,
			Version: ProtocolVersion,
			OK:      false,
			Code:    string(plugin.CodeInternal),
			Message: message,
		}
	}
}

// unregister removes id from pending if the read loop has not delivered.
func (h *Host) unregister(id string) {
	h.mu.Lock()
	delete(h.pending, id)
	h.mu.Unlock()
}

// boundedBuffer captures a byte stream up to max bytes and discards the rest.
type boundedBuffer struct {
	buf bytes.Buffer
	max int
}

func (b *boundedBuffer) Write(p []byte) (int, error) {
	if remaining := b.max - b.buf.Len(); remaining > 0 {
		if len(p) > remaining {
			b.buf.Write(p[:remaining])
		} else {
			b.buf.Write(p)
		}
	}
	return len(p), nil
}
