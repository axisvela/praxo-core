package praxohost

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent/governeddelegation"
	"github.com/axisvela/praxo-core-go/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent/delegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

const ConsumerOwner = "praxo-core"

type DelegationConfig struct {
	Limits    governeddelegation.Limits
	Delegable []string
	Ceiling   []string
}

type Host struct {
	ConsumerOwner string
	Revision      string
	Agent         *agent.Agent
	Delegation    *governeddelegation.Manager
	report        portableconfig.AssemblyReport
}

func Build(ctx context.Context, data []byte, binder portableconfig.Binder, hostAllowNoPolicy bool, maxStepsCeiling int, delegationCfg DelegationConfig, workers, queueCapacity int) (*Host, error) {
	if ctx == nil || binder == nil {
		return nil, errors.New("host context and binder are required")
	}
	created, report, diagnostics := portableconfig.AssembleCandidateContext(ctx, data, binder, hostAllowNoPolicy, maxStepsCeiling)
	if len(diagnostics) > 0 || created == nil {
		return nil, errors.New("0.4.0 portable configuration candidate rejected")
	}
	cleanupOnError := func(err error) (*Host, error) {
		if report.ReleaseContext != nil {
			cctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			_ = report.ReleaseContext(cctx)
			cancel()
		} else if report.Release != nil {
			report.Release()
		}
		return nil, err
	}
	var doc struct {
		Agent struct {
			Model struct {
				Adapter string `json:"adapter"`
				Name    string `json:"model"`
			} `json:"model"`
			Tools []struct {
				Name    string `json:"name"`
				Binding string `json:"binding"`
			} `json:"tools"`
			Governance portableconfig.Governance `json:"governance"`
		} `json:"agent"`
	}
	if err := json.Unmarshal(data, &doc); err != nil {
		return cleanupOnError(err)
	}
	modelInstance, err := binder.Model(doc.Agent.Model.Adapter, doc.Agent.Model.Name)
	if err != nil || modelInstance == nil {
		return cleanupOnError(errors.New("host model binding unavailable"))
	}
	declared := make([]string, 0, len(doc.Agent.Tools))
	bindings := map[string]string{}
	for _, item := range doc.Agent.Tools {
		declared = append(declared, item.Name)
		bindings[item.Name] = item.Binding
	}
	scopeNames := []string{}
	switch doc.Agent.Governance.ToolScope.Mode {
	case "named":
		scopeNames = append(scopeNames, doc.Agent.Governance.ToolScope.Names...)
	case "all-registered":
		scopeNames = append(scopeNames, declared...)
	}
	toolInstances := make([]tool.Tool, 0, len(scopeNames))
	for _, name := range scopeNames {
		bindingID := bindings[name]
		if bindingID == "" {
			return cleanupOnError(errors.New("scoped tool is not bound in configuration"))
		}
		instance, err := binder.Tool(name, bindingID)
		if err != nil || instance == nil || instance.Name() != name {
			return cleanupOnError(errors.New("scoped tool binding unavailable"))
		}
		toolInstances = append(toolInstances, instance)
	}
	var hook policy.Hook
	if policySpec := doc.Agent.Governance.Policy; policySpec != nil && policySpec.Mode == "required" {
		hook, err = binder.Policy(policySpec.Binding)
		if err != nil || hook == nil {
			return cleanupOnError(errors.New("host policy binding unavailable"))
		}
	}
	if hook == nil {
		hook = policy.FuncHook(func(context.Context, policy.Action) (policy.Decision, error) {
			return policy.Decision{Allowed: false, Reason: "policy is not configured"}, nil
		})
	}
	ceiling := delegationCfg.Ceiling
	if ceiling == nil {
		ceiling = scopeNames
	}
	root, err := governeddelegation.New(ctx, modelInstance, toolInstances, delegationCfg.Delegable, ceiling, hook, delegationCfg.Limits)
	if err != nil {
		return cleanupOnError(err)
	}
	manager, err := governeddelegation.NewManager(root, workers, queueCapacity)
	if err != nil {
		root.Cancel()
		return cleanupOnError(err)
	}
	return &Host{
		ConsumerOwner: ConsumerOwner, Revision: report.Revision,
		Agent: created, Delegation: manager, report: report,
	}, nil
}

func (h *Host) Close(ctx context.Context) error {
	if h == nil {
		return nil
	}
	err := h.Delegation.Close(ctx)
	if h.report.ReleaseContext != nil {
		if cleanupDiagnostics := h.report.ReleaseContext(ctx); len(cleanupDiagnostics) > 0 && err == nil {
			err = errors.New("candidate host resource cleanup did not complete")
		}
	} else if h.report.Release != nil {
		h.report.Release()
	}
	return err
}

func (h *Host) LaunchChild(parent *governeddelegation.Handle, requestJSON []byte) (*governeddelegation.Handle, error) {
	return h.Delegation.LaunchJSON(parent, requestJSON)
}

func (h *Host) RootHandle() *governeddelegation.Handle {
	return h.Delegation.Root()
}

func (h *Host) WaitChild(ctx context.Context, handle *governeddelegation.Handle) (string, error) {
	task, err := h.Delegation.Wait(ctx, handle)
	if err != nil {
		return "", err
	}
	if task.Status != delegation.SubagentCompleted {
		return "", errors.New("delegated child did not complete: " + string(task.Status) + " " + task.Error)
	}
	return task.Output, nil
}
