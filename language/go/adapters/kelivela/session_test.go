package kelivela

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/axisvela/kelivela-open/sdk/go"
	"github.com/axisvela/praxo-core-go/v2/pkg/sandbox"
	"github.com/axisvela/praxo-core-go/v2/pkg/vfs"
)

func writeJSON(w http.ResponseWriter, value any) {
	_ = json.NewEncoder(w).Encode(value)
}

func writeNotFound(w http.ResponseWriter) {
	w.WriteHeader(http.StatusNotFound)
	writeJSON(w, map[string]any{"error": kelivela.APIError{Code: "NOT_FOUND", Message: "missing"}})
}

func testServer(t *testing.T) *httptest.Server {
	t.Helper()
	state := "creating"
	files := map[string][]byte{}
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		target := r.URL.Query().Get("path")
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/info":
			writeJSON(w, kelivela.Info{ProtocolVersion: "1", Capabilities: []string{"files.read"}})
		case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes":
			state = "ready"
			writeJSON(w, kelivela.Sandbox{ID: "sbx-1", State: "creating", Revision: 1})
		case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/attach":
			writeJSON(w, kelivela.Sandbox{ID: "sbx-1", State: "ready", Revision: 2})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1":
			writeJSON(w, kelivela.Sandbox{ID: "sbx-1", State: state, Revision: 2})
		case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/operations":
			writeJSON(w, kelivela.Operation{ID: "op-1", SandboxID: "sbx-1", Kind: "command", State: "queued"})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/operations/op-1":
			exit := 0
			writeJSON(w, kelivela.Operation{
				ID: "op-1", SandboxID: "sbx-1", Kind: "command", State: "succeeded",
				ExitCode: &exit, Stdout: "ok",
			})
		case r.Method == http.MethodPut && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/files":
			var body map[string]string
			_ = json.NewDecoder(r.Body).Decode(&body)
			files[target], _ = base64.StdEncoding.DecodeString(body["contentBase64"])
			writeJSON(w, kelivela.FileEntry{Path: target, Name: target, Size: int64(len(files[target]))})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/files":
			data, ok := files[target]
			if !ok {
				writeNotFound(w)
				return
			}
			writeJSON(w, kelivela.FileContent{
				Path: target, Name: target, Size: int64(len(data)),
				ContentBase64: base64.StdEncoding.EncodeToString(data),
			})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/entries":
			entries := []kelivela.FileEntry{}
			for name, data := range files {
				if strings.HasPrefix(name, target) {
					entries = append(entries, kelivela.FileEntry{Path: name, Name: name, Size: int64(len(data))})
				}
			}
			writeJSON(w, map[string]any{"entries": entries})
		case r.Method == http.MethodDelete && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/files":
			if r.URL.Query().Get("recursive") == "true" {
				for name := range files {
					if strings.HasPrefix(name, target) {
						delete(files, name)
					}
				}
			} else if _, ok := files[target]; ok {
				delete(files, target)
			} else {
				writeNotFound(w)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes/sbx-1/close":
			state = "closed"
			writeJSON(w, kelivela.Sandbox{ID: "sbx-1", State: "closing", Revision: 3})
		default:
			http.NotFound(w, r)
		}
	}))
}

func newTestClient(t *testing.T, server *httptest.Server) *Client {
	t.Helper()
	client, err := New(Config{
		Endpoint: server.URL, Token: "token", TemplateID: "reference", TemplateVersion: "1",
		TTL: time.Minute, Capabilities: []string{"files.read", "files.write", "commands.execute"},
		Requirements: kelivela.Controls{Network: "deny", Isolation: "none"},
		Cleanup:      CleanupDestroy, HTTP: server.Client(),
	})
	if err != nil {
		t.Fatal(err)
	}
	return client
}

func TestSessionFlow(t *testing.T) {
	server := testServer(t)
	defer server.Close()
	client := newTestClient(t, server)
	ctx := context.Background()

	info, err := client.Info(ctx)
	if err != nil || info.ProtocolVersion != "1" {
		t.Fatalf("info = %#v err=%v", info, err)
	}
	session, err := client.Open(ctx, "create")
	if err != nil {
		t.Fatal(err)
	}
	if session.ID() != "sbx-1" {
		t.Fatalf("id = %s", session.ID())
	}
	attached, err := client.Attach(ctx, "sbx-1")
	if err != nil || attached.ID() != "sbx-1" {
		t.Fatalf("attach = %#v err=%v", attached, err)
	}
	result, err := session.Run(ctx, sandbox.Spec{Timeout: time.Second}, []string{"echo", "ok"})
	if err != nil || result.Stdout != "ok" {
		t.Fatalf("run = %#v err=%v", result, err)
	}
	execResult, err := session.Execute(ctx, []string{"echo", "ok"}, "")
	if err != nil || execResult.Stdout != "ok" {
		t.Fatalf("execute = %#v err=%v", execResult, err)
	}
	if err := session.Upload(ctx, "note.txt", []byte("hello")); err != nil {
		t.Fatal(err)
	}
	if err := session.Write(ctx, "dir/a.txt", []byte("world")); err != nil {
		t.Fatal(err)
	}
	data, err := session.Download(ctx, "note.txt")
	if err != nil || string(data) != "hello" {
		t.Fatalf("download = %q err=%v", data, err)
	}
	stat, err := session.Stat(ctx, "note.txt")
	if err != nil || stat.Size != 5 || stat.IsDir {
		t.Fatalf("stat file = %#v err=%v", stat, err)
	}
	dirStat, err := session.Stat(ctx, "dir")
	if err != nil || !dirStat.IsDir {
		t.Fatalf("stat dir = %#v err=%v", dirStat, err)
	}
	entries, err := session.List(ctx, "")
	if err != nil || len(entries) != 2 {
		t.Fatalf("list = %#v err=%v", entries, err)
	}
	matches, err := session.Glob(ctx, "*.txt")
	if err != nil || len(matches) != 1 || matches[0] != "note.txt" {
		t.Fatalf("glob = %#v err=%v", matches, err)
	}
	recursive, err := session.Glob(ctx, "**/*.txt")
	if err != nil || len(recursive) != 2 {
		t.Fatalf("recursive glob = %#v err=%v", recursive, err)
	}
	grep, err := session.Grep(ctx, "hello", "")
	if err != nil || len(grep) != 1 || grep[0].Path != "note.txt" {
		t.Fatalf("grep = %#v err=%v", grep, err)
	}
	if err := session.Delete(ctx, "note.txt", false); err != nil {
		t.Fatal(err)
	}
	if _, err := session.Read(ctx, "note.txt"); !errors.Is(err, vfs.ErrNotFound) {
		t.Fatalf("read deleted err=%v", err)
	}
	if err := session.Delete(ctx, "dir", true); err != nil {
		t.Fatal(err)
	}
	if err := session.Close(ctx); err != nil {
		t.Fatal(err)
	}
}

func TestConfigValidation(t *testing.T) {
	if _, err := New(Config{}); err == nil {
		t.Fatal("expected invalid config")
	}
}
