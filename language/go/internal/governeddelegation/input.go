package governeddelegation

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"unicode/utf8"
)

var (
	errInput  = errors.New("invalid delegation input")
	errReset  = errors.New("delegation reset denied")
	errParent = errors.New("delegation parent denied")
)

func object(data []byte) (map[string]json.RawMessage, error) {
	if len(data) > 1<<20 || !utf8.Valid(data) {
		return nil, errInput
	}
	d := json.NewDecoder(bytes.NewReader(data))
	token, err := d.Token()
	if err != nil || token != json.Delim('{') {
		return nil, errInput
	}
	fields := map[string]json.RawMessage{}
	for d.More() {
		token, err := d.Token()
		if err != nil {
			return nil, errInput
		}
		key, ok := token.(string)
		if !ok || fields[key] != nil {
			return nil, errInput
		}
		var value json.RawMessage
		if err := d.Decode(&value); err != nil || bytes.Equal(bytes.TrimSpace(value), []byte("null")) {
			return nil, errInput
		}
		fields[key] = value
	}
	if token, err := d.Token(); err != nil || token != json.Delim('}') {
		return nil, errInput
	}
	if _, err := d.Token(); err != io.EOF {
		return nil, errInput
	}
	return fields, nil
}

func ParseLimits(data []byte) (Limits, error) {
	fields, err := object(data)
	if err != nil || len(fields) != 4 {
		return Limits{}, errInput
	}
	out := Limits{}
	for name, destination := range map[string]*int{
		"childRuns": &out.ChildRuns, "modelCalls": &out.ModelCalls,
		"toolCalls": &out.ToolCalls, "maxDepth": &out.MaxDepth,
	} {
		var value int64
		raw, ok := fields[name]
		if !ok || json.Unmarshal(raw, &value) != nil || value < 0 || value > 2147483647 {
			return Limits{}, errInput
		}
		*destination = int(value)
	}
	return out, nil
}

func parseLaunch(data []byte) (string, []string, error) {
	fields, err := object(data)
	if err != nil {
		return "", nil, err
	}
	for _, name := range []string{"depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry"} {
		if _, exists := fields[name]; exists {
			return "", nil, errReset
		}
	}
	if len(fields) != 2 || fields["prompt"] == nil || fields["tools"] == nil {
		return "", nil, errInput
	}
	var prompt string
	var scope []string
	if json.Unmarshal(fields["prompt"], &prompt) != nil || json.Unmarshal(fields["tools"], &scope) != nil {
		return "", nil, errInput
	}
	return prompt, scope, nil
}
