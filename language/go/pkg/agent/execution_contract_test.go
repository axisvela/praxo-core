package agent

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

func TestExecutionEffectsRequireExplicitEvidence(t *testing.T) {
	unknown, err := AssessEffects(false, false, false)
	if err != nil || unknown.EffectCertainty != EffectUnknown || unknown.RetryAuthorized {
		t.Fatalf("unknown = %+v, %v", unknown, err)
	}
	retryUnknown, _ := AssessEffects(false, false, true)
	if retryUnknown.RetryAuthorized {
		t.Fatal("unknown effect must not authorize retry")
	}
	committed, _ := AssessEffects(true, false, true)
	if committed.EffectCertainty != EffectCommitted || !committed.RetryAuthorized {
		t.Fatalf("committed = %+v", committed)
	}
	noEffect, _ := AssessEffects(false, true, false)
	if noEffect.EffectCertainty != EffectNoEffect || noEffect.RetryAuthorized {
		t.Fatalf("no-effect = %+v", noEffect)
	}
	if _, err := AssessEffects(true, true, false); err == nil {
		t.Fatal("contradictory evidence accepted")
	}
	outcome, err := NewExecutionOutcome("failed", "AGENT_DEADLINE_EXCEEDED", true, false, true)
	if err != nil || outcome.State != "failed" || outcome.Reason != "AGENT_DEADLINE_EXCEEDED" ||
		outcome.EffectCertainty != EffectCommitted || !outcome.RetryAuthorized {
		t.Fatalf("outcome = %+v, %v", outcome, err)
	}
	if _, err := NewExecutionOutcome("completed", "OK", false, false, false); err == nil {
		t.Fatal("invalid state accepted")
	}
	if _, err := NewExecutionOutcome("failed", "", false, false, false); err == nil {
		t.Fatal("missing reason accepted")
	}
}

func TestMetricLabelsAreBounded(t *testing.T) {
	labels := map[string]string{
		"code":      "AGENT_MAX_STEPS",
		"category":  "resource",
		"operation": "run.execute",
	}
	got, err := MetricLabels(labels)
	if err != nil || !reflect.DeepEqual(got, labels) {
		t.Fatalf("labels = %v, %v", got, err)
	}
	for _, extra := range []string{"run_id", "session_id", "message", "tool_name", "url"} {
		candidate := map[string]string{}
		for key, value := range labels {
			candidate[key] = value
		}
		candidate[extra] = "x"
		if _, err := MetricLabels(candidate); err == nil {
			t.Fatalf("extra label %q accepted", extra)
		}
	}
	if _, err := MetricLabels(map[string]string{"code": "C", "category": "tool"}); err == nil {
		t.Fatal("missing operation accepted")
	}
}

