package mcp

import (
	"errors"
	"io"
	"net/http"
)

const (
	maxMCPResponseBytes int64 = 16 << 20
	maxMCPStreamBytes   int64 = 64 << 20
	maxMCPErrorBytes    int64 = 64 << 10
)

var errResponseTooLarge = errors.New("mcp: HTTP response exceeds size limit")

type boundedTransport struct {
	base         http.RoundTripper
	successLimit int64
	errorLimit   int64
}

func newBoundedTransport(base http.RoundTripper) *boundedTransport {
	if base == nil {
		base = http.DefaultTransport
	}
	return &boundedTransport{
		base:         base,
		successLimit: maxMCPStreamBytes,
		errorLimit:   maxMCPErrorBytes,
	}
}

func (t *boundedTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	response, err := t.base.RoundTrip(request)
	if err != nil {
		return nil, err
	}
	limit := t.errorLimit
	if response.StatusCode >= 200 && response.StatusCode < 300 {
		limit = t.successLimit
	}
	response.Body = &boundedBody{body: response.Body, remaining: limit}
	return response, nil
}

type boundedBody struct {
	body      io.ReadCloser
	remaining int64
}

func (b *boundedBody) Read(buffer []byte) (int, error) {
	if b.remaining < 0 {
		return 0, errResponseTooLarge
	}
	if int64(len(buffer)) > b.remaining+1 {
		buffer = buffer[:b.remaining+1]
	}
	count, err := b.body.Read(buffer)
	b.remaining -= int64(count)
	if b.remaining < 0 {
		return 0, errResponseTooLarge
	}
	return count, err
}

func (b *boundedBody) Close() error {
	return b.body.Close()
}
