package contract04

import (
	"context"

	"github.com/axisvela/praxo-core-go/v2/internal/praxohost"
)

type Host = praxohost.Host
type DelegationConfig = praxohost.DelegationConfig

func Build(ctx context.Context, data []byte, binder Binder, allowNoPolicy bool, maxStepsCeiling int, delegation DelegationConfig, workers, capacity int) (*Host, error) {
	return praxohost.Build(ctx, data, binder, allowNoPolicy, maxStepsCeiling, delegation, workers, capacity)
}
