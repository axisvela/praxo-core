package process

import (
	"bytes"
	"context"
	"testing"
	"time"
)

// TestInvokeAndStopBoundNonReadingPlugin verifies that a plugin which completes
// the health handshake and then stops reading stdin cannot pin the host. The
// request write must be bounded by the invocation deadline, and shutdown must
// still force-terminate and reap the child.
func TestInvokeAndStopBoundNonReadingPlugin(t *testing.T) {
	cfg := fakeConfig(t, "FAKE_STOP_READING_AFTER_HEALTH=1")
	cfg.InvokeTimeout = 250 * time.Millisecond
	cfg.GracePeriod = 500 * time.Millisecond
	cfg.CancelGrace = 50 * time.Millisecond
	h := startFakeConfig(t, cfg)

	payload := bytes.Repeat([]byte("x"), 2<<20)
	invokeDone := make(chan error, 1)
	go func() {
		_, err := h.Invoke(context.Background(), "test.service", "echo", payload)
		invokeDone <- err
	}()
	select {
	case err := <-invokeDone:
		if err == nil {
			t.Fatal("Invoke succeeded against a non-reading plugin")
		}
	case <-time.After(10 * time.Second):
		t.Fatal("Invoke blocked on a non-reading plugin")
	}

	stopDone := make(chan error, 1)
	go func() { stopDone <- h.Stop(context.Background()) }()
	select {
	case err := <-stopDone:
		if err != nil {
			t.Fatalf("Stop: %v", err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("Stop blocked on a non-reading plugin")
	}
}
