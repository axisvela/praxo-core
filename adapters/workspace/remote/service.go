package remote

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"sync"
	"sync/atomic"
	"time"
)

type Principal string

type ExecRequest struct {
	SessionID      string
	Argv           []string
	Dir            string
	Timeout        time.Duration
	MaxOutputBytes int64
}

type ExecResult struct {
	ExitCode  int
	Stdout    string
	Stderr    string
	Truncated bool
}

type ExecBackend interface {
	Execute(ctx context.Context, req ExecRequest) (ExecResult, error)
	Stop(ctx context.Context, sessionID, operationID string) (bool, error)
}

type CreateSessionRequest struct {
	IdempotencyKey string   `json:"idempotencyKey"`
	Template       string   `json:"template,omitempty"`
	TTLMS          int64    `json:"ttlMs"`
	Capabilities   []string `json:"capabilities,omitempty"`
}

type SubmitCommandRequest struct {
	IdempotencyKey string   `json:"idempotencyKey"`
	Argv           []string `json:"argv"`
	Dir            string   `json:"dir,omitempty"`
	TimeoutMS      int64    `json:"timeoutMs,omitempty"`
	MaxOutputBytes int64    `json:"maxOutputBytes,omitempty"`
}

type sessionRecord struct {
	Session
	owner Principal
}

type operationRecord struct {
	Operation
	owner   Principal
	request ExecRequest
}

type Service struct {
	mu         sync.Mutex
	backend    ExecBackend
	files      FileStore
	ledger     Ledger
	opStore    OperationStore
	lifecycle  SessionLifecycle
	sessions   map[string]*sessionRecord
	operations map[string]*operationRecord
	seq        atomic.Uint64
	now        func() time.Time
}

func (s *Service) Info() Info {
	return Info{ProtocolVersion: ProtocolVersion, Capabilities: supportedCapabilities()}
}

