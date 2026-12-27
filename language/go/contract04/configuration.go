package contract04

import (
	"context"

	"github.com/axisvela/praxo-core-go/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
)

const SpecVersion = "0.4.0"

type Binder = portableconfig.Binder
type Diagnostic = portableconfig.Diagnostic
type AssemblyReport = portableconfig.AssemblyReport
type ModelHints = portableconfig.ModelHints
type ModelBinderWithHints = portableconfig.ModelBinderWithHints
type ExtensionPlan = portableconfig.ExtensionPlan
type ExtensionInstaller = portableconfig.ExtensionInstaller
type ExtensionVerifier = portableconfig.ExtensionVerifier
type ExtensionCleaner = portableconfig.ExtensionCleaner
type ContextExtensionCleaner = portableconfig.ContextExtensionCleaner
type MCPServerBinding = portableconfig.MCPServerBinding
type MCPServerBinder = portableconfig.MCPServerBinder
type MCPServerPlan = portableconfig.MCPServerPlan
type MCPServerPlanner = portableconfig.MCPServerPlanner
type MCPTransport = portableconfig.MCPTransport

var ErrMCPBindingAbsent = portableconfig.ErrMCPBindingAbsent

func Assemble(ctx context.Context, data []byte, binder Binder, allowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, AssemblyReport, []Diagnostic) {
	return portableconfig.AssembleCandidateContext(ctx, data, binder, allowNoPolicy, maxStepsCeiling)
}
