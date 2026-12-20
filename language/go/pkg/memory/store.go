package memory

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type storedRecord struct {
	record Record
	search string
}

// MemoryStore is an in-memory Store for local tests and embedded use.
type MemoryStore struct {
	mu      sync.RWMutex
	records map[string][]storedRecord
	seq     atomic.Uint64
}

// NewMemoryStore returns an empty memory store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{records: map[string][]storedRecord{}}
}

// Put appends a record for a session.
func (s *MemoryStore) Put(_ context.Context, sessionID string, record Record) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.records == nil {
		s.records = map[string][]storedRecord{}
	}
	if record.ID == "" {
		record.ID = fmt.Sprintf("mem-%d-%d", time.Now().UnixNano(), s.seq.Add(1))
	}
	if record.CreatedAt.IsZero() {
		record.CreatedAt = time.Now().UTC()
	}
	record = cloneRecord(record)
	s.records[sessionID] = append(s.records[sessionID], storedRecord{
		record: record,
		search: strings.ToLower(record.Content),
	})
	return nil
}

func cloneRecord(record Record) Record {
	if record.Metadata == nil {
		return record
	}
	metadata := make(map[string]any, len(record.Metadata))
	for key, value := range record.Metadata {
		metadata[key] = cloneMetadataValue(value)
	}
	record.Metadata = metadata
	return record
}

func cloneMetadataValue(value any) any {
	switch typed := value.(type) {
	case map[string]any:
		cloned := make(map[string]any, len(typed))
		for key, nested := range typed {
			cloned[key] = cloneMetadataValue(nested)
		}
		return cloned
	case []any:
		cloned := make([]any, len(typed))
		for index, nested := range typed {
			cloned[index] = cloneMetadataValue(nested)
		}
		return cloned
	case map[string]string:
		cloned := make(map[string]string, len(typed))
		for key, nested := range typed {
			cloned[key] = nested
		}
		return cloned
	case []string:
		return append([]string(nil), typed...)
	case []byte:
		return append([]byte(nil), typed...)
	default:
		return value
	}
}

// Search returns matching records, newest first.
func (s *MemoryStore) Search(_ context.Context, sessionID, query string, limit int) ([]Record, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	query = strings.ToLower(strings.TrimSpace(query))
	out := make([]Record, 0)
	for _, item := range s.records[sessionID] {
		if query == "" || strings.Contains(item.search, query) {
			out = append(out, cloneRecord(item.record))
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].CreatedAt.After(out[j].CreatedAt) })
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// ContextAssembler retrieves context for one task.
type ContextAssembler struct {
	Store Store
	Limit int
}

// Assemble returns query-relevant memory for a session.
func (a ContextAssembler) Assemble(ctx context.Context, sessionID, query string) ([]Record, error) {
	if a.Store == nil {
		return nil, nil
	}
	limit := a.Limit
	if limit <= 0 {
		limit = 8
	}
	return a.Store.Search(ctx, sessionID, query, limit)
}
