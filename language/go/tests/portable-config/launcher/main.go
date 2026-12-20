package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"sort"
	"time"

	"github.com/axisvela/praxo-core-go/v2/adapters/openaicompat"
	"github.com/axisvela/praxo-core-go/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

var implementationContracts = map[string]string{
	"go":     "0.3.0",
	"python": "0.3.0",
}

var supportedCapabilities = map[string]struct{}{
	"final-tool-reauthorization": {},
}

type checkReport struct {
	File              string                      `json:"file"`
	Implementation    string                      `json:"implementation"`
	ContractVersion   string                      `json:"contractVersion"`
	Supported         bool                        `json:"supported"`
	Capabilities      []string                    `json:"capabilities"`
	BindingResolution string                      `json:"bindingResolution"`
	Diagnostics       []portableconfig.Diagnostic `json:"diagnostics"`
	Reason            string                      `json:"reason,omitempty"`
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return 2
	}
	switch args[0] {
	case "validate":
		return runValidate(args[1:], stdout, stderr)
	case "check":
		return runCheck(args[1:], stdout, stderr)
	case "run":
		return runRun(args[1:], stdout, stderr)
	default:
		usage(stderr)
		return 2
	}
}

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: praxo-config-prototype validate --file FILE [--json] [--allow-no-policy]")
	fmt.Fprintln(w, "       praxo-config-prototype check --file FILE --implementation go|python [--json] [--allow-no-policy]")
	fmt.Fprintln(w, "       praxo-config-prototype run --file FILE [--json] [--allow-no-policy]")
}

func runValidate(args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("validate", flag.ContinueOnError)
	flags.SetOutput(stderr)
	file := flags.String("file", "", "configuration file")
	jsonOut := flags.Bool("json", false, "JSON output")
	allowNoPolicy := flags.Bool("allow-no-policy", false, "trusted host permits no-policy mode")
	if err := flags.Parse(args); err != nil {
		return 2
	}
	if *file == "" {
		usage(stderr)
		return 2
	}
	data, err := os.ReadFile(*file)
	if err != nil {
		fmt.Fprintf(stderr, "read config: %v\n", err)
		return 2
	}
	_, diagnostics := portableconfig.Validate(data, *allowNoPolicy)
	if *jsonOut {
		_ = json.NewEncoder(stdout).Encode(map[string]any{
			"valid":       len(diagnostics) == 0,
			"diagnostics": diagnostics,
		})
	} else if len(diagnostics) == 0 {
		fmt.Fprintln(stdout, "valid")
	} else {
		for _, item := range diagnostics {
			fmt.Fprintf(stdout, "%s %s %v: %s\n", item.Stage, item.Code, item.Path, item.Message)
		}
	}
	if len(diagnostics) > 0 {
		return 1
	}
	return 0
}

type referenceModel struct {
	steps  int
	target string
}

func (m *referenceModel) Generate(context.Context, model.Request) (model.Response, error) {
	m.steps++
	if m.steps == 1 && m.target != "" {
		return model.Response{Message: model.Message{
			Role:      model.RoleAssistant,
			ToolCalls: []model.ToolCall{{ID: "c1", Name: m.target, Arguments: map[string]any{}}},
		}}, nil
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

type referenceTool struct {
	name        string
	invocations *[]string
}

func (t *referenceTool) Name() string        { return t.name }
func (t *referenceTool) Description() string { return t.name }
func (t *referenceTool) Invoke(context.Context, map[string]any) (any, error) {
	*t.invocations = append(*t.invocations, t.name)
	return map[string]any{"ok": true}, nil
}

type allowPolicy struct{}

func (allowPolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: true}, nil
}

type denyToolPolicy struct{}

func (denyToolPolicy) Authorize(_ context.Context, action policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: action.Kind != "tool.invoke"}, nil
}

func buildModelFactory(cfg portableconfig.ModelConfig, target string) portableconfig.ModelFactory {
	return func(adapter, _ string) (model.Model, error) {
		switch adapter {
		case "reference":
			return &referenceModel{target: target}, nil
		case "openai-compatible":
			if cfg.BaseURL == "" {
				return nil, fmt.Errorf("baseUrl is required for openai-compatible")
			}
			apiKey := ""
			if cfg.Credentials != nil && cfg.Credentials.APIKeyEnv != "" {
				apiKey = os.Getenv(cfg.Credentials.APIKeyEnv)
				if apiKey == "" {
					return nil, fmt.Errorf("api key environment variable is empty")
				}
			}
			resolved := openaicompat.Adapter{
				BaseURL: cfg.BaseURL,
				APIKey:  apiKey,
				Model:   cfg.Model,
			}
			if cfg.TimeoutMS != nil && *cfg.TimeoutMS > 0 {
				resolved.HTTP = &http.Client{Timeout: time.Duration(*cfg.TimeoutMS) * time.Millisecond}
			}
			return resolved, nil
		default:
			return nil, fmt.Errorf("unsupported model adapter")
		}
	}
}

func buildRegistry(config portableconfig.Config, invocations *[]string, target string) (*portableconfig.BindingRegistry, error) {
	registry := portableconfig.NewBindingRegistry()
	if err := registry.SetModelFactory(buildModelFactory(config.Agent.Model, target)); err != nil {
		return nil, err
	}
	for capability := range supportedCapabilities {
		if err := registry.AddCapability(capability); err != nil {
			return nil, err
		}
	}
	for _, item := range config.Agent.Tools {
		if item.Binding != "tool.catalog-lookup.v1" {
			return nil, fmt.Errorf("unsupported tool binding")
		}
		if err := registry.RegisterTool(portableconfig.RegisteredTool{
			ID:   item.Binding,
			Name: item.Name,
			Tool: &referenceTool{name: item.Name, invocations: invocations},
		}); err != nil {
			return nil, err
		}
	}
	if p := config.Agent.Governance.Policy; p != nil && p.Mode == "required" {
		var hook policy.Hook
		switch p.Binding {
		case "policy.catalog-read.v1":
			hook = allowPolicy{}
		case "policy.deny-tools.v1":
			hook = denyToolPolicy{}
		default:
			return nil, fmt.Errorf("unsupported policy binding")
		}
		if err := registry.RegisterPolicy(portableconfig.RegisteredPolicy{ID: p.Binding, Hook: hook}); err != nil {
			return nil, err
		}
	}
	return registry, nil
}

