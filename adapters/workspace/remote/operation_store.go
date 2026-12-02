package remote

import (
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"os"
	"sync"
)

type StoredOperation struct {
	Operation Operation `json:"operation"`
	Owner     Principal `json:"owner"`
}

type OperationStore interface {
	Load() ([]StoredOperation, error)
	Put(record StoredOperation) error
}

type MemoryOperationStore struct {
	mu      sync.Mutex
	records map[string]StoredOperation
}

func NewMemoryOperationStore() *MemoryOperationStore {
	return &MemoryOperationStore{records: map[string]StoredOperation{}}
}

func (m *MemoryOperationStore) Load() ([]StoredOperation, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]StoredOperation, 0, len(m.records))
	for _, record := range m.records {
		out = append(out, cloneStoredOperation(record))
	}
	return out, nil
}

func (m *MemoryOperationStore) Put(record StoredOperation) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.records[record.Operation.ID] = cloneStoredOperation(record)
	return nil
}

type FileOperationStore struct {
	mu      sync.Mutex
	path    string
	records map[string]StoredOperation
}

func NewFileOperationStore(path string) (*FileOperationStore, error) {
	if path == "" {
		return nil, errors.New("remote workspace: operation store path is required")
	}
	store := &FileOperationStore{path: path, records: map[string]StoredOperation{}}
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return store, nil
		}
		return nil, fmt.Errorf("remote workspace: read operation store: %w", err)
	}
	if len(data) == 0 {
		return store, nil
	}
	if err := json.Unmarshal(data, &store.records); err != nil {
		return nil, fmt.Errorf("remote workspace: decode operation store: %w", err)
	}
	return store, nil
}

func (f *FileOperationStore) Load() ([]StoredOperation, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]StoredOperation, 0, len(f.records))
	for _, record := range f.records {
		out = append(out, cloneStoredOperation(record))
	}
	return out, nil
}

func (f *FileOperationStore) Put(record StoredOperation) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	next := maps.Clone(f.records)
	next[record.Operation.ID] = cloneStoredOperation(record)
	data, err := json.Marshal(next)
	if err != nil {
		return fmt.Errorf("remote workspace: encode operation store: %w", err)
	}
	tmp := f.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return fmt.Errorf("remote workspace: write operation store: %w", err)
	}
	if err := os.Rename(tmp, f.path); err != nil {
		_ = os.Remove(tmp)
		return fmt.Errorf("remote workspace: replace operation store: %w", err)
	}
	f.records = next
	return nil
}

func cloneStoredOperation(record StoredOperation) StoredOperation {
	out := record
	out.Operation = cloneOperation(record.Operation)
	return out
}

func cloneOperation(op Operation) Operation {
	out := op
	if op.ExitCode != nil {
		exitCode := *op.ExitCode
		out.ExitCode = &exitCode
	}
	if op.Error != nil {
		cloned := *op.Error
		out.Error = &cloned
	}
	return out
}
