package remote

import (
	"context"
	"errors"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/axisvela/praxo-core/v2/pkg/sandbox"
	"github.com/axisvela/praxo-core/v2/pkg/tool"
	"github.com/axisvela/praxo-core/v2/pkg/vfs"
	"github.com/axisvela/praxo-core/v2/pkg/vfs/vfstools"
)

func newRemoteSession(t *testing.T) (*RemoteSession, *Client) {
	t.Helper()
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	t.Cleanup(server.Close)
	client := newTestClient(t, server.URL, "token")
	session, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	return client.Session(session.ID), client
}

func TestRemoteSessionVFSAndRun(t *testing.T) {
	session, _ := newRemoteSession(t)
	if err := session.Write(testContext, "notes/a.txt", []byte("hello world")); err != nil {
		t.Fatal(err)
	}
	data, err := session.Read(testContext, "notes/a.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "hello world" {
		t.Fatalf("data = %q", data)
	}
	stat, err := session.Stat(testContext, "notes/a.txt")
	if err != nil {
		t.Fatal(err)
	}
	if stat.IsDir || stat.Size != 11 || stat.Name != "a.txt" {
		t.Fatalf("stat = %#v", stat)
	}
	dirStat, err := session.Stat(testContext, "notes")
	if err != nil {
		t.Fatal(err)
	}
	if !dirStat.IsDir {
		t.Fatalf("dir stat = %#v", dirStat)
	}
	entries, err := session.List(testContext, "notes")
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Path != "notes/a.txt" {
		t.Fatalf("entries = %#v", entries)
	}
	paths, err := session.Glob(testContext, "**/*.txt")
	if err != nil {
		t.Fatal(err)
	}
	if len(paths) != 1 || paths[0] != "notes/a.txt" {
		t.Fatalf("paths = %#v", paths)
	}
	matches, err := session.Grep(testContext, "hello", "notes")
	if err != nil {
		t.Fatal(err)
	}
	if len(matches) != 1 || matches[0].Path != "notes/a.txt" || matches[0].Line != 1 {
		t.Fatalf("matches = %#v", matches)
	}
	result, err := session.Run(testContext, sandbox.Spec{}, []string{"echo", "ok"})
	if err != nil {
		t.Fatal(err)
	}
	if result.ExitCode != 0 || result.Stdout != "echo ok" {
		t.Fatalf("result = %#v", result)
	}
	if err := session.Delete(testContext, "notes/a.txt", false); err != nil {
		t.Fatal(err)
	}
	if _, err := session.Stat(testContext, "notes/a.txt"); !errors.Is(err, vfs.ErrNotFound) {
		t.Fatalf("stat after delete = %v, want ErrNotFound", err)
	}
}

func TestRemoteSessionDeleteDirectory(t *testing.T) {
	session, _ := newRemoteSession(t)
	if err := session.Write(testContext, "dir/a.txt", []byte("a")); err != nil {
		t.Fatal(err)
	}
	if err := session.Write(testContext, "dir/b.txt", []byte("b")); err != nil {
		t.Fatal(err)
	}
	requireCode(t, session.Delete(testContext, "dir", false), CodeConflict)
	if err := session.Delete(testContext, "dir", true); err != nil {
		t.Fatal(err)
	}
	if _, err := session.List(testContext, "dir"); !errors.Is(err, vfs.ErrNotFound) {
		t.Fatalf("list after delete = %v, want ErrNotFound", err)
	}
}

func TestRemoteSessionVFSTools(t *testing.T) {
	session, _ := newRemoteSession(t)
	byName := map[string]tool.Tool{}
	for _, item := range vfstools.Tools(session) {
		byName[item.Name()] = item
	}
	if _, err := byName["fs.write"].Invoke(testContext, map[string]any{"path": "notes/b.txt", "content": "hello tools"}); err != nil {
		t.Fatal(err)
	}
	readResult, err := byName["fs.read"].Invoke(testContext, map[string]any{"path": "notes/b.txt"})
	if err != nil {
		t.Fatal(err)
	}
	if readResult != "hello tools" {
		t.Fatalf("read = %#v", readResult)
	}
	globResult, err := byName["fs.glob"].Invoke(testContext, map[string]any{"pattern": "**/*.txt"})
	if err != nil {
		t.Fatal(err)
	}
	paths, ok := globResult.([]string)
	if !ok || len(paths) != 1 || paths[0] != "notes/b.txt" {
		t.Fatalf("glob = %#v", globResult)
	}
	grepResult, err := byName["fs.grep"].Invoke(testContext, map[string]any{"pattern": "hello", "path": "notes"})
	if err != nil {
		t.Fatal(err)
	}
	matches, ok := grepResult.([]vfs.Match)
	if !ok || len(matches) != 1 {
		t.Fatalf("grep = %#v", grepResult)
	}
	execResult, err := byName["fs.execute"].Invoke(testContext, map[string]any{"command": []any{"echo", "ok"}})
	if err != nil {
		t.Fatal(err)
	}
	execValue, ok := execResult.(vfs.Result)
	if !ok || execValue.Stdout != "echo ok" {
		t.Fatalf("execute = %#v", execResult)
	}
	if _, err := byName["fs.delete"].Invoke(testContext, map[string]any{"path": "notes/b.txt"}); err != nil {
		t.Fatal(err)
	}
}

func TestRunReportsUnknownOutcomeWhenStopUnconfirmed(t *testing.T) {
	backend := newBlockingBackend(false)
	svc := NewService(backend)
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")
	session, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	remote := client.Session(session.ID)
	ctx, cancel := context.WithTimeout(testContext, 250*time.Millisecond)
	defer cancel()
	_, err = remote.Run(ctx, sandbox.Spec{}, []string{"sleep"})
	requireCode(t, err, CodeOutcomeUnknown)
	var failure *Error
	if !errors.As(err, &failure) || failure.OperationID == "" {
		t.Fatalf("error = %v, want operation id", err)
	}
	close(backend.release)
	<-backend.done
	final, err := client.GetOperation(testContext, failure.OperationID)
	if err != nil {
		t.Fatal(err)
	}
	if final.State != OperationOutcomeUnknown {
		t.Fatalf("state = %s, want outcome_unknown", final.State)
	}
}
