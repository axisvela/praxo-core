package correlation

import (
	"bytes"
	"encoding/json"
	"io"
	"unicode/utf8"
)

func encodeJSON(value any) ([]byte, error) {
	var buf bytes.Buffer
	encoder := json.NewEncoder(&buf)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(value); err != nil {
		return nil, err
	}
	return bytes.TrimSuffix(buf.Bytes(), []byte("\n")), nil
}

func EncodeSnapshot(snapshot Snapshot) ([]byte, error) {
	validated, err := ValidateSnapshot(snapshot)
	if err != nil {
		return nil, err
	}
	return encodeJSON(validated)
}

func strictObject(data []byte) (map[string]json.RawMessage, error) {
	if len(data) > MaxEnvelopeBytes*2 || !utf8.Valid(data) {
		return nil, invalid("json object exceeds limit or is not utf-8")
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	token, err := decoder.Token()
	if err != nil || token != json.Delim('{') {
		return nil, invalid("expected a json object")
	}
	fields := map[string]json.RawMessage{}
	for decoder.More() {
		token, err := decoder.Token()
		if err != nil {
			return nil, invalid("invalid json object key")
		}
		key, ok := token.(string)
		if !ok || fields[key] != nil {
			return nil, invalid("duplicate or invalid json object key")
		}
		var value json.RawMessage
		if err := decoder.Decode(&value); err != nil {
			return nil, invalid("invalid json object value")
		}
		trimmed := bytes.TrimSpace(value)
		if len(trimmed) == 0 || bytes.Equal(trimmed, []byte("null")) {
			return nil, invalid("json object value must not be null")
		}
		fields[key] = value
	}
	if token, err := decoder.Token(); err != nil || token != json.Delim('}') {
		return nil, invalid("unterminated json object")
	}
	if _, err := decoder.Token(); err != io.EOF {
		return nil, invalid("trailing data after json object")
	}
	return fields, nil
}

func decodeStringField(raw json.RawMessage, allowEmpty bool) (string, error) {
	var value string
	if err := json.Unmarshal(raw, &value); err != nil {
		return "", invalid("json field must be a string")
	}
	if !allowEmpty && value == "" {
		return "", invalid("json string field must not be empty")
	}
	return value, nil
}

func decodeRefJSON(raw json.RawMessage, allowed []string, untrusted bool) (Ref, error) {
	fields, err := strictObject(raw)
	if err != nil {
		return Ref{}, err
	}
	allowedKeys := map[string]bool{
		"source": true, "type": true, "id": true, "version": true, "verified": true,
	}
	for key := range fields {
		if !allowedKeys[key] {
			return Ref{}, invalid("ref contains unknown fields")
		}
	}
	source, err := decodeStringField(fields["source"], false)
	if err != nil || fields["source"] == nil {
		return Ref{}, invalid("ref source invalid")
	}
	typ, err := decodeStringField(fields["type"], false)
	if err != nil || fields["type"] == nil {
		return Ref{}, invalid("ref type invalid")
	}
	id, err := decodeStringField(fields["id"], false)
	if err != nil || fields["id"] == nil {
		return Ref{}, invalid("ref id invalid")
	}
	ref := Ref{Source: source, Type: typ, ID: id}
	if rawVersion, ok := fields["version"]; ok {
		version, err := decodeStringField(rawVersion, false)
		if err != nil {
			return Ref{}, err
		}
		ref.Version = version
	}
	if rawVerified, ok := fields["verified"]; ok {
		var verified bool
		if err := json.Unmarshal(rawVerified, &verified); err != nil {
			return Ref{}, invalid("ref verified must be a boolean")
		}
		ref.Verified = verified
	}
	return validateRef(ref, allowed, untrusted)
}

func decodeLinkJSON(raw json.RawMessage, untrusted bool) (CausalLink, error) {
	fields, err := strictObject(raw)
	if err != nil {
		return CausalLink{}, err
	}
	if len(fields) != 2 || fields["type"] == nil || fields["target"] == nil {
		return CausalLink{}, invalid("causal link must have exactly type and target")
	}
	typ, err := decodeStringField(fields["type"], false)
	if err != nil {
		return CausalLink{}, err
	}
	allowed, ok := CausalEdges[typ]
	if !ok {
		return CausalLink{}, invalid("causal edge type not in frozen enum")
	}
	target, err := decodeRefJSON(fields["target"], allowed, untrusted)
	if err != nil {
		return CausalLink{}, err
	}
	return CausalLink{Type: typ, Target: target}, nil
}

func decodeSnapshotJSON(data []byte, untrusted bool) (Snapshot, error) {
	if len(data) > MaxSnapshotBytes*2 {
		return Snapshot{}, invalid("snapshot exceeds byte budget")
	}
	fields, err := strictObject(data)
	if err != nil {
		return Snapshot{}, err
	}
	allowed := map[string]bool{
		"runId": true, "rootRunId": true, "parentRunId": true, "actionId": true,
		"attemptId": true, "sessionId": true, "scopeRef": true, "correlationRef": true,
		"sessionRef": true, "processRef": true, "checkpointRef": true,
		"domainRefs": true, "causalLinks": true,
	}
	for key := range fields {
		if !allowed[key] {
			return Snapshot{}, invalid("snapshot contains unknown fields")
		}
	}
	snapshot := Snapshot{}
	stringTargets := map[string]*string{
		"runId": &snapshot.RunID, "rootRunId": &snapshot.RootRunID,
		"parentRunId": &snapshot.ParentRunID, "actionId": &snapshot.ActionID,
		"attemptId": &snapshot.AttemptID, "sessionId": &snapshot.SessionID,
	}
	for key, target := range stringTargets {
		if _, ok := fields[key]; !ok {
			continue
		}
		value, err := decodeStringField(fields[key], false)
		if err != nil {
			return Snapshot{}, err
		}
		*target = value
	}
	refFields := map[string]struct {
		target  **Ref
		allowed []string
	}{
		"scopeRef":       {&snapshot.ScopeRef, []string{RefTypeScope}},
		"correlationRef": {&snapshot.CorrelationRef, []string{RefTypeCorrelation}},
		"sessionRef":     {&snapshot.SessionRef, []string{RefTypeSession}},
		"processRef":     {&snapshot.ProcessRef, []string{RefTypeProcess}},
		"checkpointRef":  {&snapshot.CheckpointRef, []string{RefTypeCheckpoint}},
	}
	for key, spec := range refFields {
		if raw, ok := fields[key]; ok {
			ref, err := decodeRefJSON(raw, spec.allowed, untrusted)
			if err != nil {
				return Snapshot{}, err
			}
			copied := ref
			*spec.target = &copied
		}
	}
	if raw, ok := fields["domainRefs"]; ok {
		var items []json.RawMessage
		if err := json.Unmarshal(raw, &items); err != nil || items == nil {
			return Snapshot{}, invalid("domainRefs must be an array")
		}
		for _, item := range items {
			ref, err := decodeRefJSON(item, nil, untrusted)
			if err != nil {
				return Snapshot{}, err
			}
			snapshot.DomainRefs = append(snapshot.DomainRefs, ref)
		}
	}
	if raw, ok := fields["causalLinks"]; ok {
		var items []json.RawMessage
		if err := json.Unmarshal(raw, &items); err != nil || items == nil {
			return Snapshot{}, invalid("causalLinks must be an array")
		}
		for _, item := range items {
			link, err := decodeLinkJSON(item, untrusted)
			if err != nil {
				return Snapshot{}, err
			}
			snapshot.CausalLinks = append(snapshot.CausalLinks, link)
		}
	}
	return validateSnapshot(snapshot, untrusted)
}

func DecodeSnapshot(data []byte, untrusted bool) (Snapshot, error) {
	return decodeSnapshotJSON(data, untrusted)
}
