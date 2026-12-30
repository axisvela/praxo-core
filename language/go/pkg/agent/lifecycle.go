package agent

import (
	"context"
	"errors"
	"fmt"
	"sync/atomic"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

// LifecycleKind identifies one execution lifecycle observation category.
type LifecycleKind string

const (
	LifecycleRun          LifecycleKind = "run"
	LifecyclePolicy       LifecycleKind = "policy"
	LifecycleModelAction  LifecycleKind = "modelAction"
	LifecycleModelAttempt LifecycleKind = "modelAttempt"
	LifecycleToolAction   LifecycleKind = "toolAction"
	LifecycleToolAttempt  LifecycleKind = "toolAttempt"
)

// LifecyclePhase identifies the start or end of an observed lifecycle span.
type LifecyclePhase string

const (
	LifecycleStart LifecyclePhase = "start"
	LifecycleEnd   LifecyclePhase = "end"
)

// LifecycleOutcome is a bounded terminal classification for a lifecycle span.
type LifecycleOutcome string

const (
	LifecycleOutcomeCompleted    LifecycleOutcome = "completed"
	LifecycleOutcomePolicyDenied LifecycleOutcome = "policy-denied"
	LifecycleOutcomeFailed       LifecycleOutcome = "failed"
	LifecycleOutcomeCancelled    LifecycleOutcome = "cancelled"
	LifecycleOutcomeTimeout      LifecycleOutcome = "timeout"
	LifecycleOutcomeUnknown      LifecycleOutcome = "unknown"
)

// LifecycleError carries bounded error classification without raw messages.
type LifecycleError struct {
	Code      string
	Category  string
	Operation string
}

// LifecycleEvent is one start or end observation emitted by the agent loop.
type LifecycleEvent struct {
	Kind        LifecycleKind
	Phase       LifecyclePhase
	RunID       string
	RootRunID   string
	ParentRunID string
	ActionID    string
	AttemptID   string
	SessionID   string
	At          time.Time
	Outcome     LifecycleOutcome
	Error       *LifecycleError
}

// LifecycleObserver receives execution lifecycle observations. It must not block
// or mutate execution state; implementations should treat observations as
// optional telemetry projections.
type LifecycleObserver interface {
	ObserveLifecycle(ctx context.Context, event LifecycleEvent)
}

// LifecycleObserverFunc adapts a function to a LifecycleObserver.
type LifecycleObserverFunc func(ctx context.Context, event LifecycleEvent)

// ObserveLifecycle implements LifecycleObserver.
func (f LifecycleObserverFunc) ObserveLifecycle(ctx context.Context, event LifecycleEvent) {
	f(ctx, event)
}

type lifecycleScopeKey struct{}

type lifecycleIDsKey struct{}

type lifecycleScope struct {
	runID       string
	rootRunID   string
	parentRunID string
	sessionID   string
	sequence    *atomic.Uint64
}

type lifecycleIDs struct {
	actionID  string
	attemptID string
}

func withLifecycleScope(ctx context.Context, scope *lifecycleScope) context.Context {
	return context.WithValue(ctx, lifecycleScopeKey{}, scope)
}

func withLifecycleIDs(ctx context.Context, ids lifecycleIDs) context.Context {
	return context.WithValue(ctx, lifecycleIDsKey{}, ids)
}

func lifecycleScopeFrom(ctx context.Context) *lifecycleScope {
	if ctx == nil {
		return nil
	}
	scope, _ := ctx.Value(lifecycleScopeKey{}).(*lifecycleScope)
	return scope
}

func lifecycleIDsFrom(ctx context.Context) lifecycleIDs {
	if ctx == nil {
		return lifecycleIDs{}
	}
	ids, _ := ctx.Value(lifecycleIDsKey{}).(lifecycleIDs)
	return ids
}

func nextLifecycleAttempt(ctx context.Context, attemptKind string) context.Context {
	scope := lifecycleScopeFrom(ctx)
	ids := lifecycleIDsFrom(ctx)
	if scope == nil || scope.sequence == nil || ids.actionID == "" {
		return ctx
	}
	ids.attemptID = fmt.Sprintf("%s:%s:%d", ids.actionID, attemptKind, scope.sequence.Add(1))
	return withLifecycleIDs(ctx, ids)
}

func lifecycleOperation(kind LifecycleKind) string {
	switch kind {
	case LifecyclePolicy:
		return "policy.authorize"
	case LifecycleModelAction, LifecycleModelAttempt:
		return "model.generate"
	case LifecycleToolAction, LifecycleToolAttempt:
		return "tool.invoke"
	default:
		return "run.execute"
	}
}

func lifecycleOutcome(err error) LifecycleOutcome {
	if err == nil {
		return LifecycleOutcomeCompleted
	}
	switch {
	case errors.Is(err, ErrPolicyDenied), errors.Is(err, ErrApprovalDenied):
		return LifecycleOutcomePolicyDenied
	case errors.Is(err, context.Canceled):
		return LifecycleOutcomeCancelled
	case errors.Is(err, context.DeadlineExceeded):
		return LifecycleOutcomeTimeout
	default:
		return LifecycleOutcomeFailed
	}
}

func (a *Agent) observeLifecycle(ctx context.Context, kind LifecycleKind, phase LifecyclePhase, err error) {
	if a.Lifecycle == nil {
		return
	}
	scope := lifecycleScopeFrom(ctx)
	ids := lifecycleIDsFrom(ctx)
	event := LifecycleEvent{
		Kind: kind, Phase: phase, At: time.Now().UTC(),
		ActionID: ids.actionID, AttemptID: ids.attemptID,
	}
	if scope != nil {
		event.RunID = scope.runID
		event.RootRunID = scope.rootRunID
		event.ParentRunID = scope.parentRunID
		event.SessionID = scope.sessionID
	}
	if err != nil {
		class := ClassifyError(err, lifecycleOperation(kind))
		event.Outcome = lifecycleOutcome(err)
		event.Error = &LifecycleError{Code: class.Code, Category: class.Category, Operation: class.Operation}
	} else if phase == LifecycleEnd {
		event.Outcome = LifecycleOutcomeCompleted
	}
	a.Lifecycle.ObserveLifecycle(ctx, event)
}

type lifecycleTool struct {
	next  tool.Tool
	agent *Agent
}

func (t lifecycleTool) Name() string        { return t.next.Name() }
func (t lifecycleTool) Description() string { return t.next.Description() }

func (t lifecycleTool) Spec() model.ToolSpec {
	if provider, ok := t.next.(tool.SpecProvider); ok {
		return provider.Spec()
	}
	return model.ToolSpec{Name: t.next.Name(), Description: t.next.Description()}
}

func (t lifecycleTool) Invoke(ctx context.Context, args map[string]any) (any, error) {
	attemptCtx := nextLifecycleAttempt(ctx, "tool")
	t.agent.observeLifecycle(attemptCtx, LifecycleToolAttempt, LifecycleStart, nil)
	value, err := t.next.Invoke(attemptCtx, args)
	t.agent.observeLifecycle(attemptCtx, LifecycleToolAttempt, LifecycleEnd, err)
	return value, err
}
