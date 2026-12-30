package correlation

import (
	"regexp"
	"strings"
)

var (
	traceParentPattern     = regexp.MustCompile(`^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$`)
	traceStateKeyPattern   = regexp.MustCompile(`^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$`)
	traceStateValuePattern = regexp.MustCompile(`^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$`)
)

type TraceParent struct {
	Version string `json:"version"`
	TraceID string `json:"traceId"`
	SpanID  string `json:"spanId"`
	Flags   string `json:"flags"`
	Sampled bool   `json:"sampled"`
}

type TraceStateMember struct {
	Key   string `json:"key"`
	Value string `json:"value"`
}

type Observation struct {
	TraceID    string `json:"traceId"`
	SpanID     string `json:"spanId"`
	Flags      string `json:"flags"`
	Sampled    bool   `json:"sampled"`
	TraceState string `json:"tracestate,omitempty"`
}

func zeroHex(value string) bool {
	for _, char := range value {
		if char != '0' {
			return false
		}
	}
	return true
}

func ParseTraceParent(value string) (TraceParent, error) {
	if len(value) > 55 {
		return TraceParent{}, invalid("traceparent must be a string of at most 55 characters")
	}
	match := traceParentPattern.FindStringSubmatch(value)
	if match == nil {
		return TraceParent{}, invalid("traceparent must be strict lowercase version 00")
	}
	traceID, spanID, flags := match[1], match[2], match[3]
	if zeroHex(traceID) {
		return TraceParent{}, invalid("traceparent trace-id must not be all zero")
	}
	if zeroHex(spanID) {
		return TraceParent{}, invalid("traceparent parent-id must not be all zero")
	}
	var flagValue int
	for _, char := range flags {
		flagValue <<= 4
		switch {
		case char >= '0' && char <= '9':
			flagValue += int(char - '0')
		default:
			flagValue += int(char-'a') + 10
		}
	}
	return TraceParent{Version: "00", TraceID: traceID, SpanID: spanID, Flags: flags, Sampled: flagValue&1 == 1}, nil
}

func FormatTraceParent(traceID, spanID, flags string) (string, error) {
	if !regexp.MustCompile(`^[0-9a-f]{32}$`).MatchString(traceID) || zeroHex(traceID) {
		return "", invalid("trace-id must be 32 lowercase non-zero hex characters")
	}
	if !regexp.MustCompile(`^[0-9a-f]{16}$`).MatchString(spanID) || zeroHex(spanID) {
		return "", invalid("span-id must be 16 lowercase non-zero hex characters")
	}
	if flags == "" {
		flags = "01"
	}
	if !regexp.MustCompile(`^[0-9a-f]{2}$`).MatchString(flags) {
		return "", invalid("trace flags must be 2 lowercase hex characters")
	}
	value := "00-" + traceID + "-" + spanID + "-" + flags
	if _, err := ParseTraceParent(value); err != nil {
		return "", err
	}
	return value, nil
}

func ParseTraceState(value string) ([]TraceStateMember, error) {
	if value == "" || strings.TrimSpace(value) == "" {
		return nil, invalid("tracestate must not be empty when present")
	}
	if hasControl(value) {
		return nil, invalid("tracestate contains control characters")
	}
	if len(value) > MaxTraceStateBytes {
		return nil, invalid("tracestate exceeds byte limit")
	}
	parts := strings.Split(value, ",")
	if len(parts) > MaxTraceStateMembers {
		return nil, invalid("tracestate exceeds member limit")
	}
	seen := map[string]bool{}
	parsed := make([]TraceStateMember, 0, len(parts))
	for _, part := range parts {
		text := strings.TrimSpace(part)
		if !strings.Contains(text, "=") {
			return nil, invalid("tracestate member missing '='")
		}
		key, val, _ := strings.Cut(text, "=")
		if !traceStateKeyPattern.MatchString(key) {
			return nil, invalid("tracestate key invalid")
		}
		if seen[key] {
			return nil, invalid("duplicate tracestate key")
		}
		if val == "" || !traceStateValuePattern.MatchString(val) || strings.HasPrefix(val, " ") || strings.HasSuffix(val, " ") {
			return nil, invalid("tracestate value invalid")
		}
		seen[key] = true
		parsed = append(parsed, TraceStateMember{Key: key, Value: val})
	}
	return parsed, nil
}

func FormatTraceState(members []TraceStateMember) (string, error) {
	if len(members) == 0 {
		return "", nil
	}
	parts := make([]string, 0, len(members))
	for _, member := range members {
		parts = append(parts, member.Key+"="+member.Value)
	}
	value := strings.Join(parts, ",")
	if _, err := ParseTraceState(value); err != nil {
		return "", err
	}
	return value, nil
}

func EncodeObservation(traceID, spanID, flags, traceState string) (map[string]string, error) {
	if flags == "" {
		flags = "01"
	}
	traceParent, err := FormatTraceParent(traceID, spanID, flags)
	if err != nil {
		return nil, err
	}
	headers := map[string]string{"traceparent": traceParent}
	if traceState != "" {
		parsed, err := ParseTraceState(traceState)
		if err != nil {
			return nil, err
		}
		normalized, err := FormatTraceState(parsed)
		if err != nil {
			return nil, err
		}
		headers["tracestate"] = normalized
	}
	return headers, nil
}

func EncodeObservationFromTraceParent(traceParent, traceState string) (map[string]string, error) {
	parsed, err := ParseTraceParent(traceParent)
	if err != nil {
		return nil, err
	}
	return EncodeObservation(parsed.TraceID, parsed.SpanID, parsed.Flags, traceState)
}

func DecodeObservation(headers map[string]string) (Observation, error) {
	if headers == nil {
		return Observation{}, invalid("headers must be an object")
	}
	lowered := map[string]string{}
	for key, value := range headers {
		if hasControl(value) {
			return Observation{}, invalid("header value contains control characters")
		}
		lowered[strings.ToLower(key)] = value
	}
	rawTraceParent, ok := lowered["traceparent"]
	if !ok {
		return Observation{}, invalid("traceparent header is required")
	}
	parsed, err := ParseTraceParent(rawTraceParent)
	if err != nil {
		return Observation{}, err
	}
	result := Observation{
		TraceID: parsed.TraceID, SpanID: parsed.SpanID,
		Flags: parsed.Flags, Sampled: parsed.Sampled,
	}
	if rawState, ok := lowered["tracestate"]; ok && rawState != "" {
		members, err := ParseTraceState(rawState)
		if err != nil {
			return Observation{}, err
		}
		normalized, err := FormatTraceState(members)
		if err != nil {
			return Observation{}, err
		}
		result.TraceState = normalized
	}
	return result, nil
}
