package mcp

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os/exec"
	"strings"
	"time"

	sdk "github.com/modelcontextprotocol/go-sdk/mcp"
)

const (
	clientName    = "praxo-core"
	clientVersion = "2.23.0"
)

var (
	// ErrCommandRequired is returned when a stdio command is missing.
	ErrCommandRequired = errors.New("mcp: command is required")
	// ErrEndpointRequired is returned when a streamable HTTP endpoint is missing.
	ErrEndpointRequired = errors.New("mcp: endpoint is required")
	// ErrHTTPSRequired is returned for a non-loopback, non-HTTPS endpoint.
	ErrHTTPSRequired = errors.New("mcp: endpoint must use https")
)

// ConnectStdio starts cmd and connects to it over stdin/stdout using
// newline-delimited JSON-RPC.
func ConnectStdio(ctx context.Context, cmd *exec.Cmd, opts *sdk.ClientSessionOptions) (*sdk.ClientSession, error) {
	if cmd == nil {
		return nil, ErrCommandRequired
	}
	client := sdk.NewClient(clientImplementation(), nil)
	return client.Connect(ctx, &sdk.CommandTransport{Command: cmd}, opts)
}

// NewStdioGateway connects to a stdio MCP server and exposes its tools.
func NewStdioGateway(ctx context.Context, cmd *exec.Cmd, opts *sdk.ClientSessionOptions) (*Gateway, error) {
	session, err := ConnectStdio(ctx, cmd, opts)
	if err != nil {
		return nil, err
	}
	return gatewayForSession(ctx, session)
}

// ConnectStreamableHTTP connects to an MCP Streamable HTTP endpoint using the
// 2025-03-26 transport. A nil client uses a bounded default HTTP client.
func ConnectStreamableHTTP(ctx context.Context, endpoint string, httpClient *http.Client, opts *sdk.ClientSessionOptions) (*sdk.ClientSession, error) {
	if strings.TrimSpace(endpoint) == "" {
		return nil, ErrEndpointRequired
	}
	parsed, err := url.Parse(endpoint)
	if err != nil {
		return nil, fmt.Errorf("mcp: invalid endpoint: %w", err)
	}
	if parsed.Scheme != "https" && !loopbackHost(parsed.Hostname()) {
		return nil, fmt.Errorf("%w: %q", ErrHTTPSRequired, parsed.Scheme)
	}
	if httpClient == nil {
		httpClient = defaultHTTPClient()
	}
	client := sdk.NewClient(clientImplementation(), nil)
	transport := &sdk.StreamableClientTransport{
		Endpoint:   endpoint,
		HTTPClient: withRedirectPolicy(httpClient),
	}
	return client.Connect(ctx, transport, opts)
}

func defaultHTTPClient() *http.Client {
	transport := &http.Transport{
		Proxy: http.ProxyFromEnvironment,
		DialContext: (&net.Dialer{
			Timeout:   10 * time.Second,
			KeepAlive: 30 * time.Second,
		}).DialContext,
		ForceAttemptHTTP2:     true,
		MaxIdleConns:          100,
		IdleConnTimeout:       90 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ExpectContinueTimeout: 1 * time.Second,
		ResponseHeaderTimeout: 30 * time.Second,
	}
	return &http.Client{Transport: transport}
}

// withRedirectPolicy returns a shallow copy of base whose redirect handling
// re-applies the transport policy to every hop. The initial endpoint check is
// otherwise bypassed when a redirect points at non-loopback plaintext or an
// internal address, so a per-hop https-or-loopback check keeps the guarantee.
// A caller-supplied CheckRedirect still runs first.
func withRedirectPolicy(base *http.Client) *http.Client {
	clone := *base
	clone.Transport = newBoundedTransport(base.Transport)
	previous := base.CheckRedirect
	const maxRedirects = 10
	clone.CheckRedirect = func(req *http.Request, via []*http.Request) error {
		if previous != nil {
			if err := previous(req, via); err != nil {
				return err
			}
		}
		if len(via) >= maxRedirects {
			return fmt.Errorf("mcp: stopped after %d redirects", maxRedirects)
		}
		if req.URL.Scheme != "https" && !loopbackHost(req.URL.Hostname()) {
			return fmt.Errorf("%w: redirect to %q", ErrHTTPSRequired, req.URL.Scheme)
		}
		if len(via) == 0 || !sameOrigin(via[0].URL, req.URL) {
			return errors.New("mcp: redirect target must match endpoint origin")
		}
		return nil
	}
	return &clone
}

func sameOrigin(left, right *url.URL) bool {
	return strings.EqualFold(left.Scheme, right.Scheme) &&
		strings.EqualFold(left.Hostname(), right.Hostname()) &&
		effectivePort(left) == effectivePort(right)
}

func effectivePort(value *url.URL) string {
	if port := value.Port(); port != "" {
		return port
	}
	switch strings.ToLower(value.Scheme) {
	case "https":
		return "443"
	case "http":
		return "80"
	default:
		return ""
	}
}

// NewStreamableHTTPGateway connects to a Streamable HTTP MCP server and exposes
// its tools.
func NewStreamableHTTPGateway(ctx context.Context, endpoint string, httpClient *http.Client, opts *sdk.ClientSessionOptions) (*Gateway, error) {
	session, err := ConnectStreamableHTTP(ctx, endpoint, httpClient, opts)
	if err != nil {
		return nil, err
	}
	return gatewayForSession(ctx, session)
}

func gatewayForSession(ctx context.Context, session *sdk.ClientSession) (*Gateway, error) {
	gateway, err := NewGateway(ctx, session)
	if err != nil {
		_ = session.Close()
		return nil, err
	}
	return gateway, nil
}

func clientImplementation() *sdk.Implementation {
	return &sdk.Implementation{Name: clientName, Version: clientVersion}
}

func loopbackHost(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}
