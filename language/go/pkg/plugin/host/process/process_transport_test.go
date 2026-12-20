package process

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

func TestResponseFrameBoundedBelowInitialBuffer(t *testing.T) {
	cfg := fakeConfig(t)
	cfg.MaxFrame = 512
	cfg.InvokeTimeout = 10 * time.Second
	h := startFakeConfig(t, cfg)

	start := time.Now()
	_, err := h.Invoke(context.Background(), "tool.provider", "medium", nil)
	elapsed := time.Since(start)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) {
		t.Fatalf("Invoke(medium) error = %v, want CallError", err)
	}
	if callErr.Code() != plugin.CodeInternal {
		t.Fatalf("Invoke(medium) code = %s, want INTERNAL", callErr.Code())
	}
	if elapsed > 2*time.Second {
		t.Fatalf("Invoke(medium) took %v; oversized frame was not rejected promptly", elapsed)
	}
}

func TestResponseFrameWrongVersionIgnored(t *testing.T) {
	h := startFake(t)
	_, err := h.Invoke(context.Background(), "tool.provider", "bad_version", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) {
		t.Fatalf("Invoke(bad_version) error = %v, want CallError", err)
	}
	if callErr.Code() != plugin.CodeTimeout {
		t.Fatalf("Invoke(bad_version) code = %s, want TIMEOUT (wrong-version frame must be dropped)", callErr.Code())
	}
}

func TestResponseChannelFailureStopsAdmission(t *testing.T) {
	for _, method := range []string{"close_stdout", "oversized"} {
		t.Run(method, func(t *testing.T) {
			cfg := fakeConfig(t)
			cfg.MaxFrame = 512
			cfg.InvokeTimeout = 10 * time.Second
			h := startFakeConfig(t, cfg)

			start := time.Now()
			_, err := h.Invoke(context.Background(), "tool.provider", method, nil)
			elapsed := time.Since(start)
			var callErr *plugin.CallError
			if !errors.As(err, &callErr) {
				t.Fatalf("Invoke(%s) error = %v, want CallError", method, err)
			}
			if callErr.Code() != plugin.CodeInternal {
				t.Fatalf("Invoke(%s) code = %s, want INTERNAL", method, callErr.Code())
			}
			if elapsed > 2*time.Second {
				t.Fatalf("Invoke(%s) took %v; failure path likely hit the invoke timeout", method, elapsed)
			}

			deadline := time.Now().Add(5 * time.Second)
			for {
				if err := h.Healthy(context.Background()); err != nil {
					break
				}
				if time.Now().After(deadline) {
					t.Fatal("host still reported healthy after response channel failure")
				}
				time.Sleep(20 * time.Millisecond)
			}

			_, err = h.Invoke(context.Background(), "tool.provider", "echo", nil)
			if !errors.As(err, &callErr) || callErr.Code() != plugin.CodeNotActive {
				t.Fatalf("post-failure Invoke error = %v, want NOT_ACTIVE", err)
			}

			select {
			case <-h.Exited():
			case <-time.After(5 * time.Second):
				t.Fatal("host did not terminate after response channel failure")
			}
		})
	}
}
