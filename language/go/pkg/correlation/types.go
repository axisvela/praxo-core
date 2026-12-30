package correlation

import (
	"bytes"
	"encoding/json"
	"reflect"
	"regexp"
	"strings"
)

var (
	sourcePattern  = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{0,63}$`)
	refTypePattern = regexp.MustCompile(`^[a-z][a-zA-Z0-9]{0,63}$`)
	idPattern      = regexp.MustCompile(`^[A-Za-z0-9._:-]{1,128}$`)
)

type Ref struct {
	Source   string `json:"source"`
	Type     string `json:"type"`
	ID       string `json:"id"`
	Version  string `json:"version,omitempty"`
	Verified bool   `json:"verified,omitempty"`
}

type CausalLink struct {
	Type   string `json:"type"`
	Target Ref    `json:"target"`
}

type Snapshot struct {
	RunID          string       `json:"runId,omitempty"`
	RootRunID      string       `json:"rootRunId,omitempty"`
	ParentRunID    string       `json:"parentRunId,omitempty"`
	ActionID       string       `json:"actionId,omitempty"`
	AttemptID      string       `json:"attemptId,omitempty"`
	SessionID      string       `json:"sessionId,omitempty"`
	ScopeRef       *Ref         `json:"scopeRef,omitempty"`
	CorrelationRef *Ref         `json:"correlationRef,omitempty"`
	SessionRef     *Ref         `json:"sessionRef,omitempty"`
	ProcessRef     *Ref         `json:"processRef,omitempty"`
	CheckpointRef  *Ref         `json:"checkpointRef,omitempty"`
	DomainRefs     []Ref        `json:"domainRefs,omitempty"`
	CausalLinks    []CausalLink `json:"causalLinks,omitempty"`
}

type Projection struct {
	SpecVersion    string       `json:"specVersion"`
	RunID          string       `json:"runId,omitempty"`
	RootRunID      string       `json:"rootRunId,omitempty"`
	ParentRunID    string       `json:"parentRunId,omitempty"`
	ActionID       string       `json:"actionId,omitempty"`
	AttemptID      string       `json:"attemptId,omitempty"`
	SessionID      string       `json:"sessionId,omitempty"`
	ScopeRef       *Ref         `json:"scopeRef,omitempty"`
	CorrelationRef *Ref         `json:"correlationRef,omitempty"`
	SessionRef     *Ref         `json:"sessionRef,omitempty"`
	ProcessRef     *Ref         `json:"processRef,omitempty"`
	CheckpointRef  *Ref         `json:"checkpointRef,omitempty"`
	DomainRefs     []Ref        `json:"domainRefs,omitempty"`
	CausalLinks    []CausalLink `json:"causalLinks,omitempty"`
}

type ProjectionOptions struct {
	IncludeScopeRef   bool
	IncludeDomainRefs bool
}

type HostContext struct {
	ScopeRef       *Ref
	CorrelationRef *Ref
	SessionRef     *Ref
	ProcessRef     *Ref
}

type RetryInput struct {
	EffectCertainty       string `json:"effectCertainty"`
	Idempotent            bool   `json:"idempotent,omitempty"`
	HasIdempotencyKey     bool   `json:"hasIdempotencyKey,omitempty"`
	Reconciled            bool   `json:"reconciled,omitempty"`
	EffectConfirmedAbsent bool   `json:"effectConfirmedAbsent,omitempty"`
}

type RetryDecision struct {
	AllowRetry bool   `json:"allowRetry"`
	Reason     string `json:"reason"`
}

type refKeyValue struct {
	source  string
	typ     string
	id      string
	version string
}

type linkKeyValue struct {
	typ    string
	target refKeyValue
}

func hasControl(value string) bool {
	for _, r := range value {
		if r < 32 || r == 127 {
			return true
		}
	}
	return false
}

func ValidateID(value string) (string, error) {
	if value == "" || value != strings.TrimSpace(value) {
		return "", invalid("id must be a non-empty trimmed string")
	}
	if len(value) > MaxIDLength || hasControl(value) || !idPattern.MatchString(value) {
		return "", invalid("id format rejected")
	}
	return value, nil
}

func validateSessionID(value string) (string, error) {
	if value == "" || len(value) > MaxSessionIDLength || value != strings.TrimSpace(value) || hasControl(value) {
		return "", invalid("sessionId invalid")
	}
	return value, nil
}

func validateRef(ref Ref, allowedTypes []string, untrusted bool) (Ref, error) {
	if !sourcePattern.MatchString(ref.Source) || len(ref.Source) > MaxRefSourceLength {
		return Ref{}, invalid("ref source invalid")
	}
	if !refTypePattern.MatchString(ref.Type) || !containsString(RefTypes, ref.Type) {
		return Ref{}, invalid("ref type not in frozen enum")
	}
	if len(allowedTypes) > 0 && !containsString(allowedTypes, ref.Type) {
		return Ref{}, invalid("ref type not allowed for this field or edge")
	}
	if ref.ID == "" || ref.ID != strings.TrimSpace(ref.ID) || len(ref.ID) > MaxRefIDLength || hasControl(ref.ID) {
		return Ref{}, invalid("ref id invalid")
	}
	if ref.Version != "" && (len(ref.Version) > MaxRefVersionLength || hasControl(ref.Version)) {
		return Ref{}, invalid("ref version invalid")
	}
	if untrusted {
		ref.Verified = false
	}
	return ref, nil
}

func ValidateRef(ref Ref, allowedTypes []string, untrusted bool) (Ref, error) {
	return validateRef(ref, allowedTypes, untrusted)
}

func ProjectRef(ref Ref) Ref {
	ref.Verified = false
	return ref
}

func validateLink(link CausalLink, untrusted bool) (CausalLink, error) {
	allowed, ok := CausalEdges[link.Type]
	if !ok {
		return CausalLink{}, invalid("causal edge type not in frozen enum")
	}
	target, err := validateRef(link.Target, allowed, untrusted)
	if err != nil {
		return CausalLink{}, err
	}
	return CausalLink{Type: link.Type, Target: target}, nil
}

func refKey(ref Ref) refKeyValue {
	return refKeyValue{source: ref.Source, typ: ref.Type, id: ref.ID, version: ref.Version}
}

func linkKey(link CausalLink) linkKeyValue {
	return linkKeyValue{typ: link.Type, target: refKey(link.Target)}
}

func containsString(values []string, target string) bool {
	for _, value := range values {
		if value == target {
			return true
		}
	}
	return false
}

func cloneRef(ref *Ref) *Ref {
	if ref == nil {
		return nil
	}
	copied := *ref
	return &copied
}

func cloneSnapshot(snapshot Snapshot) Snapshot {
	out := snapshot
	out.ScopeRef = cloneRef(snapshot.ScopeRef)
	out.CorrelationRef = cloneRef(snapshot.CorrelationRef)
	out.SessionRef = cloneRef(snapshot.SessionRef)
	out.ProcessRef = cloneRef(snapshot.ProcessRef)
	out.CheckpointRef = cloneRef(snapshot.CheckpointRef)
	if snapshot.DomainRefs != nil {
		out.DomainRefs = append([]Ref(nil), snapshot.DomainRefs...)
	}
	if snapshot.CausalLinks != nil {
		out.CausalLinks = make([]CausalLink, len(snapshot.CausalLinks))
		for index, link := range snapshot.CausalLinks {
			out.CausalLinks[index] = link
			if link.Target.Verified {
				out.CausalLinks[index].Target.Verified = true
			}
		}
	}
	return out
}

func byteLen(value any) (int, error) {
	var buf bytes.Buffer
	encoder := json.NewEncoder(&buf)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(value); err != nil {
		return 0, err
	}
	return buf.Len() - 1, nil
}

func validateSnapshot(snapshot Snapshot, untrusted bool) (Snapshot, error) {
	out := Snapshot{}
	fields := []struct {
		name    string
		value   string
		target  *string
		session bool
	}{
		{"runId", snapshot.RunID, &out.RunID, false},
		{"rootRunId", snapshot.RootRunID, &out.RootRunID, false},
		{"parentRunId", snapshot.ParentRunID, &out.ParentRunID, false},
		{"actionId", snapshot.ActionID, &out.ActionID, false},
		{"attemptId", snapshot.AttemptID, &out.AttemptID, false},
		{"sessionId", snapshot.SessionID, &out.SessionID, true},
	}
	for _, field := range fields {
		if field.value == "" {
			continue
		}
		var err error
		if field.session {
			_, err = validateSessionID(field.value)
		} else {
			_, err = ValidateID(field.value)
		}
		if err != nil {
			return Snapshot{}, err
		}
		*field.target = field.value
	}
	if out.RunID != "" && out.ParentRunID != "" && out.RunID == out.ParentRunID {
		return Snapshot{}, invalid("run cannot be its own parent")
	}
	refFields := []struct {
		ref     *Ref
		allowed []string
		target  **Ref
	}{
		{snapshot.ScopeRef, []string{RefTypeScope}, &out.ScopeRef},
		{snapshot.CorrelationRef, []string{RefTypeCorrelation}, &out.CorrelationRef},
		{snapshot.SessionRef, []string{RefTypeSession}, &out.SessionRef},
		{snapshot.ProcessRef, []string{RefTypeProcess}, &out.ProcessRef},
		{snapshot.CheckpointRef, []string{RefTypeCheckpoint}, &out.CheckpointRef},
	}
	for _, field := range refFields {
		if field.ref == nil {
			continue
		}
		if field.ref.Type == "" && field.ref.Source == "" && field.ref.ID == "" {
			return Snapshot{}, invalid("ref must not be zero when present")
		}
		validated, err := validateRef(*field.ref, field.allowed, untrusted)
		if err != nil {
			return Snapshot{}, err
		}
		cloned := validated
		*field.target = &cloned
	}
	if len(snapshot.DomainRefs) > MaxDomainRefs {
		return Snapshot{}, invalid("domainRefs exceeds limit")
	}
	if len(snapshot.DomainRefs) > 0 {
		seen := map[refKeyValue]bool{}
		for _, item := range snapshot.DomainRefs {
			validated, err := validateRef(item, nil, untrusted)
			if err != nil {
				return Snapshot{}, err
			}
			key := refKey(validated)
			if seen[key] {
				continue
			}
			seen[key] = true
			out.DomainRefs = append(out.DomainRefs, validated)
		}
	}
	if len(snapshot.CausalLinks) > MaxCausalLinks {
		return Snapshot{}, invalid("causalLinks exceeds limit")
	}
	if len(snapshot.CausalLinks) > 0 {
		seen := map[linkKeyValue]bool{}
		for _, item := range snapshot.CausalLinks {
			validated, err := validateLink(item, untrusted)
			if err != nil {
				return Snapshot{}, err
			}
			key := linkKey(validated)
			if seen[key] {
				continue
			}
			seen[key] = true
			out.CausalLinks = append(out.CausalLinks, validated)
		}
	}
	size, err := byteLen(out)
	if err != nil {
		return Snapshot{}, err
	}
	if size > MaxSnapshotBytes {
		return Snapshot{}, invalid("snapshot exceeds byte budget")
	}
	return out, nil
}

func ValidateSnapshot(snapshot Snapshot) (Snapshot, error) {
	return validateSnapshot(snapshot, false)
}

func ValidateSnapshotUntrusted(snapshot Snapshot) (Snapshot, error) {
	return validateSnapshot(snapshot, true)
}

func Project(snapshot Snapshot, options ProjectionOptions) (Projection, error) {
	validated, err := ValidateSnapshot(snapshot)
	if err != nil {
		return Projection{}, err
	}
	projection := Projection{
		SpecVersion: SpecVersion,
		RunID:       validated.RunID, RootRunID: validated.RootRunID, ParentRunID: validated.ParentRunID,
		ActionID: validated.ActionID, AttemptID: validated.AttemptID, SessionID: validated.SessionID,
	}
	projectRef := func(ref *Ref) *Ref {
		if ref == nil {
			return nil
		}
		copied := ProjectRef(*ref)
		return &copied
	}
	if options.IncludeScopeRef {
		projection.ScopeRef = projectRef(validated.ScopeRef)
	}
	projection.CorrelationRef = projectRef(validated.CorrelationRef)
	projection.SessionRef = projectRef(validated.SessionRef)
	projection.ProcessRef = projectRef(validated.ProcessRef)
	projection.CheckpointRef = projectRef(validated.CheckpointRef)
	if options.IncludeDomainRefs {
		for _, ref := range validated.DomainRefs {
			projection.DomainRefs = append(projection.DomainRefs, ProjectRef(ref))
		}
	}
	for _, link := range validated.CausalLinks {
		projection.CausalLinks = append(projection.CausalLinks, CausalLink{
			Type: link.Type, Target: ProjectRef(link.Target),
		})
	}
	return projection, nil
}

func refsEqual(a, b Ref) bool {
	return reflect.DeepEqual(a, b)
}
