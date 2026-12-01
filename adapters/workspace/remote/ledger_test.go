package remote

import (
	"path/filepath"
	"testing"
)

func TestFileLedgerPersistsRecords(t *testing.T) {
	path := filepath.Join(t.TempDir(), "ledger.json")
	first, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := first.Put("operation", "alice\x00c1", IdemRecord{Digest: "digest", Target: "op-1"}); err != nil {
		t.Fatal(err)
	}
	second, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	record, ok, err := second.Get("operation", "alice\x00c1")
	if err != nil {
		t.Fatal(err)
	}
	if !ok || record.Digest != "digest" || record.Target != "op-1" {
		t.Fatalf("record = %#v ok = %v", record, ok)
	}
}

func TestRestartRejectsDuplicateCommand(t *testing.T) {
	path := filepath.Join(t.TempDir(), "ledger.json")
	first, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	firstService := NewServiceWithLedger(&immediateBackend{}, first)
	session := mustCreateSession(t, firstService, "alice", "s1")
	request := SubmitCommandRequest{IdempotencyKey: "c1", Argv: []string{"echo", "one"}}
	if _, err := firstService.SubmitCommand(testContext, "alice", session.ID, request); err != nil {
		t.Fatal(err)
	}

	second, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	backend := &immediateBackend{}
	secondService := NewServiceWithLedger(backend, second)
	_, err = secondService.SubmitCommand(testContext, "alice", session.ID, request)
	requireCode(t, err, CodeConflict)
	if backend.calls.Load() != 0 {
		t.Fatalf("backend calls = %d, want 0", backend.calls.Load())
	}
	_, err = secondService.GetOperation(testContext, "alice", "op-1")
	requireCode(t, err, CodeNotFound)
}

func TestRestartRejectsDuplicateCreate(t *testing.T) {
	path := filepath.Join(t.TempDir(), "ledger.json")
	first, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	firstService := NewServiceWithLedger(&immediateBackend{}, first)
	if _, err := firstService.CreateSession(testContext, "alice", CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000}); err != nil {
		t.Fatal(err)
	}
	second, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	secondService := NewServiceWithLedger(&immediateBackend{}, second)
	_, err = secondService.CreateSession(testContext, "alice", CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	requireCode(t, err, CodeConflict)
}

func TestRestartRejectsDuplicateCancel(t *testing.T) {
	path := filepath.Join(t.TempDir(), "ledger.json")
	first, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	firstService := NewServiceWithLedger(&immediateBackend{}, first)
	session := mustCreateSession(t, firstService, "alice", "s1")
	op := mustSubmit(t, firstService, "alice", session.ID, "c1", "echo", "one")
	if _, err := firstService.Cancel(testContext, "alice", op.ID, "cancel-1"); err != nil {
		t.Fatal(err)
	}
	second, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	secondService := NewServiceWithLedger(&immediateBackend{}, second)
	_, err = secondService.Cancel(testContext, "alice", op.ID, "cancel-1")
	requireCode(t, err, CodeConflict)
}

func TestRestartRejectsDuplicateClose(t *testing.T) {
	path := filepath.Join(t.TempDir(), "ledger.json")
	first, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	firstService := NewServiceWithLedger(&immediateBackend{}, first)
	session := mustCreateSession(t, firstService, "alice", "s1")
	if _, err := firstService.CloseSession(testContext, "alice", session.ID, "close-1"); err != nil {
		t.Fatal(err)
	}
	second, err := NewFileLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	secondService := NewServiceWithLedger(&immediateBackend{}, second)
	_, err = secondService.CloseSession(testContext, "alice", session.ID, "close-1")
	requireCode(t, err, CodeConflict)
}
