package correlation

import (
	"encoding/json"
)

type Envelope struct {
	Kind           string       `json:"kind"`
	Version        string       `json:"version"`
	RunID          string       `json:"runId"`
	RootRunID      string       `json:"rootRunId"`
	SessionID      string       `json:"sessionId,omitempty"`
	CorrelationRef *Ref         `json:"correlationRef,omitempty"`
	SessionRef     *Ref         `json:"sessionRef,omitempty"`
	ProcessRef     *Ref         `json:"processRef,omitempty"`
	CheckpointRef  *Ref         `json:"checkpointRef,omitempty"`
	DomainRefs     []Ref        `json:"domainRefs,omitempty"`
	CausalLinks    []CausalLink `json:"causalLinks,omitempty"`
}

func EncodeEnvelope(snapshot Snapshot) (Envelope, error) {
	validated, err := ValidateSnapshot(snapshot)
	if err != nil {
		return Envelope{}, err
	}
	if validated.RunID == "" || validated.RootRunID == "" {
		return Envelope{}, invalid("propagated snapshot requires runId and rootRunId")
	}
	envelope := Envelope{
		Kind: PropagationKind, Version: PropagationVersion,
		RunID: validated.RunID, RootRunID: validated.RootRunID, SessionID: validated.SessionID,
	}
	copyRef := func(ref *Ref) *Ref {
		if ref == nil {
			return nil
		}
		copied := ProjectRef(*ref)
		return &copied
	}
	envelope.CorrelationRef = copyRef(validated.CorrelationRef)
	envelope.SessionRef = copyRef(validated.SessionRef)
	envelope.ProcessRef = copyRef(validated.ProcessRef)
	envelope.CheckpointRef = copyRef(validated.CheckpointRef)
	if len(validated.DomainRefs) > MaxWorkerEnvelopeDomainRefs {
		return Envelope{}, invalid("domainRefs exceeds propagation limit")
	}
	for _, ref := range validated.DomainRefs {
		envelope.DomainRefs = append(envelope.DomainRefs, ProjectRef(ref))
	}
	if len(validated.CausalLinks) > MaxPropagationCausalLinks {
		return Envelope{}, invalid("causalLinks exceeds propagation limit")
	}
	for _, link := range validated.CausalLinks {
		envelope.CausalLinks = append(envelope.CausalLinks, CausalLink{
			Type: link.Type, Target: ProjectRef(link.Target),
		})
	}
	size, err := byteLen(envelope)
	if err != nil {
		return Envelope{}, err
	}
	if size > MaxEnvelopeBytes {
		return Envelope{}, invalid("envelope exceeds byte budget")
	}
	return envelope, nil
}

func DecodeEnvelope(envelope Envelope) (Snapshot, error) {
	if envelope.Kind != PropagationKind || envelope.Version != PropagationVersion {
		return Snapshot{}, invalid("envelope kind or version mismatch")
	}
	size, err := byteLen(envelope)
	if err != nil {
		return Snapshot{}, err
	}
	if size > MaxEnvelopeBytes {
		return Snapshot{}, invalid("envelope exceeds byte budget")
	}
	if envelope.RunID == "" || envelope.RootRunID == "" {
		return Snapshot{}, invalid("envelope requires runId and rootRunId")
	}
	if len(envelope.DomainRefs) > MaxWorkerEnvelopeDomainRefs {
		return Snapshot{}, invalid("envelope domainRefs exceeds propagation limit")
	}
	if len(envelope.CausalLinks) > MaxPropagationCausalLinks {
		return Snapshot{}, invalid("envelope causalLinks exceeds propagation limit")
	}
	snapshot := Snapshot{
		RunID: envelope.RunID, RootRunID: envelope.RootRunID, SessionID: envelope.SessionID,
		CorrelationRef: cloneRef(envelope.CorrelationRef),
		SessionRef:     cloneRef(envelope.SessionRef),
		ProcessRef:     cloneRef(envelope.ProcessRef),
		CheckpointRef:  cloneRef(envelope.CheckpointRef),
	}
	snapshot.DomainRefs = append(snapshot.DomainRefs, envelope.DomainRefs...)
	snapshot.CausalLinks = append(snapshot.CausalLinks, envelope.CausalLinks...)
	validated, err := ValidateSnapshotUntrusted(snapshot)
	if err != nil {
		return Snapshot{}, err
	}
	for _, ref := range []*Ref{
		validated.CorrelationRef, validated.SessionRef,
		validated.ProcessRef, validated.CheckpointRef,
	} {
		if ref != nil {
			ref.Verified = false
		}
	}
	for index := range validated.DomainRefs {
		validated.DomainRefs[index].Verified = false
	}
	for index := range validated.CausalLinks {
		validated.CausalLinks[index].Target.Verified = false
	}
	return validated, nil
}

