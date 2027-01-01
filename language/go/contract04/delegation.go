package contract04

import (
	"context"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent/governeddelegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type Limits = governeddelegation.Limits
type Node = governeddelegation.Node
type Manager = governeddelegation.Manager
type Handle = governeddelegation.Handle

func ParseLimits(data []byte) (Limits, error) {
	return governeddelegation.ParseLimits(data)
}

func NewRoot(ctx context.Context, source model.Model, tools []tool.Tool, delegable, ceiling []string, hook policy.Hook, limits Limits) (*Node, error) {
	return governeddelegation.New(ctx, source, tools, delegable, ceiling, hook, limits)
}

func NewManager(root *Node, workers, capacity int) (*Manager, error) {
	return governeddelegation.NewManager(root, workers, capacity)
}
