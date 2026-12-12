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

	"github.com/axisvela/praxo-core/v2/pkg/agent"
	"github.com/axisvela/praxo-core/v2/pkg/model"
	"github.com/axisvela/praxo-core/v2/pkg/policy"
	"github.com/axisvela/praxo-core/v2/pkg/tool"
)

const (
	apiVersion     = "praxo.config/v1"
	maxPortableInt = 2147483647
)

var (
	semverRE      = regexp.MustCompile(`^[0-9]+\.[0-9]+\.[0-9]+$`)
	envNameRE     = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*$`)
	requirementRE = regexp.MustCompile(`^[a-z0-9][a-z0-9.-]*$`)
	extensionIDRE = regexp.MustCompile(`^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$`)
)

// Config is the proposed portable definition shape. It is internal to this
// prototype and is not a public package API.
type Config struct {
	APIVersion      string      `json:"apiVersion"`
	ContractVersion string      `json:"contractVersion"`
	Agent           AgentConfig `json:"agent"`
	Extensions      []Extension `json:"extensions"`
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
	if d := inspectObject(decoder); d != nil {
		return d
	}
	if _, err := decoder.Token(); err != io.EOF {
		return inspectError("parse", "CONFIG_JSON_TRAILING", "trailing data after the JSON object")
	}
	return nil
}

func inspectObject(decoder *json.Decoder) *Diagnostic {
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
		if d := inspectValue(decoder); d != nil {
			return d
		}
	}
	if _, err := decoder.Token(); err != nil {
		return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
	}
	return nil
}

func inspectArray(decoder *json.Decoder) *Diagnostic {
	for decoder.More() {
		if d := inspectValue(decoder); d != nil {
			return d
		}
	}
	if _, err := decoder.Token(); err != nil {
		return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
	}
	return nil
}

func inspectValue(decoder *json.Decoder) *Diagnostic {
	token, err := decoder.Token()
	if err != nil {
		return inspectError("parse", "CONFIG_JSON_INVALID", "configuration is not valid JSON")
	}
	switch value := token.(type) {
	case json.Delim:
		switch value {
		case '{':
			return inspectObject(decoder)
		case '[':
			return inspectArray(decoder)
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

// AssemblyReport records resolved and skipped declarative extensions.
type AssemblyReport struct {
	Extensions        []string `json:"extensions,omitempty"`
	SkippedExtensions []string `json:"skippedExtensions,omitempty"`
}

// Assemble validates a definition and builds a governed agent from trusted
// dependencies. Declared tools are the complete set for this assembly.
func Assemble(data []byte, deps Dependencies) (*agent.Agent, []Diagnostic) {
	created, _, diagnostics := AssembleWithReport(data, staticBinder{deps: deps}, deps.AllowNoPolicy, deps.MaxStepsCeiling)
	return created, diagnostics
}

// AssembleWithReport validates a definition and returns the resolved ext report.
func AssembleWithReport(data []byte, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, AssemblyReport, []Diagnostic) {
	config, diagnostics := Validate(data, hostAllowNoPolicy)
	if len(diagnostics) > 0 {
		return nil, AssemblyReport{}, diagnostics
	}
	return AssembleConfigWithReport(config, binder, maxStepsCeiling)
}

// AssembleWithBinder validates a definition and builds a governed agent using a
// trusted host binder.
func AssembleWithBinder(data []byte, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, []Diagnostic) {
	created, _, diagnostics := AssembleWithReport(data, binder, hostAllowNoPolicy, maxStepsCeiling)
	return created, diagnostics
}

// AssembleConfig builds a governed agent from an already validated definition.
func AssembleConfig(config Config, binder Binder, maxStepsCeiling int) (*agent.Agent, []Diagnostic) {
	created, _, diagnostics := AssembleConfigWithReport(config, binder, maxStepsCeiling)
	return created, diagnostics
}

// AssembleConfigWithReport builds a governed agent and reports extension status.
func AssembleConfigWithReport(config Config, binder Binder, maxStepsCeiling int) (*agent.Agent, AssemblyReport, []Diagnostic) {
	report := AssemblyReport{}
	for _, requirement := range config.Agent.Requirements {
		if !binder.SupportsCapability(requirement) {
			return nil, report, []Diagnostic{diag("semantics", "CONFIG_CAPABILITY_UNSUPPORTED", []string{"agent", "requirements"}, "mandatory capability is not supported by the selected implementation")}
		}
	}
	for _, extension := range config.Extensions {
		if !binder.SupportsExtension(extension.ID) {
			if extension.IsRequired() {
				return nil, report, []Diagnostic{diag("semantics", "CONFIG_EXTENSION_UNSUPPORTED", []string{"extensions"}, "required extension is not supported by the selected implementation")}
			}
			report.SkippedExtensions = append(report.SkippedExtensions, extension.ID)
			continue
		}
		if _, err := binder.Extension(extension.ID, extension.Config); err != nil {
			return nil, report, []Diagnostic{diag("semantics", "CONFIG_EXTENSION_UNRESOLVED", []string{"extensions"}, "extension binding is not supplied by the host")}
		}
		report.Extensions = append(report.Extensions, extension.ID)
	}
	modelInstance, err := binder.Model(config.Agent.Model.Adapter, config.Agent.Model.Model)
	if err != nil {
		return nil, report, []Diagnostic{diag("semantics", "CONFIG_BINDING_UNRESOLVED", []string{"agent", "model"}, "model binding is not supplied by the host")}
	}
	registry := tool.NewRegistry()
	declared := make([]string, 0, len(config.Agent.Tools))
	for _, item := range config.Agent.Tools {
		instance, err := binder.Tool(item.Name, item.Binding)
		if err != nil {
			return nil, report, []Diagnostic{diag("semantics", "CONFIG_BINDING_UNRESOLVED", []string{"agent", "tools"}, "declared tool binding is not supplied by the host")}
		}
		registry.Register(instance)
		declared = append(declared, item.Name)
	}
	var policyInstance policy.Hook
	if configured := config.Agent.Governance.Policy; configured != nil && configured.Mode == "required" {
		resolved, err := binder.Policy(configured.Binding)
		if err != nil {
			return nil, report, []Diagnostic{diag("semantics", "CONFIG_BINDING_UNRESOLVED", []string{"agent", "governance", "policy"}, "policy binding is not supplied by the host")}
		}
		policyInstance = resolved
	}
	scope := &agent.ToolScope{Mode: agent.ToolScopeNone}
	switch config.Agent.Governance.ToolScope.Mode {
	case "named":
		scope = &agent.ToolScope{Mode: agent.ToolScopeNamed, Names: append([]string(nil), config.Agent.Governance.ToolScope.Names...)}
	case "all-registered":
		if len(declared) > 0 {
			scope = &agent.ToolScope{Mode: agent.ToolScopeNamed, Names: append([]string(nil), declared...)}
		}
	}
	options := agent.Options{
		Model:  modelInstance,
		Tools:  registry,
		Policy: policyInstance,
		Scope:  scope,
	}
	if configured := config.Agent.Governance.Policy; configured != nil && configured.Mode == "none" {
		options.AllowNoPolicy = true
	}
	if limit := config.Agent.Limits.MaxSteps; limit != nil {
		if maxStepsCeiling > 0 && *limit > maxStepsCeiling {
			return nil, report, []Diagnostic{diag("semantics", "CONFIG_LIMIT_EXCEEDS_CEILING", []string{"agent", "limits", "maxSteps"}, "maxSteps exceeds the host ceiling")}
		}
		options.MaxSteps = *limit
	}
	created, err := agent.NewGoverned(options)
	if err != nil {
		return nil, report, []Diagnostic{diag("semantics", "CONFIG_ASSEMBLY_FAILED", []string{"agent"}, "governed assembly rejected the resolved configuration")}
	}
	return created, report, nil
}
