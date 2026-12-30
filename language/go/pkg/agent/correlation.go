package agent

import "context"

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

func withExecutionCorrelation(ctx context.Context, correlation ExecutionCorrelation) context.Context {
	return context.WithValue(ctx, executionCorrelationKey{}, correlation)
}

func runCorrelation(ctx context.Context, runID, sessionID string) (context.Context, ExecutionCorrelation) {
	parent := CorrelationFrom(ctx)
	correlation := ExecutionCorrelation{
		RunID:     runID,
		RootRunID: runID,
		SessionID: sessionID,
	}
	if parent.RunID != "" {
		correlation.RootRunID = parent.RootRunID
		if correlation.RootRunID == "" {
			correlation.RootRunID = parent.RunID
		}
		correlation.ParentRunID = parent.RunID
	}
	return withExecutionCorrelation(ctx, correlation), correlation
}
