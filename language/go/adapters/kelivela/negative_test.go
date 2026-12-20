package kelivela

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	kelivelasdk "github.com/axisvela/kelivela-open/sdk/go"
	"github.com/axisvela/praxo-core-go/v2/pkg/sandbox"
	"github.com/axisvela/praxo-core-go/v2/pkg/vfs"
)

func TestInvalidConfig(t *testing.T) {
	tests := []struct {
		name   string
		change func(*Config)
		want   string
	}{
		{"empty endpoint", func(c *Config) { c.Endpoint = "" }, "endpoint is invalid"},
		{"malformed endpoint", func(c *Config) { c.Endpoint = "https://%" }, "endpoint is invalid"},
		{"missing host", func(c *Config) { c.Endpoint = "https:///sandbox" }, "endpoint is invalid"},
		{"credentials", func(c *Config) { c.Endpoint = "https://user:secret@example.com" }, "credentials, query or fragment"},
		{"query", func(c *Config) { c.Endpoint += "?token=secret" }, "credentials, query or fragment"},
		{"empty query", func(c *Config) { c.Endpoint += "?" }, "credentials, query or fragment"},
		{"fragment", func(c *Config) { c.Endpoint += "#sandbox" }, "credentials, query or fragment"},
		{"remote http", func(c *Config) { c.Endpoint = "http://example.com" }, "plain http is limited to loopback"},
		{"private http", func(c *Config) { c.Endpoint = "http://192.168.1.1" }, "plain http is limited to loopback"},
		{"unspecified http", func(c *Config) { c.Endpoint = "http://0.0.0.0" }, "plain http is limited to loopback"},
		{"remote ipv6 http", func(c *Config) { c.Endpoint = "http://[2001:db8::1]" }, "plain http is limited to loopback"},
		{"lookalike loopback", func(c *Config) { c.Endpoint = "http://localhost.example.com" }, "plain http is limited to loopback"},
		{"scheme", func(c *Config) { c.Endpoint = "ftp://localhost" }, "endpoint must use https or loopback http"},
		{"token", func(c *Config) { c.Token = "" }, "token, template id and version are required"},
		{"template id", func(c *Config) { c.TemplateID = "" }, "token, template id and version are required"},
		{"template version", func(c *Config) { c.TemplateVersion = "" }, "token, template id and version are required"},
		{"zero ttl", func(c *Config) { c.TTL = 0 }, "ttl must be within (0, 24h]"},
		{"negative ttl", func(c *Config) { c.TTL = -time.Second }, "ttl must be within (0, 24h]"},
		{"excessive ttl", func(c *Config) { c.TTL = 24*time.Hour + time.Nanosecond }, "ttl must be within (0, 24h]"},
		{"empty cleanup", func(c *Config) { c.Cleanup = "" }, "cleanup must be destroy or detach"},
		{"unknown cleanup", func(c *Config) { c.Cleanup = "delete" }, "cleanup must be destroy or detach"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			cfg := Config{
				Endpoint: "https://example.com", Token: "token", TemplateID: "reference",
				TemplateVersion: "1", TTL: time.Minute, Cleanup: CleanupDestroy,
			}
			tt.change(&cfg)
			client, err := New(cfg)
			if client != nil || err == nil || !strings.Contains(err.Error(), tt.want) {
				t.Fatalf("New = %v, %v; want nil client and %q", client, err, tt.want)
			}
		})
	}
}

func TestRejectedCallsMakeNoRequests(t *testing.T) {
	var requests atomic.Int64
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		http.Error(w, "unexpected request", http.StatusInternalServerError)
	}))
	defer server.Close()
	client := newTestClient(t, server)
	session := &Session{client: client.client, id: "sbx-1", cleanup: CleanupDetach}
	ctx := context.Background()
	if opened, err := client.Open(ctx, ""); opened != nil || err == nil {
		t.Fatalf("Open without key = %v, %v", opened, err)
	}
	for _, tt := range []struct {
		name    string
		spec    sandbox.Spec
		command []string
	}{
		{name: "empty command"},
		{name: "image", spec: sandbox.Spec{Image: "unsupported"}, command: []string{"echo", "ok"}},
		{name: "env", spec: sandbox.Spec{Env: map[string]string{"KEY": "value"}}, command: []string{"echo", "ok"}},
	} {
		t.Run(tt.name, func(t *testing.T) {
			result, err := session.Run(ctx, tt.spec, tt.command)
			if err == nil || result != (sandbox.Result{}) {
				t.Fatalf("Run = %#v, %v; want zero result and error", result, err)
			}
		})
	}
	for range 2 {
		if err := session.Close(ctx); err != nil {
			t.Fatalf("detach Close = %v", err)
		}
	}
	if got := requests.Load(); got != 0 {
		t.Fatalf("rejected calls and detach made %d HTTP requests", got)
	}
}

