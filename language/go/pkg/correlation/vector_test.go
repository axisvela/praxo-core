package correlation_test

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
)

func repoRoot() string {
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..", "..", "..")
}

func vectorDirectory(t *testing.T) string {
	t.Helper()
	root := repoRoot()
	for _, rel := range []string{"spec/proposals/0.5.0", "spec/contract-0.5.0"} {
		dir := filepath.Join(root, filepath.FromSlash(rel))
		if _, err := os.Stat(filepath.Join(dir, "correlation.json")); err == nil {
			return dir
		}
	}
	t.Fatal("0.5.0 vector directory not found")
	return ""
}

type vectorExpectation struct {
	OK     bool            `json:"ok"`
	Result json.RawMessage `json:"result"`
	Code   string          `json:"code"`
}

type vectorCase struct {
	ID     string            `json:"id"`
	Op     string            `json:"op"`
	Input  json.RawMessage   `json:"input"`
	Expect vectorExpectation `json:"expect"`
}

type vectorFixture struct {
	SpecVersion string       `json:"specVersion"`
	Cases       []vectorCase `json:"cases"`
}

func jsonValue(t *testing.T, value any) any {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	var decoded any
	if err := json.Unmarshal(data, &decoded); err != nil {
		t.Fatal(err)
	}
	return decoded
}

func normalize(value any) any {
	switch typed := value.(type) {
	case map[string]any:
		out := map[string]any{}
		for key, item := range typed {
			normalized := normalize(item)
			if key == "verified" {
				if flag, ok := normalized.(bool); ok && !flag {
					continue
				}
			}
			if key == "namespace" && normalized == nil {
				normalized = ""
			}
			if key == "rawTenantClaim" && normalized == "" {
				continue
			}
			out[key] = normalized
		}
		return out
	case []any:
		out := make([]any, len(typed))
		for index, item := range typed {
			out[index] = normalize(item)
		}
		return out
	default:
		return value
	}
}

func inputMap(t *testing.T, raw json.RawMessage) map[string]any {
	t.Helper()
	var data map[string]any
	if err := json.Unmarshal(raw, &data); err != nil {
		t.Fatalf("input must be an object: %v", err)
	}
	return data
}

func snapshotFromValue(t *testing.T, value any, untrusted bool) correlation.Snapshot {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	snapshot, err := correlation.DecodeSnapshot(data, untrusted)
	if err != nil {
		panic(err)
	}
	return snapshot
}

func refFromValue(t *testing.T, value any) *correlation.Ref {
	t.Helper()
	if value == nil {
		return nil
	}
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	var raw map[string]any
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatal(err)
	}
	ref := &correlation.Ref{}
	if item, ok := raw["source"].(string); ok {
		ref.Source = item
	}
	if item, ok := raw["type"].(string); ok {
		ref.Type = item
	}
	if item, ok := raw["id"].(string); ok {
		ref.ID = item
	}
	if item, ok := raw["version"].(string); ok {
		ref.Version = item
	}
	if item, ok := raw["verified"].(bool); ok {
		ref.Verified = item
	}
	return ref
}

func text(value map[string]any, key string) string {
	if item, ok := value[key].(string); ok {
		return item
	}
	return ""
}

func boolean(value map[string]any, key string) bool {
	if item, ok := value[key].(bool); ok {
		return item
	}
	return false
}

