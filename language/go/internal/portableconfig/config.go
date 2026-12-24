package portableconfig

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"regexp"
	"sort"
	"strings"
	"unicode/utf8"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

const (
	apiVersion     = "praxo.config/v1"
	maxPortableInt = 2147483647
	maxInputBytes  = 1 << 20
	maxDepth       = 64
)

var (
	semverRE      = regexp.MustCompile(`^[0-9]+\.[0-9]+\.[0-9]+$`)
	envNameRE     = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*$`)
	requirementRE = regexp.MustCompile(`^[a-z0-9][a-z0-9.-]*$`)
	extensionIDRE = regexp.MustCompile(`^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$`)
	mcpIDRE       = regexp.MustCompile(`^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$`)
)

// Config is the proposed portable definition shape. It is internal to this
// prototype and is not a public package API.
type Config struct {
	APIVersion      string      `json:"apiVersion"`
	ContractVersion string      `json:"contractVersion"`
	Agent           AgentConfig `json:"agent"`
	Extensions      []Extension `json:"extensions"`
	MCPServers      []MCPServer `json:"mcpServers"`
}

type MCPServer struct {
	ID           string   `json:"id"`
	Transport    string   `json:"transport"`
	Required     *bool    `json:"required"`
	Capabilities []string `json:"capabilities"`
	Binding      string   `json:"binding"`
}

func (m MCPServer) IsRequired() bool {
	return m.Required == nil || *m.Required
}

type Extension struct {
	ID       string          `json:"id"`
	Required *bool           `json:"required"`
	Config   json.RawMessage `json:"config"`
}

func (e Extension) IsRequired() bool {
	return e.Required == nil || *e.Required
}

type AgentConfig struct {
	Model        ModelConfig   `json:"model"`
	Governance   Governance    `json:"governance"`
	Tools        []ToolBinding `json:"tools"`
	Limits       Limits        `json:"limits"`
	Requirements []string      `json:"requirements"`
}

type ModelConfig struct {
	Adapter     string       `json:"adapter"`
	Model       string       `json:"model"`
	BaseURL     string       `json:"baseUrl"`
	Credentials *Credentials `json:"credentials"`
	TimeoutMS   *int64       `json:"timeoutMs"`
}

type Credentials struct {
	APIKeyEnv string `json:"apiKeyEnv"`
}

type Governance struct {
	Policy    *Policy   `json:"policy"`
	ToolScope ToolScope `json:"toolScope"`
}

type Policy struct {
	Mode    string `json:"mode"`
	Binding string `json:"binding"`
}

type ToolScope struct {
	Mode  string   `json:"mode"`
	Names []string `json:"names"`
}

type ToolBinding struct {
	Name    string `json:"name"`
	Binding string `json:"binding"`
}

type Limits struct {
	MaxSteps *int `json:"maxSteps"`
}

// Diagnostic is one deterministic validation result.
type Diagnostic struct {
	Stage   string   `json:"stage"`
	Code    string   `json:"code"`
	Path    []string `json:"path"`
	Message string   `json:"message"`
}

// Dependencies are trusted host bindings. They are never derived from config.
type Dependencies struct {
	Model           model.Model
	Tools           *tool.Registry
	Policy          policy.Hook
	AllowNoPolicy   bool
	MaxStepsCeiling int
	Capabilities    []string
}

func diag(stage, code string, path []string, message string) Diagnostic {
	if path == nil {
		path = []string{}
	}
	return Diagnostic{Stage: stage, Code: code, Path: path, Message: message}
}

func bindingSafe(value string) bool {
	return value != "" && !strings.HasPrefix(value, ".") &&
		!strings.ContainsAny(value, "/\\ \t\n") && !strings.Contains(value, "://")
}

func decode(data []byte) (Config, *Diagnostic) {
	if d := inspect(data); d != nil {
		return Config{}, d
	}
	var config Config
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&config); err != nil {
		d := diag("schema", "CONFIG_SCHEMA_INVALID", nil, "configuration does not match the supported shape")
		return Config{}, &d
	}
	return config, nil
}

func inspectError(stage, code, message string) *Diagnostic {
	d := diag(stage, code, nil, message)
	return &d
}

func inspect(data []byte) *Diagnostic {
	if len(data) > maxInputBytes {
		return inspectError("parse", "CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")
	}
	if !utf8.Valid(data) {
		return inspectError("parse", "CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8")
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.UseNumber()
	token, err := decoder.Token()
	if err != nil {
		return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
	}
	if delim, ok := token.(json.Delim); !ok || delim != '{' {
		return inspectError("parse", "CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object")
	}
	if d := inspectObject(decoder, 1); d != nil {
		return d
	}
	if _, err := decoder.Token(); err != io.EOF {
		return inspectError("parse", "CONFIG_JSON_TRAILING", "trailing data after the JSON object")
	}
	return nil
}

func inspectObject(decoder *json.Decoder, depth int) *Diagnostic {
	seen := map[string]struct{}{}
	for decoder.More() {
		token, err := decoder.Token()
		if err != nil {
			return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
		}
		key, ok := token.(string)
		if !ok {
			return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
		}
		if _, duplicate := seen[key]; duplicate {
			return inspectError("parse", "CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key")
		}
		seen[key] = struct{}{}
		if d := inspectValue(decoder, depth); d != nil {
			return d
		}
	}
	if _, err := decoder.Token(); err != nil {
		return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
	}
	return nil
}

func inspectArray(decoder *json.Decoder, depth int) *Diagnostic {
	for decoder.More() {
		if d := inspectValue(decoder, depth); d != nil {
			return d
		}
	}
	if _, err := decoder.Token(); err != nil {
		return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
	}
	return nil
}

func inspectValue(decoder *json.Decoder, depth int) *Diagnostic {
	token, err := decoder.Token()
	if err != nil {
		return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
	}
	switch value := token.(type) {
	case json.Delim:
		if depth >= maxDepth {
			return inspectError("parse", "CONFIG_JSON_TOO_DEEP", "configuration exceeds the nesting limit")
		}
		switch value {
		case '{':
			return inspectObject(decoder, depth+1)
		case '[':
			return inspectArray(decoder, depth+1)
		}
	case nil:
		return inspectError("schema", "CONFIG_SCHEMA_INVALID", "null is not a supported value")
	}
	return nil
}

func schemaDiagnostics(config Config) []Diagnostic {
	var out []Diagnostic
	add := func(path []string, message string) {
		out = append(out, diag("schema", "CONFIG_SCHEMA_INVALID", path, message))
	}
	if config.APIVersion != apiVersion {
		add([]string{"apiVersion"}, "unsupported apiVersion")
	}
	if !semverRE.MatchString(config.ContractVersion) {
		add([]string{"contractVersion"}, "contractVersion must be a semantic version")
	}
	if config.Agent.Model.Adapter == "" {
		add([]string{"agent", "model", "adapter"}, "adapter is required")
	}
	if config.Agent.Model.Model == "" {
		add([]string{"agent", "model", "model"}, "model is required")
	}
	if base := config.Agent.Model.BaseURL; base != "" &&
		!strings.HasPrefix(base, "http://") && !strings.HasPrefix(base, "https://") {
		add([]string{"agent", "model", "baseUrl"}, "baseUrl must be an HTTP(S) URL")
	}
	if creds := config.Agent.Model.Credentials; creds != nil && !envNameRE.MatchString(creds.APIKeyEnv) {
		add([]string{"agent", "model", "credentials", "apiKeyEnv"}, "apiKeyEnv must be an environment variable name")
	}
	if timeout := config.Agent.Model.TimeoutMS; timeout != nil &&
		(*timeout < 1 || *timeout > maxPortableInt) {
		add([]string{"agent", "model", "timeoutMs"}, "timeoutMs is outside the portable range")
	}
	if policy := config.Agent.Governance.Policy; policy != nil {
		switch policy.Mode {
		case "required":
			if policy.Binding == "" {
				add([]string{"agent", "governance", "policy", "binding"}, "required policy needs a binding")
			}
		case "none":
			if policy.Binding != "" {
				add([]string{"agent", "governance", "policy", "binding"}, "no-policy mode must not set a binding")
			}
		default:
			add([]string{"agent", "governance", "policy", "mode"}, "unsupported policy mode")
		}
	}
	scope := config.Agent.Governance.ToolScope
	switch scope.Mode {
	case "none", "all-registered":
		if len(scope.Names) != 0 {
			add([]string{"agent", "governance", "toolScope", "names"}, "names are not valid for this scope mode")
		}
	case "named":
		if len(scope.Names) == 0 {
			add([]string{"agent", "governance", "toolScope", "names"}, "named scope needs at least one name")
		}
	default:
		add([]string{"agent", "governance", "toolScope", "mode"}, "unsupported tool scope mode")
	}
	for index, item := range config.Agent.Tools {
		if item.Name == "" {
			add([]string{"agent", "tools", fmt.Sprint(index), "name"}, "tool name is required")
		}
		if item.Binding == "" {
			add([]string{"agent", "tools", fmt.Sprint(index), "binding"}, "tool binding is required")
		}
	}
	if limit := config.Agent.Limits.MaxSteps; limit != nil &&
		(*limit < 1 || *limit > maxPortableInt) {
		add([]string{"agent", "limits", "maxSteps"}, "maxSteps is outside the portable range")
	}
	seen := map[string]struct{}{}
	for index, requirement := range config.Agent.Requirements {
		if !requirementRE.MatchString(requirement) {
			add([]string{"agent", "requirements", fmt.Sprint(index)}, "invalid capability identifier")
		}
		if _, ok := seen[requirement]; ok {
			add([]string{"agent", "requirements", fmt.Sprint(index)}, "duplicate capability identifier")
		}
		seen[requirement] = struct{}{}
	}
	for index, extension := range config.Extensions {
		path := []string{"extensions", fmt.Sprint(index), "id"}
		if !extensionIDRE.MatchString(extension.ID) {
			add(path, "extension id must be a versioned stable identifier")
		}
		if len(extension.Config) > 0 {
			var object map[string]json.RawMessage
			if err := json.Unmarshal(extension.Config, &object); err != nil {
				add([]string{"extensions", fmt.Sprint(index), "config"},
					"extension config must be a JSON object")
			}
		}
	}
	for index, server := range config.MCPServers {
		prefix := []string{"mcpServers", fmt.Sprint(index)}
		if !mcpIDRE.MatchString(server.ID) {
			add(append(append([]string(nil), prefix...), "id"), "MCP server id must be a versioned stable identifier")
		}
		if server.Transport != "host-bound" {
			add(append(append([]string(nil), prefix...), "transport"), "only host-bound MCP transport is supported")
		}
		if server.Binding == "" {
			add(append(append([]string(nil), prefix...), "binding"), "MCP server binding is required")
		}
		caps := map[string]struct{}{}
		for capIndex, capability := range server.Capabilities {
			switch capability {
			case "tools.list", "tools.call", "tools.read":
			default:
				add(append(append([]string(nil), prefix...), "capabilities", fmt.Sprint(capIndex)), "unsupported MCP capability")
			}
			if _, duplicate := caps[capability]; duplicate {
				add(append(append([]string(nil), prefix...), "capabilities", fmt.Sprint(capIndex)), "duplicate MCP capability")
			}
			caps[capability] = struct{}{}
		}
	}
	return out
}

func semanticDiagnostics(config Config, hostAllowNoPolicy bool) []Diagnostic {
	var out []Diagnostic
	add := func(code string, path []string, message string) {
		out = append(out, diag("semantics", code, path, message))
	}
	if policy := config.Agent.Governance.Policy; policy != nil {
		if policy.Mode == "none" && !hostAllowNoPolicy {
			add("CONFIG_POLICY_NOT_PERMITTED", []string{"agent", "governance", "policy", "mode"}, "no-policy mode requires a trusted host opt-in")
		}
		if policy.Binding != "" && !bindingSafe(policy.Binding) {
			add("CONFIG_BINDING_INVALID", []string{"agent", "governance", "policy", "binding"}, "binding must be a stable identifier, not a URL or path")
		}
	}
	declared := map[string]struct{}{}
	duplicates := map[string]struct{}{}
	for index, item := range config.Agent.Tools {
		if _, ok := declared[item.Name]; ok && item.Name != "" {
			duplicates[item.Name] = struct{}{}
		}
		declared[item.Name] = struct{}{}
		if item.Binding != "" && !bindingSafe(item.Binding) {
			add("CONFIG_BINDING_INVALID", []string{"agent", "tools", fmt.Sprint(index), "binding"}, "binding must be a stable identifier, not a URL or path")
		}
	}
	var dupes []string
	for name := range duplicates {
		dupes = append(dupes, name)
	}
	sort.Strings(dupes)
	for range dupes {
		add("CONFIG_DUPLICATE_TOOL", []string{"agent", "tools"}, "duplicate tool name")
	}
	if config.Agent.Governance.ToolScope.Mode == "named" {
		for index, name := range config.Agent.Governance.ToolScope.Names {
			if _, ok := declared[name]; !ok {
				add("CONFIG_SCOPE_UNKNOWN_TOOL", []string{"agent", "governance", "toolScope", "names", fmt.Sprint(index)}, "named scope references an undeclared tool")
			}
		}
	}
	if config.Agent.Governance.Policy == nil {
		add("CONFIG_POLICY_REQUIRED", []string{"agent", "governance", "policy"}, "policy must be explicitly configured or explicitly opted out")
	}
	declaredExtensions := map[string]struct{}{}
	for _, extension := range config.Extensions {
		if _, ok := declaredExtensions[extension.ID]; ok {
			add("CONFIG_DUPLICATE_EXTENSION", []string{"extensions"}, "duplicate extension id")
		}
		declaredExtensions[extension.ID] = struct{}{}
	}
	declaredServers := map[string]struct{}{}
	for index, server := range config.MCPServers {
		if _, ok := declaredServers[server.ID]; ok && server.ID != "" {
			add("CONFIG_DUPLICATE_MCP_SERVER", []string{"mcpServers"}, "duplicate MCP server id")
		}
		declaredServers[server.ID] = struct{}{}
		if server.Binding != "" && !bindingSafe(server.Binding) {
			add("CONFIG_BINDING_INVALID", []string{"mcpServers", fmt.Sprint(index), "binding"}, "binding must be a stable identifier, not a URL or path")
		}
	}
	return out
}

// Validate decodes and validates one definition without performing any request,
// tool call, process start, or network access.
func Validate(data []byte, hostAllowNoPolicy bool) (Config, []Diagnostic) {
	config, decodeErr := decode(data)
	if decodeErr != nil {
		return Config{}, []Diagnostic{*decodeErr}
	}
	out := append(schemaDiagnostics(config), semanticDiagnostics(config, hostAllowNoPolicy)...)
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Stage != out[j].Stage {
			return out[i].Stage < out[j].Stage
		}
		return strings.Join(out[i].Path, ".") < strings.Join(out[j].Path, ".")
	})
	return config, out
}