func decodeEnvelopeObject(data []byte) (Envelope, error) {
	if len(data) > MaxEnvelopeBytes*2 {
		return Envelope{}, invalid("envelope exceeds byte budget")
	}
	fields, err := strictObject(data)
	if err != nil {
		return Envelope{}, err
	}
	allowedKeys := map[string]bool{
		"kind": true, "version": true, "runId": true, "rootRunId": true, "sessionId": true,
		"correlationRef": true, "sessionRef": true, "processRef": true, "checkpointRef": true,
		"domainRefs": true, "causalLinks": true,
	}
	for key := range fields {
		if !allowedKeys[key] {
			return Envelope{}, invalid("envelope contains unknown fields")
		}
	}
	envelope := Envelope{}
	stringFields := map[string]*string{
		"kind": &envelope.Kind, "version": &envelope.Version, "runId": &envelope.RunID,
		"rootRunId": &envelope.RootRunID, "sessionId": &envelope.SessionID,
	}
	for key, target := range stringFields {
		raw, ok := fields[key]
		if !ok {
			continue
		}
		value, err := decodeStringField(raw, key == "sessionId")
		if err != nil {
			return Envelope{}, err
		}
		*target = value
	}
	refFields := map[string]struct {
		target  **Ref
		allowed []string
	}{
		"correlationRef": {&envelope.CorrelationRef, []string{RefTypeCorrelation}},
		"sessionRef":     {&envelope.SessionRef, []string{RefTypeSession}},
		"processRef":     {&envelope.ProcessRef, []string{RefTypeProcess}},
		"checkpointRef":  {&envelope.CheckpointRef, []string{RefTypeCheckpoint}},
	}
	for key, spec := range refFields {
		if raw, ok := fields[key]; ok {
			ref, err := decodeRefJSON(raw, spec.allowed, true)
			if err != nil {
				return Envelope{}, err
			}
			copied := ref
			*spec.target = &copied
		}
	}
	if raw, ok := fields["domainRefs"]; ok {
		var items []json.RawMessage
		if err := json.Unmarshal(raw, &items); err != nil || items == nil {
			return Envelope{}, invalid("domainRefs must be an array")
		}
		for _, item := range items {
			ref, err := decodeRefJSON(item, nil, true)
			if err != nil {
				return Envelope{}, err
			}
			envelope.DomainRefs = append(envelope.DomainRefs, ref)
		}
	}
	if raw, ok := fields["causalLinks"]; ok {
		var items []json.RawMessage
		if err := json.Unmarshal(raw, &items); err != nil || items == nil {
			return Envelope{}, invalid("causalLinks must be an array")
		}
		for _, item := range items {
			link, err := decodeLinkJSON(item, true)
			if err != nil {
				return Envelope{}, err
			}
			envelope.CausalLinks = append(envelope.CausalLinks, link)
		}
	}
	return envelope, nil
}

func UnmarshalEnvelope(data []byte) (Envelope, error) {
	envelope, err := decodeEnvelopeObject(data)
	if err != nil {
		return Envelope{}, err
	}
	if _, err := DecodeEnvelope(envelope); err != nil {
		return Envelope{}, err
	}
	return envelope, nil
}

func MarshalWorker(snapshot Snapshot) ([]byte, error) {
	envelope, err := EncodeEnvelope(snapshot)
	if err != nil {
		return nil, err
	}
	raw, err := encodeJSON(envelope)
	if err != nil {
		return nil, err
	}
	var generic any
	if err := json.Unmarshal(raw, &generic); err != nil {
		return nil, err
	}
	data, err := encodeJSON(generic)
	if err != nil {
		return nil, err
	}
	if len(data) > MaxEnvelopeBytes {
		return nil, invalid("worker envelope exceeds byte budget")
	}
	return data, nil
}

func UnmarshalWorker(data []byte) (Snapshot, error) {
	if len(data) > MaxEnvelopeBytes {
		return Snapshot{}, invalid("worker envelope exceeds byte budget")
	}
	envelope, err := decodeEnvelopeObject(data)
	if err != nil {
		return Snapshot{}, err
	}
	return DecodeEnvelope(envelope)
}

