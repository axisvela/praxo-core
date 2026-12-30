package governeddelegation

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

var errPolicy = errors.New("delegation policy denied")

type sessionKey struct{}

type preparedCall struct {
	reservation *reservation
	authorize   func(context.Context) error
	invoke      func(context.Context) (any, error)
}

func (c *preparedCall) dispatch(ctx context.Context) (any, error) {
	if c.authorize != nil {
		if err := c.authorize(ctx); err != nil {
			_ = c.reservation.release()
			return nil, err
		}
	}
	if err := c.reservation.dispatch(ctx); err != nil {
		return nil, err
	}
	return c.invoke(ctx)
}

func (n *Node) prepareModel(request model.Request) (*preparedCall, error) {
	r, err := n.reserve(1)
	if err != nil {
		return nil, err
	}
	return &preparedCall{reservation: r, invoke: func(ctx context.Context) (any, error) {
		return n.model.Generate(ctx, request)
	}}, nil
}

func (n *Node) prepareTool(ctx context.Context, name string, arguments map[string]any) (*preparedCall, error) {
	if _, err := json.Marshal(arguments); err != nil {
		return nil, err
	}
	owned, err := copyArguments(arguments)
	if err != nil {
		return nil, err
	}
	sessionID, _ := ctx.Value(sessionKey{}).(string)
	authorize := func(ctx context.Context) error {
		decision, err := n.Authorize(ctx, policy.Action{Kind: "tool.invoke", SessionID: sessionID, ToolName: name, Arguments: owned})
		if err != nil {
			return err
		}
		if !decision.Allowed {
			return errPolicy
		}
		return nil
	}
	if err := authorize(ctx); err != nil {
		return nil, err
	}
	r, err := n.reserve(2)
	if err != nil {
		return nil, err
	}
	return &preparedCall{
		reservation: r, authorize: authorize,
		invoke: func(ctx context.Context) (any, error) {
			return n.scope[name].Invoke(ctx, owned)
		},
	}, nil
}
