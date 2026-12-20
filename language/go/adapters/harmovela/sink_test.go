package harmovela

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
)

var _ event.Sink = Sink{}

func TestSinkRequiresBaseURL(t *testing.T) {
	if err := (Sink{}).Emit(context.Background(), event.Event{}); !errors.Is(err, ErrBaseURLRequired) {
		t.Fatalf("got %v, want %v", err, ErrBaseURLRequired)
	}
}

func TestSinkPublishesEvent(t *testing.T) {
	var got apiEvent
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/events" {
			http.NotFound(w, r)
			return
		}
		if err := json.NewDecoder(r.Body).Decode(&got); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		w.WriteHeader(http.StatusAccepted)
	}))
	defer server.Close()

	sink := Sink{BaseURL: server.URL, Source: "praxo-test", HTTP: server.Client()}
	at := time.Date(2026, 10, 23, 1, 0, 0, 0, time.UTC)
	if err := sink.Emit(context.Background(), event.Event{
		Type:      "tool.call",
		SessionID: "session-1",
		RunID:     "run-1",
		Data:      map[string]any{"tool": "lookup"},
		At:        at,
	}); err != nil {
		t.Fatal(err)
	}
	if got.SpecVersion != "0.2" || got.Type != "tool.call" || got.Source != "praxo-test" {
		t.Fatalf("event = %#v", got)
	}
	if got.CreatedAt != at.Format(time.RFC3339Nano) {
		t.Fatalf("created_at = %q", got.CreatedAt)
	}
	if got.ID == "" || got.ID[:6] != "run-1-" {
		t.Fatalf("id = %q", got.ID)
	}
	if got.Payload["session_id"] != "session-1" || got.Payload["run_id"] != "run-1" {
		t.Fatalf("payload = %#v", got.Payload)
	}
	if got.Payload["tool"] != "lookup" {
		t.Fatalf("payload = %#v", got.Payload)
	}
}

func TestSinkRejectsCrossOriginRedirect(t *testing.T) {
	for _, supplied := range []bool{false, true} {
		t.Run(map[bool]string{false: "default", true: "supplied"}[supplied], func(t *testing.T) {
			var hits atomic.Int32
			var received atomic.Value
			target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				hits.Add(1)
				data, _ := io.ReadAll(r.Body)
				received.Store(string(data))
				w.WriteHeader(http.StatusAccepted)
			}))
			defer target.Close()
			source := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				http.Redirect(w, r, target.URL, http.StatusTemporaryRedirect)
			}))
			defer source.Close()

			sink := Sink{BaseURL: source.URL}
			if supplied {
				sink.HTTP = &http.Client{
					Timeout:       5 * time.Second,
					CheckRedirect: func(*http.Request, []*http.Request) error { return nil },
				}
			}
			err := sink.Emit(context.Background(), event.Event{
				Type: "tool.call",
				Data: map[string]any{"secret": "audit-sentinel"},
			})
			if err == nil {
				t.Fatal("expected cross-origin redirect to be refused")
			}
			if hits.Load() != 0 {
				t.Fatalf("redirect target received %d requests", hits.Load())
			}
			if body, _ := received.Load().(string); strings.Contains(body, "audit-sentinel") {
				t.Fatalf("redirect target received event body: %q", body)
			}
		})
	}
}

func TestSinkFollowsSameOriginRedirect(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/events" {
			http.Redirect(w, r, "/final", http.StatusTemporaryRedirect)
			return
		}
		w.WriteHeader(http.StatusAccepted)
	}))
	defer server.Close()
	sink := Sink{BaseURL: server.URL}
	if err := sink.Emit(context.Background(), event.Event{Type: "run.started"}); err != nil {
		t.Fatal(err)
	}
}
