package remote

import (
	"testing"

	"github.com/axisvela/praxo-core/adapters/workspace/fake"
)

func TestProviderBridgeSessionFilesAndRun(t *testing.T) {
	service := NewServiceWithProvider(fake.NewProvider())
	session := mustCreateSession(t, service, "alice", "provider-session")

	if _, err := service.WriteFile(testContext, "alice", session.ID, "nested/note.txt", []byte("hello"), ""); err != nil {
		t.Fatal(err)
	}
	data, entry, err := service.ReadFile(testContext, "alice", session.ID, "nested/note.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "hello" || entry.Size != 5 {
		t.Fatalf("data = %q entry = %#v", data, entry)
	}
	entries, err := service.ListEntries(testContext, "alice", session.ID, "nested")
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Path != "nested/note.txt" {
		t.Fatalf("entries = %#v", entries)
	}

	operation := mustSubmit(t, service, "alice", session.ID, "c1", "echo", "ok")
	service.Start(operation.ID)
	final, err := service.GetOperation(testContext, "alice", operation.ID)
	if err != nil {
		t.Fatal(err)
	}
	if final.State != OperationSucceeded || final.Stdout != "echo ok" {
		t.Fatalf("operation = %#v", final)
	}

	closed, err := service.CloseSession(testContext, "alice", session.ID, "close-1")
	if err != nil {
		t.Fatal(err)
	}
	if closed.State != StateClosed {
		t.Fatalf("state = %s, want closed", closed.State)
	}
	if _, _, err := service.ReadFile(testContext, "alice", session.ID, "nested/note.txt"); err == nil {
		t.Fatal("expected closed session read to fail")
	}
}

func TestProviderBridgeRejectsConditionalWrite(t *testing.T) {
	service := NewServiceWithProvider(fake.NewProvider())
	session := mustCreateSession(t, service, "alice", "provider-session")
	_, err := service.WriteFile(testContext, "alice", session.ID, "note.txt", []byte("hello"), "1")
	requireCode(t, err, CodeConflict)
}
