package scheduler

import (
	"sync/atomic"
	"testing"
	"time"
)

func TestSchedulerRecoversDispatchPanic(t *testing.T) {
	var calls atomic.Int32
	eng := NewEngine(func(*Schedule) {
		if calls.Add(1) == 1 {
			panic("dispatch boom")
		}
	})
	eng.Start()
	defer eng.Stop()

	if err := eng.Add(&Schedule{ID: "panic", CronExpr: "@every 10ms", Enabled: true}); err != nil {
		t.Fatal(err)
	}

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if calls.Load() >= 2 {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("dispatch calls = %d; scheduler did not continue after a panic", calls.Load())
}
