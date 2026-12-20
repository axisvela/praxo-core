package portableconfig

import (
	"encoding/json"
	"fmt"
	"regexp"
	"sync"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

var bindingIDPattern = regexp.MustCompile(`^(model|tool|policy)\.[a-z0-9][a-z0-9.-]*\.v[0-9]+$`)

// RegisteredTool binds a versioned tool ID to one trusted implementation and
// the expected declared name.
type RegisteredTool struct {
	ID   string
	Name string
	Tool tool.Tool
}

// RegisteredPolicy binds a versioned policy ID to one trusted hook.
type RegisteredPolicy struct {
	ID   string
	Hook policy.Hook
}

// ModelFactory resolves a model from the config's adapter and model name. The
// host must not load code or commands from the configuration.
type ModelFactory func(adapter, name string) (model.Model, error)

// BindingRegistry is a trusted host registry. Configuration references binding
// IDs; it never supplies implementations.
// ExtensionResolver validates and resolves one host-registered extension.
type ExtensionResolver func(config json.RawMessage) (any, error)

type BindingRegistry struct {
	mu           sync.RWMutex
	tools        map[string]RegisteredTool
	policies     map[string]RegisteredPolicy
	extensions   map[string]ExtensionResolver
	modelFactory ModelFactory
	capabilities map[string]struct{}
}

// NewBindingRegistry returns an empty host registry.
func NewBindingRegistry() *BindingRegistry {
	return &BindingRegistry{
		tools:        map[string]RegisteredTool{},
		policies:     map[string]RegisteredPolicy{},
		extensions:   map[string]ExtensionResolver{},
		capabilities: map[string]struct{}{},
	}
}

func validBindingID(id, kind string) bool {
	return bindingIDPattern.MatchString(id) && len(id) > len(kind)+1 && id[:len(kind)+1] == kind+"."
}

// SetModelFactory registers the trusted model factory.
func (r *BindingRegistry) SetModelFactory(factory ModelFactory) error {
	if factory == nil {
		return fmt.Errorf("model factory is required")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.modelFactory = factory
	return nil
}

// AddCapability declares that the selected implementation supports a capability.
func (r *BindingRegistry) AddCapability(id string) error {
	if !requirementRE.MatchString(id) {
		return fmt.Errorf("invalid capability identifier")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.capabilities[id] = struct{}{}
	return nil
}

// RegisterTool registers one versioned tool binding. Duplicate IDs reject.
func (r *BindingRegistry) RegisterTool(binding RegisteredTool) error {
	if !validBindingID(binding.ID, "tool") {
		return fmt.Errorf("invalid tool binding id")
	}
	if binding.Name == "" || binding.Tool == nil {
		return fmt.Errorf("tool binding requires a name and implementation")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, exists := r.tools[binding.ID]; exists {
		return fmt.Errorf("tool binding is already registered")
	}
	r.tools[binding.ID] = binding
	return nil
}

// RegisterPolicy registers one versioned policy binding. Duplicate IDs reject.
func (r *BindingRegistry) RegisterPolicy(binding RegisteredPolicy) error {
	if !validBindingID(binding.ID, "policy") {
		return fmt.Errorf("invalid policy binding id")
	}
	if binding.Hook == nil {
		return fmt.Errorf("policy binding requires an implementation")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, exists := r.policies[binding.ID]; exists {
		return fmt.Errorf("policy binding is already registered")
	}
	r.policies[binding.ID] = binding
	return nil
}

// RegisterExtension registers one versioned extension resolver. Duplicate IDs reject.
func (r *BindingRegistry) RegisterExtension(id string, resolver ExtensionResolver) error {
	if !extensionIDRE.MatchString(id) {
		return fmt.Errorf("invalid extension id")
	}
	if resolver == nil {
		return fmt.Errorf("extension resolver is required")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, exists := r.extensions[id]; exists {
		return fmt.Errorf("extension is already registered")
	}
	r.extensions[id] = resolver
	return nil
}

// Binder returns the assembly binder for this registry.
func (r *BindingRegistry) Binder() Binder {
	return registryBinder{registry: r}
}

type registryBinder struct {
	registry *BindingRegistry
}

func (b registryBinder) Model(adapter, name string) (model.Model, error) {
	b.registry.mu.RLock()
	factory := b.registry.modelFactory
	b.registry.mu.RUnlock()
	if factory == nil {
		return nil, fmt.Errorf("model factory is not configured")
	}
	return factory(adapter, name)
}

func (b registryBinder) Tool(name, binding string) (tool.Tool, error) {
	b.registry.mu.RLock()
	entry, ok := b.registry.tools[binding]
	b.registry.mu.RUnlock()
	if !ok {
		return nil, fmt.Errorf("unknown tool binding")
	}
	if entry.Name != name {
		return nil, fmt.Errorf("tool binding name mismatch")
	}
	return entry.Tool, nil
}

func (b registryBinder) Policy(binding string) (policy.Hook, error) {
	b.registry.mu.RLock()
	entry, ok := b.registry.policies[binding]
	b.registry.mu.RUnlock()
	if !ok {
		return nil, fmt.Errorf("unknown policy binding")
	}
	return entry.Hook, nil
}

func (b registryBinder) SupportsCapability(id string) bool {
	b.registry.mu.RLock()
	defer b.registry.mu.RUnlock()
	_, ok := b.registry.capabilities[id]
	return ok
}

func (b registryBinder) SupportsExtension(id string) bool {
	b.registry.mu.RLock()
	defer b.registry.mu.RUnlock()
	_, ok := b.registry.extensions[id]
	return ok
}

func (b registryBinder) Extension(id string, config json.RawMessage) (any, error) {
	b.registry.mu.RLock()
	resolver, ok := b.registry.extensions[id]
	b.registry.mu.RUnlock()
	if !ok {
		return nil, fmt.Errorf("unknown extension")
	}
	return resolver(config)
}