type runReport struct {
	Outcome     string                      `json:"outcome"`
	Output      string                      `json:"output"`
	Invocations []string                    `json:"invocations"`
	Reason      string                      `json:"reason,omitempty"`
	Diagnostics []portableconfig.Diagnostic `json:"diagnostics,omitempty"`
}

func emit(stdout io.Writer, jsonOut bool, report runReport) {
	if jsonOut {
		_ = json.NewEncoder(stdout).Encode(report)
		return
	}
	if report.Reason != "" {
		fmt.Fprintf(stdout, "%s: %s\n", report.Outcome, report.Reason)
		return
	}
	if len(report.Diagnostics) > 0 {
		fmt.Fprintf(stdout, "%s: %d diagnostic(s)\n", report.Outcome, len(report.Diagnostics))
		return
	}
	fmt.Fprintf(stdout, "%s: %s %v\n", report.Outcome, report.Output, report.Invocations)
}

func runRun(args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("run", flag.ContinueOnError)
	flags.SetOutput(stderr)
	file := flags.String("file", "", "configuration file")
	jsonOut := flags.Bool("json", false, "JSON output")
	allowNoPolicy := flags.Bool("allow-no-policy", false, "trusted host permits no-policy mode")
	if err := flags.Parse(args); err != nil {
		return 2
	}
	if *file == "" {
		usage(stderr)
		return 2
	}
	data, err := os.ReadFile(*file)
	if err != nil {
		fmt.Fprintf(stderr, "read config: %v\n", err)
		return 2
	}
	config, diagnostics := portableconfig.Validate(data, *allowNoPolicy)
	report := runReport{Outcome: "error", Invocations: []string{}, Diagnostics: diagnostics}
	if len(diagnostics) > 0 {
		report.Outcome = "invalid"
		emit(stdout, *jsonOut, report)
		return 1
	}
	target := ""
	for _, item := range config.Agent.Tools {
		if target == "" {
			target = item.Name
		}
	}
	if scope := config.Agent.Governance.ToolScope; scope.Mode == "named" && len(scope.Names) > 0 {
		target = scope.Names[0]
	}
	registry, registryErr := buildRegistry(config, &report.Invocations, target)
	if registryErr != nil {
		report.Reason = "unresolved or unsupported binding"
		emit(stdout, *jsonOut, report)
		return 1
	}
	created, assembleDiagnostics := portableconfig.AssembleConfig(config, registry.Binder(), *allowNoPolicy, 0)
	if len(assembleDiagnostics) > 0 {
		report.Outcome = "invalid"
		report.Diagnostics = assembleDiagnostics
		emit(stdout, *jsonOut, report)
		return 1
	}
	result, runErr := created.Run(context.Background(), agent.Session{ID: "prototype"}, "go")
	sort.Strings(report.Invocations)
	if runErr != nil {
		report.Reason = "run failed"
		emit(stdout, *jsonOut, report)
		return 1
	}
	report.Outcome = "ok"
	report.Output = result.Output
	emit(stdout, *jsonOut, report)
	return 0
}

func runCheck(args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("check", flag.ContinueOnError)
	flags.SetOutput(stderr)
	file := flags.String("file", "", "configuration file")
	implementation := flags.String("implementation", "", "target implementation")
	jsonOut := flags.Bool("json", false, "JSON output")
	allowNoPolicy := flags.Bool("allow-no-policy", false, "trusted host permits no-policy mode")
	if err := flags.Parse(args); err != nil {
		return 2
	}
	if *file == "" || *implementation == "" {
		usage(stderr)
		return 2
	}
	data, err := os.ReadFile(*file)
	if err != nil {
		fmt.Fprintf(stderr, "read config: %v\n", err)
		return 2
	}
	config, diagnostics := portableconfig.Validate(data, *allowNoPolicy)
	report := checkReport{
		File:              *file,
		Implementation:    *implementation,
		ContractVersion:   config.ContractVersion,
		Capabilities:      append([]string(nil), config.Agent.Requirements...),
		BindingResolution: "host-required",
		Diagnostics:       diagnostics,
	}
	contract, known := implementationContracts[*implementation]
	switch {
	case len(diagnostics) > 0:
		report.Reason = "configuration is invalid"
	case !known:
		report.Reason = "unknown implementation; only go and python prototypes are declared"
	case config.ContractVersion != contract:
		report.Reason = "contract version is not supported by the selected implementation"
	default:
		for _, requirement := range config.Agent.Requirements {
			if _, ok := supportedCapabilities[requirement]; !ok {
				report.Reason = fmt.Sprintf("unsupported mandatory capability %q", requirement)
				break
			}
		}
	}
	report.Supported = report.Reason == ""
	if *jsonOut {
		_ = json.NewEncoder(stdout).Encode(report)
	} else if report.Supported {
		fmt.Fprintf(stdout, "supported: %s (%s); binding resolution: host-required\n", *implementation, contract)
	} else {
		fmt.Fprintf(stdout, "unsupported: %s\n", report.Reason)
	}
	if !report.Supported {
		return 1
	}
	return 0
}
