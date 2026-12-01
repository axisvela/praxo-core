package opensandbox

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	opensandboxsdk "github.com/alibaba/OpenSandbox/sdks/sandbox/go"
)

const maxCommandBytes = 16 << 20
const maxDownloadBytes = 64 << 20
const maxResponseBytes = 4 << 20

type responseLimitKey struct{}

func boundedHTTPClient() *http.Client {
	base := opensandboxsdk.DefaultTransport()
	stream := base.Clone()
	stream.DisableKeepAlives = true
	stream.ResponseHeaderTimeout = 30 * time.Second
	return &http.Client{
		Transport: boundedTransport{base: base, stream: stream},
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= 10 {
				return errors.New("opensandbox: stopped after 10 redirects")
			}
			if len(via) > 0 && (req.URL.Scheme != via[0].URL.Scheme || req.URL.Host != via[0].URL.Host) {
				return errors.New("opensandbox: refusing cross-origin redirect")
			}
			return nil
		},
	}
}

type boundedTransport struct {
	base   http.RoundTripper
	stream http.RoundTripper
}

func (t boundedTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	transport := t.base
	limit := int64(maxResponseBytes)
	if value, ok := req.Context().Value(responseLimitKey{}).(int64); ok {
		limit = value
		if value == maxCommandBytes && t.stream != nil {
			transport = t.stream
		}
	}
	response, err := transport.RoundTrip(req)
	if err != nil {
		return nil, err
	}
	response.Body = &boundedBody{ReadCloser: response.Body, remaining: limit}
	return response, nil
}

type boundedBody struct {
	io.ReadCloser
	remaining int64
}

func (b *boundedBody) Read(p []byte) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}
	if b.remaining == 0 {
		var probe [1]byte
		n, err := b.ReadCloser.Read(probe[:])
		if n > 0 {
			return 0, errors.New("opensandbox: response byte budget exceeded")
		}
		return 0, err
	}
	if int64(len(p)) > b.remaining {
		p = p[:b.remaining]
	}
	n, err := b.ReadCloser.Read(p)
	b.remaining -= int64(n)
	return n, err
}

func readBounded(reader io.Reader, limit int64) ([]byte, error) {
	data, err := io.ReadAll(io.LimitReader(reader, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, fmt.Errorf("opensandbox: download exceeds %d bytes", limit)
	}
	return data, nil
}

func runBounded(ctx context.Context, box *opensandboxsdk.Sandbox, request opensandboxsdk.RunCommandRequest) (*opensandboxsdk.Execution, error) {
	ctx = context.WithValue(ctx, responseLimitKey{}, int64(maxCommandBytes))
	var stdout, stderr strings.Builder
	total := 0
	appendOutput := func(builder *strings.Builder, message opensandboxsdk.OutputMessage) error {
		if len(message.Text) > maxCommandBytes-total {
			return errors.New("opensandbox: command output byte budget exceeded")
		}
		total += len(message.Text)
		builder.WriteString(message.Text)
		return nil
	}
	execution, err := box.RunCommandWithOpts(ctx, request, &opensandboxsdk.ExecutionHandlers{
		SkipAccumulation: true,
		OnStdout:         func(message opensandboxsdk.OutputMessage) error { return appendOutput(&stdout, message) },
		OnStderr:         func(message opensandboxsdk.OutputMessage) error { return appendOutput(&stderr, message) },
	})
	if err != nil {
		return nil, err
	}
	execution.Stdout = []opensandboxsdk.OutputMessage{{Text: stdout.String()}}
	execution.Stderr = []opensandboxsdk.OutputMessage{{Text: stderr.String()}}
	return execution, nil
}
