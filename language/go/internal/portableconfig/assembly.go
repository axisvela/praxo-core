package portableconfig

import (
	"fmt"
	"reflect"
	"sync"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

const supportedContract = "0.3.0"

type AssemblyReport struct {
	Extensions        []string `json:"extensions,omitempty"`
	SkippedExtensions []string `json:"skippedExtensions,omitempty"`
	MCPServers        []string `json:"mcpServers,omitempty"`
	SkippedMCPServers []string `json:"skippedMcpServers,omitempty"`
	// Release cleans up resources installed by this assembly. It is nil when no
	// extension was activated or the host has no cleaner. Callers must invoke it
	// once after in-flight runs using this assembly have finished.
	Release func() `json:"-"`
}

func Assemble(data []byte, deps Dependencies) (*agent.Agent, []Diagnostic) {
	created, _, diagnostics := AssembleWithReport(data, staticBinder{deps: deps}, deps.AllowNoPolicy, deps.MaxStepsCeiling)
	return created, diagnostics
}

func AssembleWithReport(data []byte, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, AssemblyReport, []Diagnostic) {
	config, diagnostics := Validate(data, hostAllowNoPolicy)
	if len(diagnostics) > 0 {
		return nil, AssemblyReport{}, diagnostics
	}
	return AssembleConfigWithReport(config, binder, hostAllowNoPolicy, maxStepsCeiling)
}

func AssembleWithBinder(data []byte, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, []Diagnostic) {
	created, report, diagnostics := AssembleWithReport(data, binder, hostAllowNoPolicy, maxStepsCeiling)
	if report.Release != nil {
		report.Release()
		return nil, []Diagnostic{diag("binding", "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", []string{"extensions"}, "extension cleanup requires the assembly report API")}
	}
	return created, diagnostics
}

func AssembleConfig(config Config, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, []Diagnostic) {
	created, report, diagnostics := AssembleConfigWithReport(config, binder, hostAllowNoPolicy, maxStepsCeiling)
	if report.Release != nil {
		report.Release()
		return nil, []Diagnostic{diag("binding", "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", []string{"extensions"}, "extension cleanup requires the assembly report API")}
	}
	return created, diagnostics
}

func AssembleConfigWithReport(config Config, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, AssemblyReport, []Diagnostic) {
	report := AssemblyReport{}
	if diagnostics := append(schemaDiagnostics(config), semanticDiagnostics(config, hostAllowNoPolicy)...); len(diagnostics) > 0 {
		return nil, report, diagnostics
	}
	if config.ContractVersion != supportedContract {
		return nil, report, []Diagnostic{diag("semantics", "CONFIG_CONTRACT_UNSUPPORTED", []string{"contractVersion"}, "execution contract is not supported by this implementation")}
	}
	if len(config.MCPServers) > 0 {
		serverBinder, _ := binder.(MCPServerBinder)
		for index, server := range config.MCPServers {
			if serverBinder == nil {
				if server.IsRequired() {
					return nil, report, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", []string{"mcpServers", fmt.Sprint(index)}, "MCP server binding is not supplied by the host")}
				}
				report.SkippedMCPServers = append(report.SkippedMCPServers, server.ID)
				continue
			}
			instance, err := serverBinder.MCPServer(server.ID, server.Binding)
			if err != nil || instance.ID != server.ID || instance.Binding != server.Binding {
				if !server.IsRequired() {
					report.SkippedMCPServers = append(report.SkippedMCPServers, server.ID)
					continue
				}
				return nil, report, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", []string{"mcpServers", fmt.Sprint(index)}, "MCP server binding is not supplied by the host")}
			}
			missingCapability := ""
			for _, capability := range server.Capabilities {
				found := false
				for _, supplied := range instance.Capabilities {
					if supplied == capability {
						found = true
						break
					}
				}
				if !found {
					missingCapability = capability
					break
				}
			}
			if missingCapability != "" {
				if !server.IsRequired() {
					report.SkippedMCPServers = append(report.SkippedMCPServers, server.ID)
					continue
				}
				return nil, report, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", []string{"mcpServers", fmt.Sprint(index), "capabilities"}, "MCP server capability is not supplied by the host")}
			}
			report.MCPServers = append(report.MCPServers, server.ID)
		}
	}
	limit := 8
	if config.Agent.Limits.MaxSteps != nil {
		limit = *config.Agent.Limits.MaxSteps
	}
	if maxStepsCeiling < 0 || maxStepsCeiling > maxPortableInt {
		return nil, report, []Diagnostic{diag("semantics", "CONFIG_HOST_LIMIT_INVALID", []string{"agent", "limits", "maxSteps"}, "host ceiling is outside the supported range")}
	}
	if maxStepsCeiling > 0 && limit > maxStepsCeiling {
		return nil, report, []Diagnostic{diag("semantics", "CONFIG_LIMIT_EXCEEDS_CEILING", []string{"agent", "limits", "maxSteps"}, "maxSteps exceeds the host ceiling")}
	}
	if nilBinding(binder) {
		return nil, report, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", nil, "host bindings are required")}
	}
	for _, requirement := range config.Agent.Requirements {
		if !binder.SupportsCapability(requirement) {
			return nil, report, []Diagnostic{diag("semantics", "CONFIG_CAPABILITY_UNSUPPORTED", []string{"agent", "requirements"}, "mandatory capability is not supported by the selected implementation")}
		}
	}
	installer, installable := binder.(ExtensionInstaller)
	resolvedExtensions := make([]Extension, 0, len(config.Extensions))
	plans := make([]ExtensionPlan, 0, len(config.Extensions))
	for _, extension := range config.Extensions {
		if !binder.SupportsExtension(extension.ID) {
			if extension.IsRequired() {
				return nil, report, []Diagnostic{diag("semantics", "CONFIG_EXTENSION_UNSUPPORTED", []string{"extensions"}, "required extension is not supported by the selected implementation")}
			}
			report.SkippedExtensions = append(report.SkippedExtensions, extension.ID)
			continue
		}
		if installable {
			plan, err := installer.Plan(extension.ID, extension.Config)
			if err != nil {
				if extension.IsRequired() {
					return nil, report, []Diagnostic{diag("semantics", "CONFIG_EXTENSION_UNSUPPORTED", []string{"extensions"}, "required extension is not supported by the selected implementation")}
				}
				report.SkippedExtensions = append(report.SkippedExtensions, extension.ID)
				continue
			}
			if plan.ID != extension.ID {
				return nil, report, []Diagnostic{diag("binding", "CONFIG_EXTENSION_UNRESOLVED", []string{"extensions"}, "extension plan does not match the declared identifier")}
			}
			if verifier, ok := binder.(ExtensionVerifier); ok {
				if err := verifier.Verify(plan); err != nil {
					return nil, report, []Diagnostic{diag("binding", "CONFIG_EXTENSION_UNRESOLVED", []string{"extensions"}, "extension digest or provenance verification failed")}
				}
			}
			plans = append(plans, plan)
		}
		resolvedExtensions = append(resolvedExtensions, extension)
	}
	hints := ModelHints{
		BaseURL:   config.Agent.Model.BaseURL,
		TimeoutMS: 0,
	}
	if config.Agent.Model.TimeoutMS != nil {
		hints.TimeoutMS = *config.Agent.Model.TimeoutMS
	}
	if config.Agent.Model.Credentials != nil {
		hints.CredentialEnv = config.Agent.Model.Credentials.APIKeyEnv
	}
	var modelInstance model.Model
	var err error
	if hinted, ok := binder.(ModelBinderWithHints); ok {
		modelInstance, err = hinted.ModelWithHints(config.Agent.Model.Adapter, config.Agent.Model.Model, hints)
	} else {
		modelInstance, err = binder.Model(config.Agent.Model.Adapter, config.Agent.Model.Model)
	}
	if err != nil || nilBinding(modelInstance) {
		return nil, report, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", []string{"agent", "model"}, "model binding is not supplied by the host")}
	}
	registry := tool.NewRegistry()
	declared := make([]string, 0, len(config.Agent.Tools))
	for _, item := range config.Agent.Tools {
		instance, err := binder.Tool(item.Name, item.Binding)
		if err != nil || nilBinding(instance) || instance.Name() != item.Name {
			return nil, report, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", []string{"agent", "tools"}, "declared tool binding is not supplied by the host")}
		}
		registry.Register(instance)
		declared = append(declared, item.Name)
	}
	var policyInstance policy.Hook
	if configured := config.Agent.Governance.Policy; configured.Mode == "required" {
		resolved, err := binder.Policy(configured.Binding)
		if err != nil || nilBinding(resolved) {
			return nil, report, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", []string{"agent", "governance", "policy"}, "policy binding is not supplied by the host")}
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
	created, err := agent.NewGoverned(agent.Options{
		Model: modelInstance, Tools: registry, Policy: policyInstance, Scope: scope,
		MaxSteps: limit, AllowNoPolicy: config.Agent.Governance.Policy.Mode == "none",
	})
	if err != nil {
		return nil, report, []Diagnostic{diag("binding", "CONFIG_ASSEMBLY_FAILED", []string{"agent"}, "governed assembly rejected the resolved configuration")}
	}
	installedValues := make([]any, 0, len(resolvedExtensions))
	for index, extension := range resolvedExtensions {
		if installable {
			installed, err := installer.Install(plans[index])
			if err != nil {
				cleanupExtensions(binder, installedValues)
				return nil, report, []Diagnostic{diag("binding", "CONFIG_EXTENSION_UNRESOLVED", []string{"extensions"}, "extension installation is not supplied by the host")}
			}
			if err := installer.Activate(installed); err != nil {
				cleanupExtensions(binder, append(installedValues, installed))
				return nil, report, []Diagnostic{diag("binding", "CONFIG_EXTENSION_UNRESOLVED", []string{"extensions"}, "extension activation is not supplied by the host")}
			}
			installedValues = append(installedValues, installed)
		} else if _, err := binder.Extension(extension.ID, extension.Config); err != nil {
			cleanupExtensions(binder, installedValues)
			return nil, report, []Diagnostic{diag("binding", "CONFIG_EXTENSION_UNRESOLVED", []string{"extensions"}, "extension binding is not supplied by the host")}
		}
		report.Extensions = append(report.Extensions, extension.ID)
	}
	if len(installedValues) > 0 {
		if cleaner, ok := binder.(ExtensionCleaner); ok {
			values := append([]any(nil), installedValues...)
			var once sync.Once
			report.Release = func() {
				once.Do(func() {
					for index := len(values) - 1; index >= 0; index-- {
						_ = cleaner.Cleanup(values[index])
					}
				})
			}
		}
	}
	return created, report, nil
}

func cleanupExtensions(binder Binder, installed []any) {
	cleaner, ok := binder.(ExtensionCleaner)
	if !ok {
		return
	}
	for index := len(installed) - 1; index >= 0; index-- {
		_ = cleaner.Cleanup(installed[index])
	}
}

func nilBinding(value any) bool {
	if value == nil {
		return true
	}
	v := reflect.ValueOf(value)
	switch v.Kind() {
	case reflect.Chan, reflect.Func, reflect.Interface, reflect.Map, reflect.Pointer, reflect.Slice:
		return v.IsNil()
	}
	return false
}