func TestRunDeadlinePropagatesToModelAndTool(t *testing.T) {
	tools := tool.NewRegistry()
	var toolSawDeadline time.Time
	tools.Register(&deadlineTool{seen: &toolSawDeadline})
	var modelSawDeadline time.Time
	var owned bool
	probe := modelFunc(func(ctx context.Context, _ model.Request) (model.Response, error) {
		modelSawDeadline, _ = ExecutionDeadlineFrom(ctx)
		owned = ExecutionDeadlineOwned(ctx)
		return model.Response{Message: model.Message{ToolCalls: []model.ToolCall{{ID: "c1", Name: "deadline"}}}}, nil
	})
	ag, err := NewLegacy(Options{Model: probe, Tools: tools, Deadline: 2 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	second := modelFunc(func(context.Context, model.Request) (model.Response, error) {
		return model.Response{Message: model.Message{Content: "done"}}, nil
	})
	calls := 0
	ag.Model = modelFunc(func(ctx context.Context, req model.Request) (model.Response, error) {
		calls++
		if calls == 1 {
			return probe(ctx, req)
		}
		return second(ctx, req)
	})
	if _, err := ag.Run(context.Background(), Session{ID: "deadline"}, "go"); err != nil {
		t.Fatal(err)
	}
	if modelSawDeadline.IsZero() || toolSawDeadline.IsZero() || !owned {
		t.Fatalf("model deadline=%v tool deadline=%v owned=%v", modelSawDeadline, toolSawDeadline, owned)
	}
	if remaining := time.Until(toolSawDeadline); remaining <= 0 || remaining > 2*time.Second {
		t.Fatalf("tool remaining = %v", remaining)
	}
}

func TestRunDeadlineExpiryClassifiesOwnedDeadline(t *testing.T) {
	blocking := modelFunc(func(ctx context.Context, _ model.Request) (model.Response, error) {
		<-ctx.Done()
		return model.Response{}, ctx.Err()
	})
	ag, err := NewLegacy(Options{Model: blocking, Deadline: 20 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	_, err = ag.Run(context.Background(), Session{ID: "deadline"}, "go")
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("err = %v, want deadline exceeded", err)
	}
	class := ClassifyError(err, "run.execute")
	if class.Code != "AGENT_DEADLINE_EXCEEDED" || class.Category != "lifecycle" {
		t.Fatalf("class = %+v", class)
	}
}

type deadlineTool struct{ seen *time.Time }

func (d *deadlineTool) Name() string        { return "deadline" }
func (d *deadlineTool) Description() string { return "deadline" }
func (d *deadlineTool) Invoke(ctx context.Context, _ map[string]any) (any, error) {
	*d.seen, _ = ExecutionDeadlineFrom(ctx)
	return "ok", nil
}

type modelFunc func(context.Context, model.Request) (model.Response, error)

func (f modelFunc) Generate(ctx context.Context, req model.Request) (model.Response, error) {
	return f(ctx, req)
}

func TestRunRetainsSecondaryErrorsAndRecordsOutcome(t *testing.T) {
	primary := errors.New("model failed")
	secondary := errors.New("cleanup failed")
	var ledgerRecords []OutcomeRecord
	ledger := NewMemoryOutcomeLedger()
	ag, err := NewLegacy(Options{
		Model: &stubModel{err: primary},
		Middleware: []Middleware{{AfterRun: func(context.Context, *Result, error) error {
			return secondary
		}}},
		OutcomeLedger: ledger,
	})
	if err != nil {
		t.Fatal(err)
	}
	_, err = ag.Run(context.Background(), Session{ID: "secondary"}, "go")
	if !errors.Is(err, primary) || errors.Is(err, secondary) {
		t.Fatalf("err = %v", err)
	}
	secondaryErrors := SecondaryErrors(err)
	if len(secondaryErrors) != 1 || !errors.Is(secondaryErrors[0], secondary) {
		t.Fatalf("secondary = %v", secondaryErrors)
	}
	if records := ledger.Records(); len(records) != 1 || records[0].State != "failed" ||
		records[0].Reason != "EXECUTION_INTERNAL" || records[0].EffectCertainty != EffectUnknown ||
		records[0].RetryAuthorized {
		t.Fatalf("records = %+v", records)
	}
	ledgerRecords = ledger.Records()
	if ledgerRecords[0].SessionID != "secondary" {
		t.Fatalf("record session = %+v", ledgerRecords[0])
	}
}

func TestRunCancellationEmitsStatusProjectionAndLedger(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	started := make(chan struct{})
	waiting := modelFunc(func(ctx context.Context, _ model.Request) (model.Response, error) {
		close(started)
		<-ctx.Done()
		return model.Response{}, ctx.Err()
	})
	var statuses []string
	ledger := NewMemoryOutcomeLedger()
	ag, err := NewLegacy(Options{
		Model: waiting,
		OnStream: func(part StreamPart) error {
			if part.Kind == StreamValues {
				if data, ok := part.Data.(map[string]any); ok {
					if status, ok := data["status"].(string); ok {
						statuses = append(statuses, status)
					}
				}
			}
			return nil
		},
		OutcomeLedger: ledger,
	})
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() {
		_, err := ag.Run(ctx, Session{ID: "cancel"}, "go")
		done <- err
	}()
	<-started
	cancel()
	if err := <-done; !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v", err)
	}
	if !reflect.DeepEqual(statuses, []string{string(StatusCancelled)}) {
		t.Fatalf("statuses = %v", statuses)
	}
	records := ledger.Records()
	if len(records) != 1 || records[0].State != "cancelled" || records[0].Reason != "AGENT_CANCELLED" {
		t.Fatalf("records = %+v", records)
	}
	if records[0].EffectCertainty != EffectUnknown || records[0].RetryAuthorized {
		t.Fatalf("cancelled record must not establish effect certainty or retry: %+v", records[0])
	}
}

func TestOutcomeLedgersRejectRetryWithoutKnownEffect(t *testing.T) {
	record := OutcomeRecord{
		RunID: "run-unknown", SessionID: "s1", State: "failed",
		Reason: "AGENT_DEADLINE_EXCEEDED", EffectCertainty: EffectUnknown,
		RetryAuthorized: true,
	}
	if err := NewMemoryOutcomeLedger().RecordOutcome(context.Background(), record); err == nil {
		t.Fatal("memory ledger accepted retry authorization with unknown effect")
	}
	fileLedger := &FileOutcomeLedger{Path: filepath.Join(t.TempDir(), "outcomes.jsonl")}
	if err := fileLedger.RecordOutcome(context.Background(), record); err == nil {
		t.Fatal("file ledger accepted retry authorization with unknown effect")
	}
}

func TestFileOutcomeLedgerPersistsRunOutcome(t *testing.T) {
	path := filepath.Join(t.TempDir(), "outcomes.jsonl")
	ledger := &FileOutcomeLedger{Path: path}
	record := OutcomeRecord{
		RunID: "run-1", SessionID: "s1", State: "failed",
		Reason: "AGENT_DEADLINE_EXCEEDED", EffectCertainty: EffectUnknown,
	}
	if err := ledger.RecordOutcome(context.Background(), record); err != nil {
		t.Fatal(err)
	}
	loaded, err := ledger.LoadOutcome("run-1")
	if err != nil || !reflect.DeepEqual(loaded, record) {
		t.Fatalf("loaded = %+v, %v", loaded, err)
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatal(err)
	}
}
