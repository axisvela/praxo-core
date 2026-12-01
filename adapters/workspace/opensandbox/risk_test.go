package opensandbox

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"

	sdk "github.com/alibaba/OpenSandbox/sdks/sandbox/go"
	"github.com/axisvela/praxo-core/v2/pkg/sandbox"
)

type resultSandbox struct {
	sdkSandbox
	result *sdk.Execution
}

func (s resultSandbox) RunCommand(context.Context, sdk.RunCommandRequest) (*sdk.Execution, error) {
	return s.result, nil
}

func TestRejectIncompleteResults(t *testing.T) {
	zero := 0
	for _, result := range []*sdk.Execution{nil, {}, {ExitCode: &zero}, {Complete: &sdk.ExecutionComplete{}}} {
		s := &Session{box: resultSandbox{result: result}}
		if _, err := s.Run(context.Background(), sandbox.Spec{}, []string{"true"}); err == nil {
			t.Fatalf("accepted result %#v", result)
		}
	}
}

type listingSandbox struct {
	sdkSandbox
	entries []sdk.FileInfo
}

func (s listingSandbox) ListDirectory(context.Context, string) ([]sdk.FileInfo, error) {
	return s.entries, nil
}

func TestRejectUnsafeListings(t *testing.T) {
	for _, entries := range [][]sdk.FileInfo{
		{{}}, {{Path: "root", Type: "directory"}}, {{Path: "outside"}},
		{{Path: "root/../outside"}}, {{Path: "root/sub/file"}},
		{{Path: "root/file"}, {Path: "root/./file"}},
	} {
		s := &Session{box: listingSandbox{entries: entries}}
		if _, err := s.List(context.Background(), "root"); err == nil {
			t.Fatalf("accepted listing %v", entries)
		}
	}
}

func TestSDKRedirectProtection(t *testing.T) {
	for _, header := range []string{"", "X-Custom-Key"} {
		t.Run(header, func(t *testing.T) {
			var leaked atomic.Int32
			foreign := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				leaked.Add(1)
			}))
			defer foreign.Close()
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				http.Redirect(w, r, foreign.URL, http.StatusTemporaryRedirect)
			}))
			defer server.Close()
			p := New(Config{Domain: server.URL, APIKey: "test-secret", AuthHeader: header})
			if _, err := p.Attach(context.Background(), "test"); err == nil || !strings.Contains(err.Error(), "cross-origin") {
				t.Fatalf("Attach error = %v", err)
			}
			if leaked.Load() != 0 {
				t.Fatal("redirect reached foreign origin")
			}
		})
	}
}

func TestSDKCommandBoundsAndCompletion(t *testing.T) {
	for _, mode := range []string{"valid", "incomplete", "huge-line", "cumulative", "redirect"} {
		t.Run(mode, func(t *testing.T) {
			var foreignCalls atomic.Int32
			foreign := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				foreignCalls.Add(1)
			}))
			defer foreign.Close()
			var server *httptest.Server
			server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if strings.HasPrefix(r.URL.Path, "/v1/") {
					fmt.Fprintf(w, `{"endpoint":%q}`, server.URL)
					return
				}
				if mode == "redirect" {
					http.Redirect(w, r, foreign.URL, http.StatusTemporaryRedirect)
					return
				}
				w.Header().Set("Content-Type", "text/event-stream")
				if mode == "huge-line" {
					fmt.Fprint(w, `data: {"type":"stdout","text":"`)
					chunk := strings.Repeat("x", 1<<20)
					for i := 0; i < 17; i++ {
						if _, err := io.WriteString(w, chunk); err != nil {
							return
						}
					}
					return
				}
				if mode == "cumulative" {
					chunk := strings.Repeat("x", 1<<20)
					for i := 0; i < 17; i++ {
						if _, err := fmt.Fprintf(w, "data: {\"type\":\"stdout\",\"text\":%q}\n\n", chunk); err != nil {
							return
						}
					}
					return
				}
				fmt.Fprint(w, "data: {\"type\":\"stdout\",\"text\":\"ok\"}\n\ndata: {\"type\":\"stderr\",\"text\":\"err\"}\n\n")
				if mode == "valid" {
					fmt.Fprint(w, "data: {\"type\":\"execution_complete\"}\n\n")
				}
			}))
			defer server.Close()
			p := New(Config{Domain: server.URL, APIKey: "test-secret"})
			s, err := p.Attach(context.Background(), "test")
			if err != nil {
				t.Fatal(err)
			}
			result, err := s.Run(context.Background(), sandbox.Spec{}, []string{"true"})
			if mode == "valid" {
				if err != nil || result.Stdout != "ok" || result.Stderr != "err" || result.ExitCode != 0 {
					t.Fatalf("result=%v err=%v", result, err)
				}
			} else if err == nil {
				t.Fatalf("accepted %s result=%v", mode, result)
			}
			if (mode == "huge-line" || mode == "cumulative") && !strings.Contains(err.Error(), "budget") {
				t.Fatalf("unexpected overflow error: %v", err)
			}
			if foreignCalls.Load() != 0 {
				t.Fatal("stream followed cross-origin redirect")
			}
		})
	}
}

func TestSDKDownloadBudget(t *testing.T) {
	var server *httptest.Server
	server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/v1/") {
			fmt.Fprintf(w, `{"endpoint":%q}`, server.URL)
			return
		}
		chunk := strings.Repeat("x", 1<<20)
		for i := 0; i < 65; i++ {
			if _, err := io.WriteString(w, chunk); err != nil {
				return
			}
		}
	}))
	defer server.Close()
	p := New(Config{Domain: server.URL, APIKey: "test-secret"})
	s, err := p.Attach(context.Background(), "test")
	if err != nil {
		t.Fatal(err)
	}
	data, err := s.Download(context.Background(), "file")
	if err == nil || !strings.Contains(err.Error(), "budget") || data != nil {
		t.Fatalf("len=%d err=%v", len(data), err)
	}
}

func TestBoundedReads(t *testing.T) {
	for _, size := range []int{7, 8, 9} {
		body := &boundedBody{ReadCloser: io.NopCloser(strings.NewReader(strings.Repeat("x", size))), remaining: 8}
		data, err := io.ReadAll(body)
		if len(data) > 8 || (err != nil) != (size > 8) {
			t.Fatalf("size=%d len=%d err=%v", size, len(data), err)
		}
		data, err = readBounded(strings.NewReader(strings.Repeat("x", size)), 8)
		if (err != nil) != (size > 8) || (err != nil && data != nil) {
			t.Fatalf("download size=%d len=%d err=%v", size, len(data), err)
		}
	}
}