func (s *Service) CreateSession(ctx context.Context, p Principal, req CreateSessionRequest) (Session, error) {
	if p == "" {
		return Session{}, newError(CodeUnauthenticated, "principal is required")
	}
	if req.IdempotencyKey == "" {
		return Session{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	if req.TTLMS <= 0 || time.Duration(req.TTLMS)*time.Millisecond > maxSessionTTL {
		return Session{}, newError(CodeInvalidArgument, "ttl is out of range")
	}
	caps := req.Capabilities
	if len(caps) == 0 {
		caps = []string{CapabilityCommandsRun, CapabilityFilesRead, CapabilityFilesWrite}
	}
	caps = append([]string(nil), caps...)
	sort.Strings(caps)
	digest, err := digestOf(struct {
		Template     string
		TTLMS        int64
		Capabilities []string
	}{req.Template, req.TTLMS, caps})
	if err != nil {
		return Session{}, newError(CodeInvalidArgument, "cannot encode request")
	}
	key := string(p) + "\x00" + req.IdempotencyKey

	s.mu.Lock()
	defer s.mu.Unlock()
	if stored, ok, err := s.ledgerGet("session", key); err != nil {
		return Session{}, err
	} else if ok {
		if stored.Digest != digest {
			return Session{}, newError(CodeConflict, "idempotency key reused with different request")
		}
		if existing, ok := s.sessions[stored.Target]; ok {
			return existing.Session, nil
		}
		return Session{}, newError(CodeConflict, "idempotent session is no longer available")
	}
	for _, capability := range caps {
		if !allowedCapability(capability) {
			return Session{}, newError(CodeCapabilityUnsupported, "capability %q is not supported", capability)
		}
	}
	now := s.now().UTC()
	id := fmt.Sprintf("ws-%d", s.seq.Add(1))
	session := Session{
		ID:           id,
		State:        StateReady,
		CreatedAt:    now,
		ExpiresAt:    now.Add(time.Duration(req.TTLMS) * time.Millisecond),
		Capabilities: caps,
		Limits: Limits{
			MaxFileBytes:     4 << 20,
			MaxOutputBytes:   1 << 20,
			CommandTimeoutMS: 30000,
		},
	}
	if err := s.ledgerPut("session", key, IdemRecord{Digest: digest, Target: id}); err != nil {
		return Session{}, err
	}
	if s.lifecycle != nil {
		if err := s.lifecycle.Create(ctx, id, req.Template); err != nil {
			return Session{}, err
		}
	}
	s.sessions[id] = &sessionRecord{Session: session, owner: p}
	return session, nil
}

func (s *Service) AttachSession(_ context.Context, p Principal, sessionID string) (Session, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	rec, err := s.sessionFor(p, sessionID)
	if err != nil {
		return Session{}, err
	}
	s.expire(rec, s.now().UTC())
	if rec.State != StateReady {
		return Session{}, newError(CodeConflict, "session is %s", rec.State)
	}
	return rec.Session, nil
}

func (s *Service) GetSession(_ context.Context, p Principal, sessionID string) (Session, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	rec, err := s.sessionFor(p, sessionID)
	if err != nil {
		return Session{}, err
	}
	s.expire(rec, s.now().UTC())
	return rec.Session, nil
}

func (s *Service) CloseSession(ctx context.Context, p Principal, sessionID, idempotencyKey string) (Session, error) {
	if idempotencyKey == "" {
		return Session{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	digest, err := digestOf(sessionID)
	if err != nil {
		return Session{}, newError(CodeInvalidArgument, "cannot encode request")
	}
	ledgerKey := string(p) + "\x00" + idempotencyKey
	s.mu.Lock()
	defer s.mu.Unlock()
	if stored, ok, err := s.ledgerGet("close", ledgerKey); err != nil {
		return Session{}, err
	} else if ok {
		if stored.Digest != digest {
			return Session{}, newError(CodeConflict, "idempotency key reused with different request")
		}
		rec, err := s.sessionFor(p, stored.Target)
		if err != nil {
			return Session{}, newError(CodeConflict, "idempotent session is no longer available")
		}
		return rec.Session, nil
	}
	rec, err := s.sessionFor(p, sessionID)
	if err != nil {
		return Session{}, err
	}
	for _, op := range s.operations {
		if op.SessionID == sessionID && (!op.State.terminal() || op.State == OperationOutcomeUnknown) {
			return Session{}, newError(CodeConflict, "session has pending operations")
		}
	}
	if s.lifecycle != nil {
		if err := s.lifecycle.Close(ctx, sessionID); err != nil {
			return Session{}, err
		}
	}
	if err := s.ledgerPut("close", ledgerKey, IdemRecord{Digest: digest, Target: sessionID}); err != nil {
		return Session{}, err
	}
	rec.State = StateClosed
	s.files.DeleteSession(sessionID)
	return rec.Session, nil
}

func (s *Service) SubmitCommand(_ context.Context, p Principal, sessionID string, req SubmitCommandRequest) (Operation, error) {
	if p == "" {
		return Operation{}, newError(CodeUnauthenticated, "principal is required")
	}
	if req.IdempotencyKey == "" {
		return Operation{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	if len(req.Argv) == 0 {
		return Operation{}, newError(CodeInvalidArgument, "argv is required")
	}
	if req.TimeoutMS < 0 || req.MaxOutputBytes < 0 {
		return Operation{}, newError(CodeInvalidArgument, "limits must not be negative")
	}
	timeout := time.Duration(req.TimeoutMS) * time.Millisecond
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	limitBytes := req.MaxOutputBytes
	if limitBytes <= 0 {
		limitBytes = 1 << 20
	}
	argv := append([]string(nil), req.Argv...)
	digest, err := digestOf(struct {
		Argv           []string
		Dir            string
		TimeoutMS      int64
		MaxOutputBytes int64
	}{argv, req.Dir, req.TimeoutMS, req.MaxOutputBytes})
	if err != nil {
		return Operation{}, newError(CodeInvalidArgument, "cannot encode request")
	}
	key := string(p) + "\x00" + req.IdempotencyKey

	s.mu.Lock()
	defer s.mu.Unlock()
	if stored, ok, err := s.ledgerGet("operation", key); err != nil {
		return Operation{}, err
	} else if ok {
		if stored.Digest != digest {
			return Operation{}, newError(CodeConflict, "idempotency key reused with different request")
		}
		if existing, ok := s.operations[stored.Target]; ok {
			if existing.SessionID != sessionID {
				return Operation{}, newError(CodeConflict, "idempotency key reused for a different session")
			}
			return existing.Operation, nil
		}
		return Operation{}, newError(CodeConflict, "idempotent operation is no longer available")
	}
	session, err := s.sessionFor(p, sessionID)
	if err != nil {
		return Operation{}, err
	}
	now := s.now().UTC()
	s.expire(session, now)
	if session.State != StateReady {
		return Operation{}, newError(CodeConflict, "session is %s", session.State)
	}
	if err := requireCapability(session, CapabilityCommandsRun); err != nil {
		return Operation{}, err
	}
	if s.backend == nil {
		return Operation{}, newError(CodeCapabilityUnsupported, "command execution is not configured")
	}
	id := fmt.Sprintf("op-%d", s.seq.Add(1))
	op := Operation{
		ID:        id,
		SessionID: sessionID,
		Kind:      "command",
		State:     OperationQueued,
		Revision:  1,
		CreatedAt: now,
		UpdatedAt: now,
	}
	if err := s.ledgerPut("operation", key, IdemRecord{Digest: digest, Target: id}); err != nil {
		return Operation{}, err
	}
	s.operations[id] = &operationRecord{
		Operation: op,
		owner:     p,
		request: ExecRequest{
			SessionID:      sessionID,
			Argv:           argv,
			Dir:            req.Dir,
			Timeout:        timeout,
			MaxOutputBytes: limitBytes,
		},
	}
	if err := s.persistOperation(s.operations[id]); err != nil {
		return Operation{}, err
	}
	return op, nil
}

func (s *Service) GetOperation(_ context.Context, p Principal, operationID string) (Operation, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	rec, err := s.operationFor(p, operationID)
	if err != nil {
		return Operation{}, err
	}
	return rec.Operation, nil
}

func (s *Service) Cancel(ctx context.Context, p Principal, operationID, idempotencyKey string) (Operation, error) {
	if idempotencyKey == "" {
		return Operation{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	digest, err := digestOf(operationID)
	if err != nil {
		return Operation{}, newError(CodeInvalidArgument, "cannot encode request")
	}
	ledgerKey := string(p) + "\x00" + idempotencyKey
	s.mu.Lock()
	stored, ok, err := s.ledgerGet("cancel", ledgerKey)
	if err != nil {
		s.mu.Unlock()
		return Operation{}, err
	}
	if ok {
		if stored.Digest != digest {
			s.mu.Unlock()
			return Operation{}, newError(CodeConflict, "idempotency key reused with different request")
		}
		rec, err := s.operationFor(p, stored.Target)
		if err != nil {
			s.mu.Unlock()
			return Operation{}, newError(CodeConflict, "idempotent operation is no longer available")
		}
		op := rec.Operation
		s.mu.Unlock()
		return op, nil
	}
	rec, err := s.operationFor(p, operationID)
	if err != nil {
		s.mu.Unlock()
		return Operation{}, err
	}
	if err := s.ledgerPut("cancel", ledgerKey, IdemRecord{Digest: digest, Target: operationID}); err != nil {
		s.mu.Unlock()
		return Operation{}, err
	}
	switch rec.State {
	case OperationQueued:
		rec.State = OperationCanceled
		rec.Revision++
		rec.UpdatedAt = s.now().UTC()
		if err := s.persistOperation(rec); err != nil {
			s.mu.Unlock()
			return Operation{}, err
		}
		op := rec.Operation
		s.mu.Unlock()
		return op, nil
	case OperationRunning:
		rec.State = OperationCancelRequested
		rec.Revision++
		rec.UpdatedAt = s.now().UTC()
		if err := s.persistOperation(rec); err != nil {
			s.mu.Unlock()
			return Operation{}, err
		}
		sessionID := rec.SessionID
		s.mu.Unlock()
		confirmed, stopErr := s.backend.Stop(ctx, sessionID, operationID)
		s.mu.Lock()
		defer s.mu.Unlock()
		if rec.State.terminal() {
			return rec.Operation, nil
		}
		if stopErr != nil || !confirmed {
			rec.State = OperationOutcomeUnknown
			rec.Error = newError(CodeOutcomeUnknown, "stop was not confirmed")
		} else {
			rec.State = OperationCanceled
		}
		rec.Revision++
		rec.UpdatedAt = s.now().UTC()
		if err := s.persistOperation(rec); err != nil {
			return rec.Operation, err
		}
		return rec.Operation, nil
	default:
		op := rec.Operation
		s.mu.Unlock()
		return op, nil
	}
}

func (s *Service) Start(operationID string) {
	s.mu.Lock()
	rec, ok := s.operations[operationID]
	if !ok || rec.State.terminal() || rec.State != OperationQueued {
		s.mu.Unlock()
		return
	}
	rec.State = OperationRunning
	rec.Revision++
	rec.UpdatedAt = s.now().UTC()
	if err := s.persistOperation(rec); err != nil {
		rec.State = OperationFailed
		rec.Error = newError(CodeUnavailable, "cannot persist running state")
		rec.Revision++
		rec.UpdatedAt = s.now().UTC()
		s.mu.Unlock()
		return
	}
	req := rec.request
	s.mu.Unlock()

	ctx, cancel := context.WithTimeout(context.Background(), req.Timeout)
	defer cancel()
	result, execErr := s.backend.Execute(ctx, req)

	s.mu.Lock()
	defer s.mu.Unlock()
	if rec.State.terminal() || rec.State == OperationCancelRequested {
		return
	}
	rec.Revision++
	rec.UpdatedAt = s.now().UTC()
	if execErr != nil {
		rec.State = OperationFailed
		code := CodeUnavailable
		if errors.Is(execErr, context.DeadlineExceeded) || errors.Is(ctx.Err(), context.DeadlineExceeded) {
			code = CodeDeadlineExceeded
		}
		rec.Error = newError(code, "%s", execErr.Error())
		_ = s.persistOperation(rec)
		return
	}
	rec.State = OperationSucceeded
	exitCode := result.ExitCode
	rec.ExitCode = &exitCode
	rec.Stdout = result.Stdout
	rec.Stderr = result.Stderr
	rec.Truncated = result.Truncated
	_ = s.persistOperation(rec)
}

func (s *Service) sessionFor(p Principal, sessionID string) (*sessionRecord, error) {
	rec, ok := s.sessions[sessionID]
	if !ok || rec.owner != p {
		return nil, newError(CodeNotFound, "session not found")
	}
	return rec, nil
}

func (s *Service) operationFor(p Principal, operationID string) (*operationRecord, error) {
	rec, ok := s.operations[operationID]
	if !ok || rec.owner != p {
		return nil, newError(CodeNotFound, "operation not found")
	}
	return rec, nil
}

func (s *Service) expire(rec *sessionRecord, now time.Time) {
	if rec.State == StateReady && !now.Before(rec.ExpiresAt) {
		rec.State = StateExpired
	}
}

func allowedCapability(capability string) bool {
	for _, candidate := range supportedCapabilities() {
		if candidate == capability {
			return true
		}
	}
	return false
}

func digestOf(value any) (string, error) {
	data, err := json.Marshal(value)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:]), nil
}