func TestCanceledCalls(t *testing.T) {
	var requests atomic.Int64
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		http.Error(w, "unexpected request", http.StatusInternalServerError)
	}))
	defer server.Close()
	client := newTestClient(t, server)
	session := &Session{client: client.client, id: "sbx-1", cleanup: CleanupDestroy}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	for name, call := range map[string]func() error{
		"open":   func() error { _, err := client.Open(ctx, "create"); return err },
		"attach": func() error { _, err := client.Attach(ctx, "sbx-1"); return err },
		"info":   func() error { _, err := client.Info(ctx); return err },
		"run":    func() error { _, err := session.Run(ctx, sandbox.Spec{}, []string{"echo", "ok"}); return err },
		"read":   func() error { _, err := session.Read(ctx, "note.txt"); return err },
		"close":  func() error { return session.Close(ctx) },
	} {
		t.Run(name, func(t *testing.T) {
			if err := call(); !errors.Is(err, context.Canceled) {
				t.Fatalf("error = %v; want context.Canceled", err)
			}
		})
	}
	if got := requests.Load(); got != 0 {
		t.Fatalf("canceled calls made %d HTTP requests", got)
	}
}

func TestCancellationDuringWait(t *testing.T) {
	for _, operation := range []string{"open", "run", "close"} {
		t.Run(operation, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			var posts, gets, unexpected atomic.Int64
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch {
				case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes" && operation == "open":
					posts.Add(1)
					writeJSON(w, kelivelasdk.Sandbox{ID: "sbx-1", State: "creating"})
				case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/operations" && operation == "run":
					posts.Add(1)
					writeJSON(w, kelivelasdk.Operation{ID: "op-1", State: "queued"})
				case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/close" && operation == "close":
					posts.Add(1)
					writeJSON(w, kelivelasdk.Sandbox{ID: "sbx-1", State: "closing"})
				case r.Method == http.MethodGet && ((operation == "run" && r.URL.Path == "/sandbox/v1/operations/op-1") || (operation != "run" && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1")):
					gets.Add(1)
					cancel()
					<-r.Context().Done()
				default:
					unexpected.Add(1)
					http.NotFound(w, r)
				}
			}))
			defer server.Close()
			client := newTestClient(t, server)
			session := &Session{client: client.client, id: "sbx-1", cleanup: CleanupDestroy}
			var err error
			switch operation {
			case "open":
				_, err = client.Open(ctx, "create")
			case "run":
				_, err = session.Run(ctx, sandbox.Spec{}, []string{"echo", "ok"})
			case "close":
				err = session.Close(ctx)
			}
			if !errors.Is(err, context.Canceled) {
				t.Fatalf("error = %v; want context.Canceled", err)
			}
			if posts.Load() != 1 || gets.Load() != 1 || unexpected.Load() != 0 {
				t.Fatalf("requests: posts=%d gets=%d unexpected=%d", posts.Load(), gets.Load(), unexpected.Load())
			}
		})
	}
}

func TestUnconfirmedLifecycleStates(t *testing.T) {
	for _, state := range []string{"failed", "cleanup_unknown", "closed"} {
		t.Run("open/"+state, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				writeJSON(w, kelivelasdk.Sandbox{ID: "sbx-1", State: state})
			}))
			defer server.Close()
			session, err := newTestClient(t, server).Open(context.Background(), "create")
			if session != nil || err == nil || !strings.Contains(err.Error(), state) {
				t.Fatalf("Open = %v, %v; want rejection of %s", session, err, state)
			}
		})
	}
	for _, state := range []string{"failed", "cleanup_unknown"} {
		t.Run("close/"+state, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				writeJSON(w, kelivelasdk.Sandbox{ID: "sbx-1", State: state})
			}))
			defer server.Close()
			client := newTestClient(t, server)
			session := &Session{client: client.client, id: "sbx-1", cleanup: CleanupDestroy}
			if err := session.Close(context.Background()); err == nil || !strings.Contains(err.Error(), "destruction was not confirmed") {
				t.Fatalf("Close = %v; want unconfirmed destruction", err)
			}
		})
	}
}

