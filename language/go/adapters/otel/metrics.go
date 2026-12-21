package otel

import (
	"context"
	"errors"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/metric"
)

var ErrMeterRequired = errors.New("otel: meter provider is required")

type Metrics struct {
	Meter metric.Meter
}

func NewMetrics(provider metric.MeterProvider) Metrics {
	if provider == nil {
		return Metrics{}
	}
	return Metrics{Meter: provider.Meter("github.com/axisvela/praxo-core")}
}

func (m Metrics) RecordFailure(ctx context.Context, labels map[string]string) error {
	bounded, err := agent.MetricLabels(labels)
	if err != nil {
		return err
	}
	if m.Meter == nil {
		return ErrMeterRequired
	}
	failures, err := m.Meter.Int64Counter(
		"praxo.execution.failures",
		metric.WithDescription("Execution failures with bounded classification labels"),
		metric.WithUnit("{failure}"),
	)
	if err != nil {
		return err
	}
	failures.Add(ctx, 1, metric.WithAttributes(
		attribute.String("code", bounded["code"]),
		attribute.String("category", bounded["category"]),
		attribute.String("operation", bounded["operation"]),
	))
	return nil
}
