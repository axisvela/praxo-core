package governeddelegation

import (
	"context"
	"encoding/json"
	"errors"
	"reflect"
	"sort"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type Node struct {
	ctx       context.Context
	cancel    context.CancelFunc
	ledger    *ledger
	depth     int
	scope     map[string]tool.Tool
	delegable map[string]bool
	ceiling   map[string]bool
	policies  []policy.Hook
	model     model.Model
}

func New(ctx context.Context, source model.Model, tools []tool.Tool, delegable, ceiling []string, hook policy.Hook, limits Limits) (*Node, error) {
	if ctx == nil {
		return nil, errInput
	}
	for _, limit := range []int{limits.ChildRuns, limits.ModelCalls, limits.ToolCalls, limits.MaxDepth} {
		if limit < 0 || int64(limit) > 2147483647 {
			return nil, errors.New("invalid delegation limit")
		}
	}
	if absent(source) || absent(hook) {
		return nil, errors.New("model and parent policy required")
	}
	scope := map[string]tool.Tool{}
	for _, t := range tools {
		if absent(t) || t.Name() == "" || scope[t.Name()] != nil {
			return nil, errScope
		}
		scope[t.Name()] = t
	}
	n := &Node{
		ledger: &ledger{limits: limits, pending: map[*reservation]struct{}{}},
		scope:  scope, delegable: names(delegable), ceiling: names(ceiling),
		policies: []policy.Hook{hook}, model: source,
	}
	for name := range n.delegable {
		if scope[name] == nil {
			return nil, errScope
		}
	}
	n.ctx, n.cancel = context.WithCancel(ctx)
	return n, nil
}

func absent(value any) bool {
	if value == nil {
		return true
	}
	v := reflect.ValueOf(value)
	switch v.Kind() {
	case reflect.Chan, reflect.Func, reflect.Interface, reflect.Map, reflect.Pointer, reflect.Slice:
		return v.IsNil()
	}
	return false
}

func names(values []string) map[string]bool {
	out := map[string]bool{}
	for _, value := range values {
		out[value] = true
	}
	return out
}

func (n *Node) Child(scope []string, additional policy.Hook) (*Node, error) {
	if additional != nil && absent(additional) {
		return nil, errors.New("invalid child policy")
	}
	if n.depth >= n.ledger.limits.MaxDepth {
		return nil, errDepth
	}
	childScope := map[string]tool.Tool{}
	for _, name := range scope {
		if !n.delegable[name] || !n.ceiling[name] || n.scope[name] == nil {
			return nil, errScope
		}
		childScope[name] = n.scope[name]
	}
	r, err := n.reserve(0)
	if err != nil {
		return nil, err
	}
	if err = r.dispatch(n.ctx); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(n.ctx)
	policies := append([]policy.Hook(nil), n.policies...)
	if additional != nil {
		policies = append(policies, additional)
	}
	return &Node{
		ctx: ctx, cancel: cancel, ledger: n.ledger, depth: n.depth + 1,
		scope: childScope, delegable: names(scope), ceiling: n.ceiling,
		policies: policies, model: n.model,
	}, nil
}

func (n *Node) Authorize(ctx context.Context, action policy.Action) (policy.Decision, error) {
	if action.Kind == "tool.invoke" && n.scope[action.ToolName] == nil {
		return policy.Decision{}, errScope
	}
	_, err := json.Marshal(action)
	if err != nil {
		return policy.Decision{}, err
	}
	for _, hook := range n.policies {
		owned := action
		arguments, err := copyArguments(action.Arguments)
		if err != nil {
			return policy.Decision{}, err
		}
		owned.Arguments = arguments
		decision, err := hook.Authorize(ctx, owned)
		if err != nil || !decision.Allowed {
			return decision, err
		}
	}
	return policy.Decision{Allowed: true}, nil
}

func (n *Node) Run(ctx context.Context, session agent.Session, prompt string) (*agent.Result, error) {
	runCtx, cancel := context.WithCancel(n.ctx)
	defer cancel()
	stop := context.AfterFunc(ctx, cancel)
	defer stop()
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if err := runCtx.Err(); err != nil {
		return nil, err
	}
	runCtx = context.WithValue(runCtx, sessionKey{}, session.ID)
	registry := tool.NewRegistry()
	list := make([]string, 0, len(n.scope))
	for name, t := range n.scope {
		list = append(list, name)
		registry.Register(budgetTool{Tool: t, node: n})
	}
	sort.Strings(list)
	scope := &agent.ToolScope{Mode: agent.ToolScopeNone}
	if len(list) > 0 {
		scope = &agent.ToolScope{Mode: agent.ToolScopeNamed, Names: list}
	}
	created, err := agent.NewGoverned(agent.Options{
		Model: budgetModel{node: n},
		Tools: registry, Policy: n, Scope: scope, MaxSteps: 8,
	})
	if err != nil {
		return nil, err
	}
	return created.Run(runCtx, session, prompt)
}

type budgetModel struct {
	node *Node
}

func (m budgetModel) Generate(ctx context.Context, request model.Request) (model.Response, error) {
	call, err := m.node.prepareModel(request)
	if err != nil {
		return model.Response{}, err
	}
	response, err := call.dispatch(ctx)
	if err != nil {
		return model.Response{}, err
	}
	return response.(model.Response), nil
}

type budgetTool struct {
	tool.Tool
	node *Node
}

func (t budgetTool) Invoke(ctx context.Context, arguments map[string]any) (any, error) {
	call, err := t.node.prepareTool(ctx, t.Name(), arguments)
	if err != nil {
		return nil, err
	}
	return call.dispatch(ctx)
}
