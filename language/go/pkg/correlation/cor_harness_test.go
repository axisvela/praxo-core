package correlation_test

import (
	"context"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
)

func mustStartRun(t *testing.T, parent *correlation.Snapshot, runID, sessionID string) correlation.Snapshot {
	t.Helper()
	snapshot, err := correlation.StartRun(parent, runID, sessionID, correlation.HostContext{})
	if err != nil {
		t.Fatal(err)
	}
	return snapshot
}

func mustLink(t *testing.T, snapshot correlation.Snapshot, link correlation.CausalLink) correlation.Snapshot {
	t.Helper()
	next, err := correlation.AddCausalLink(snapshot, link, false)
	if err != nil {
		t.Fatal(err)
	}
	return next
}

func linkTypes(snapshot correlation.Snapshot) []string {
	out := make([]string, 0, len(snapshot.CausalLinks))
	for _, link := range snapshot.CausalLinks {
		out = append(out, link.Type)
	}
	return out
}

func TestCORCorrelationHarness(t *testing.T) {
	t.Run("COR-01", func(t *testing.T) {
		results := make(chan correlation.Snapshot, 2)
		for _, pair := range [][2]string{{"run-a", "s-a"}, {"run-b", "s-b"}} {
			go func(pair [2]string) {
				snapshot := mustStartRun(t, nil, pair[0], pair[1])
				snapshot, err := correlation.StartAction(snapshot, "act-"+pair[0])
				if err != nil {
					t.Error(err)
					return
				}
				snapshot, err = correlation.StartAttempt(snapshot, "att-"+pair[0])
				if err != nil {
					t.Error(err)
					return
				}
				results <- snapshot
			}(pair)
		}
		first, second := <-results, <-results
		if first.RunID == second.RunID || first.ActionID == second.ActionID || first.AttemptID == second.AttemptID || first.SessionID == second.SessionID {
			t.Fatalf("concurrent runs shared state: %+v %+v", first, second)
		}
	})

	t.Run("COR-02", func(t *testing.T) {
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		action, err := correlation.StartAction(snapshot, "action-1")
		if err != nil {
			t.Fatal(err)
		}
		first, err := correlation.StartAttempt(action, "att-1")
		if err != nil {
			t.Fatal(err)
		}
		if _, err := correlation.StartAttempt(first, "att-1"); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("reused attempt err = %v", err)
		}
		second, err := correlation.StartAttempt(action, "att-2")
		if err != nil {
			t.Fatal(err)
		}
		if first.ActionID != second.ActionID || first.AttemptID == second.AttemptID {
			t.Fatalf("attempts = %+v %+v", first, second)
		}
		first = mustLink(t, first, correlation.CausalLink{Type: correlation.EdgeAuthorizedBy, Target: correlation.Ref{Source: "aegivela", Type: correlation.RefTypePolicyDecision, ID: "dec-1"}})
		first = mustLink(t, first, correlation.CausalLink{Type: correlation.EdgeEvaluatedBy, Target: correlation.Ref{Source: "aegivela", Type: correlation.RefTypePolicyEvaluation, ID: "eval-1"}})
		if len(first.CausalLinks) != 2 || first.ActionID != "action-1" {
			t.Fatalf("snapshot = %+v", first)
		}
	})

	t.Run("COR-03", func(t *testing.T) {
		root := mustStartRun(t, nil, "run-root", "s-root")
		childA := mustStartRun(t, &root, "run-c1", "")
		childB := mustStartRun(t, &root, "run-c2", "")
		if childA.ParentRunID != "run-root" || childB.ParentRunID != "run-root" || childA.RootRunID != "run-root" || childB.RootRunID != "run-root" {
			t.Fatalf("children = %+v %+v", childA, childB)
		}
		root = mustLink(t, root, correlation.CausalLink{Type: correlation.EdgeLinksRun, Target: correlation.Ref{Source: "praxo-core", Type: correlation.RefTypeRun, ID: "run-c1"}})
		root = mustLink(t, root, correlation.CausalLink{Type: correlation.EdgeLinksRun, Target: correlation.Ref{Source: "praxo-core", Type: correlation.RefTypeRun, ID: "run-c2"}})
		if len(root.CausalLinks) != 2 {
			t.Fatalf("fan-in links = %+v", root.CausalLinks)
		}
	})

	t.Run("COR-04", func(t *testing.T) {
		root := mustStartRun(t, nil, "run-root", "s-1")
		action, err := correlation.StartAction(root, "action-1")
		if err != nil {
			t.Fatal(err)
		}
		attempt, err := correlation.StartAttempt(action, "att-old")
		if err != nil {
			t.Fatal(err)
		}
		payload, err := correlation.MarshalWorker(attempt)
		if err != nil {
			t.Fatal(err)
		}
		adopted, err := correlation.AdoptWorker(payload, "run-worker", "s-worker", nil)
		if err != nil {
			t.Fatal(err)
		}
		if adopted.RunID != "run-worker" || adopted.RootRunID != "run-worker" || adopted.AttemptID != "" {
			t.Fatalf("adopted = %+v", adopted)
		}
		if len(adopted.CausalLinks) != 1 || adopted.CausalLinks[0].Type != correlation.EdgeLinksRun || adopted.CausalLinks[0].Target.ID != "run-root" {
			t.Fatalf("adopt links = %+v", adopted.CausalLinks)
		}
		checkpoint := &correlation.Ref{Source: "praxo-core", Type: correlation.RefTypeCheckpoint, ID: "cp-1"}
		resumed, err := correlation.ResumeRun(attempt, "run-worker-resumed", checkpoint, "", nil)
		if err != nil {
			t.Fatal(err)
		}
		if resumed.RunID != "run-worker-resumed" || len(resumed.CausalLinks) != 2 {
			t.Fatalf("resumed = %+v", resumed)
		}
		for _, link := range resumed.CausalLinks {
			if link.Type != correlation.EdgeResumeOf {
				t.Fatalf("resume link = %+v", link)
			}
		}
	})

	t.Run("COR-05", func(t *testing.T) {
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		snapshot = mustLink(t, snapshot, correlation.CausalLink{Type: correlation.EdgeAuthorizedBy, Target: correlation.Ref{Source: "aegivela", Type: correlation.RefTypePolicyDecision, ID: "dec-1"}})
		snapshot = mustLink(t, snapshot, correlation.CausalLink{Type: correlation.EdgeApprovedBy, Target: correlation.Ref{Source: "symbivela", Type: correlation.RefTypeApproval, ID: "appr-1"}})
		snapshot = mustLink(t, snapshot, correlation.CausalLink{Type: correlation.EdgeHumanDecidedBy, Target: correlation.Ref{Source: "symbivela", Type: correlation.RefTypeHumanDecision, ID: "hd-1"}})
		got := linkTypes(snapshot)
		if strings.Join(got, ",") != "authorized-by,approved-by,human-decided-by" {
			t.Fatalf("links = %v", got)
		}
		decision, err := correlation.MapAegivelaRecord(correlation.AegivelaRecord{Kind: "policyDecision", ID: "dec-1"})
		if err != nil {
			t.Fatal(err)
		}
		approval, err := correlation.MapSymbivelaRecord(correlation.SymbivelaRecord{Kind: "approval", ApprovalID: "appr-1"})
		if err != nil {
			t.Fatal(err)
		}
		human, err := correlation.MapSymbivelaRecord(correlation.SymbivelaRecord{Kind: "humanDecision", DecisionID: "hd-1"})
		if err != nil {
			t.Fatal(err)
		}
		if decision.Ref.Type == approval.Type || approval.Type == human.Type || decision.Ref.Type == human.Type {
			t.Fatal("policy, approval and human decisions collapsed")
		}
	})

	t.Run("COR-06", func(t *testing.T) {
		unknown, err := correlation.AuthorizeRetry(correlation.RetryInput{EffectCertainty: correlation.EffectUnknown})
		if err != nil || unknown.AllowRetry || unknown.Reason != "unknown-effect-no-idempotency" {
			t.Fatalf("unknown = %+v err=%v", unknown, err)
		}
		reconciled, err := correlation.AuthorizeRetry(correlation.RetryInput{EffectCertainty: correlation.EffectUnknown, Reconciled: true, EffectConfirmedAbsent: true})
		if err != nil || !reconciled.AllowRetry || reconciled.Reason != "reconciled-absent" {
			t.Fatalf("reconciled = %+v err=%v", reconciled, err)
		}
		committed, err := correlation.AuthorizeRetry(correlation.RetryInput{EffectCertainty: correlation.EffectCommitted})
		if err != nil || committed.AllowRetry || committed.Reason != "committed-effect" {
			t.Fatalf("committed = %+v err=%v", committed, err)
		}
	})

	t.Run("COR-07", func(t *testing.T) {
		explicit := mustStartRun(t, nil, "run-offline", "s-1")
		resolved, err := correlation.ResolveContext(&explicit, nil, false)
		if err != nil {
			t.Fatal(err)
		}
		resolved = mustLink(t, resolved, correlation.CausalLink{Type: correlation.EdgeLinksRun, Target: correlation.Ref{Source: "praxo-core", Type: correlation.RefTypeRun, ID: "run-0"}})
		if len(resolved.CausalLinks) != 1 || resolved.RunID != "run-offline" {
			t.Fatalf("resolved = %+v", resolved)
		}
		if _, ok := correlation.FromContext(context.Background()); ok {
			t.Fatal("ambient snapshot appeared without observation")
		}
	})

	t.Run("COR-08", func(t *testing.T) {
		_, err := correlation.DecodeSnapshot([]byte(`{"runId":"run-1","rootRunId":"run-1","tenantId":"tenant-a"}`), false)
		if correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("unknown field err = %v", err)
		}
		if _, err := correlation.ParseTraceParent("00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01"); correlation.ErrorCode(err) != correlation.ErrorCodeInvalid {
			t.Fatalf("invalid traceparent err = %v", err)
		}
		observation, err := correlation.DecodeObservation(map[string]string{
			"traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
			"baggage":     "tenant=secret",
		})
		if err != nil || observation.TraceID != "0123456789abcdef0123456789abcdef" || observation.TraceState != "" {
			t.Fatalf("observation = %+v err=%v", observation, err)
		}
		untrusted, err := correlation.MapRef("nomivela", "registryAgent", "agent-1", "", true, false)
		if err != nil || untrusted.Verified {
			t.Fatalf("untrusted = %+v err=%v", untrusted, err)
		}
		incoming := mustStartRun(t, nil, "remote-run", "remote-s")
		incoming.ScopeRef = &correlation.Ref{Source: "host", Type: correlation.RefTypeScope, ID: "forged", Verified: true}
		adopted, err := correlation.AdoptContext(incoming, "local-run", "local-s", &correlation.Ref{Source: "host", Type: correlation.RefTypeScope, ID: "trusted-scope", Verified: true})
		if err != nil || adopted.ScopeRef == nil || adopted.ScopeRef.ID != "trusted-scope" {
			t.Fatalf("adopted = %+v err=%v", adopted, err)
		}
	})

	t.Run("COR-09", func(t *testing.T) {
		snapshot := mustStartRun(t, nil, "run-1", "s-1")
		link := correlation.CausalLink{Type: correlation.EdgeLinksRun, Target: correlation.Ref{Source: "praxo-core", Type: correlation.RefTypeRun, ID: "run-0"}}
		snapshot = mustLink(t, snapshot, link)
		snapshot = mustLink(t, snapshot, link)
		ref := correlation.Ref{Source: "ontovela", Type: correlation.RefTypeAssertion, ID: "a-1"}
		snapshot, err := correlation.AddDomainRef(snapshot, ref, false)
		if err != nil {
			t.Fatal(err)
		}
		snapshot, err = correlation.AddDomainRef(snapshot, ref, false)
		if err != nil {
			t.Fatal(err)
		}
		if len(snapshot.CausalLinks) != 1 || len(snapshot.DomainRefs) != 1 {
			t.Fatalf("dedupe failed: %+v", snapshot)
		}
		snapshot = mustLink(t, snapshot, correlation.CausalLink{Type: correlation.EdgeTriggeredBy, Target: correlation.Ref{Source: "praxo-core", Type: correlation.RefTypeEvent, ID: "ev-1"}})
		if len(snapshot.CausalLinks) != 2 {
			t.Fatalf("late link not retained: %+v", snapshot.CausalLinks)
		}
	})

	t.Run("COR-10", func(t *testing.T) {
		ref, err := correlation.MapKelivelaRecord(correlation.KelivelaRecord{Kind: "operation", ID: "op-1"})
		if err != nil || ref.Type != correlation.RefTypeOperation || ref.Verified {
			t.Fatalf("operation = %+v err=%v", ref, err)
		}
		assertion, err := correlation.MapOntovelaAssertion(correlation.OntovelaAssertionRecord{
			ID: "assert-stop", Source: "kelivela", StateKind: correlation.WorldInferred, BasisStatus: correlation.BasisUnknown,
		})
		if err != nil || assertion.StateKind != correlation.WorldInferred || assertion.BasisStatus != correlation.BasisUnknown {
			t.Fatalf("assertion = %+v err=%v", assertion, err)
		}
		effect, err := correlation.MapOntovelaEffect(correlation.OntovelaEffectRecord{
			EffectID: "effect-op-1", StateKind: correlation.WorldInferred,
			EvidenceRef: &correlation.Ref{Source: "kelivela", Type: correlation.RefTypeReceipt, ID: "rcpt-1"},
		})
		if err != nil || effect.StateKind != correlation.WorldInferred || effect.EffectRef.Type != correlation.RefTypeEffect {
			t.Fatalf("effect = %+v err=%v", effect, err)
		}
	})

	t.Run("COR-11", func(t *testing.T) {
		snapshot := mustStartRun(t, nil, "run-canonical", "s-1")
		first, err := correlation.MarshalWorker(snapshot)
		if err != nil {
			t.Fatal(err)
		}
		second, err := correlation.MarshalWorker(snapshot)
		if err != nil {
			t.Fatal(err)
		}
		if string(first) != string(second) {
			t.Fatal("canonical worker encoding is unstable")
		}
		decoded, err := correlation.UnmarshalWorker(first)
		if err != nil || decoded.RunID != snapshot.RunID {
			t.Fatalf("decoded = %+v err=%v", decoded, err)
		}
		projection, err := correlation.Project(snapshot, correlation.ProjectionOptions{})
		if err != nil || projection.SpecVersion != correlation.SpecVersion {
			t.Fatalf("projection = %+v err=%v", projection, err)
		}
	})

	t.Run("COR-12", func(t *testing.T) {
		parsed, err := correlation.ParseTraceParent("00-0123456789abcdef0123456789abcdef-0123456789abcdef-00")
		if err != nil || parsed.Sampled {
			t.Fatalf("unsampled = %+v err=%v", parsed, err)
		}
		sampled, err := correlation.ParseTraceParent("00-0123456789abcdef0123456789abcdef-0123456789abcdef-01")
		if err != nil || !sampled.Sampled {
			t.Fatalf("sampled = %+v err=%v", sampled, err)
		}
		retry, err := correlation.AuthorizeRetry(correlation.RetryInput{EffectCertainty: correlation.EffectUnknown})
		if err != nil || retry.AllowRetry {
			t.Fatalf("sampling changed retry semantics: %+v %v", retry, err)
		}
	})
}
