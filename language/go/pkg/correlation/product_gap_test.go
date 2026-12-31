package correlation_test

import (
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
)

func TestProductMapperGapContracts(t *testing.T) {
	trueValue := true
	contextMapping, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
		Issuer: "https://idp.example", Namespace: "ns-1",
		AgentRef: "agent-ref-1", AgentID: "agent-1", AgentClass: "service",
		RegistryClass: "registry-service", IdentityType: "interactive",
		SubjectRef: "user-1", AgentEpoch: 2, IdentityEpoch: 3, Tokenable: &trueValue,
		Instance: &correlation.EIDOVELAInstance{
			InstanceID: "inst-1", AgentID: "agent-1", State: "active", Generation: 4, Tokenable: true,
		},
	}, "v3")
	if err != nil || contextMapping.AgentRef != "agent-ref-1" || contextMapping.Instance == nil || contextMapping.PrincipalRef == nil {
		t.Fatalf("full EIDOVELA mapping = %+v, %v", contextMapping, err)
	}
	autonomous, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
		Issuer: "https://idp.example", Namespace: "ns-1",
		AgentRef: "agent-ref-2", AgentID: "agent-2", IdentityType: "autonomous",
	}, "v3")
	if err != nil || autonomous.PrincipalRef != nil || autonomous.AgentID != "agent-2" {
		t.Fatalf("autonomous mapping = %+v, %v", autonomous, err)
	}
	if _, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
		Issuer: "https://idp.example", Namespace: "ns-1", IdentityType: "interactive",
	}, "v3"); err == nil {
		t.Fatal("interactive context without subjectRef accepted")
	}

	decision, err := correlation.MapAegivelaRecord(correlation.AegivelaRecord{
		Kind: "policyDecision", DecisionID: "dec-1", PolicyEvaluationID: "eval-1", TraceIDCamel: "not-w3c",
	})
	if err != nil || decision.Ref.ID != "dec-1" || decision.EvaluationRef == nil || decision.EvaluationRef.ID != "eval-1" {
		t.Fatalf("AEGIVELA decision mapping = %+v, %v", decision, err)
	}
	if _, err := correlation.MapAegivelaRecord(correlation.AegivelaRecord{
		Kind: "policyDecision", ID: "dec-1", TraceID: "a", TraceIDCamel: "b",
	}); err == nil {
		t.Fatal("conflicting trace fields accepted")
	}

	approval, err := correlation.MapSymbivelaRecord(correlation.SymbivelaRecord{
		Kind: "approval", ApprovalID: "appr-1", SourceSystem: "aegivela", SourceRef: "aeg-7",
	})
	if err != nil || approval.Source != "aegivela" || approval.ID != "aeg-7" {
		t.Fatalf("source-aware approval = %+v, %v", approval, err)
	}

	item, err := correlation.MapRheovelaRecord(correlation.RheovelaRecord{
		Kind: "workItem", WorkItemID: "wi-1",
		Lease: &correlation.RheovelaLease{Token: "secret", FencingToken: "f-9"},
	})
	if err != nil || item.Ref.ID != "wi-1" || item.WorkItemID != "wi-1" {
		t.Fatalf("RHEOVELA work item = %+v, %v", item, err)
	}
	event, err := correlation.MapRheovelaRecord(correlation.RheovelaRecord{
		Kind: "event", ID: "ev-1", StreamID: "s-1", LamportClock: 12, WallTime: "2026-01-01T00:00:00Z",
	})
	if err != nil || event.LamportClock != 12 || event.StreamID != "s-1" {
		t.Fatalf("RHEOVELA event = %+v, %v", event, err)
	}

	ack := true
	sequence := 4
	envelope, err := correlation.MapHarmovelaEnvelope(correlation.HarmovelaRecord{
		ID: "env-1", Source: "symbivela", TaskID: "t-1", SourceTrust: "signed",
		Delivery: &correlation.HarmovelaDelivery{Mode: "at_least_once", Sequence: &sequence, Ack: &ack},
		EvidenceChain: []correlation.HarmovelaEvidence{{Source: "kelivela", ID: "rcpt-1"}},
	})
	if err != nil || envelope.TaskID != "t-1" || envelope.SourceTrust != "signed" {
		t.Fatalf("Harmovela envelope = %+v, %v", envelope, err)
	}
	if _, err := correlation.MapHarmovelaEnvelope(correlation.HarmovelaRecord{
		ID: "env-2", Source: "x", Delivery: &correlation.HarmovelaDelivery{Mode: "invalid"},
	}); err == nil {
		t.Fatal("invalid delivery mode accepted")
	}

	unknown, err := correlation.MapKelivelaRecordDetailed(correlation.KelivelaRecord{
		Kind: "operation", ID: "op-1", State: "outcome_unknown", StopEvidence: "process_exit",
	})
	if err != nil || unknown.EffectCertainty != "unknown" || !unknown.OutcomeUnknown || unknown.RetryAuthorized == nil || *unknown.RetryAuthorized {
		t.Fatalf("Kelivela outcome_unknown = %+v, %v", unknown, err)
	}
	if _, err := correlation.MapKelivelaRecordDetailed(correlation.KelivelaRecord{
		Kind: "operation", ID: "op-2", State: "outcome_unknown", EffectCertainty: "committed",
	}); err == nil {
		t.Fatal("outcome_unknown with committed certainty accepted")
	}
}
