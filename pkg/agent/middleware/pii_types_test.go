package middleware

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestRedactValuePreservesTypes(t *testing.T) {
	redactor := NewPIIRedactor(DefaultPIIRules()...)

	raw := json.RawMessage(`{"email":"jane@example.com","count":2}`)
	got := redactValue(redactor, raw)
	rawOut, ok := got.(json.RawMessage)
	if !ok {
		t.Fatalf("json.RawMessage became %T", got)
	}
	var decoded map[string]any
	if err := json.Unmarshal(rawOut, &decoded); err != nil {
		t.Fatalf("redacted raw JSON is invalid: %v", err)
	}
	if decoded["email"] == "jane@example.com" || !strings.Contains(decoded["email"].(string), "REDACTED") {
		t.Fatalf("email = %v", decoded["email"])
	}
	if decoded["count"] != float64(2) {
		t.Fatalf("count = %v", decoded["count"])
	}
	marshaled, err := json.Marshal(got)
	if err != nil {
		t.Fatal(err)
	}
	if len(marshaled) == 0 || marshaled[0] != '{' {
		t.Fatalf("re-encoded raw JSON was double-encoded: %s", marshaled)
	}

	bytesOut, ok := redactValue(redactor, []byte("reach jane@example.com")).([]byte)
	if !ok {
		t.Fatal("[]byte type was not preserved")
	}
	if strings.Contains(string(bytesOut), "jane@example.com") || !strings.Contains(string(bytesOut), "REDACTED") {
		t.Fatalf("bytes = %q", bytesOut)
	}
}

func TestRedactRawJSONPreservesNumbers(t *testing.T) {
	redactor := NewPIIRedactor(NewPIIRule("secret", "private", "hidden"))
	raw := json.RawMessage(`{"id":9007199254740993,"decimal":0.1234567890123456789,"exponent":1e10000,"text":"private"}`)
	got := redactValue(redactor, raw).(json.RawMessage)
	for _, want := range []string{"9007199254740993", "0.1234567890123456789", "1e10000", `"text":"hidden"`} {
		if !strings.Contains(string(got), want) {
			t.Fatalf("redaction changed numeric precision or missed text: %s", got)
		}
	}
}
