package remote

import (
	"path/filepath"
	"testing"
)

func TestFileOperationStorePersistsRecords(t *testing.T) {
	path := filepath.Join(t.TempDir(), "operations.json")
	first, err := NewFileOperationStore(path)
	if err != nil {
		t.Fatal(err)
	}
	exitCode := 0
	record := StoredOperation{
		Operation: Operation{ID: "op-1", Kind: "command", State: OperationSucceeded, ExitCode: &exitCode, Stdout: "ok"},
		Owner:     "alice",
	}
	if err := first.Put(record); err != nil {
		t.Fatal(err)
	}
	second, err := NewFileOperationStore(path)
	if err != nil {
		t.Fatal(err)
	}
	loaded, err := second.Load()
	if err != nil {
		t.Fatal(err)
	}
	if len(loaded) != 1 || loaded[0].Operation.Stdout != "ok" || loaded[0].Owner != "alice" {
		t.Fatalf("loaded = %#v", loaded)
	}
}

func TestOperationStoreRestoresCompletedResult(t *testing.T) {
	dir := t.TempDir()
	ledgerPath := filepath.Join(dir, "ledger.json")
	operationPath := filepath.Join(dir, "operations.json")
	firstLedger, err := NewFileLedger(ledgerPath)
	if err != nil {
		t.Fatal(err)
	}
	firstOperations, err := NewFileOperationStore(operationPath)
	if err != nil {
		t.Fatal(err)
	}
	first, err := NewServiceWithStores(&immediateBackend{}, firstLedger, firstOperations)
	if err != nil {
		t.Fatal(err)
	}
	session := mustCreateSession(t, first, "alice", "s1")
	request := SubmitCommandRequest{IdempotencyKey: "c1", Argv: []string{"echo", "one"}}
	op, err := first.SubmitCommand(testContext, "alice", session.ID, request)
	if err != nil {
		t.Fatal(err)
	}
	first.Start(op.ID)

	secondLedger, err := NewFileLedger(ledgerPath)
	if err != nil {
		t.Fatal(err)
	}
	secondOperations, err := NewFileOperationStore(operationPath)
	if err != nil {
		t.Fatal(err)
	}
	second, err := NewServiceWithStores(&immediateBackend{}, secondLedger, secondOperations)
	if err != nil {
		t.Fatal(err)
	}
	restored, err := second.GetOperation(testContext, "alice", op.ID)
	if err != nil {
		t.Fatal(err)
	}
	if restored.State != OperationSucceeded || restored.Stdout != "echo one" {
		t.Fatalf("restored = %#v", restored)
	}
	if restored.ExitCode == nil || *restored.ExitCode != 0 {
		t.Fatalf("exit code = %#v", restored.ExitCode)
	}
	again, err := second.SubmitCommand(testContext, "alice", session.ID, request)
	if err != nil {
		t.Fatal(err)
	}
	if again.ID != op.ID {
		t.Fatalf("id = %s, want %s", again.ID, op.ID)
	}
	_, err = second.SubmitCommand(testContext, "alice", "different-session", request)
	requireCode(t, err, CodeConflict)
}

func TestOperationStoreMarksInterruptedRunningUnknown(t *testing.T) {
	dir := t.TempDir()
	ledgerPath := filepath.Join(dir, "ledger.json")
	operationPath := filepath.Join(dir, "operations.json")
	backend := newBlockingBackend(false)
	firstLedger, err := NewFileLedger(ledgerPath)
	if err != nil {
		t.Fatal(err)
	}
	firstOperations, err := NewFileOperationStore(operationPath)
	if err != nil {
		t.Fatal(err)
	}
	first, err := NewServiceWithStores(backend, firstLedger, firstOperations)
	if err != nil {
		t.Fatal(err)
	}
	session := mustCreateSession(t, first, "alice", "s1")
	op := mustSubmit(t, first, "alice", session.ID, "c1", "sleep")
	go first.Start(op.ID)
	<-backend.started

	secondLedger, err := NewFileLedger(ledgerPath)
	if err != nil {
		t.Fatal(err)
	}
	secondOperations, err := NewFileOperationStore(operationPath)
	if err != nil {
		t.Fatal(err)
	}
	second, err := NewServiceWithStores(&immediateBackend{}, secondLedger, secondOperations)
	if err != nil {
		t.Fatal(err)
	}
	restored, err := second.GetOperation(testContext, "alice", op.ID)
	if err != nil {
		t.Fatal(err)
	}
	if restored.State != OperationOutcomeUnknown {
		t.Fatalf("state = %s, want outcome_unknown", restored.State)
	}
	if restored.Error == nil {
		t.Fatal("missing outcome-unknown error")
	}
	requireCode(t, restored.Error, CodeOutcomeUnknown)

	close(backend.release)
	<-backend.done
}

func TestOperationStoreMarksQueuedCanceledOnRestart(t *testing.T) {
	dir := t.TempDir()
	ledgerPath := filepath.Join(dir, "ledger.json")
	operationPath := filepath.Join(dir, "operations.json")
	firstLedger, err := NewFileLedger(ledgerPath)
	if err != nil {
		t.Fatal(err)
	}
	firstOperations, err := NewFileOperationStore(operationPath)
	if err != nil {
		t.Fatal(err)
	}
	first, err := NewServiceWithStores(&immediateBackend{}, firstLedger, firstOperations)
	if err != nil {
		t.Fatal(err)
	}
	session := mustCreateSession(t, first, "alice", "s1")
	op := mustSubmit(t, first, "alice", session.ID, "c1", "echo", "queued")

	secondLedger, err := NewFileLedger(ledgerPath)
	if err != nil {
		t.Fatal(err)
	}
	secondOperations, err := NewFileOperationStore(operationPath)
	if err != nil {
		t.Fatal(err)
	}
	second, err := NewServiceWithStores(&immediateBackend{}, secondLedger, secondOperations)
	if err != nil {
		t.Fatal(err)
	}
	restored, err := second.GetOperation(testContext, "alice", op.ID)
	if err != nil {
		t.Fatal(err)
	}
	if restored.State != OperationCanceled {
		t.Fatalf("state = %s, want canceled", restored.State)
	}
	if restored.Error == nil {
		t.Fatal("missing restart-canceled error")
	}
	requireCode(t, restored.Error, CodeConflict)
}
