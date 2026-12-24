package portableconfig

import (
	"encoding/json"
	"errors"
	"fmt"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

var ErrMCPBindingAbsent = errors.New("MCP binding absent")

// ModelHints are non-secret model settings declared by the definition. A host
// may use them to select an endpoint or credential source; it must not treat
// them as authorization or as proof that the endpoint is trusted.
type ModelHints struct {
	BaseURL       string
	CredentialEnv string
	TimeoutMS     int64
}

// ModelBinderWithHints is an optional extension of Binder. Assemblers call it
// when implemented; otherwise they fall back to Binder.Model.
type ModelBinderWithHints interface {
	ModelWithHints(adapter, name string, hints ModelHints) (model.Model, error)
}

// ExtensionPlan is a side-effect-free installation plan. The host must verify
// the digest and provenance before activation.
type ExtensionPlan struct {
	ID          string
	Version     string
	Digest      string
	Permissions []string
}

// ExtensionInstaller is an optional Binder extension. Assemblers use it when
// implemented, otherwise they fall back to Binder.Extension. Plan, Install, and
// Activate must not derive URLs, commands, or paths from the definition.
type ExtensionInstaller interface {
	Plan(id string, config json.RawMessage) (ExtensionPlan, error)
	Install(plan ExtensionPlan) (any, error)
	Activate(installed any) error
}

// ExtensionVerifier is an optional host check between Plan and Install. It must
// verify the digest/provenance recorded in the plan before installation.
type ExtensionVerifier interface {
	Verify(plan ExtensionPlan) error
}

// ExtensionCleaner is an optional failure-cleanup hook. After a later extension
// fails, the assembler calls Cleanup for already activated values in reverse
// order. Cleanup must be idempotent and must not derive actions from the
// definition. Cleanup errors are not allowed to replace the primary diagnostic.
type ExtensionCleaner interface {
	Cleanup(installed any) error
}

// MCPServerBinding is a trusted host MCP server resolved from a stable binding.
type MCPServerBinding struct {
	ID           string
	Binding      string
	Capabilities []string
	Value        any
}

// MCPServerBinder is an optional Binder extension for host-bound MCP servers.
type MCPServerBinder interface {
	MCPServer(id, binding string) (MCPServerBinding, error)
}

// Binder resolves trusted host bindings by stable, config-declared identifiers.
// It must never load code, commands, or paths from configuration.
type Binder interface {
	Model(adapter, name string) (model.Model, error)
	Tool(name, binding string) (tool.Tool, error)
	Policy(binding string) (policy.Hook, error)
	SupportsCapability(id string) bool
	SupportsExtension(id string) bool
	Extension(id string, config json.RawMessage) (any, error)
}

type staticBinder struct {
	deps Dependencies
}

func (b staticBinder) Model(_, _ string) (model.Model, error) {
	if b.deps.Model == nil {
		return nil, fmt.Errorf("model is not supplied by the host")
	}
	return b.deps.Model, nil
}

func (b staticBinder) Tool(name, _ string) (tool.Tool, error) {
	if b.deps.Tools == nil {
		return nil, fmt.Errorf("tool registry is not supplied by the host")
	}
	return b.deps.Tools.Get(name)
}

func (b staticBinder) Policy(_ string) (policy.Hook, error) {
	if b.deps.Policy == nil {
		return nil, fmt.Errorf("policy is not supplied by the host")
	}
	return b.deps.Policy, nil
}

func (b staticBinder) SupportsCapability(id string) bool {
	for _, capability := range b.deps.Capabilities {
		if capability == id {
			return true
		}
	}
	return false
}

func (b staticBinder) SupportsExtension(string) bool {
	return false
}

func (b staticBinder) Extension(string, json.RawMessage) (any, error) {
	return nil, fmt.Errorf("extension is not supplied by the host")
}
