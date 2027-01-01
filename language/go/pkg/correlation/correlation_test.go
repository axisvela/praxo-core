package correlation_test

import (
	"context"
	"errors"
	"regexp"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
)

func TestNewIDProducesUniqueLowercaseUUIDv4(t *testing.T) {
	pattern := regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	seen := map[string]bool{}
	for index := 0; index < 1000; index++ {
		value, err := correlation.NewID()
		if err != nil {
			t.Fatal(err)
		}
		if !pattern.MatchString(value) {
			t.Fatalf("invalid generated id %q", value)
		}
		if seen[value] {
			t.Fatalf("duplicate id %q", value)
		}
		seen[value] = true
	}
}

func TestValidateIDAndSessionID(t *testing.T) {
	if value, err := correlation.ValidateID("run-1:action_2.attempt"); err != nil || value != "run-1:action_2.attempt" {
		t.Fatalf("valid id rejected: %q %v", value, err)
	}
	for _, invalid := range []string{"", " padded", "padded ", "bad\nid", "bad\x00id", strings.Repeat("x", 129), "bad id"} {
		if _, err := correlation.ValidateID(invalid); err == nil || correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("invalid id %q accepted: %v", invalid, err)
		}
	}
}

func TestSnapshotEncodeDecodeAndStrictJSON(t *testing.T) {
	snapshot := correlation.Snapshot{
		RunID: "run-1", RootRunID: "run-1", SessionID: "session-1",
		ScopeRef:       &correlation.Ref{Source: "host", Type: correlation.RefTypeScope, ID: "scope-1", Verified: true},
		CorrelationRef: &correlation.Ref{Source: "host", Type: correlation.RefTypeCorrelation, ID: "corr-1"},
	}
	encoded, err := correlation.EncodeSnapshot(snapshot)
	if err != nil {
		t.Fatal(err)
	}
	decoded, err := correlation.DecodeSnapshot(encoded, false)
	if err != nil {
		t.Fatal(err)
	}
	if !decoded.ScopeRef.Verified || decoded.CorrelationRef == nil || decoded.CorrelationRef.ID != "corr-1" {
		t.Fatalf("decoded snapshot = %+v", decoded)
	}
	untrusted, err := correlation.DecodeSnapshot(encoded, true)
	if err != nil {
		t.Fatal(err)
	}
	if untrusted.ScopeRef.Verified {
		t.Fatal("untrusted decode preserved verified scope")
	}
	bad := []string{
		`{"runId":"run-1","unknown":1}`,
		`{"runId":"run-1","runId":"run-2"}`,
		`{"runId":null}`,
		`{"scopeRef":null}`,
		`{"scopeRef":{"source":"host","type":"process","id":"x"}}`,
		`{"runId":"run-1"} trailing`,
		`[]`,
	}
	for _, raw := range bad {
		if _, err := correlation.DecodeSnapshot([]byte(raw), false); err == nil {
			t.Fatalf("invalid snapshot JSON accepted: %s", raw)
		}
	}
}

func TestSnapshotLimitsAndProjection(t *testing.T) {
	var refs []correlation.Ref
	for index := 0; index < correlation.MaxDomainRefs; index++ {
		refs = append(refs, correlation.Ref{
			Source: "praxo-core", Type: correlation.RefTypeOperation,
			ID: "op-" + strings.Repeat("x", 200) + string(rune('a'+index%26)) + string(rune('a'+index/26)),
		})
	}
	oversized := correlation.Snapshot{RunID: "run-1", RootRunID: "run-1", DomainRefs: refs}
	if _, err := correlation.ValidateSnapshot(oversized); err == nil || !strings.Contains(err.Error(), "byte") {
		t.Fatalf("oversized snapshot accepted: %v", err)
	}
	extra := correlation.Snapshot{
		RunID: "run-1", RootRunID: "run-1",
		DomainRefs: append(refs[:31:31], correlation.Ref{
			Source: "praxo-core", Type: correlation.RefTypeOperation, ID: "extra",
		}),
	}
	if _, err := correlation.ValidateSnapshot(extra); err == nil {
		t.Fatal("domain ref overflow accepted")
	}
	snapshot := correlation.Snapshot{
		RunID: "run-1", RootRunID: "run-1", ActionID: "action-1", AttemptID: "attempt-1",
		ScopeRef:       &correlation.Ref{Source: "host", Type: correlation.RefTypeScope, ID: "scope-1", Verified: true},
		CorrelationRef: &correlation.Ref{Source: "host", Type: correlation.RefTypeCorrelation, ID: "corr-1", Verified: true},
		CausalLinks: []correlation.CausalLink{{
			Type:   correlation.EdgeObserves,
			Target: correlation.Ref{Source: "ontovela", Type: correlation.RefTypeReceipt, ID: "receipt-1", Verified: true},
		}},
	}
	projection, err := correlation.Project(snapshot, correlation.ProjectionOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if projection.SpecVersion != correlation.SpecVersion || projection.ScopeRef != nil {
		t.Fatalf("projection = %+v", projection)
	}
	if projection.CorrelationRef.Verified || projection.CausalLinks[0].Target.Verified {
		t.Fatal("projection retained verified flags")
	}
	withScope, err := correlation.Project(snapshot, correlation.ProjectionOptions{IncludeScopeRef: true})
	if err != nil || withScope.ScopeRef == nil || withScope.ScopeRef.Verified {
		t.Fatalf("scoped projection = %+v %v", withScope, err)
	}
}

func TestContextStorageCopiesAndStripsTrust(t *testing.T) {
	if _, ok := correlation.FromContext(context.Background()); ok {
		t.Fatal("background context has a snapshot")
	}
	var nilContext context.Context
	if _, ok := correlation.FromContext(nilContext); ok {
		t.Fatal("nil context has a snapshot")
	}
	snapshot := correlation.Snapshot{
		RunID: "run-1", RootRunID: "run-1",
		ScopeRef: &correlation.Ref{Source: "host", Type: correlation.RefTypeScope, ID: "scope-1", Verified: true},
	}
	ctx, err := correlation.WithSnapshot(context.Background(), snapshot)
	if err != nil {
		t.Fatal(err)
	}
	snapshot.ScopeRef.ID = "mutated"
	got, ok := correlation.FromContext(ctx)
	if !ok || got.ScopeRef.ID != "scope-1" || !got.ScopeRef.Verified {
		t.Fatalf("from context = %+v %v", got, ok)
	}
	got.ScopeRef.ID = "mutated-again"
	again, _ := correlation.FromContext(ctx)
	if again.ScopeRef.ID != "scope-1" {
		t.Fatalf("context snapshot was mutated: %+v", again)
	}
	untrustedCtx, err := correlation.WithSnapshotUntrusted(context.Background(), correlation.Snapshot{
		RunID: "run-2", RootRunID: "run-2",
		ScopeRef: &correlation.Ref{Source: "host", Type: correlation.RefTypeScope, ID: "scope-2", Verified: true},
	})
	if err != nil {
		t.Fatal(err)
	}
	untrusted, _ := correlation.FromContext(untrustedCtx)
	if untrusted.ScopeRef.Verified {
		t.Fatal("untrusted context preserved verified scope")
	}
	if _, err := correlation.WithSnapshot(context.Background(), correlation.Snapshot{RunID: "bad\x00id"}); err == nil {
		t.Fatal("invalid snapshot accepted into context")
	}
}

func TestErrorModel(t *testing.T) {
	_, err := correlation.ValidateSnapshot(correlation.Snapshot{RunID: "run-1", RootRunID: "run-1", ParentRunID: "run-1"})
	if !errors.Is(err, correlation.ErrInvalid) || correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
		t.Fatalf("invalid error = %v", err)
	}
	if err.Error() == "" || correlation.ErrorCode(nil) != "" || correlation.ErrorCode(errors.New("other")) != "" {
		t.Fatal("error helpers failed")
	}
	explicit := &correlation.Error{Code: correlation.ErrorCodeConflict, Detail: "conflict"}
	if !errors.Is(explicit, correlation.ErrConflict) || correlation.ErrorCode(explicit) != correlation.ErrorCodeConflict {
		t.Fatal("conflict error did not unwrap")
	}
	if (*correlation.Error)(nil).Error() == "" {
		t.Fatal("nil error has no representation")
	}
}

