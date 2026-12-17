package mcp

import (
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(request *http.Request) (*http.Response, error) {
	return f(request)
}

func responseWith(status int, body string) *http.Response {
	return &http.Response{
		StatusCode: status,
		Body:       io.NopCloser(strings.NewReader(body)),
	}
}

func TestBoundedTransportAcceptsExactLimit(t *testing.T) {
	transport := &boundedTransport{
		base: roundTripFunc(func(*http.Request) (*http.Response, error) {
			return responseWith(http.StatusOK, "abcd"), nil
		}),
		successLimit: 4,
		errorLimit:   2,
	}
	request, _ := http.NewRequest(http.MethodGet, "http://example.test", nil)
	response, err := transport.RoundTrip(request)
	if err != nil {
		t.Fatalf("round trip: %v", err)
	}
	body, err := io.ReadAll(response.Body)
	if err != nil || string(body) != "abcd" {
		t.Fatalf("body=%q err=%v", body, err)
	}
}

func TestBoundedTransportRejectsOversizedResponse(t *testing.T) {
	transport := &boundedTransport{
		base: roundTripFunc(func(*http.Request) (*http.Response, error) {
			return responseWith(http.StatusOK, "abcde"), nil
		}),
		successLimit: 4,
		errorLimit:   2,
	}
	request, _ := http.NewRequest(http.MethodGet, "http://example.test", nil)
	response, err := transport.RoundTrip(request)
	if err != nil {
		t.Fatalf("round trip: %v", err)
	}
	_, err = io.ReadAll(response.Body)
	if !errors.Is(err, errResponseTooLarge) {
		t.Fatalf("err=%v, want errResponseTooLarge", err)
	}
}

func TestBoundedTransportBoundsErrorBody(t *testing.T) {
	transport := &boundedTransport{
		base: roundTripFunc(func(*http.Request) (*http.Response, error) {
			return responseWith(http.StatusInternalServerError, "abc"), nil
		}),
		successLimit: 4,
		errorLimit:   2,
	}
	request, _ := http.NewRequest(http.MethodGet, "http://example.test", nil)
	response, err := transport.RoundTrip(request)
	if err != nil {
		t.Fatalf("round trip: %v", err)
	}
	_, err = io.ReadAll(response.Body)
	if !errors.Is(err, errResponseTooLarge) {
		t.Fatalf("err=%v, want errResponseTooLarge", err)
	}
}
