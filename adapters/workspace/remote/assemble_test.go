package remote

import (
	"net/http/httptest"
	"testing"

	"github.com/axisvela/praxo-core/v2/pkg/tool"
	"github.com/axisvela/praxo-core/v2/pkg/vfs"
)

func toolNames(tools []tool.Tool) map[string]bool {
	names := map[string]bool{}
	for _, item := range tools {
		names[item.Name()] = true
	}
	return names
}

func toolByName(t *testing.T, tools []tool.Tool, name string) tool.Tool {
	t.Helper()
	for _, item := range tools {
		if item.Name() == name {
			return item
		}
	}
	t.Fatalf("missing tool %s", name)
	return nil
}

func TestAssembleReadOnlyFiltersTools(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")

	cfg := testConfig(server.URL)
	cfg.Files = FilesRead
	cfg.Execute = false
	assembly, err := client.Assemble(testContext, cfg, "read-only")
	if err != nil {
		t.Fatal(err)
	}
	names := toolNames(assembly.Tools)
	for _, want := range []string{"fs.list", "fs.read", "fs.glob", "fs.grep"} {
		if !names[want] {
			t.Fatalf("missing %s in %#v", want, names)
		}
	}
	for _, unwanted := range []string{"fs.write", "fs.edit", "fs.delete", "fs.execute"} {
		if names[unwanted] {
			t.Fatalf("unexpected %s in %#v", unwanted, names)
		}
	}
}

func TestAssembleReadWriteExecuteAndDestroy(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")

	assembly, err := client.Assemble(testContext, testConfig(server.URL), "read-write")
	if err != nil {
		t.Fatal(err)
	}
	names := toolNames(assembly.Tools)
	for _, want := range []string{"fs.write", "fs.edit", "fs.delete", "fs.execute"} {
		if !names[want] {
			t.Fatalf("missing %s in %#v", want, names)
		}
	}
	if _, err := toolByName(t, assembly.Tools, "fs.write").Invoke(testContext, map[string]any{
		"path": "note.txt", "content": "hello",
	}); err != nil {
		t.Fatal(err)
	}
	read, err := toolByName(t, assembly.Tools, "fs.read").Invoke(testContext, map[string]any{"path": "note.txt"})
	if err != nil {
		t.Fatal(err)
	}
	if read != "hello" {
		t.Fatalf("read = %#v", read)
	}
	executed, err := toolByName(t, assembly.Tools, "fs.execute").Invoke(testContext, map[string]any{
		"command": []any{"echo", "ok"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if result, ok := executed.(vfs.Result); !ok || result.Stdout != "echo ok" {
		t.Fatalf("execute = %#v", executed)
	}
	if err := assembly.Close(testContext, "close-assembly"); err != nil {
		t.Fatal(err)
	}
	metadata, err := client.GetSession(testContext, assembly.Session.ID())
	if err != nil {
		t.Fatal(err)
	}
	if metadata.State != StateClosed {
		t.Fatalf("state = %s, want closed", metadata.State)
	}
	_, _, err = client.ReadFile(testContext, assembly.Session.ID(), "note.txt")
	requireCode(t, err, CodeConflict)
}

func TestAssembleAttachDetachDoesNotDestroy(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")

	created, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	cfg := testConfig(server.URL)
	cfg.SessionMode = SessionModeAttach
	cfg.SessionID = created.ID
	cfg.Cleanup = CleanupDetach
	assembly, err := client.Assemble(testContext, cfg, "")
	if err != nil {
		t.Fatal(err)
	}
	if err := assembly.Session.Write(testContext, "attached.txt", []byte("ok")); err != nil {
		t.Fatal(err)
	}
	if err := assembly.Close(testContext, ""); err != nil {
		t.Fatal(err)
	}
	metadata, err := client.GetSession(testContext, created.ID)
	if err != nil {
		t.Fatal(err)
	}
	if metadata.State != StateReady {
		t.Fatalf("state = %s, want ready", metadata.State)
	}
	data, _, err := client.ReadFile(testContext, created.ID, "attached.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "ok" {
		t.Fatalf("data = %q", data)
	}
}
