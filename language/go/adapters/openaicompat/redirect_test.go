package openaicompat

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

func TestDefaultClientRejectsCrossOriginRedirect(t *testing.T) {
	var targetHits atomic.Int32
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		targetHits.Add(1)
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"secret"}}]}`))
	}))
	defer target.Close()

	source := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL, http.StatusFound)
	}))
	defer source.Close()

	adapter := Adapter{BaseURL: source.URL, APIKey: "secret", Model: "m"}
	if _, err := adapter.Generate(context.Background(), model.Request{Model: "m"}); err == nil {
		t.Fatal("expected cross-origin redirect to be refused")
	}
	if targetHits.Load() != 0 {
		t.Fatalf("redirect target received %d requests", targetHits.Load())
	}
}

func TestDefaultClientFollowsSameOriginRedirect(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/final" {
			_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}]}`))
			return
		}
		http.Redirect(w, r, "/final", http.StatusFound)
	}))
	defer srv.Close()

	adapter := Adapter{BaseURL: srv.URL, Model: "m"}
	resp, err := adapter.Generate(context.Background(), model.Request{Model: "m"})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Message.Content != "ok" {
		t.Fatalf("content = %q", resp.Message.Content)
	}
}

func TestSuppliedClientStillRejectsCrossOriginRedirect(t *testing.T) {
	var targetHits atomic.Int32
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		targetHits.Add(1)
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"secret"}}]}`))
	}))
	defer target.Close()

	source := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL, http.StatusTemporaryRedirect)
	}))
	defer source.Close()

	adapter := Adapter{
		BaseURL: source.URL, APIKey: "secret", Model: "m",
		HTTP: &http.Client{Timeout: 5 * time.Second},
	}
	if _, err := adapter.Generate(context.Background(), model.Request{Model: "m"}); err == nil {
		t.Fatal("expected cross-origin redirect to be refused for supplied client")
	}
	if targetHits.Load() != 0 {
		t.Fatalf("redirect target received %d requests", targetHits.Load())
	}
}

func TestSuppliedPermissiveClientCannotDisableOriginGuard(t *testing.T) {
	var targetHits atomic.Int32
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		targetHits.Add(1)
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"secret"}}]}`))
	}))
	defer target.Close()

	source := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL, http.StatusTemporaryRedirect)
	}))
	defer source.Close()

	adapter := Adapter{
		BaseURL: source.URL, APIKey: "secret", Model: "m",
		HTTP: &http.Client{
			Timeout:       5 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return nil },
		},
	}
	if _, err := adapter.Generate(context.Background(), model.Request{Model: "m"}); err == nil {
		t.Fatal("expected permissive supplied client to retain origin guard")
	}
	if targetHits.Load() != 0 {
		t.Fatalf("redirect target received %d requests", targetHits.Load())
	}
}