func executeVector(t *testing.T, item vectorCase) (any, error) {
	t.Helper()
	if item.Op == "validate_traceparent" {
		var raw string
		if err := json.Unmarshal(item.Input, &raw); err != nil {
			t.Fatal(err)
		}
		parsed, err := correlation.ParseTraceParent(raw)
		if err != nil {
			return errorResult(err), nil
		}
		return map[string]any{"ok": true, "result": jsonValue(t, parsed)}, nil
	}
	if item.Op == "validate_tracestate" {
		var raw string
		if err := json.Unmarshal(item.Input, &raw); err != nil {
			t.Fatal(err)
		}
		parsed, err := correlation.ParseTraceState(raw)
		if err != nil {
			return errorResult(err), nil
		}
		return map[string]any{"ok": true, "result": jsonValue(t, parsed)}, nil
	}
	input := inputMap(t, item.Input)
	var result any
	var err error
	switch item.Op {
	case "validate":
		var snapshot correlation.Snapshot
		snapshot, err = correlation.DecodeSnapshot(mustJSON(t, input["snapshot"]), boolean(input, "untrusted"))
		if err == nil {
			result, err = correlation.ValidateSnapshot(snapshot)
		}
	case "start_run":
		var parent *correlation.Snapshot
		if input["parent"] != nil {
			decoded := snapshotFromValue(t, input["parent"], false)
			parent = &decoded
		}
		host := correlation.HostContext{}
		if rawHost, ok := input["host"].(map[string]any); ok {
			host.ScopeRef = refFromValue(t, rawHost["scopeRef"])
			host.CorrelationRef = refFromValue(t, rawHost["correlationRef"])
			host.SessionRef = refFromValue(t, rawHost["sessionRef"])
			host.ProcessRef = refFromValue(t, rawHost["processRef"])
		}
		result, err = correlation.StartRun(parent, text(input, "run_id"), text(input, "session_id"), host)
	case "start_action":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		result, err = correlation.StartAction(snapshot, text(input, "action_id"))
	case "start_attempt":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		result, err = correlation.StartAttempt(snapshot, text(input, "attempt_id"))
	case "authorize_retry":
		result, err = correlation.AuthorizeRetry(correlation.RetryInput{
			EffectCertainty: text(input, "effectCertainty"),
			Idempotent:      boolean(input, "idempotent"), HasIdempotencyKey: boolean(input, "hasIdempotencyKey"),
			Reconciled: boolean(input, "reconciled"), EffectConfirmedAbsent: boolean(input, "effectConfirmedAbsent"),
		})
	case "resume_run":
		previous := snapshotFromValue(t, input["previous"], false)
		result, err = correlation.ResumeRun(
			previous, text(input, "new_run_id"), refFromValue(t, input["checkpoint_ref"]),
			text(input, "relation"), refFromValue(t, input["host_scope_ref"]),
		)
	case "add_causal_link":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		var link correlation.CausalLink
		if marshalErr := json.Unmarshal(mustJSON(t, input["link"]), &link); marshalErr != nil {
			return nil, marshalErr
		}
		result, err = correlation.AddCausalLink(snapshot, link, boolean(input, "untrusted"))
	case "add_domain_ref":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		ref := refFromValue(t, input["ref"])
		if ref == nil {
			panic(correlation.ErrInvalid)
		}
		result, err = correlation.AddDomainRef(snapshot, *ref, boolean(input, "untrusted"))
	case "resolve_context":
		var explicit, ambient *correlation.Snapshot
		if input["explicit"] != nil {
			decoded := snapshotFromValue(t, input["explicit"], boolean(input, "untrusted_explicit"))
			explicit = &decoded
		}
		if input["ambient"] != nil {
			decoded := snapshotFromValue(t, input["ambient"], false)
			ambient = &decoded
		}
		result, err = correlation.ResolveContext(explicit, ambient, boolean(input, "untrusted_explicit"))
	case "project":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		result, err = correlation.Project(snapshot, correlation.ProjectionOptions{
			IncludeScopeRef:   boolean(input, "include_scope_ref"),
			IncludeDomainRefs: boolean(input, "include_domain_refs"),
		})
	case "encode_observation":
		result, err = correlation.EncodeObservation(
			text(input, "trace_id"), text(input, "span_id"), text(input, "flags"), text(input, "tracestate"),
		)
	case "decode_observation":
		headers := map[string]string{}
		for key, value := range input {
			if textValue, ok := value.(string); ok {
				headers[key] = textValue
			}
		}
		result, err = correlation.DecodeObservation(headers)
	case "encode_envelope":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		result, err = correlation.EncodeEnvelope(snapshot)
	case "decode_envelope":
		var envelope correlation.Envelope
		envelope, err = correlation.UnmarshalEnvelope(mustJSON(t, input))
		if err == nil {
			result, err = correlation.DecodeEnvelope(envelope)
		}
	case "encode_worker":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		data, marshalErr := correlation.MarshalWorker(snapshot)
		if marshalErr != nil {
			return nil, marshalErr
		}
		result = string(data)
	case "decode_worker":
		result, err = correlation.UnmarshalWorker([]byte(text(input, "payload")))
	case "encode_mcp_meta":
		snapshot := snapshotFromValue(t, input["snapshot"], false)
		result, err = correlation.EncodeMCPMeta(snapshot)
	case "decode_mcp_meta":
		result, err = correlation.DecodeMCPMeta(input)
	case "adopt_worker_context":
		result, err = correlation.AdoptWorker(
			[]byte(text(input, "payload")), text(input, "local_run_id"),
			text(input, "session_id"), refFromValue(t, input["host_scope_ref"]),
		)
	case "adopt_mcp_context":
		result, err = correlation.AdoptMCPMeta(
			input["meta"].(map[string]any), text(input, "local_run_id"),
			text(input, "session_id"), refFromValue(t, input["host_scope_ref"]),
		)
	default:
		result, err = executeMappingVector(t, item.Op, input)
	}
	if err != nil {
		return errorResult(err), nil
	}
	return map[string]any{"ok": true, "result": jsonValue(t, result)}, nil
}

func errorResult(err error) any {
	if code := correlation.ErrorCode(err); code != "" {
		return map[string]any{"ok": false, "code": code}
	}
	return err
}

