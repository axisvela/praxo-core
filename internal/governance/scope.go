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
	PolicyPresent      bool
	AllowNoPolicy      bool
	Scope              *ToolScope
	AllowAllRegistered bool
	Registered         []string
}

type Effective struct {
	PolicyEnforced bool
	ScopeMode      ToolScopeMode
	AllowedTools   []string
}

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
		if !config.AllowAllRegistered {
			return Effective{}, fmt.Errorf("governance: tool scope required unless explicitly allowed all")
		}
		mode = ToolScopeAllRegistered
		allowed = snapshot(config.Registered)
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
		PolicyEnforced: config.PolicyPresent,
		ScopeMode:      mode,
		AllowedTools:   allowed,
	}, nil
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
