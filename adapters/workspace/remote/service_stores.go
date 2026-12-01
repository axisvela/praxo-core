package remote

import (
	"fmt"
	"strconv"
	"strings"
	"time"
)

func NewService(backend ExecBackend) *Service {
	return NewServiceWithLedger(backend, NewMemoryLedger())
}

func NewServiceWithLedger(backend ExecBackend, ledger Ledger) *Service {
	return newService(backend, ledger, NewMemoryOperationStore())
}

func NewServiceWithStores(backend ExecBackend, ledger Ledger, operations OperationStore) (*Service, error) {
	service := newService(backend, ledger, operations)
	if err := service.restoreOperations(); err != nil {
		return nil, err
	}
	return service, nil
}

func newService(backend ExecBackend, ledger Ledger, operations OperationStore) *Service {
	if ledger == nil {
		ledger = NewMemoryLedger()
	}
	if operations == nil {
		operations = NewMemoryOperationStore()
	}
	return &Service{
		backend:    backend,
		files:      NewMemoryFiles(),
		ledger:     ledger,
		opStore:    operations,
		sessions:   map[string]*sessionRecord{},
		operations: map[string]*operationRecord{},
		now:        time.Now,
	}
}

func (s *Service) ledgerGet(scope, key string) (IdemRecord, bool, error) {
	record, ok, err := s.ledger.Get(scope, key)
	if err != nil {
		return IdemRecord{}, false, newError(CodeUnavailable, "ledger lookup failed")
	}
	return record, ok, nil
}

func (s *Service) ledgerPut(scope, key string, record IdemRecord) error {
	if err := s.ledger.Put(scope, key, record); err != nil {
		return newError(CodeUnavailable, "ledger write failed")
	}
	return nil
}

func (s *Service) persistOperation(rec *operationRecord) error {
	if s.opStore == nil {
		return nil
	}
	record := StoredOperation{Operation: cloneOperation(rec.Operation), Owner: rec.owner}
	if err := s.opStore.Put(record); err != nil {
		return newError(CodeUnavailable, "operation store write failed")
	}
	return nil
}

func (s *Service) restoreOperations() error {
	stored, err := s.opStore.Load()
	if err != nil {
		return fmt.Errorf("remote workspace: load operations: %w", err)
	}
	now := s.now().UTC()
	var maxSeq uint64
	for _, record := range stored {
		op := cloneOperation(record.Operation)
		if op.ID == "" {
			continue
		}
		if seq, ok := operationSequence(op.ID); ok && seq > maxSeq {
			maxSeq = seq
		}
		s.operations[op.ID] = &operationRecord{Operation: op, owner: record.Owner}
		if op.State.terminal() {
			continue
		}
		switch op.State {
		case OperationQueued:
			op.State = OperationCanceled
			op.Error = newError(CodeConflict, "service restarted before execution")
		case OperationRunning, OperationCancelRequested:
			op.State = OperationOutcomeUnknown
			op.Error = newError(CodeOutcomeUnknown, "outcome is unknown after service restart")
		default:
			op.State = OperationOutcomeUnknown
			op.Error = newError(CodeOutcomeUnknown, "outcome is unknown after service restart")
		}
		op.Revision++
		op.UpdatedAt = now
		s.operations[op.ID].Operation = op
		if err := s.opStore.Put(StoredOperation{Operation: op, Owner: record.Owner}); err != nil {
			return fmt.Errorf("remote workspace: persist restored operation: %w", err)
		}
	}
	if maxSeq > s.seq.Load() {
		s.seq.Store(maxSeq)
	}
	return nil
}

func operationSequence(id string) (uint64, bool) {
	if !strings.HasPrefix(id, "op-") {
		return 0, false
	}
	seq, err := strconv.ParseUint(strings.TrimPrefix(id, "op-"), 10, 64)
	if err != nil {
		return 0, false
	}
	return seq, true
}
