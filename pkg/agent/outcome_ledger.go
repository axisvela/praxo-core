package agent

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

type OutcomeRecord struct {
	RunID           string          `json:"run_id"`
	SessionID       string          `json:"session_id"`
	State           string          `json:"state"`
	Reason          string          `json:"reason"`
	EffectCertainty EffectCertainty `json:"effect_certainty"`
	RetryAuthorized bool            `json:"retry_authorized"`
}

type OutcomeLedger interface {
	RecordOutcome(ctx context.Context, record OutcomeRecord) error
}

type MemoryOutcomeLedger struct {
	mu      sync.Mutex
	records map[string]OutcomeRecord
	order   []string
}

func NewMemoryOutcomeLedger() *MemoryOutcomeLedger {
	return &MemoryOutcomeLedger{records: make(map[string]OutcomeRecord)}
}

func (l *MemoryOutcomeLedger) RecordOutcome(ctx context.Context, record OutcomeRecord) error {
	if ctx != nil {
		if err := ctx.Err(); err != nil {
			return err
		}
	}
	if err := validateOutcomeRecord(record); err != nil {
		return err
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.records == nil {
		l.records = make(map[string]OutcomeRecord)
	}
	if _, exists := l.records[record.RunID]; !exists {
		l.order = append(l.order, record.RunID)
	}
	l.records[record.RunID] = record
	return nil
}

func (l *MemoryOutcomeLedger) LoadOutcome(runID string) (OutcomeRecord, bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	record, ok := l.records[runID]
	return record, ok
}

func (l *MemoryOutcomeLedger) Records() []OutcomeRecord {
	l.mu.Lock()
	defer l.mu.Unlock()
	out := make([]OutcomeRecord, 0, len(l.order))
	for _, runID := range l.order {
		if record, ok := l.records[runID]; ok {
			out = append(out, record)
		}
	}
	return out
}

type FileOutcomeLedger struct {
	Path string
	mu   sync.Mutex
}

func (l *FileOutcomeLedger) RecordOutcome(ctx context.Context, record OutcomeRecord) error {
	if ctx != nil {
		if err := ctx.Err(); err != nil {
			return err
		}
	}
	if err := validateOutcomeRecord(record); err != nil {
		return err
	}
	if strings.TrimSpace(l.Path) == "" {
		return errors.New("execution: outcome ledger path is required")
	}
	data, err := json.Marshal(record)
	if err != nil {
		return err
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	if directory := filepath.Dir(l.Path); directory != "." && directory != "" {
		if err := os.MkdirAll(directory, 0o755); err != nil {
			return err
		}
	}
	file, err := os.OpenFile(l.Path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	defer file.Close()
	if _, err := file.Write(append(data, '\n')); err != nil {
		return err
	}
	return file.Sync()
}

func (l *FileOutcomeLedger) LoadOutcome(runID string) (OutcomeRecord, error) {
	if strings.TrimSpace(l.Path) == "" {
		return OutcomeRecord{}, errors.New("execution: outcome ledger path is required")
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	file, err := os.Open(l.Path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return OutcomeRecord{}, nil
		}
		return OutcomeRecord{}, err
	}
	defer file.Close()
	var found OutcomeRecord
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		var record OutcomeRecord
		if err := json.Unmarshal(scanner.Bytes(), &record); err != nil {
			return OutcomeRecord{}, err
		}
		if record.RunID == runID {
			found = record
		}
	}
	if err := scanner.Err(); err != nil {
		return OutcomeRecord{}, err
	}
	return found, nil
}

func (a *Agent) recordOutcome(ctx context.Context, runID, sessionID string, result *Result, runErr error) error {
	if a.OutcomeLedger == nil {
		return nil
	}
	state := "failed"
	reason := "EXECUTION_INTERNAL"
	if runErr == nil && result != nil {
		state = "succeeded"
		reason = "OK"
	} else if errors.Is(runErr, context.Canceled) {
		state = "cancelled"
		reason = "AGENT_CANCELLED"
	} else if runErr != nil {
		reason = ClassifyError(runErr, "run.execute").Code
	}
	record := OutcomeRecord{
		RunID:           runID,
		SessionID:       sessionID,
		State:           state,
		Reason:          reason,
		EffectCertainty: EffectUnknown,
		RetryAuthorized: false,
	}
	return a.OutcomeLedger.RecordOutcome(context.WithoutCancel(ctx), record)
}

func validateOutcomeRecord(record OutcomeRecord) error {
	if strings.TrimSpace(record.RunID) == "" {
		return errors.New("execution: outcome run id required")
	}
	if record.State != "succeeded" && record.State != "failed" && record.State != "cancelled" {
		return errors.New("execution: invalid state: " + record.State)
	}
	if strings.TrimSpace(record.Reason) == "" {
		return errors.New("execution: reason code required")
	}
	if record.EffectCertainty != EffectCommitted && record.EffectCertainty != EffectNoEffect && record.EffectCertainty != EffectUnknown {
		return errors.New("execution: invalid effect certainty")
	}
	if record.RetryAuthorized && record.EffectCertainty == EffectUnknown {
		return errors.New("execution: retry requires known effect certainty")
	}
	return nil
}
