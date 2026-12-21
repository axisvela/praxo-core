package middleware

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
)

const (
	piiRedactionMaxDepth       = 32
	piiRedactionMaxNodes       = 4096
	piiRedactionMaxStringBytes = 1 << 20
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
		state := &redactionState{nodes: 1}
		redacted, err := redactValueBounded(s.redactor, ev.Data, 0, state)
		if err != nil {
			return err
		}
		copyEvent.Data = redacted.(map[string]any)
	}
	return s.sink.Emit(ctx, copyEvent)
}

type redactionState struct {
	nodes int
}

func redactValueBounded(redactor PIIRedactor, value any, depth int, state *redactionState) (any, error) {
	if depth > piiRedactionMaxDepth {
		return nil, errors.New("pii: event data exceeds redaction max depth")
	}
	if depth > 0 {
		state.nodes++
		if state.nodes > piiRedactionMaxNodes {
			return nil, errors.New("pii: event data exceeds redaction max nodes")
		}
	}
	checkString := func(text string) error {
		if len(text) > piiRedactionMaxStringBytes {
			return errors.New("pii: event data exceeds redaction max string size")
		}
		return nil
	}
	switch v := value.(type) {
	case string:
		if err := checkString(v); err != nil {
			return nil, err
		}
		return redactor.Redact(v), nil
	case []byte:
		if len(v) > piiRedactionMaxStringBytes {
			return nil, errors.New("pii: event data exceeds redaction max string size")
		}
		return []byte(redactor.Redact(string(v))), nil
	case json.RawMessage:
		if !json.Valid(v) {
			if err := checkString(string(v)); err != nil {
				return nil, err
			}
			return redactor.Redact(string(v)), nil
		}
		decoder := json.NewDecoder(bytes.NewReader(v))
		decoder.UseNumber()
		var decoded any
		if err := decoder.Decode(&decoded); err != nil {
			if err := checkString(string(v)); err != nil {
				return nil, err
			}
			return redactor.Redact(string(v)), nil
		}
		redacted, err := redactValueBounded(redactor, decoded, depth+1, state)
		if err != nil {
			return nil, err
		}
		encoded, err := json.Marshal(redacted)
		if err != nil {
			if err := checkString(string(v)); err != nil {
				return nil, err
			}
			return redactor.Redact(string(v)), nil
		}
		return json.RawMessage(encoded), nil
	case map[string]any:
		out := make(map[string]any, len(v))
		for key, item := range v {
			redacted, err := redactValueBounded(redactor, item, depth+1, state)
			if err != nil {
				return nil, err
			}
			out[key] = redacted
		}
		return out, nil
	case map[string]string:
		out := make(map[string]string, len(v))
		for key, item := range v {
			state.nodes++
			if state.nodes > piiRedactionMaxNodes {
				return nil, errors.New("pii: event data exceeds redaction max nodes")
			}
			if err := checkString(item); err != nil {
				return nil, err
			}
			out[key] = redactor.Redact(item)
		}
		return out, nil
	case []any:
		out := make([]any, len(v))
		for i, item := range v {
			redacted, err := redactValueBounded(redactor, item, depth+1, state)
			if err != nil {
				return nil, err
			}
			out[i] = redacted
		}
		return out, nil
	case []string:
		out := make([]string, len(v))
		for i, item := range v {
			state.nodes++
			if state.nodes > piiRedactionMaxNodes {
				return nil, errors.New("pii: event data exceeds redaction max nodes")
			}
			if err := checkString(item); err != nil {
				return nil, err
			}
			out[i] = redactor.Redact(item)
		}
		return out, nil
	default:
		return value, nil
	}
}
