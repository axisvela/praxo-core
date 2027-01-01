package correlation_test

import (
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
)

func TestCORMappingHarness(t *testing.T) {
	t.Run("COR-14", func(t *testing.T) {
		if _, err := correlation.ResolveContext(nil, nil, false); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("missing context err = %v", err)
		}
		if _, err := correlation.DecodeMCPMeta(map[string]any{"other": 1}); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("missing MCP meta err = %v", err)
		}
		if _, err := correlation.UnmarshalWorker([]byte("{}")); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("missing worker payload err = %v", err)
		}
	})

	t.Run("COR-15", func(t *testing.T) {
		agentRef, err := correlation.MapRef("nomivela", "registryAgent", "same-name", "1", true, false)
		if err != nil {
			t.Fatal(err)
		}
		contextA, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{Issuer: "https://idp-a.example", Namespace: "ns-a", SubjectRef: "same-name", Verified: true}, "v3")
		if err != nil {
			t.Fatal(err)
		}
		contextB, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{Issuer: "https://idp-b.example", Namespace: "ns-b", SubjectRef: "same-name", Verified: true}, "v3")
		if err != nil {
			t.Fatal(err)
		}
		if agentRef.Type == contextA.PrincipalRef.Type || agentRef.Source == contextA.PrincipalRef.Source || contextA.PrincipalRef.ID == contextB.PrincipalRef.ID {
			t.Fatalf("identity refs collapsed: %+v %+v %+v", agentRef, contextA, contextB)
		}
	})

	t.Run("COR-16", func(t *testing.T) {
		first, err := correlation.MapRef("nomivela", "registryAgent", "agent-1", "1", true, true)
		if err != nil {
			t.Fatal(err)
		}
		second, err := correlation.MapRef("nomivela", "registryAgent", "agent-1", "2", true, true)
		if err != nil {
			t.Fatal(err)
		}
		if first.Version == second.Version || first.Verified != second.Verified {
			t.Fatalf("epoch refs = %+v %+v", first, second)
		}
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		action, err := correlation.StartAction(snapshot, "action-1")
		if err != nil {
			t.Fatal(err)
		}
		att1, err := correlation.StartAttempt(action, "att-1")
		if err != nil {
			t.Fatal(err)
		}
		att2, err := correlation.StartAttempt(action, "att-2")
		if err != nil {
			t.Fatal(err)
		}
		if att1.AttemptID == att2.AttemptID {
			t.Fatal("epoch change reused attempt id")
		}
	})

	t.Run("COR-17", func(t *testing.T) {
		first, err := correlation.MapNomivelaEvidence(correlation.NomivelaEvidence{Source: "registry-v2", CorrelationID: "c-1"})
		if err != nil {
			t.Fatal(err)
		}
		second, err := correlation.MapNomivelaEvidence(correlation.NomivelaEvidence{Source: "registry-v2", CorrelationID: "c-2"})
		if err != nil {
			t.Fatal(err)
		}
		redelivery, err := correlation.MapNomivelaEvidence(correlation.NomivelaEvidence{Source: "registry-v2", CorrelationID: "c-1"})
		if err != nil {
			t.Fatal(err)
		}
		if first.ID == second.ID || first.ID != redelivery.ID || first.Verified {
			t.Fatalf("evidence refs = %+v %+v %+v", first, second, redelivery)
		}
		registry, err := correlation.MapRef("nomivela", "registryAgent", "agent-1", "", true, true)
		if err != nil || registry.Type == first.Type {
			t.Fatalf("registry mapping = %+v err=%v", registry, err)
		}
	})

	t.Run("COR-18", func(t *testing.T) {
		v3, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{Issuer: "https://idp.example", Namespace: "ns-1", SubjectRef: "user-1", Verified: true}, "v3")
		if err != nil || v3.Namespace != "ns-1" || v3.PrincipalRef.ID != "https://idp.example:ns-1:user-1" {
			t.Fatalf("v3 = %+v err=%v", v3, err)
		}
		if _, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{Issuer: "https://idp.example", Namespace: "ns-1", TenantID: "legacy", SubjectRef: "user-1"}, "v3"); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("v3 legacy tenant err = %v", err)
		}
		v2, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{Issuer: "idp", SubjectRef: "user-2", TenantID: "legacy"}, "v2")
		if err != nil || v2.Namespace != "" || v2.RawTenantClaim != "legacy" || v2.PrincipalRef.ID != "idp:-:user-2" {
			t.Fatalf("v2 = %+v err=%v", v2, err)
		}
		if _, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{Issuer: "idp", SubjectRef: "user-2"}, "v4"); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("unknown profile err = %v", err)
		}
	})

	t.Run("COR-19", func(t *testing.T) {
		twin, err := correlation.MapRef("ontovela", "twin", "agent-1", "", false, false)
		if err != nil {
			t.Fatal(err)
		}
		agentRef, err := correlation.MapRef("nomivela", "registryAgent", "agent-1", "", false, false)
		if err != nil {
			t.Fatal(err)
		}
		if twin.Source == agentRef.Source || twin.Type == agentRef.Type {
			t.Fatalf("twin and agent collapsed: %+v %+v", twin, agentRef)
		}
		if _, err := correlation.MapOntovelaAssertion(correlation.OntovelaAssertionRecord{
			ID: "assert-1", Source: "agent-1", StateKind: correlation.WorldObserved,
			SourceVerified: false, SourceClass: "independent-observer",
			EvidenceRef: &correlation.Ref{Source: "kelivela", Type: correlation.RefTypeReceipt, ID: "rcpt-1"},
		}); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("unauthorized observed err = %v", err)
		}
	})

	t.Run("COR-20", func(t *testing.T) {
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		for _, version := range []string{"1", "2"} {
			next, err := correlation.AddDomainRef(snapshot, correlation.Ref{Source: "ontovela", Type: correlation.RefTypeAssertion, ID: "assert-1", Version: version}, false)
			if err != nil {
				t.Fatal(err)
			}
			snapshot = next
		}
		if len(snapshot.DomainRefs) != 2 || snapshot.DomainRefs[0].Version == snapshot.DomainRefs[1].Version {
			t.Fatalf("bitemporal refs = %+v", snapshot.DomainRefs)
		}
	})

	t.Run("COR-21", func(t *testing.T) {
		assertion, err := correlation.MapOntovelaAssertion(correlation.OntovelaAssertionRecord{
			ID: "assert-state", Source: "world", StateKind: correlation.WorldReported, BasisStatus: correlation.BasisStale,
		})
		if err != nil || assertion.BasisStatus != correlation.BasisStale {
			t.Fatalf("stale assertion = %+v err=%v", assertion, err)
		}
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		snapshot = mustLink(t, snapshot, correlation.CausalLink{Type: correlation.EdgeApprovedBy, Target: correlation.Ref{Source: "aegivela", Type: correlation.RefTypeApproval, ID: "appr-1"}})
		snapshot = mustLink(t, snapshot, correlation.CausalLink{Type: correlation.EdgeEvaluatedBy, Target: correlation.Ref{Source: "aegivela", Type: correlation.RefTypePolicyEvaluation, ID: "eval-1"}})
		if got := strings.Join(linkTypes(snapshot), ","); got != "approved-by,evaluated-by" {
			t.Fatalf("approval links = %s", got)
		}
	})

	t.Run("COR-22", func(t *testing.T) {
		effect, err := correlation.MapOntovelaEffect(correlation.OntovelaEffectRecord{
			EffectID: "effect-1", StateKind: correlation.WorldSimulated,
			EvidenceRef: &correlation.Ref{Source: "kelivela", Type: correlation.RefTypeReceipt, ID: "rcpt-1"},
		})
		if err != nil || effect.StateKind != correlation.WorldSimulated || effect.EffectRef.Type != correlation.RefTypeEffect {
			t.Fatalf("effect = %+v err=%v", effect, err)
		}
		if _, err := correlation.MapOntovelaEffect(correlation.OntovelaEffectRecord{EffectID: "effect-1", EvidenceRef: &correlation.Ref{Source: "kelivela", Type: correlation.RefTypeReceipt, ID: "rcpt-1"}}); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("missing stateKind err = %v", err)
		}
		retry, err := correlation.AuthorizeRetry(correlation.RetryInput{EffectCertainty: correlation.EffectUnknown})
		if err != nil || retry.AllowRetry {
			t.Fatalf("simulated promoted unknown effect: %+v %v", retry, err)
		}
	})

	t.Run("COR-23", func(t *testing.T) {
		evidence := &correlation.Ref{Source: "kelivela", Type: correlation.RefTypeReceipt, ID: "rcpt-1"}
		first, err := correlation.MapOntovelaEffect(correlation.OntovelaEffectRecord{EffectID: "effect-1", AssertionID: "assert-1", StateKind: correlation.WorldReported, EvidenceRef: evidence})
		if err != nil {
			t.Fatal(err)
		}
		second, err := correlation.MapOntovelaEffect(correlation.OntovelaEffectRecord{EffectID: "effect-1", AssertionID: "assert-2", StateKind: correlation.WorldReported, EvidenceRef: evidence})
		if err != nil {
			t.Fatal(err)
		}
		if first.EffectRef.ID != second.EffectRef.ID || first.AssertionRef.ID == second.AssertionRef.ID {
			t.Fatalf("effect/assertion mapping = %+v %+v", first, second)
		}
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		snapshot, err = correlation.AddDomainRef(snapshot, first.AssertionRef, false)
		if err != nil {
			t.Fatal(err)
		}
		snapshot, err = correlation.AddDomainRef(snapshot, first.AssertionRef, false)
		if err != nil {
			t.Fatal(err)
		}
		snapshot, err = correlation.AddDomainRef(snapshot, second.AssertionRef, false)
		if err != nil {
			t.Fatal(err)
		}
		if len(snapshot.DomainRefs) != 2 {
			t.Fatalf("assertion dedupe = %+v", snapshot.DomainRefs)
		}
	})

	t.Run("COR-24", func(t *testing.T) {
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		snapshot = mustLink(t, snapshot, correlation.CausalLink{
			Type:   correlation.EdgeTriggeredBy,
			Target: correlation.Ref{Source: "harmovela", Type: correlation.RefTypeEvent, ID: "env-0"},
		})
		links := linkTypes(snapshot)
		if strings.Join(links, ",") != "triggered-by" || len(links) != 1 {
			t.Fatalf("causation links = %v", links)
		}
		assertion, err := correlation.MapOntovelaAssertion(correlation.OntovelaAssertionRecord{
			ID: "assert-1", Source: "world", StateKind: correlation.WorldReported, BasisStatus: correlation.BasisUnknown,
		})
		if err != nil || assertion.BasisStatus != correlation.BasisUnknown {
			t.Fatalf("assertion = %+v err=%v", assertion, err)
		}
	})
}
