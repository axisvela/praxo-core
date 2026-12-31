package correlation_test

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
)

type productFake struct {
	name   string
	server *httptest.Server
}

func newProductFake(t *testing.T, name string, handler http.HandlerFunc) *productFake {
	t.Helper()
	server := httptest.NewServer(handler)
	t.Cleanup(server.Close)
	return &productFake{name: name, server: server}
}

func decodeFakeJSON(t *testing.T, r *http.Request) map[string]any {
	t.Helper()
	body, err := io.ReadAll(io.LimitReader(r.Body, 4096))
	if err != nil {
		t.Fatal(err)
	}
	var value map[string]any
	if err := json.Unmarshal(body, &value); err != nil {
		t.Fatalf("fake request body: %v", err)
	}
	return value
}

func writeFakeJSON(w http.ResponseWriter, value any) {
	w.Header().Set("content-type", "application/json")
	_ = json.NewEncoder(w).Encode(value)
}

func TestCORLoopbackProductFakesJointFlow(t *testing.T) {
	nomivela := newProductFake(t, "nomivela", func(w http.ResponseWriter, r *http.Request) {
		writeFakeJSON(w, map[string]any{"id": "agent-1", "version": "2.0", "verified": true})
	})
	eidovela := newProductFake(t, "eidovela", func(w http.ResponseWriter, r *http.Request) {
		writeFakeJSON(w, map[string]any{"issuer": "https://idp.example", "namespace": "ns-1", "subjectRef": map[string]any{"id": "user-1"}, "verified": true})
	})
	aegivela := newProductFake(t, "aegivela", func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/approvals/appr-1":
			writeFakeJSON(w, map[string]any{"kind": "approval", "id": "appr-1", "verified": true})
		default:
			writeFakeJSON(w, map[string]any{"kind": "policyDecision", "id": "dec-1", "trace_id": "not-a-w3c-trace", "verified": true})
		}
	})
	symbivela := newProductFake(t, "symbivela", func(w http.ResponseWriter, r *http.Request) {
		writeFakeJSON(w, map[string]any{"kind": "humanDecision", "decision_id": "hd-1", "verified": true})
	})
	rheovela := newProductFake(t, "rheovela", func(w http.ResponseWriter, r *http.Request) {
		request := decodeFakeJSON(t, r)
		writeFakeJSON(w, map[string]any{"kind": "process", "stream_id": request["stream_id"], "wall_time": "2026-01-01T00:00:00Z", "lamport": 7})
	})
	kelivela := newProductFake(t, "kelivela", func(w http.ResponseWriter, r *http.Request) {
		request := decodeFakeJSON(t, r)
		writeFakeJSON(w, map[string]any{"kind": "operation", "id": request["operationId"], "state": "accepted", "stopConfirmed": false})
	})
	ontovela := newProductFake(t, "ontovela", func(w http.ResponseWriter, r *http.Request) {
		request := decodeFakeJSON(t, r)
		if request["stateKind"] == "observed" && request["sourceVerified"] != true {
			http.Error(w, "unauthorized observed source", http.StatusForbidden)
			return
		}
		writeFakeJSON(w, request)
	})
	harmovela := newProductFake(t, "harmovela", func(w http.ResponseWriter, r *http.Request) {
		request := decodeFakeJSON(t, r)
		writeFakeJSON(w, map[string]any{
			"id": request["id"], "source": request["source"],
			"correlation_id": request["correlation_id"], "causation_id": request["causation_id"],
			"delivery": map[string]any{"ack": true},
		})
	})
	get := func(t *testing.T, url string) map[string]any {
		t.Helper()
		response, err := http.Get(url)
		if err != nil {
			t.Fatal(err)
		}
		defer response.Body.Close()
		if response.StatusCode != http.StatusOK {
			t.Fatalf("GET %s status=%d", url, response.StatusCode)
		}
		var value map[string]any
		if err := json.NewDecoder(response.Body).Decode(&value); err != nil {
			t.Fatal(err)
		}
		return value
	}
	post := func(t *testing.T, url string, payload map[string]any) map[string]any {
		t.Helper()
		body, err := json.Marshal(payload)
		if err != nil {
			t.Fatal(err)
		}
		response, err := http.Post(url, "application/json", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		defer response.Body.Close()
		if response.StatusCode != http.StatusOK {
			t.Fatalf("POST %s status=%d", url, response.StatusCode)
		}
		var value map[string]any
		if err := json.NewDecoder(response.Body).Decode(&value); err != nil {
			t.Fatal(err)
		}
		return value
	}

	agentRecord := get(t, nomivela.server.URL+"/agents/agent-1")
	agentRef, err := correlation.MapRef("nomivela", "registryAgent", agentRecord["id"].(string), agentRecord["version"].(string), agentRecord["verified"].(bool), false)
	if err != nil || agentRef.Verified || agentRef.Type != correlation.RefTypeRegistryAgent {
		t.Fatalf("agentRef = %+v err=%v", agentRef, err)
	}
	identity := get(t, eidovela.server.URL+"/context")
	subject := identity["subjectRef"].(map[string]any)["id"].(string)
	identityMapping, err := correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
		Issuer: identity["issuer"].(string), Namespace: identity["namespace"].(string),
		SubjectRef: subject, Verified: identity["verified"].(bool),
	}, "v3")
	if err != nil || identityMapping.Namespace != "ns-1" || identityMapping.PrincipalRef.Verified {
		t.Fatalf("identity = %+v err=%v", identityMapping, err)
	}
	decisionRecord := get(t, aegivela.server.URL+"/decisions/dec-1")
	decision, err := correlation.MapAegivelaRecord(correlation.AegivelaRecord{
		Kind: decisionRecord["kind"].(string), ID: decisionRecord["id"].(string),
		TraceID: decisionRecord["trace_id"].(string),
	})
	if err != nil || decision.Ref.Type != correlation.RefTypePolicyDecision || decision.Ref.Verified {
		t.Fatalf("decision = %+v err=%v", decision, err)
	}
	approvalRecord := get(t, aegivela.server.URL+"/approvals/appr-1")
	approval, err := correlation.MapSymbivelaRecord(correlation.SymbivelaRecord{
		Kind: approvalRecord["kind"].(string), ApprovalID: approvalRecord["id"].(string),
	})
	if err != nil || approval.Type != correlation.RefTypeApproval {
		t.Fatalf("approval = %+v err=%v", approval, err)
	}
	humanRecord := get(t, symbivela.server.URL+"/decisions/hd-1")
	human, err := correlation.MapSymbivelaRecord(correlation.SymbivelaRecord{
		Kind: humanRecord["kind"].(string), DecisionID: humanRecord["decision_id"].(string),
	})
	if err != nil || human.Type != correlation.RefTypeHumanDecision || human.Type == approval.Type {
		t.Fatalf("human = %+v err=%v", human, err)
	}
	processRecord := post(t, rheovela.server.URL+"/processes", map[string]any{"stream_id": "stream-1"})
	process, err := correlation.MapRheovelaRecord(correlation.RheovelaRecord{
		Kind: processRecord["kind"].(string), StreamID: processRecord["stream_id"].(string),
	})
	if err != nil || process.OrderingAuthority != "rheovela" || process.Ref.Type != correlation.RefTypeProcess {
		t.Fatalf("process = %+v err=%v", process, err)
	}
	operationRecord := post(t, kelivela.server.URL+"/operations", map[string]any{"operationId": "op-1"})
	operation, err := correlation.MapKelivelaRecord(correlation.KelivelaRecord{Kind: operationRecord["kind"].(string), ID: operationRecord["id"].(string)})
	if err != nil || operation.Type != correlation.RefTypeOperation {
		t.Fatalf("operation = %+v err=%v", operation, err)
	}
	if operationRecord["stopConfirmed"] != false {
		t.Fatal("accepted operation falsely confirmed stop")
	}
	observedPayload := map[string]any{
		"id": "assert-1", "source": "sensor-7", "stateKind": "observed",
		"sourceVerified": true, "sourceClass": "independent-observer",
		"evidenceRef": map[string]any{"source": "kelivela", "type": "receipt", "id": "rcpt-1", "verified": true},
	}
	assertionRecord := post(t, ontovela.server.URL+"/assertions", observedPayload)
	evidenceValue := assertionRecord["evidenceRef"].(map[string]any)
	evidenceRef := &correlation.Ref{
		Source: evidenceValue["source"].(string), Type: evidenceValue["type"].(string),
		ID: evidenceValue["id"].(string), Verified: evidenceValue["verified"].(bool),
	}
	assertion, err := correlation.MapOntovelaAssertion(correlation.OntovelaAssertionRecord{
		ID: assertionRecord["id"].(string), Source: assertionRecord["source"].(string),
		StateKind: assertionRecord["stateKind"].(string), SourceVerified: assertionRecord["sourceVerified"].(bool),
		SourceClass: assertionRecord["sourceClass"].(string), EvidenceRef: evidenceRef,
	})
	if err != nil || assertion.StateKind != correlation.WorldObserved || assertion.BasisStatus != correlation.BasisReady || assertion.AssertionRef.Verified || assertion.EvidenceRef.Verified {
		t.Fatalf("assertion = %+v err=%v", assertion, err)
	}
	envelopeRecord := post(t, harmovela.server.URL+"/envelopes", map[string]any{
		"id": "env-1", "source": "symbivela", "correlation_id": "corr-1", "causation_id": "env-0",
	})
	envelope, err := correlation.MapHarmovelaEnvelope(correlation.HarmovelaRecord{
		ID: envelopeRecord["id"].(string), Source: envelopeRecord["source"].(string),
		CorrelationID: envelopeRecord["correlation_id"].(string), CausationID: envelopeRecord["causation_id"].(string),
	})
	if err != nil || envelope.EventRef.Type != correlation.RefTypeEvent || envelope.CorrelationRef == nil || len(envelope.CausalLinks) != 1 || envelope.CausalLinks[0].Type != correlation.EdgeTriggeredBy {
		t.Fatalf("envelope = %+v err=%v", envelope, err)
	}

	hostScope := &correlation.Ref{Source: "host", Type: correlation.RefTypeScope, ID: "scope-1", Verified: true}
	root, err := correlation.StartRun(nil, "run-root", "session-1", correlation.HostContext{
		ScopeRef: hostScope, ProcessRef: &process.Ref,
	})
	if err != nil {
		t.Fatal(err)
	}
	action, err := correlation.StartAction(root, "action-1")
	if err != nil {
		t.Fatal(err)
	}
	attempt, err := correlation.StartAttempt(action, "att-1")
	if err != nil {
		t.Fatal(err)
	}
	for _, ref := range []correlation.Ref{agentRef, *identityMapping.PrincipalRef, decision.Ref, approval, human, operation, assertion.AssertionRef, envelope.EventRef} {
		attempt, err = correlation.AddDomainRef(attempt, ref, true)
		if err != nil {
			t.Fatal(err)
		}
	}
	for _, link := range []correlation.CausalLink{
		{Type: correlation.EdgeAuthorizedBy, Target: decision.Ref},
		{Type: correlation.EdgeApprovedBy, Target: approval},
		{Type: correlation.EdgeHumanDecidedBy, Target: human},
		{Type: correlation.EdgeTriggeredBy, Target: envelope.EventRef},
	} {
		attempt, err = correlation.AddCausalLink(attempt, link, true)
		if err != nil {
			t.Fatal(err)
		}
	}
	if len(attempt.DomainRefs) != 8 || len(attempt.CausalLinks) != 4 {
		t.Fatalf("joint snapshot refs=%d links=%d", len(attempt.DomainRefs), len(attempt.CausalLinks))
	}
	payload, err := correlation.MarshalWorker(attempt)
	if err != nil {
		t.Fatal(err)
	}
	worker, err := correlation.AdoptWorker(payload, "run-worker", "session-worker", hostScope)
	if err != nil {
		t.Fatal(err)
	}
	if worker.RunID != "run-worker" || worker.RootRunID != "run-worker" || len(worker.CausalLinks) != 5 {
		t.Fatalf("worker = %+v", worker)
	}
}
