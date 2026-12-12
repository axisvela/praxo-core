// Package httpclient provides a shared, retry-capable HTTP transport for
// boundary adapters and provider clients.
package httpclient

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// Config configures a shared HTTP client.
type Config struct {
	BaseURL     string
	APIKey      string
	Headers     map[string]string
	Timeout     time.Duration
	MaxAttempts int
	// MaxBodyBytes bounds a response body. Zero applies DefaultMaxBodyBytes;
	// a negative value disables the bound.
	MaxBodyBytes int64
	TraceID      string
}

// DefaultMaxBodyBytes bounds response bodies unless Config overrides it.
const DefaultMaxBodyBytes int64 = 32 << 20

// ErrBodyTooLarge reports a response body that exceeded Config.MaxBodyBytes.
var ErrBodyTooLarge = errors.New("httpclient: response body too large")

// Request is an HTTP request for a boundary adapter.
type Request struct {
	Method  string
	Path    string
	Body    []byte
	Headers map[string]string
}

// Response is a decoded HTTP response.
type Response struct {
	Status  int
	Body    []byte
	Headers http.Header
}

// Client is a shared, retry-capable HTTP transport.
type Client struct {
	cfg        Config
	httpClient *http.Client
}

// New creates a Client with sane defaults.
func New(cfg Config) *Client {
	cfg.Headers = maps.Clone(cfg.Headers)
	if cfg.Timeout == 0 {
		cfg.Timeout = 30 * time.Second
	}
	if cfg.MaxAttempts == 0 {
		cfg.MaxAttempts = 3
	}
	if cfg.MaxBodyBytes == 0 {
		cfg.MaxBodyBytes = DefaultMaxBodyBytes
	}
	return &Client{cfg: cfg, httpClient: &http.Client{Timeout: cfg.Timeout, CheckRedirect: rejectCrossOriginRedirect}}
}

// BaseURL returns the configured base URL so an SDK client can be built against
// the same endpoint.
func (c *Client) BaseURL() string { return c.cfg.BaseURL }

// HTTPClient returns the underlying *http.Client (timeout configured).
func (c *Client) HTTPClient() *http.Client { return c.httpClient }

// MaxAttempts returns the configured attempt bound so an SDK client can
// reproduce the shared transport's retry policy.
func (c *Client) MaxAttempts() int { return c.cfg.MaxAttempts }

// RequestHeaders returns the static headers every request carries (bearer auth,
// trace id and configured headers), so an SDK client can reproduce them.
func (c *Client) RequestHeaders() map[string]string {
	headers := make(http.Header, len(c.cfg.Headers)+2)
	if c.cfg.APIKey != "" {
		headers.Set("Authorization", "Bearer "+c.cfg.APIKey)
	}
	if c.cfg.TraceID != "" {
		headers.Set("X-Trace-ID", c.cfg.TraceID)
	}
	for k, v := range c.cfg.Headers {
		headers.Set(k, v)
	}
	if len(headers) == 0 {
		return nil
	}
	out := make(map[string]string, len(headers))
	for name := range headers {
		out[name] = headers.Get(name)
	}
	return out
}

// Do performs a request with retries for idempotent methods on 5xx and transport errors.
func (c *Client) Do(ctx context.Context, req Request) (*Response, error) {
	idempotent := isIdempotentMethod(req.Method)
	attempts := c.cfg.MaxAttempts
	if attempts < 1 {
		attempts = 1
	}
	for i := 0; i < attempts; i++ {
		resp, err := c.doOnce(ctx, req)
		if err != nil {
			if !idempotent || i == attempts-1 {
				return nil, err
			}
			if !sleep(ctx, backoff(i)) {
				return nil, ctx.Err()
			}
			continue
		}
		if idempotent && resp.Status == http.StatusTooManyRequests {
			if i == attempts-1 {
				return resp, nil
			}
			if !sleep(ctx, retryAfter(resp, backoff(i))) {
				return nil, ctx.Err()
			}
			continue
		}
		if resp.Status >= 500 && idempotent {
			if i == attempts-1 {
				return nil, fmt.Errorf("httpclient: request failed with status %d after %d attempts", resp.Status, attempts)
			}
			if !sleep(ctx, backoff(i)) {
				return nil, ctx.Err()
			}
			continue
		}
		return resp, nil
	}
	return nil, fmt.Errorf("httpclient: request failed after %d attempts", attempts)
}

