package remote

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func failedPersistencePath(t *testing.T, phase string) string {
	t.Helper()
	dir := t.TempDir()
	if phase == "write" {
		return filepath.Join(dir, "missing", "store.json")
	}
	target := filepath.Join(dir, "store.json")
	if err := os.Mkdir(target, 0o700); err != nil {
		t.Fatal(err)
	}
	return target
}

func TestFileLedgerFailedPutPreservesRecords(t *testing.T) {
	for _, phase := range []string{"write", "replace"} {
		t.Run(phase, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "ledger.json")
			store, err := NewFileLedger(path)
			if err != nil {
				t.Fatal(err)
			}
			old := IdemRecord{Digest: "old", Target: "op-1"}
			updated := IdemRecord{Digest: "updated", Target: "op-2"}
			if err := store.Put("operation", "existing", old); err != nil {
				t.Fatal(err)
			}
			store.path = failedPersistencePath(t, phase)
			for _, key := range []string{"existing", "new"} {
				if err := store.Put("operation", key, updated); err == nil {
					t.Fatalf("%s: expected persistence failure", key)
				}
			}
			check := func(current *FileLedger) {
				t.Helper()
				got, ok, err := current.Get("operation", "existing")
				if err != nil || !ok || got != old {
					t.Fatalf("existing = %#v, ok = %v, error = %v; want %#v", got, ok, err, old)
				}
				if got, ok, err := current.Get("operation", "new"); err != nil || ok {
					t.Fatalf("failed insert visible: %#v, ok = %v, error = %v", got, ok, err)
				}
			}
			check(store)
			store.path = path
			reopened, err := NewFileLedger(path)
			if err != nil {
				t.Fatal(err)
			}
			check(reopened)
			if err := store.Put("operation", "unrelated", old); err != nil {
				t.Fatal(err)
			}
			reopened, err = NewFileLedger(path)
			if err != nil {
				t.Fatal(err)
			}
			check(reopened)
			for _, key := range []string{"existing", "new"} {
				if err := store.Put("operation", key, updated); err != nil {
					t.Fatalf("retry %s: %v", key, err)
				}
			}
			reopened, err = NewFileLedger(path)
			if err != nil {
				t.Fatal(err)
			}
			for _, key := range []string{"existing", "new"} {
				got, ok, err := reopened.Get("operation", key)
				if err != nil || !ok || got != updated {
					t.Fatalf("retry %s = %#v, ok = %v, error = %v", key, got, ok, err)
				}
			}
		})
	}
}

func TestFileOperationStoreFailedPutPreservesRecords(t *testing.T) {
	for _, phase := range []string{"write", "replace"} {
		t.Run(phase, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "operations.json")
			store, err := NewFileOperationStore(path)
			if err != nil {
				t.Fatal(err)
			}
			old := StoredOperation{Operation: Operation{ID: "op-1", State: OperationRunning}, Owner: "alice"}
			updated := StoredOperation{Operation: Operation{ID: "op-1", State: OperationSucceeded, Stdout: "new"}, Owner: "alice"}
			insert := StoredOperation{Operation: Operation{ID: "op-2", State: OperationQueued}, Owner: "alice"}
			if err := store.Put(old); err != nil {
				t.Fatal(err)
			}
			store.path = failedPersistencePath(t, phase)
			for _, record := range []StoredOperation{updated, insert} {
				if err := store.Put(record); err == nil {
					t.Fatalf("%s: expected persistence failure", record.Operation.ID)
				}
			}
			check := func(current *FileOperationStore, want []StoredOperation) {
				t.Helper()
				records, err := current.Load()
				if err != nil {
					t.Fatal(err)
				}
				got := make(map[string]StoredOperation, len(records))
				expected := make(map[string]StoredOperation, len(want))
				for _, record := range records {
					got[record.Operation.ID] = record
				}
				for _, record := range want {
					expected[record.Operation.ID] = record
				}
				if !reflect.DeepEqual(got, expected) {
					t.Fatalf("records = %#v, want %#v", got, expected)
				}
			}
			check(store, []StoredOperation{old})
			store.path = path
			reopened, err := NewFileOperationStore(path)
			if err != nil {
				t.Fatal(err)
			}
			check(reopened, []StoredOperation{old})
			unrelated := StoredOperation{Operation: Operation{ID: "op-3", State: OperationCanceled}, Owner: "bob"}
			if err := store.Put(unrelated); err != nil {
				t.Fatal(err)
			}
			reopened, err = NewFileOperationStore(path)
			if err != nil {
				t.Fatal(err)
			}
			check(reopened, []StoredOperation{old, unrelated})
			for _, record := range []StoredOperation{updated, insert} {
				if err := store.Put(record); err != nil {
					t.Fatalf("retry %s: %v", record.Operation.ID, err)
				}
			}
			reopened, err = NewFileOperationStore(path)
			if err != nil {
				t.Fatal(err)
			}
			check(reopened, []StoredOperation{updated, insert, unrelated})
		})
	}
}
