package scheduler

import (
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/robfig/cron/v3"
)

func awaitScheduler(t *testing.T, done <-chan struct{}) {
	t.Helper()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("scheduler operation timed out")
	}
}

func assertSchedulerWaiting(t *testing.T, done <-chan struct{}) {
	t.Helper()
	select {
	case <-done:
		t.Fatal("disable returned before dispatch finished")
	case <-time.After(20 * time.Millisecond):
	}
}

func schedulerJob(t *testing.T, eng *Engine, id string) cron.Job {
	t.Helper()
	eng.mu.RLock()
	defer eng.mu.RUnlock()
	job := eng.cron.Entry(eng.entries[id]).Job
	if job == nil {
		t.Fatalf("no job registered for %s", id)
	}
	return job
}

func runSchedulerJob(job cron.Job) <-chan struct{} {
	done := make(chan struct{})
	go func() {
		defer close(done)
		job.Run()
	}()
	return done
}

func disableScheduler(t *testing.T, eng *Engine, id string) <-chan struct{} {
	t.Helper()
	done := make(chan struct{})
	go func() {
		defer close(done)
		if err := eng.SetEnabled(id, false); err != nil {
			t.Errorf("disable: %v", err)
		}
	}()
	deadline := time.After(2 * time.Second)
	for {
		s, err := eng.Get(id)
		if err != nil {
			t.Fatal(err)
		}
		if s == nil || !s.Enabled {
			return done
		}
		select {
		case <-deadline:
			t.Fatal("schedule was not disabled")
		case <-time.After(time.Millisecond):
		}
	}
}

func TestSchedulerDisableDrainsRepeatedly(t *testing.T) {
	for _, asyncFirst := range []bool{false, true} {
		t.Run(fmt.Sprint(asyncFirst), func(t *testing.T) {
			started := make(chan struct{}, 2)
			release := make(chan struct{})
			var once sync.Once
			finish := func() { once.Do(func() { close(release) }) }
			defer finish()
			eng := NewEngine(func(*Schedule) {
				started <- struct{}{}
				<-release
			})
			if err := eng.Add(&Schedule{ID: "s1", Enabled: true}); err != nil {
				t.Fatal(err)
			}
			job := schedulerJob(t, eng, "s1")
			first, second := runSchedulerJob(job), runSchedulerJob(job)
			awaitScheduler(t, started)
			awaitScheduler(t, started)
			if asyncFirst {
				if err := eng.SetEnabledAsync("s1", false); err != nil {
					t.Fatal(err)
				}
			}
			disabled := disableScheduler(t, eng, "s1")
			repeated := disableScheduler(t, eng, "s1")
			assertSchedulerWaiting(t, disabled)
			assertSchedulerWaiting(t, repeated)
			awaitScheduler(t, runSchedulerJob(job))
			select {
			case <-started:
				t.Fatal("disabled job admitted another dispatch")
			default:
			}
			finish()
			awaitScheduler(t, disabled)
			awaitScheduler(t, repeated)
			awaitScheduler(t, first)
			awaitScheduler(t, second)
			if err := eng.SetEnabled("s1", false); err != nil {
				t.Fatal(err)
			}
			eng.mu.RLock()
			remaining := len(eng.inflight)
			eng.mu.RUnlock()
			if remaining != 0 {
				t.Fatalf("retained %d completed dispatch groups", remaining)
			}
		})
	}
}

func TestSchedulerDisableSnapshotSurvivesMutation(t *testing.T) {
	for _, mutation := range []string{"remove", "replace-enabled", "replace-disabled", "enable"} {
		t.Run(mutation, func(t *testing.T) {
			oldStarted, newStarted := make(chan struct{}, 1), make(chan struct{}, 1)
			oldRelease, newRelease := make(chan struct{}), make(chan struct{})
			var oldOnce, newOnce sync.Once
			finishOld := func() { oldOnce.Do(func() { close(oldRelease) }) }
			finishNew := func() { newOnce.Do(func() { close(newRelease) }) }
			defer finishOld()
			defer finishNew()
			eng := NewEngine(func(s *Schedule) {
				if s.Message == "old" {
					oldStarted <- struct{}{}
					<-oldRelease
				} else {
					newStarted <- struct{}{}
					<-newRelease
				}
			})
			if err := eng.Add(&Schedule{ID: "s1", Message: "old", Enabled: true}); err != nil {
				t.Fatal(err)
			}
			oldJob := schedulerJob(t, eng, "s1")
			oldDone := runSchedulerJob(oldJob)
			awaitScheduler(t, oldStarted)
			disabled := disableScheduler(t, eng, "s1")
			assertSchedulerWaiting(t, disabled)
			switch mutation {
			case "remove":
				if err := eng.Remove("s1"); err != nil {
					t.Fatal(err)
				}
			case "replace-enabled", "replace-disabled":
				if err := eng.Add(&Schedule{ID: "s1", Message: "new", Enabled: mutation == "replace-enabled"}); err != nil {
					t.Fatal(err)
				}
			case "enable":
				eng.mu.Lock()
				eng.schedules["s1"].Message = "new"
				eng.mu.Unlock()
				if err := eng.SetEnabled("s1", true); err != nil {
					t.Fatal(err)
				}
			}
			awaitScheduler(t, runSchedulerJob(oldJob))
			var newDone <-chan struct{}
			var repeated <-chan struct{}
			if mutation == "replace-enabled" || mutation == "enable" {
				newDone = runSchedulerJob(schedulerJob(t, eng, "s1"))
				awaitScheduler(t, newStarted)
			} else {
				repeated = disableScheduler(t, eng, "s1")
				assertSchedulerWaiting(t, repeated)
			}
			assertSchedulerWaiting(t, disabled)
			finishOld()
			awaitScheduler(t, disabled)
			awaitScheduler(t, oldDone)
			if repeated != nil {
				awaitScheduler(t, repeated)
			}
			if newDone != nil {
				s, err := eng.Get("s1")
				if err != nil || s == nil || !s.Enabled || s.Message != "new" {
					t.Fatalf("concurrent update was overwritten: schedule=%+v err=%v", s, err)
				}
				select {
				case <-newDone:
					t.Fatal("new dispatch finished unexpectedly")
				default:
				}
				finishNew()
				awaitScheduler(t, newDone)
			}
		})
	}
}