func (c *Client) doOnce(ctx context.Context, req Request) (*Response, error) {
	var body io.Reader
	if req.Body != nil {
		body = bytes.NewReader(req.Body)
	}
	fullURL := strings.TrimRight(c.cfg.BaseURL, "/") + "/" + strings.TrimLeft(req.Path, "/")
	httpReq, err := http.NewRequestWithContext(ctx, req.Method, fullURL, body)
	if err != nil {
		return nil, fmt.Errorf("httpclient: build request: %w", err)
	}
	if req.Body != nil {
		httpReq.Header.Set("Content-Type", "application/json")
	}
	for k, v := range c.RequestHeaders() {
		httpReq.Header.Set(k, v)
	}
	for k, v := range req.Headers {
		httpReq.Header.Set(k, v)
	}
	resp, err := c.httpClient.Do(httpReq)
	if err != nil {
		return nil, fmt.Errorf("httpclient: %w", err)
	}
	defer resp.Body.Close()
	var reader io.Reader = resp.Body
	if c.cfg.MaxBodyBytes > 0 {
		reader = io.LimitReader(resp.Body, c.cfg.MaxBodyBytes+1)
	}
	raw, err := io.ReadAll(reader)
	if err != nil {
		return nil, fmt.Errorf("httpclient: read body: %w", err)
	}
	if c.cfg.MaxBodyBytes > 0 && int64(len(raw)) > c.cfg.MaxBodyBytes {
		return nil, ErrBodyTooLarge
	}
	return &Response{Status: resp.StatusCode, Body: raw, Headers: resp.Header}, nil
}

// DecodeJSON unmarshals a response body into out.
func (r *Response) DecodeJSON(out any) error {
	return json.Unmarshal(r.Body, out)
}

func backoff(i int) time.Duration {
	return time.Duration(i+1) * 100 * time.Millisecond
}

const maxRetryAfter = 30 * time.Second

func retryAfter(resp *Response, fallback time.Duration) time.Duration {
	value := strings.TrimSpace(resp.Headers.Get("Retry-After"))
	if value == "" {
		return fallback
	}
	if seconds, err := strconv.ParseUint(value, 10, 64); err == nil ||
		(errors.Is(err, strconv.ErrRange) && strings.Trim(value, "0123456789") == "") {
		if seconds >= uint64(maxRetryAfter/time.Second) {
			return maxRetryAfter
		}
		return time.Duration(seconds) * time.Second
	}
	if at, err := http.ParseTime(value); err == nil {
		wait := time.Until(at)
		if wait < 0 {
			wait = 0
		}
		return capRetryAfter(wait)
	}
	return fallback
}

func capRetryAfter(d time.Duration) time.Duration {
	if d > maxRetryAfter {
		return maxRetryAfter
	}
	return d
}

// isIdempotentMethod reports whether a request method is safe to re-send.
func isIdempotentMethod(method string) bool {
	switch method {
	case http.MethodGet, http.MethodPut, http.MethodDelete, http.MethodHead, http.MethodOptions:
		return true
	}
	return false
}

func sleep(ctx context.Context, d time.Duration) bool {
	select {
	case <-ctx.Done():
		return false
	case <-time.After(d):
		return true
	}
}

// rejectCrossOriginRedirect refuses redirects that leave the original
// request's origin. Go's default policy re-sends the request body on 307/308
// and keeps caller-set headers such as API keys across hops, so following a
// redirection to another scheme, host, or port could forward credentials or
// prompt data to an endpoint the caller did not configure.
// maxRedirects bounds same-origin redirect chains. Go's default policy is not
// applied when this package installs CheckRedirect, so the hop limit must be
// enforced here as well.
const maxRedirects = 10

func rejectCrossOriginRedirect(req *http.Request, via []*http.Request) error {
	if len(via) > maxRedirects {
		return fmt.Errorf("httpclient: stopped after %d redirects", len(via))
	}
	if len(via) == 0 {
		return nil
	}
	if !sameOrigin(via[0].URL, req.URL) {
		return fmt.Errorf("httpclient: refusing cross-origin redirect to %s", req.URL.Redacted())
	}
	return nil
}

func sameOrigin(a, b *url.URL) bool {
	if a == nil || b == nil {
		return false
	}
	if !strings.EqualFold(a.Scheme, b.Scheme) {
		return false
	}
	return strings.EqualFold(a.Hostname(), b.Hostname()) && originPort(a) == originPort(b)
}

func originPort(u *url.URL) string {
	if p := u.Port(); p != "" {
		return p
	}
	switch strings.ToLower(u.Scheme) {
	case "https":
		return "443"
	case "http":
		return "80"
	}
	return ""
}