func executeMappingVector(t *testing.T, op string, input map[string]any) (any, error) {
	t.Helper()
	switch op {
	case "map_ref":
		record, _ := input["record"].(map[string]any)
		return correlation.MapRef(
			text(input, "product"), text(input, "kind"), text(record, "id"), text(record, "version"),
			boolean(record, "verified"), boolean(input, "trusted"),
		)
	case "map_nomivela_evidence":
		record, _ := input["record"].(map[string]any)
		return correlation.MapNomivelaEvidence(correlation.NomivelaEvidence{
			Source: text(record, "source"), CorrelationID: text(record, "correlationId"),
			ID: text(record, "id"), Version: text(record, "version"),
		})
	case "map_eidovela_context":
		record, _ := input["record"].(map[string]any)
		subject := text(record, "subjectRef")
		if nested, ok := record["subjectRef"].(map[string]any); ok {
			subject = text(nested, "id")
		}
		return correlation.MapEIDOVELAContext(correlation.EIDOVELAContext{
			Issuer: text(record, "issuer"), Namespace: text(record, "namespace"),
			SubjectRef: subject, TenantID: text(record, "tenant_id"), Verified: boolean(record, "verified"),
		}, text(input, "profile"))
	case "map_symbivela_record":
		record, _ := input["record"].(map[string]any)
		return correlation.MapSymbivelaRecord(correlation.SymbivelaRecord{
			Kind: text(record, "kind"), ApprovalID: text(record, "approval_id"),
			DecisionID: text(record, "decision_id"), ID: text(record, "id"), Version: text(record, "version"),
		})
	case "map_rheovela_record":
		record, _ := input["record"].(map[string]any)
		return correlation.MapRheovelaRecord(correlation.RheovelaRecord{
			Kind: text(record, "kind"), ID: text(record, "id"), StreamID: text(record, "stream_id"),
		})
	case "map_aegivela_record":
		record, _ := input["record"].(map[string]any)
		return correlation.MapAegivelaRecord(correlation.AegivelaRecord{
			Kind: text(record, "kind"), ID: text(record, "id"), Version: text(record, "version"),
			TraceID: text(record, "trace_id"),
		})
	case "map_harmovela_envelope":
		record, _ := input["record"].(map[string]any)
		return correlation.MapHarmovelaEnvelope(correlation.HarmovelaRecord{
			ID: text(record, "id"), Source: text(record, "source"),
			CorrelationID: text(record, "correlation_id"), CausationID: text(record, "causation_id"),
		})
	case "map_ontovela_assertion":
		record, _ := input["record"].(map[string]any)
		return correlation.MapOntovelaAssertion(correlation.OntovelaAssertionRecord{
			ID: text(record, "id"), Source: text(record, "source"),
			StateKind: text(record, "stateKind"), BasisStatus: text(record, "basisStatus"),
			SourceVerified: boolean(record, "sourceVerified"), SourceClass: text(record, "sourceClass"),
			EvidenceRef: refFromValue(t, record["evidenceRef"]),
		})
	case "map_ontovela_effect":
		record, _ := input["record"].(map[string]any)
		return correlation.MapOntovelaEffect(correlation.OntovelaEffectRecord{
			EffectID: text(record, "effectId"), AssertionID: text(record, "assertionId"),
			StateKind: text(record, "stateKind"), SourceVerified: boolean(record, "sourceVerified"),
			SourceClass: text(record, "sourceClass"), EvidenceRef: refFromValue(t, record["evidenceRef"]),
			TenantID: text(record, "tenantId"),
		})
	case "map_kelivela_record":
		record, _ := input["record"].(map[string]any)
		ref, err := correlation.MapKelivelaRecord(correlation.KelivelaRecord{
			Kind: text(record, "kind"), ID: text(record, "id"),
		})
		if err != nil {
			return nil, err
		}
		return map[string]any{"ref": ref}, nil
	default:
		return nil, correlation.ErrInvalid
	}
}

func mustJSON(t *testing.T, value any) []byte {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestExecutionCorrelationVectors(t *testing.T) {
	dir := vectorDirectory(t)
	for _, name := range []string{"correlation.json", "propagation.json", "mapping.json"} {
		data, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			t.Fatal(err)
		}
		var fixture vectorFixture
		if err := json.Unmarshal(data, &fixture); err != nil {
			t.Fatal(err)
		}
		if fixture.SpecVersion != correlation.SpecVersion || len(fixture.Cases) == 0 {
			t.Fatalf("%s: invalid fixture metadata", name)
		}
		for _, item := range fixture.Cases {
			item := item
			t.Run(name+"/"+item.ID, func(t *testing.T) {
				actual, err := executeVector(t, item)
				if err != nil {
					t.Fatalf("unexpected non-correlation error: %v", err)
				}
				var expected any
				expectedMap := map[string]any{"ok": item.Expect.OK}
				if item.Expect.OK {
					if err := json.Unmarshal(item.Expect.Result, &expected); err != nil {
						t.Fatal(err)
					}
					expectedMap["result"] = expected
				} else {
					expectedMap["code"] = item.Expect.Code
				}
				if !reflect.DeepEqual(normalize(actual), normalize(expectedMap)) {
					t.Fatalf("expected %#v, got %#v", normalize(expectedMap), normalize(actual))
				}
			})
		}
	}
}
