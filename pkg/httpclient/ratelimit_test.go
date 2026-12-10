package httpclient

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

func TestRetryAfterParsing(t *testing.T) {
	cases := []struct {
		value string
		want  time.Duration
	}{
		{"2", 2 * time.Second},
		{"1000", maxRetryAfter},
		{"not-a-date", 250 * time.Millisecond},
	}
	for _, tc := range cases {
		headers := http.Header{}
		headers.Set("Retry-After", tc.value)
		if got := retryAfter(&Response{Headers: headers}, 250*time.Millisecond); got != tc.want {
			t.Fatalf("Retry-After %q = %v, want %v", tc.value, got, tc.want)
		}
	}
}

func TestIdempotentRetriesOn429(t *testing.T) {
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		if calls.Add(1) == 1 {
			w.Header().Set("Retry-After", "0")
			w.WriteHeader(http.StatusTooManyRequests)
			return
		}
		_, _ = w.Write([]byte("ok"))
	}))
	defer srv.Close()

	c := New(Config{BaseURL: srv.URL, MaxAttempts: 3})
	resp, err := c.Do(context.Background(), Request{Method: http.MethodGet, Path: "/"})
	if err != nil {
		t.Fatal(err)
	}
	if string(resp.Body) != "ok" || calls.Load() != 2 {
		t.Fatalf("body = %q calls = %d", resp.Body, calls.Load())
	}
}

func TestReturnsFinal429Response(t *testing.T) {
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		calls.Add(1)
		w.Header().Set("Retry-After", "0")
		w.WriteHeader(http.StatusTooManyRequests)
	}))
	defer srv.Close()

	c := New(Config{BaseURL: srv.URL, MaxAttempts: 2})
	resp, err := c.Do(context.Background(), Request{Method: http.MethodGet, Path: "/"})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Status != http.StatusTooManyRequests || calls.Load() != 2 {
		t.Fatalf("status = %d calls = %d", resp.Status, calls.Load())
	}
}

func TestPOSTDoesNotRetry429(t *testing.T) {
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		calls.Add(1)
		w.WriteHeader(http.StatusTooManyRequests)
	}))
	defer srv.Close()

	c := New(Config{BaseURL: srv.URL, MaxAttempts: 3})
	resp, err := c.Do(context.Background(), Request{Method: http.MethodPost, Path: "/"})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Status != http.StatusTooManyRequests || calls.Load() != 1 {
		t.Fatalf("status = %d calls = %d", resp.Status, calls.Load())
	}
}