func TestObservationAndTraceHelpers(t *testing.T) {
	headers, err := correlation.EncodeObservationFromTraceParent(
		"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01", "vendor=value",
	)
	if err != nil {
		t.Fatal(err)
	}
	observation, err := correlation.DecodeObservation(headers)
	if err != nil || !observation.Sampled || observation.TraceID == "" || observation.TraceState != "vendor=value" {
		t.Fatalf("observation = %+v %v", observation, err)
	}
	members, err := correlation.ParseTraceState("vendor=value,other=two")
	if err != nil {
		t.Fatal(err)
	}
	if formatted, err := correlation.FormatTraceState(members); err != nil || formatted != "vendor=value,other=two" {
		t.Fatalf("formatted tracestate = %q %v", formatted, err)
	}
	if formatted, err := correlation.FormatTraceState(nil); err != nil || formatted != "" {
		t.Fatalf("empty tracestate = %q %v", formatted, err)
	}
}

func TestEnvelopeMCPDecodeAcceptsTypedAndGenericEntries(t *testing.T) {
	snapshot := correlation.Snapshot{RunID: "run-1", RootRunID: "run-1"}
	meta, err := correlation.EncodeMCPMeta(snapshot)
	if err != nil {
		t.Fatal(err)
	}
	if decoded, err := correlation.DecodeMCPMeta(meta); err != nil || decoded.RunID != "run-1" {
		t.Fatalf("typed meta decode = %+v %v", decoded, err)
	}
	envelope, err := correlation.EncodeEnvelope(snapshot)
	if err != nil {
		t.Fatal(err)
	}
	if decoded, err := correlation.DecodeMCPMeta(map[string]any{correlation.MCPMetaKey: &envelope}); err != nil || decoded.RunID != "run-1" {
		t.Fatalf("pointer meta decode = %+v %v", decoded, err)
	}
	if _, err := correlation.DecodeMCPMeta(map[string]any{correlation.MCPMetaKey: (*correlation.Envelope)(nil)}); err == nil {
		t.Fatal("nil envelope pointer accepted")
	}
	if _, err := correlation.DecodeMCPMeta(map[string]any{correlation.MCPMetaKey: "bad"}); err == nil {
		t.Fatal("invalid generic meta accepted")
	}
}

func TestEIDOVELAIdentityDoesNotCollideAcrossIssuers(t *testing.T) {
	first, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
		Issuer: "https://idp-a.example", Namespace: "ns-a", SubjectRef: "agent-1",
	}, "v3")
	if err != nil {
		t.Fatal(err)
	}
	second, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
		Issuer: "https://idp-b.example", Namespace: "ns-b", SubjectRef: "agent-1",
	}, "v3")
	if err != nil {
		t.Fatal(err)
	}
	if first.PrincipalRef.ID == second.PrincipalRef.ID {
		t.Fatalf("principal refs collided: %+v", first.PrincipalRef)
	}
	if _, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
		Issuer: "idp", Namespace: "ns", SubjectRef: "agent", TenantID: "legacy",
	}, "v3"); err == nil {
		t.Fatal("v3 legacy tenant accepted")
	}
}
