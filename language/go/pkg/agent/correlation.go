package agent

import (
	"context"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
)

// ExecutionCorrelation is the trusted, read-only correlation of one run.
type ExecutionCorrelation struct {
	RunID       string
	RootRunID   string
	ParentRunID string
	SessionID   string
}

type executionCorrelationKey struct{}

// CorrelationFrom returns the correlation attached to ctx, if any.
func CorrelationFrom(ctx context.Context) ExecutionCorrelation {
	correlation, _ := ctx.Value(executionCorrelationKey{}).(ExecutionCorrelation)
	return correlation
}

// CorrelationSnapshotFrom returns the validated execution snapshot attached to ctx.
func CorrelationSnapshotFrom(ctx context.Context) correlation.Snapshot {
	snapshot, _ := correlation.FromContext(ctx)
	return snapshot
}

func withExecutionCorrelation(ctx context.Context, corr ExecutionCorrelation) context.Context {
	return context.WithValue(ctx, executionCorrelationKey{}, corr)
}

func runCorrelation(ctx context.Context, runID, sessionID string) (context.Context, ExecutionCorrelation) {
	parent := CorrelationFrom(ctx)
	corr := ExecutionCorrelation{
		RunID:     runID,
		RootRunID: runID,
		SessionID: sessionID,
	}
	if parent.RunID != "" {
		corr.RootRunID = parent.RootRunID
		if corr.RootRunID == "" {
			corr.RootRunID = parent.RunID
		}
		corr.ParentRunID = parent.RunID
	}
	ctx = withExecutionCorrelation(ctx, corr)
	var snapshot correlation.Snapshot
	if parentSnapshot, ok := correlation.FromContext(ctx); ok && parentSnapshot.RunID != "" {
		if started, err := correlation.StartRun(&parentSnapshot, runID, sessionID, correlation.HostContext{}); err == nil {
			snapshot = started
		}
	}
	if snapshot.RunID == "" {
		candidate := correlation.Snapshot{
			RunID: runID, RootRunID: corr.RootRunID, ParentRunID: corr.ParentRunID, SessionID: sessionID,
		}
		if validated, err := correlation.ValidateSnapshot(candidate); err == nil {
			snapshot = validated
		}
	}
	if snapshot.RunID != "" {
		if next, err := correlation.WithSnapshot(ctx, snapshot); err == nil {
			ctx = next
		}
	}
	return ctx, corr
}