func TestSDKErrorMappings(t *testing.T) {
	for _, tt := range []struct {
		code string
		want error
	}{
		{"NOT_FOUND", vfs.ErrNotFound},
		{"CAPABILITY_UNSUPPORTED", vfs.ErrUnsupported},
		{"PERMISSION_DENIED", nil},
	} {
		t.Run(tt.code, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.WriteHeader(http.StatusForbidden)
				writeJSON(w, map[string]any{"error": kelivelasdk.APIError{Code: tt.code, Message: "rejected", RequestID: "req-1"}})
			}))
			defer server.Close()
			client := newTestClient(t, server)
			session := &Session{client: client.client, id: "sbx-1"}
			_, err := session.Read(context.Background(), "note.txt")
			if tt.want != nil {
				if !errors.Is(err, tt.want) {
					t.Fatalf("Read error = %v; want %v", err, tt.want)
				}
			} else {
				var api *kelivelasdk.APIError
				if !errors.As(err, &api) || api.Code != tt.code || api.Status != http.StatusForbidden || api.RequestID != "req-1" {
					t.Fatalf("Read error = %#v; want original SDK API error", err)
				}
			}
		})
	}
	api := &kelivelasdk.APIError{Code: "CAPABILITY_UNSUPPORTED"}
	if err := mapError(fmt.Errorf("wrapped: %w", api)); !errors.Is(err, vfs.ErrUnsupported) {
		t.Fatalf("wrapped SDK error = %v", err)
	}
}

func TestRunTerminalStatesAndMissingExitCode(t *testing.T) {
	zero := 0
	nonzero := 7
	message := "provider failed"
	for _, test := range []struct {
		name       string
		operation  kelivelasdk.Operation
		wantExit   int
		wantOutput string
		wantErr    string
	}{
		{name: "nonzero exit", operation: kelivelasdk.Operation{ID: "op-1", State: "succeeded", ExitCode: &nonzero, Stdout: "out"}, wantExit: 7, wantOutput: "out"},
		{name: "failed", operation: kelivelasdk.Operation{ID: "op-1", State: "failed", ExitCode: &zero, Stderr: "err", Error: &kelivelasdk.APIError{Message: message}}, wantErr: message},
		{name: "canceled", operation: kelivelasdk.Operation{ID: "op-1", State: "canceled", ExitCode: &zero}, wantErr: "canceled"},
		{name: "succeeded missing exit code", operation: kelivelasdk.Operation{ID: "op-1", State: "succeeded"}, wantErr: "exit code"},
	} {
		t.Run(test.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				writeJSON(w, test.operation)
			}))
			defer server.Close()
			client := newTestClient(t, server)
			session := &Session{client: client.client, id: "sbx-1"}
			result, err := session.Run(context.Background(), sandbox.Spec{}, []string{"echo", "ok"})
			if test.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), test.wantErr) {
					t.Fatalf("Run error = %v, want %q", err, test.wantErr)
				}
				if result != (sandbox.Result{}) {
					t.Fatalf("Run result = %#v, want zero on error", result)
				}
				return
			}
			if err != nil {
				t.Fatalf("Run error = %v", err)
			}
			if result.ExitCode != test.wantExit || result.Stdout != test.wantOutput {
				t.Fatalf("Run result = %#v", result)
			}
		})
	}
}

func TestRunUnknownOutcome(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, kelivelasdk.Operation{ID: "op-1", State: "outcome_unknown", Stdout: "partial"})
	}))
	defer server.Close()
	client := newTestClient(t, server)
	session := &Session{client: client.client, id: "sbx-1"}
	result, err := session.Run(context.Background(), sandbox.Spec{}, []string{"echo", "ok"})
	if result != (sandbox.Result{}) || err == nil || !strings.Contains(err.Error(), "outcome is unknown") {
		t.Fatalf("Run = %#v, %v; want zero result and unknown outcome", result, err)
	}
}
