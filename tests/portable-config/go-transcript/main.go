package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sort"

	"github.com/axisvela/praxo-core/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core/v2/pkg/agent"
	"github.com/axisvela/praxo-core/v2/pkg/model"
	"github.com/axisvela/praxo-core/v2/pkg/policy"
	"github.com/axisvela/praxo-core/v2/pkg/tool"
)

type transcript struct {
	Scenario    string   `json:"scenario"`
	Outcome     string   `json:"outcome"`
	Output      string   `json:"output"`
	Invocations []string `json:"invocations"`
}

type scriptModel struct {
	steps  int
	target string
}

func (m *scriptModel) Generate(context.Context, model.Request) (model.Response, error) {
	m.steps++
	if m.steps == 1 {
		return model.Response{Message: model.Message{
			Role:      model.RoleAssistant,
			ToolCalls: []model.ToolCall{{ID: "c1", Name: m.target, Arguments: map[string]any{}}},
		}}, nil
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

type countTool struct {
	name  string
	calls *[]string
}

func (t *countTool) Name() string        { return t.name }
func (t *countTool) Description() string { return t.name }
func (t *countTool) Invoke(context.Context, map[string]any) (any, error) {
	*t.calls = append(*t.calls, t.name)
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

func repoRoot() (string, error) {
	current, err := os.Getwd()
	if err != nil {
		return "", err
	}
	for {
		if _, err := os.Stat(filepath.Join(current, "spec", "proposals", "portable-config")); err == nil {
			return current, nil
		}
		parent := filepath.Dir(current)
		if parent == current {
			return "", fmt.Errorf("repository root not found")
		}
		current = parent
	}
}

func configPath(root, name string) string {
	return filepath.Join(root, "spec", "proposals", "portable-config", filepath.FromSlash(name))
}

func run(scenario, root string) (transcript, error) {
	result := transcript{Scenario: scenario, Invocations: []string{}}
	declared := &countTool{name: "catalog.lookup", calls: &result.Invocations}
	registry := tool.NewRegistry()
	registry.Register(declared)
	config := "example.catalog-read.json"
	target := "catalog.lookup"
	host := policy.Hook(allowPolicy{})
	var late *countTool
	switch scenario {
	case "named-allow":
	case "policy-deny":
		host = denyToolPolicy{}
	case "late-registration":
		config = "valid/all-registered.json"
		target = "late"
		late = &countTool{name: "late", calls: &result.Invocations}
	default:
		return result, fmt.Errorf("unknown scenario %q", scenario)
	}
	data, err := os.ReadFile(configPath(root, config))
	if err != nil {
		return result, err
	}
	created, diagnostics := portableconfig.Assemble(data, portableconfig.Dependencies{
		Model:  &scriptModel{target: target},
		Tools:  registry,
		Policy: host,
	})
	if len(diagnostics) > 0 {
		return result, fmt.Errorf("diagnostics: %+v", diagnostics)
	}
	if late != nil {
		registry.Register(late)
	}
	runResult, runErr := created.Run(context.Background(), agent.Session{ID: "s"}, "go")
	sort.Strings(result.Invocations)
	if runErr != nil {
		result.Outcome = "error"
		return result, nil
	}
	result.Outcome = "ok"
	result.Output = runResult.Output
	return result, nil
}

func main() {
	scenario := flag.String("scenario", "named-allow", "scenario name")
	flag.Parse()
	root, err := repoRoot()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	result, err := run(*scenario, root)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	encoded, err := json.Marshal(result)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Println(string(encoded))
}
