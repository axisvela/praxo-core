package governance

import "fmt"

type ToolScopeMode int

const (
	ToolScopeUnspecified ToolScopeMode = iota
	ToolScopeNone
	ToolScopeNamed
	ToolScopeAllRegistered
)

type ToolScope struct {
	Mode  ToolScopeMode
	Names []string
}

type Config struct {
	PolicyPresent bool
	AllowNoPolicy bool
	Scope         *ToolScope
	Registered    []string
}

type Effective struct {
	policyRequired bool
	scopeMode      ToolScopeMode
	allowedTools   []string
}

func (e Effective) PolicyRequired() bool     { return e.policyRequired }
func (e Effective) ScopeMode() ToolScopeMode { return e.scopeMode }
func (e Effective) AllowedTools() []string   { return append([]string{}, e.allowedTools...) }

func (e Effective) Bind(registered []string) (RunScope, error) {
	known := make(map[string]struct{}, len(registered))
	for _, name := range registered {
		known[name] = struct{}{}
	}
	allowed := make(map[string]struct{}, len(e.allowedTools))
	for _, name := range e.allowedTools {
		if _, ok := known[name]; !ok {
			return RunScope{}, fmt.Errorf("governance: scoped tool %q is not registered", name)
		}
		allowed[name] = struct{}{}
	}
	return RunScope{
		mode:    e.scopeMode,
		allowed: allowed,
		ordered: append([]string{}, e.allowedTools...),
	}, nil
}

type RunScope struct {
	mode    ToolScopeMode
	allowed map[string]struct{}
	ordered []string
}

func (r RunScope) Mode() ToolScopeMode { return r.mode }
func (r RunScope) Allows(name string) bool {
	_, ok := r.allowed[name]
	return ok
}
func (r RunScope) Names() []string { return append([]string{}, r.ordered...) }

func Resolve(config Config) (Effective, error) {
	if !config.PolicyPresent && !config.AllowNoPolicy {
		return Effective{}, fmt.Errorf("governance: policy required unless explicitly allowed absent")
	}
	mode := ToolScopeUnspecified
	if config.Scope != nil {
		mode = config.Scope.Mode
	}
	var allowed []string
	switch mode {
	case ToolScopeUnspecified:
		return Effective{}, fmt.Errorf("governance: explicit tool scope required")
	case ToolScopeNone:
		allowed = []string{}
	case ToolScopeNamed:
		if config.Scope == nil || len(config.Scope.Names) == 0 {
			return Effective{}, fmt.Errorf("governance: named scope requires at least one name")
		}
		allowed = snapshot(config.Scope.Names)
	case ToolScopeAllRegistered:
		allowed = snapshot(config.Registered)
	default:
		return Effective{}, fmt.Errorf("governance: unknown tool scope mode %d", mode)
	}
	return Effective{
		policyRequired: !config.AllowNoPolicy,
		scopeMode:      mode,
		allowedTools:   allowed,
	}, nil
}

type Migration struct {
	LegacyRequirePolicy bool
	LegacyScopeSet      bool
	AllowNoPolicy       bool
	Scope               *ToolScope
}

func ValidateMigration(m Migration) error {
	if m.LegacyRequirePolicy && m.AllowNoPolicy {
		return fmt.Errorf("governance: require-policy conflicts with allow-no-policy")
	}
	if m.LegacyScopeSet && m.Scope != nil {
		return fmt.Errorf("governance: legacy tool scope conflicts with candidate scope")
	}
	return nil
}

func snapshot(names []string) []string {
	seen := make(map[string]struct{}, len(names))
	out := make([]string, 0, len(names))
	for _, name := range names {
		if _, ok := seen[name]; ok {
			continue
		}
		seen[name] = struct{}{}
		out = append(out, name)
	}
	return out
}
