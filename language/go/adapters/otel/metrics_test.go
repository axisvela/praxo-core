package otel

import (
	"context"
	"errors"
	"testing"

	sdkmetric "go.opentelemetry.io/otel/sdk/metric"
	"go.opentelemetry.io/otel/sdk/metric/metricdata"
)

func TestMetricsRequiresMeterProvider(t *testing.T) {
	labels := map[string]string{
		"code":      "AGENT_MAX_STEPS",
		"category":  "resource",
		"operation": "run.execute",
	}
	if err := (Metrics{}).RecordFailure(context.Background(), labels); !errors.Is(err, ErrMeterRequired) {
		t.Fatalf("got %v, want %v", err, ErrMeterRequired)
	}
}

func TestMetricsRecordsBoundedFailureLabels(t *testing.T) {
	reader := sdkmetric.NewManualReader()
	provider := sdkmetric.NewMeterProvider(sdkmetric.WithReader(reader))
	t.Cleanup(func() { _ = provider.Shutdown(context.Background()) })
	metrics := NewMetrics(provider)
	labels := map[string]string{
		"code":      "AGENT_MAX_STEPS",
		"category":  "resource",
		"operation": "run.execute",
	}
	if err := metrics.RecordFailure(context.Background(), labels); err != nil {
		t.Fatal(err)
	}
	var data metricdata.ResourceMetrics
	if err := reader.Collect(context.Background(), &data); err != nil {
		t.Fatal(err)
	}
	if len(data.ScopeMetrics) != 1 || len(data.ScopeMetrics[0].Metrics) != 1 {
		t.Fatalf("metrics = %+v", data.ScopeMetrics)
	}
	recorded := data.ScopeMetrics[0].Metrics[0]
	if recorded.Name != "praxo.execution.failures" {
		t.Fatalf("name = %q", recorded.Name)
	}
	sum, ok := recorded.Data.(metricdata.Sum[int64])
	if !ok || len(sum.DataPoints) != 1 || sum.DataPoints[0].Value != 1 {
		t.Fatalf("data = %+v", recorded.Data)
	}
	got := map[string]string{}
	for _, item := range sum.DataPoints[0].Attributes.ToSlice() {
		got[string(item.Key)] = item.Value.AsString()
	}
	want := map[string]string{
		"code":      "AGENT_MAX_STEPS",
		"category":  "resource",
		"operation": "run.execute",
	}
	if len(got) != len(want) {
		t.Fatalf("attributes = %v", got)
	}
	for key, value := range want {
		if got[key] != value {
			t.Fatalf("attributes = %v", got)
		}
	}
}

func TestMetricsRejectsUnboundedLabelsBeforeRecording(t *testing.T) {
	reader := sdkmetric.NewManualReader()
	provider := sdkmetric.NewMeterProvider(sdkmetric.WithReader(reader))
	t.Cleanup(func() { _ = provider.Shutdown(context.Background()) })
	metrics := NewMetrics(provider)
	err := metrics.RecordFailure(context.Background(), map[string]string{
		"code":      "AGENT_MAX_STEPS",
		"category":  "resource",
		"operation": "run.execute",
		"run_id":    "run-1",
	})
	if err == nil {
		t.Fatal("expected unbounded metric label rejection")
	}
	var data metricdata.ResourceMetrics
	if err := reader.Collect(context.Background(), &data); err != nil {
		t.Fatal(err)
	}
	if len(data.ScopeMetrics) != 0 {
		t.Fatalf("metrics recorded after rejected labels: %+v", data.ScopeMetrics)
	}
}