func TestSchedulerDisableDrainsEarlierRegistrations(t *testing.T) {
	for _, remove := range []bool{false, true} {
		t.Run(fmt.Sprint(remove), func(t *testing.T) {
			started := make(chan struct{}, 2)
			oldRelease, newRelease := make(chan struct{}), make(chan struct{})
			var oldOnce, newOnce sync.Once
			finishOld := func() { oldOnce.Do(func() { close(oldRelease) }) }
			finishNew := func() { newOnce.Do(func() { close(newRelease) }) }
			defer finishOld()
			defer finishNew()
			eng := NewEngine(func(s *Schedule) {
				started <- struct{}{}
				if s.Message == "old" {
					<-oldRelease
				} else {
					<-newRelease
				}
			})
			if err := eng.Add(&Schedule{ID: "s1", Message: "old", Enabled: true}); err != nil {
				t.Fatal(err)
			}
			oldDone := runSchedulerJob(schedulerJob(t, eng, "s1"))
			awaitScheduler(t, started)
			if remove {
				if err := eng.Remove("s1"); err != nil {
					t.Fatal(err)
				}
			}
			if err := eng.Add(&Schedule{ID: "s1", Message: "new", Enabled: true}); err != nil {
				t.Fatal(err)
			}
			newDone := runSchedulerJob(schedulerJob(t, eng, "s1"))
			awaitScheduler(t, started)
			disabled := disableScheduler(t, eng, "s1")
			assertSchedulerWaiting(t, disabled)
			finishNew()
			awaitScheduler(t, newDone)
			assertSchedulerWaiting(t, disabled)
			finishOld()
			awaitScheduler(t, oldDone)
			awaitScheduler(t, disabled)
		})
	}
}

func TestSchedulerDisableDoesNotDrainOtherIDs(t *testing.T) {
	started, release := make(chan struct{}), make(chan struct{})
	defer close(release)
	eng := NewEngine(func(*Schedule) {
		close(started)
		<-release
	})
	for _, id := range []string{"active", "idle"} {
		if err := eng.Add(&Schedule{ID: id, Enabled: true}); err != nil {
			t.Fatal(err)
		}
	}
	runSchedulerJob(schedulerJob(t, eng, "active"))
	awaitScheduler(t, started)
	awaitScheduler(t, disableScheduler(t, eng, "idle"))
}

func TestSchedulerEnableMethods(t *testing.T) {
	for _, async := range []bool{false, true} {
		t.Run(fmt.Sprint(async), func(t *testing.T) {
			eng := NewEngine(nil)
			set := eng.SetEnabled
			if async {
				set = eng.SetEnabledAsync
			}
			for _, enabled := range []bool{false, true} {
				if err := set("missing", enabled); err != nil {
					t.Fatal(err)
				}
			}
			if err := eng.Add(&Schedule{ID: "s1"}); err != nil {
				t.Fatal(err)
			}
			for _, enabled := range []bool{true, true, false, false, true} {
				if err := set("s1", enabled); err != nil {
					t.Fatal(err)
				}
				s, _ := eng.Get("s1")
				wantEntries := 0
				if enabled {
					wantEntries = 1
				}
				if s.Enabled != enabled || len(eng.cron.Entries()) != wantEntries {
					t.Fatalf("enabled=%t schedule=%+v entries=%d", enabled, s, len(eng.cron.Entries()))
				}
			}
		})
	}
}

func TestSchedulerConcurrentMutationAndDispatch(t *testing.T) {
	eng := NewEngine(func(*Schedule) {})
	if err := eng.Add(&Schedule{ID: "s1", Enabled: true}); err != nil {
		t.Fatal(err)
	}
	staleJob := schedulerJob(t, eng, "s1")
	var wg sync.WaitGroup
	for worker := 0; worker < 4; worker++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := 0; i < 100; i++ {
				if err := eng.Add(&Schedule{ID: "s1", Enabled: true}); err != nil {
					t.Error(err)
				}
				eng.mu.RLock()
				job := eng.cron.Entry(eng.entries["s1"]).Job
				eng.mu.RUnlock()
				if job != nil {
					job.Run()
				}
				staleJob.Run()
				if err := eng.SetEnabledAsync("s1", false); err != nil {
					t.Error(err)
				}
				if err := eng.SetEnabled("s1", true); err != nil {
					t.Error(err)
				}
				if err := eng.SetEnabled("s1", false); err != nil {
					t.Error(err)
				}
				if err := eng.Remove("s1"); err != nil {
					t.Error(err)
				}
			}
		}()
	}
	wg.Wait()
}
