package remote

import (
	"errors"
	"fmt"
	"time"
)

const ProtocolVersion = "0.1.0"

const (
	CapabilitySessionCreate = "session.create"
	CapabilitySessionAttach = "session.attach"
	CapabilitySessionClose  = "session.close"
	CapabilityOperationGet  = "operations.get"
	CapabilityOperationStop = "operations.cancel"
	CapabilityFilesRead     = "files.read"
	CapabilityFilesWrite    = "files.write"
	CapabilityCommandsRun   = "commands.execute"
)

type State string

const (
	StateCreating       State = "creating"
	StateReady          State = "ready"
	StateClosing        State = "closing"
	StateClosed         State = "closed"
	StateExpired        State = "expired"
	StateFailed         State = "failed"
	StateCleanupUnknown State = "cleanup_unknown"
)

type OperationState string

const (
	OperationQueued          OperationState = "queued"
	OperationRunning         OperationState = "running"
	OperationCancelRequested OperationState = "cancel_requested"
	OperationSucceeded       OperationState = "succeeded"
	OperationFailed          OperationState = "failed"
	OperationCanceled        OperationState = "canceled"
	OperationOutcomeUnknown  OperationState = "outcome_unknown"
)

type ErrorCode string

const (
	CodeInvalidArgument       ErrorCode = "INVALID_ARGUMENT"
	CodeUnauthenticated       ErrorCode = "UNAUTHENTICATED"
	CodePermissionDenied      ErrorCode = "PERMISSION_DENIED"
	CodeNotFound              ErrorCode = "NOT_FOUND"
	CodeConflict              ErrorCode = "CONFLICT"
	CodeCapabilityUnsupported ErrorCode = "CAPABILITY_UNSUPPORTED"
	CodeResourceExhausted     ErrorCode = "RESOURCE_EXHAUSTED"
	CodeUnavailable           ErrorCode = "UNAVAILABLE"
	CodeDeadlineExceeded      ErrorCode = "DEADLINE_EXCEEDED"
	CodeOutcomeUnknown        ErrorCode = "OUTCOME_UNKNOWN"
)

type Error struct {
	Code        ErrorCode `json:"code"`
	Message     string    `json:"message"`
	RequestID   string    `json:"requestId,omitempty"`
	OperationID string    `json:"operationId,omitempty"`
}

func (e *Error) Error() string {
	if e == nil {
		return ""
	}
	return fmt.Sprintf("remote workspace: %s: %s", e.Code, e.Message)
}

func ErrorCodeOf(err error) (ErrorCode, bool) {
	var target *Error
	if errors.As(err, &target) {
		return target.Code, true
	}
	return "", false
}

func newError(code ErrorCode, format string, args ...any) *Error {
	return &Error{Code: code, Message: fmt.Sprintf(format, args...)}
}

type Info struct {
	ProtocolVersion string   `json:"protocolVersion"`
	Capabilities    []string `json:"capabilities"`
}

type Limits struct {
	MaxFileBytes     int64 `json:"maxFileBytes,omitempty"`
	MaxOutputBytes   int64 `json:"maxOutputBytes,omitempty"`
	CommandTimeoutMS int64 `json:"commandTimeoutMs,omitempty"`
}

type Session struct {
	ID           string    `json:"id"`
	State        State     `json:"state"`
	CreatedAt    time.Time `json:"createdAt"`
	ExpiresAt    time.Time `json:"expiresAt"`
	Capabilities []string  `json:"capabilities"`
	Limits       Limits    `json:"limits"`
}

type Operation struct {
	ID        string         `json:"id"`
	SessionID string         `json:"sessionId,omitempty"`
	Kind      string         `json:"kind"`
	State     OperationState `json:"state"`
	Revision  int64          `json:"revision"`
	ExitCode  *int           `json:"exitCode,omitempty"`
	Stdout    string         `json:"stdout,omitempty"`
	Stderr    string         `json:"stderr,omitempty"`
	Truncated bool           `json:"truncated,omitempty"`
	Error     *Error         `json:"error,omitempty"`
	CreatedAt time.Time      `json:"createdAt"`
	UpdatedAt time.Time      `json:"updatedAt"`
}

func (s OperationState) terminal() bool {
	switch s {
	case OperationSucceeded, OperationFailed, OperationCanceled, OperationOutcomeUnknown:
		return true
	default:
		return false
	}
}

func (s State) usable() bool {
	return s == StateReady
}

func supportedCapabilities() []string {
	return []string{
		CapabilitySessionCreate,
		CapabilitySessionAttach,
		CapabilitySessionClose,
		CapabilityOperationGet,
		CapabilityOperationStop,
		CapabilityFilesRead,
		CapabilityFilesWrite,
		CapabilityCommandsRun,
	}
}
