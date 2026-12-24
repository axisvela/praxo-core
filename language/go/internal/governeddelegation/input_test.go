package governeddelegation

import (
	"errors"
	"strings"
	"testing"
)

func TestSerializedLimitsAreExplicitPortableIntegers(t *testing.T) {
	valid := `{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3}`
	got, err := ParseLimits([]byte(valid))
	if err != nil || got != (Limits{ModelCalls: 1, ToolCalls: 2, MaxDepth: 3}) {
		t.Fatalf("limits=%+v error=%v", got, err)
	}
	for _, field := range []string{"childRuns", "modelCalls", "toolCalls", "maxDepth"} {
		for _, invalid := range []string{"true", "false", "-1", "1.5", "1.0", "1e0", "2147483648", "999999999999999999999999", "null", `"1"`, "[]", "{}"} {
			t.Run(field+"/"+invalid, func(t *testing.T) {
				fields := map[string]string{"childRuns": "0", "modelCalls": "1", "toolCalls": "2", "maxDepth": "3"}
				fields[field] = invalid
				raw := `{"childRuns":` + fields["childRuns"] + `,"modelCalls":` + fields["modelCalls"] + `,"toolCalls":` + fields["toolCalls"] + `,"maxDepth":` + fields["maxDepth"] + `}`
				if _, err := ParseLimits([]byte(raw)); !errors.Is(err, errInput) {
					t.Fatalf("accepted %s: %v", raw, err)
				}
			})
		}
	}
	for _, raw := range []string{
		`{}`, `null`, `[]`, `true`, valid + ` {}`,
		`{"childRuns":0,"modelCalls":1,"toolCalls":2}`,
		`{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}`,
		`{"childRuns":0,"modelCalls":1,"toolCalls":2,"depth":3}`,
		`{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3,"extra":0}`,
		strings.Repeat(" ", 1<<20) + valid,
		string([]byte{0xff}) + valid,
	} {
		if _, err := ParseLimits([]byte(raw)); !errors.Is(err, errInput) {
			t.Fatalf("accepted invalid envelope: %v", err)
		}
	}
	ceiling, err := ParseLimits([]byte(`{"childRuns":2147483647,"modelCalls":2147483647,"toolCalls":2147483647,"maxDepth":2147483647}`))
	if err != nil || ceiling.MaxDepth != 2147483647 {
		t.Fatalf("portable ceiling rejected: %+v %v", ceiling, err)
	}
}

func TestLaunchRejectsControlResetsAndUnknownFields(t *testing.T) {
	for _, key := range []string{"depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry"} {
		raw := `{"prompt":"read","tools":[],"` + key + `":{}}`
		if _, _, err := parseLaunch([]byte(raw)); !errors.Is(err, errReset) {
			t.Fatalf("%s reset: %v", key, err)
		}
	}
	for _, raw := range []string{
		`{"prompt":"read","tools":[],"other":true}`,
		`{"prompt":"read","tools":[],"tools":["read"]}`,
		`{"prompt":"read"}`, `{"tools":[]}`,
		`{"prompt":null,"tools":[]}`, `{"prompt":"read","tools":null}`,
		`{"prompt":"read","tools":{}}`, `{"prompt":2,"tools":[]}`,
	} {
		if _, _, err := parseLaunch([]byte(raw)); !errors.Is(err, errInput) {
			t.Fatalf("accepted invalid launch %s: %v", raw, err)
		}
	}
	prompt, scope, err := parseLaunch([]byte(`{"prompt":"read","tools":[]}`))
	if err != nil || prompt != "read" || scope == nil || len(scope) != 0 {
		t.Fatalf("empty scope: %q %v %v", prompt, scope, err)
	}
}
