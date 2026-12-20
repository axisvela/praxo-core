package agent

import (
	"context"
	"errors"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

type redactingModel struct {
	base       model.Model
	middleware Middleware
}

func (m redactingModel) Generate(ctx context.Context, req model.Request) (model.Response, error) {
	call := &ModelCall{Request: &req}
	if m.middleware.BeforeModel != nil {
		if err := m.middleware.BeforeModel(ctx, call); err != nil {
			return model.Response{}, err
		}
	}
	if call.Request == nil {
		return model.Response{}, errors.New("agent: model middleware replaced request with nil")
	}
	return m.base.Generate(ctx, *call.Request)
}
