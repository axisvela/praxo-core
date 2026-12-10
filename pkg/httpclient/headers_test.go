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
	if got.Get("X-Trace-ID") != want["X-Trace-ID"] {
		t.Fatalf("sent trace = %q, helper = %q", got.Get("X-Trace-ID"), want["X-Trace-ID"])
	}
	if got.Get("X-Extra") != want["X-Extra"] {
		t.Fatalf("sent extra = %q, helper = %q", got.Get("X-Extra"), want["X-Extra"])
	}
}
