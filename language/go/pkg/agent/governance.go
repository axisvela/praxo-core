package agent

import (
	"errors"
	"fmt"

	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

// ToolScopeMode selects how a governed agent decides which tools are visible.
type ToolScopeMode int

const (
	// ToolScopeUnspecified is the zero value and is rejected as an omitted scope.
	ToolScopeUnspecified ToolScopeMode = iota
	// ToolScopeNone exposes no tools and still permits model-only runs.
	ToolScopeNone
	// ToolScopeNamed exposes only the listed tool names.
	ToolScopeNamed
	// ToolScopeAllRegistered snapshots every tool registered at assembly.
	ToolScopeAllRegistered
)

// ToolScope is an explicit governed tool scope. A nil scope is omitted, never all.
type ToolScope struct {
	Mode  ToolScopeMode
	Names []string
}

// New builds an agent with the target default governance: a missing Policy
// rejects unless explicitly allowed away, and an omitted tool scope rejects.
// The resolved scope is snapshotted at construction.
func New(opts Options) (*Agent, error) {
	return NewGoverned(opts)
}

// NewLegacy builds an agent with the previous permissive defaults. It exists
// for callers that intentionally keep the old behavior during migration.
func NewLegacy(opts Options) (*Agent, error) {
	return newLegacy(opts)
}

// NewGoverned is the explicit governed constructor. New delegates to it.
func NewGoverned(opts Options) (*Agent, error) {
	if opts.Policy == nil && !opts.AllowNoPolicy {
		return nil, errors.New("agent: policy required unless explicitly allowed absent")
	}
	if opts.RequirePolicy && opts.AllowNoPolicy {
		return nil, errors.New("agent: require policy conflicts with allow-no-policy")
	}
	if opts.Scope != nil && len(opts.AllowedTools) > 0 {
		return nil, errors.New("agent: legacy AllowedTools and Scope must not be combined")
	}

	scope := opts.Scope
	if scope == nil {
		if len(opts.AllowedTools) == 0 {
			return nil, errors.New("agent: explicit tool scope required")
		}
		scope = &ToolScope{Mode: ToolScopeNamed, Names: append([]string(nil), opts.AllowedTools...)}
	}
	allowed, err := resolveToolScope(scope, opts.Tools)
	if err != nil {
		return nil, err
	}
	bindings, err := bindToolScope(allowed, opts.Tools)
	if err != nil {
		return nil, err
	}

	opts.AllowedTools = nil
	opts.RequirePolicy = false
	opts.RequireToolScope = false
	agent, err := newLegacy(opts)
	if err != nil {
		return nil, err
	}
	agent.governed = true
	agent.governedTools = allowed
	agent.governedToolBinding = bindings
	agent.allowNoPolicy = opts.AllowNoPolicy
	return agent, nil
}

func bindToolScope(allowed map[string]struct{}, registry *tool.Registry) (map[string]tool.Tool, error) {
	bindings := make(map[string]tool.Tool, len(allowed))
	if registry == nil {
		return bindings, nil
	}
	for name := range allowed {
		binding, err := registry.Get(name)
		if err != nil {
			return nil, fmt.Errorf("agent: scoped tool %q is not registered", name)
		}
		bindings[name] = binding
	}
	return bindings, nil
}

func resolveToolScope(scope *ToolScope, registry *tool.Registry) (map[string]struct{}, error) {
	switch scope.Mode {
	case ToolScopeNone:
		return map[string]struct{}{}, nil
	case ToolScopeNamed:
		if len(scope.Names) == 0 {
			return nil, errors.New("agent: named scope requires at least one name")
		}
		if registry == nil {
			return nil, errors.New("agent: named scope requires a tool registry")
		}
		registered := make(map[string]struct{})
		for _, spec := range registry.Specs() {
			registered[spec.Name] = struct{}{}
		}
		allowed := make(map[string]struct{}, len(scope.Names))
		for _, name := range scope.Names {
			if _, ok := registered[name]; !ok {
				return nil, fmt.Errorf("agent: scoped tool %q is not registered", name)
			}
			allowed[name] = struct{}{}
		}
		return allowed, nil
	case ToolScopeAllRegistered:
		allowed := map[string]struct{}{}
		if registry != nil {
			for _, spec := range registry.Specs() {
				allowed[spec.Name] = struct{}{}
			}
		}
		return allowed, nil
	default:
		return nil, fmt.Errorf("agent: unknown tool scope mode %d", scope.Mode)
	}
}
