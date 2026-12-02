package remote

import (
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"os"
	"sync"
)

type IdemRecord struct {
	Digest string `json:"digest"`
	Target string `json:"target"`
}

type Ledger interface {
	Get(scope, key string) (IdemRecord, bool, error)
	Put(scope, key string, record IdemRecord) error
}

type MemoryLedger struct {
	mu      sync.Mutex
	records map[string]IdemRecord
}

func NewMemoryLedger() *MemoryLedger {
	return &MemoryLedger{records: map[string]IdemRecord{}}
}

func ledgerID(scope, key string) string {
	return scope + "\x00" + key
}

func (l *MemoryLedger) Get(scope, key string) (IdemRecord, bool, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	record, ok := l.records[ledgerID(scope, key)]
	return record, ok, nil
}

func (l *MemoryLedger) Put(scope, key string, record IdemRecord) error {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.records[ledgerID(scope, key)] = record
	return nil
}

type FileLedger struct {
	mu      sync.Mutex
	path    string
	records map[string]IdemRecord
}

func NewFileLedger(path string) (*FileLedger, error) {
	if path == "" {
		return nil, errors.New("remote workspace: ledger path is required")
	}
	ledger := &FileLedger{path: path, records: map[string]IdemRecord{}}
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return ledger, nil
		}
		return nil, fmt.Errorf("remote workspace: read ledger: %w", err)
	}
	if len(data) == 0 {
		return ledger, nil
	}
	if err := json.Unmarshal(data, &ledger.records); err != nil {
		return nil, fmt.Errorf("remote workspace: decode ledger: %w", err)
	}
	return ledger, nil
}

func (l *FileLedger) Get(scope, key string) (IdemRecord, bool, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	record, ok := l.records[ledgerID(scope, key)]
	return record, ok, nil
}

func (l *FileLedger) Put(scope, key string, record IdemRecord) error {
	l.mu.Lock()
	defer l.mu.Unlock()
	next := maps.Clone(l.records)
	next[ledgerID(scope, key)] = record
	data, err := json.Marshal(next)
	if err != nil {
		return fmt.Errorf("remote workspace: encode ledger: %w", err)
	}
	tmp := l.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return fmt.Errorf("remote workspace: write ledger: %w", err)
	}
	if err := os.Rename(tmp, l.path); err != nil {
		_ = os.Remove(tmp)
		return fmt.Errorf("remote workspace: replace ledger: %w", err)
	}
	l.records = next
	return nil
}
