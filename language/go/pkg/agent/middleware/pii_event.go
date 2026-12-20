package middleware

import (
	"context"
	"fmt"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
)

// PIIFieldPolicy controls one structured content-block field.
type PIIFieldPolicy string

const (
	PIIFieldKeep   PIIFieldPolicy = "keep"
	PIIFieldDrop   PIIFieldPolicy = "drop"
	PIIFieldReject PIIFieldPolicy = "reject"
)

// PIIBlockPolicy controls structured image_url and data block fields without
// applying text redaction rules to them.
type PIIBlockPolicy struct {
	ImageURL PIIFieldPolicy
	Data     PIIFieldPolicy
}

// DefaultPIIBlockPolicy preserves structured block fields.
func DefaultPIIBlockPolicy() PIIBlockPolicy {
	return PIIBlockPolicy{ImageURL: PIIFieldKeep, Data: PIIFieldKeep}
}

func applyPIIBlockField(value, field string, policy PIIFieldPolicy) (string, error) {
	if policy == "" {
		policy = PIIFieldKeep
	}
	switch policy {
	case PIIFieldKeep:
		return value, nil
	case PIIFieldDrop:
		return "", nil
	case PIIFieldReject:
		if value != "" {
			return "", fmt.Errorf("pii: %s content block rejected", field)
		}
		return value, nil
	default:
		return "", fmt.Errorf("pii: invalid %s block policy %q", field, policy)
	}
}

// PIIRedactedSink wraps a sink so each emitted event receives redacted copies
// of data values. The original event and its nested data are not mutated.
func PIIRedactedSink(sink event.Sink, redactor PIIRedactor) event.Sink {
	return piiRedactedSink{sink: sink, redactor: redactor}
}

type piiRedactedSink struct {
	sink     event.Sink
	redactor PIIRedactor
}

func (s piiRedactedSink) Emit(ctx context.Context, ev event.Event) error {
	if s.sink == nil {
		return nil
	}
	copyEvent := ev
	if ev.Data != nil {
		redacted, _ := redactValue(s.redactor, ev.Data).(map[string]any)
		copyEvent.Data = redacted
	}
	return s.sink.Emit(ctx, copyEvent)
}