func EncodeMCPMeta(snapshot Snapshot) (map[string]any, error) {
	envelope, err := EncodeEnvelope(snapshot)
	if err != nil {
		return nil, err
	}
	return map[string]any{MCPMetaKey: envelope}, nil
}

func DecodeMCPMeta(meta map[string]any) (Snapshot, error) {
	if meta == nil {
		return Snapshot{}, invalid("MCP _meta must be an object")
	}
	value, ok := meta[MCPMetaKey]
	if !ok {
		return Snapshot{}, invalid("MCP _meta missing correlation entry")
	}
	switch typed := value.(type) {
	case Envelope:
		return DecodeEnvelope(typed)
	case *Envelope:
		if typed == nil {
			return Snapshot{}, invalid("MCP _meta correlation entry is null")
		}
		return DecodeEnvelope(*typed)
	default:
		data, err := encodeJSON(value)
		if err != nil {
			return Snapshot{}, invalid("MCP _meta correlation entry is invalid")
		}
		envelope, err := decodeEnvelopeObject(data)
		if err != nil {
			return Snapshot{}, err
		}
		return DecodeEnvelope(envelope)
	}
}

func AdoptContext(incoming Snapshot, localRunID, sessionID string, hostScopeRef *Ref) (Snapshot, error) {
	validatedIncoming, err := ValidateSnapshotUntrusted(incoming)
	if err != nil {
		return Snapshot{}, err
	}
	if validatedIncoming.RunID == "" {
		return Snapshot{}, invalid("propagated context has no runId")
	}
	runID, err := ValidateID(localRunID)
	if err != nil {
		return Snapshot{}, err
	}
	if runID == validatedIncoming.RunID {
		return Snapshot{}, invalid("adopted runId must differ from propagated runId")
	}
	result := Snapshot{RunID: runID, RootRunID: runID}
	if sessionID != "" {
		result.SessionID = sessionID
	} else {
		result.SessionID = validatedIncoming.SessionID
	}
	for _, field := range []struct {
		in  *Ref
		out **Ref
	}{
		{validatedIncoming.CorrelationRef, &result.CorrelationRef},
		{validatedIncoming.SessionRef, &result.SessionRef},
		{validatedIncoming.ProcessRef, &result.ProcessRef},
		{validatedIncoming.CheckpointRef, &result.CheckpointRef},
	} {
		if field.in != nil {
			item := ProjectRef(*field.in)
			item.Verified = false
			*field.out = &item
		}
	}
	if hostScopeRef != nil {
		scope, err := validateRef(*hostScopeRef, []string{RefTypeScope}, false)
		if err != nil {
			return Snapshot{}, err
		}
		result.ScopeRef = &scope
	}
	for _, ref := range validatedIncoming.DomainRefs {
		if len(result.DomainRefs) >= MaxWorkerEnvelopeDomainRefs {
			break
		}
		item := ProjectRef(ref)
		item.Verified = false
		result.DomainRefs = append(result.DomainRefs, item)
	}
	for _, link := range validatedIncoming.CausalLinks {
		target := ProjectRef(link.Target)
		target.Verified = false
		result.CausalLinks = append(result.CausalLinks, CausalLink{Type: link.Type, Target: target})
	}
	newLink := CausalLink{
		Type:   EdgeLinksRun,
		Target: Ref{Source: "praxo-core", Type: RefTypeRun, ID: validatedIncoming.RunID, Verified: false},
	}
	duplicate := false
	for _, link := range result.CausalLinks {
		if linkKey(link) == linkKey(newLink) {
			duplicate = true
			break
		}
	}
	if !duplicate {
		result.CausalLinks = append(result.CausalLinks, newLink)
	}
	if len(result.CausalLinks) > MaxCausalLinks {
		return Snapshot{}, invalid("adopted causalLinks exceed snapshot limit")
	}
	return ValidateSnapshot(result)
}

func AdoptWorker(data []byte, localRunID, sessionID string, hostScopeRef *Ref) (Snapshot, error) {
	incoming, err := UnmarshalWorker(data)
	if err != nil {
		return Snapshot{}, err
	}
	return AdoptContext(incoming, localRunID, sessionID, hostScopeRef)
}

func AdoptMCPMeta(meta map[string]any, localRunID, sessionID string, hostScopeRef *Ref) (Snapshot, error) {
	incoming, err := DecodeMCPMeta(meta)
	if err != nil {
		return Snapshot{}, err
	}
	return AdoptContext(incoming, localRunID, sessionID, hostScopeRef)
}
