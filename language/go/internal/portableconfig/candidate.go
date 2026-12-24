package portableconfig

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
)

func AssembleCandidateWithReport(data []byte, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, AssemblyReport, []Diagnostic) {
	return AssembleCandidateContext(context.Background(), data, binder, hostAllowNoPolicy, maxStepsCeiling)
}

func AssembleCandidateContext(ctx context.Context, data []byte, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int) (*agent.Agent, AssemblyReport, []Diagnostic) {
	return assembleCandidate(ctx, data, binder, hostAllowNoPolicy, maxStepsCeiling, defaultCandidateOptions())
}

func assembleCandidate(ctx context.Context, data []byte, binder Binder, hostAllowNoPolicy bool, maxStepsCeiling int, options candidateOptions) (*agent.Agent, AssemblyReport, []Diagnostic) {
	if ctx == nil || ctx.Err() != nil || options.openTimeout <= 0 || options.cleanupTimeout <= 0 {
		return nil, AssemblyReport{}, []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", nil, "candidate preparation context or bounds are unavailable")}
	}
	data = append([]byte(nil), data...)
	config, diagnostics := Validate(data, hostAllowNoPolicy)
	if len(diagnostics) > 0 {
		return nil, AssemblyReport{}, diagnostics
	}
	var numericCheck any
	if err := json.Unmarshal(data, &numericCheck); err != nil {
		return nil, AssemblyReport{}, []Diagnostic{diag("parse", "CONFIG_JSON_INVALID", nil, "configuration contains a non-finite number")}
	}
	created, report, diagnostics := assembleContract(config, binder, hostAllowNoPolicy, maxStepsCeiling, "0.4.0", newCandidateLifetime(ctx, options))
	digest := sha256.Sum256(data)
	report.Revision = hex.EncodeToString(digest[:])
	return created, report, diagnostics
}
