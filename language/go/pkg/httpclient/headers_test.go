package httpclient

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestRequestHeadersMatchSentHeaders(t *testing.T) {
	var got http.Header
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got = r.Header.Clone()
		_, _ = w.Write([]byte("ok"))
	}))
	defer srv.Close()

	c := New(Config{
		BaseURL: srv.URL,
		APIKey:  "api-key",
		TraceID: "trace-1",
		Headers: map[string]string{
			"Authorization": "Bearer configured",
			"X-Extra":       "value",
		},
	})
	if _, err := c.Do(context.Background(), Request{Method: http.MethodGet, Path: "/"}); err != nil {
		t.Fatal(err)
	}

	want := c.RequestHeaders()
	if want["Authorization"] != "Bearer configured" {
		t.Fatalf("helper authorization = %q, want the configured header", want["Authorization"])
	}
	if got.Get("Authorization") != want["Authorization"] {
		t.Fatalf("sent authorization = %q, helper = %q", got.Get("Authorization"), want["Authorization"])
	}
	if got.Get("X-Trace-ID") != want[http.CanonicalHeaderKey("X-Trace-ID")] {
		t.Fatalf("sent trace = %q, helper = %q", got.Get("X-Trace-ID"), want[http.CanonicalHeaderKey("X-Trace-ID")])
	}
	if got.Get("X-Extra") != want["X-Extra"] {
		t.Fatalf("sent extra = %q, helper = %q", got.Get("X-Extra"), want["X-Extra"])
	}
}

func TestRequestHeadersAreCaseInsensitiveAndOwned(t *testing.T) {
	headers := map[string]string{"authorization": "Bearer configured", "x-trace-id": "configured"}
	c := New(Config{APIKey: "default", TraceID: "default", Headers: headers})
	headers["authorization"] = "Bearer changed"
	got := c.RequestHeaders()
	if len(got) != 2 || got["Authorization"] != "Bearer configured" || got["X-Trace-Id"] != "configured" {
		t.Fatalf("headers = %v", got)
	}
	got["Authorization"] = "Bearer returned map changed"
	if c.RequestHeaders()["Authorization"] != "Bearer configured" {
		t.Fatal("returned headers alias client configuration")
	}
}
