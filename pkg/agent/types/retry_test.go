package types

import (
	"context"
	"errors"
	"fmt"
	"testing"
	"time"
)

func TestRetryPolicyCancellationBeforeAttempt(t *testing.T) {
	for _, attempts := range []int{0, 1, 3} {
		for _, deadline := range []bool{false, true} {
			t.Run(fmt.Sprintf("%d/%t", attempts, deadline), func(t *testing.T) {
				ctx, cancel := context.WithCancel(context.Background())
				cancel()
				want := context.Canceled
				if deadline {
					ctx, cancel = context.WithDeadline(context.Background(), time.Now().Add(-time.Second))
					defer cancel()
					want = context.DeadlineExceeded
				}
				calls := 0
				err := (RetryPolicy{Attempts: attempts}).Do(ctx, func() error {
					calls++
					return nil
				})
				if !errors.Is(err, want) || calls != 0 {
					t.Fatalf("err=%v calls=%d", err, calls)
				}
			})
		}
	}
}

func TestRetryPolicyCancellationBetweenAttempts(t *testing.T) {
	for _, delay := range []time.Duration{0, time.Millisecond} {
		t.Run(delay.String(), func(t *testing.T) {
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			calls := 0
			err := (RetryPolicy{Attempts: 3, BaseDelay: delay}).Do(ctx, func() error {
				calls++
				cancel()
				return errors.New("transient")
			})
			if !errors.Is(err, context.Canceled) || calls != 1 {
				t.Fatalf("err=%v calls=%d", err, calls)
			}
		})
	}
}
