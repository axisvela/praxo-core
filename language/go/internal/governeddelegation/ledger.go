package governeddelegation

import (
	"context"
	"errors"
	"sync"
)

var (
	errBudget      = errors.New("delegation budget denied")
	errScope       = errors.New("delegation scope denied")
	errDepth       = errors.New("delegation depth denied")
	errReservation = errors.New("delegation reservation denied")
)

type Limits struct {
	ChildRuns  int
	ModelCalls int
	ToolCalls  int
	MaxDepth   int
}

type ledger struct {
	mu       sync.Mutex
	limits   Limits
	used     [3]int
	reserved [3]int
	pending  map[*reservation]struct{}
}

type reservation struct {
	ledger *ledger
	owner  *Node
	unit   int
	state  int
}

func (n *Node) reserve(unit int) (*reservation, error) {
	l := n.ledger
	l.mu.Lock()
	defer l.mu.Unlock()
	if err := n.ctx.Err(); err != nil {
		return nil, err
	}
	limit := [3]int{l.limits.ChildRuns, l.limits.ModelCalls, l.limits.ToolCalls}[unit]
	if l.used[unit]+l.reserved[unit] >= limit {
		return nil, errBudget
	}
	r := &reservation{ledger: l, owner: n, unit: unit}
	l.reserved[unit]++
	l.pending[r] = struct{}{}
	return r, nil
}

func (r *reservation) dispatch(ctx context.Context) error {
	l := r.ledger
	l.mu.Lock()
	defer l.mu.Unlock()
	if r.state != 0 {
		return errReservation
	}
	if err := r.owner.ctx.Err(); err != nil {
		r.releaseLocked()
		return err
	}
	if err := ctx.Err(); err != nil {
		r.releaseLocked()
		return err
	}
	l.reserved[r.unit]--
	l.used[r.unit]++
	delete(l.pending, r)
	r.state = 1
	return nil
}

func (r *reservation) releaseLocked() {
	r.ledger.reserved[r.unit]--
	delete(r.ledger.pending, r)
	r.state = 2
}

func (r *reservation) release() error {
	r.ledger.mu.Lock()
	defer r.ledger.mu.Unlock()
	if r.state != 0 {
		return errReservation
	}
	r.releaseLocked()
	return nil
}

func (n *Node) Cancel() {
	n.ledger.mu.Lock()
	defer n.ledger.mu.Unlock()
	n.cancel()
	for r := range n.ledger.pending {
		if r.owner.ctx.Err() != nil {
			r.releaseLocked()
		}
	}
}

func (n *Node) Usage() [3]int {
	n.ledger.mu.Lock()
	defer n.ledger.mu.Unlock()
	return n.ledger.used
}
