package portableconfig

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
)

func shortCandidateOptions() candidateOptions {
	return candidateOptions{openTimeout: 40 * time.Millisecond, cleanupTimeout: 40 * time.Millisecond}
}

func TestCandidateLateOpenIsNotPublishedAndStillGetsCleanup(t *testing.T) {
	var opens, closes atomic.Int32
	host := newLifecycleHost(t, &opens, &closes)
	entered, release, closed := make(chan struct{}), make(chan struct{}), make(chan struct{})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	plan := host.plans["calendar.remote.v1"]
	plan.Open = func(context.Context) (MCPTransport, error) {
		close(entered)
		<-release
		return closeFunc(func(context.Context) error {
			closes.Add(1)
			close(closed)
			return nil
		}), nil
	}
	host.plans["calendar.remote.v1"] = plan
	start := time.Now()
	created, report, diagnostics := assembleCandidate(context.Background(), lifecycleData(t, false, 1), host, false, 0, shortCandidateOptions())
	waitSignal(t, entered)
	if created != nil || len(diagnostics) < 2 || diagnostics[0].Code != "CONFIG_BINDING_UNRESOLVED" ||
		!codes(diagnostics)["binding/CONFIG_CLEANUP_INCOMPLETE"] || time.Since(start) > 3*time.Second {
		t.Fatalf("late open reported success or hung: %+v", diagnostics)
	}
	once.Do(func() { close(release) })
	waitSignal(t, closed)
	report.Release()
	if closes.Load() != 1 {
		t.Fatalf("late resource cleanup count=%d", closes.Load())
	}
}

func TestCandidateUncooperativeCloseIsBoundedAndNeverRetried(t *testing.T) {
	var opens, closes atomic.Int32
	host := newLifecycleHost(t, &opens, &closes)
	entered, release, finished := make(chan struct{}), make(chan struct{}), make(chan struct{})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	plan := host.plans["calendar.remote.v1"]
	plan.Open = func(context.Context) (MCPTransport, error) {
		return closeFunc(func(context.Context) error {
			closes.Add(1)
			close(entered)
			<-release
			close(finished)
			return nil
		}), nil
	}
	host.plans["calendar.remote.v1"] = plan
	_, report, diagnostics := assembleCandidate(context.Background(), lifecycleData(t, false, 1), host, false, 0, shortCandidateOptions())
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	expired, cancel := context.WithCancel(context.Background())
	cancel()
	if result := report.ReleaseContext(expired); !codes(result)["binding/CONFIG_CLEANUP_INCOMPLETE"] {
		t.Fatalf("canceled wait hid incomplete cleanup: %+v", result)
	}
	waitSignal(t, entered)
	start := time.Now()
	result := report.ReleaseContext(context.Background())
	if !codes(result)["binding/CONFIG_CLEANUP_INCOMPLETE"] || time.Since(start) > 3*time.Second {
		t.Fatalf("close was reported complete or hung: %+v", result)
	}
	once.Do(func() { close(release) })
	waitSignal(t, finished)
	report.Release()
	if closes.Load() != 1 {
		t.Fatalf("unsafe cleanup retry: %d", closes.Load())
	}
}

func TestCandidateCleanupErrorsRemainSecondaryAndSanitized(t *testing.T) {
	var opens, closes atomic.Int32
	host := newLifecycleHost(t, &opens, &closes)
	host.failActivate = "memory.vector.v1"
	host.cleanup = func(context.Context, any) error { return errors.New("SECRET provider payload") }
	created, report, diagnostics := AssembleCandidateWithReport(lifecycleData(t, true, 2), host, false, 0)
	if created != nil || len(diagnostics) != 3 || diagnostics[0].Code != "CONFIG_EXTENSION_UNRESOLVED" ||
		!codes(diagnostics)["binding/CONFIG_CLEANUP_FAILED"] || closes.Load() != 2 {
		t.Fatalf("primary failure replaced or transports leaked: %+v", diagnostics)
	}
	serialized, err := json.Marshal(diagnostics)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(serialized), "SECRET") {
		t.Fatal("cleanup error leaked raw data")
	}
	first := report.ReleaseContext(context.Background())
	first[0].Path[0] = "mutated"
	second := report.ReleaseContext(context.Background())
	if second[0].Path[0] != "extensions" {
		t.Fatal("caller mutated retained cleanup evidence")
	}
}

func TestCandidateRevisionAndResourceOwnershipAreIsolated(t *testing.T) {
	var opens, closes atomic.Int32
	host := newLifecycleHost(t, &opens, &closes)
	data := lifecycleData(t, false, 1)
	original := append([]byte(nil), data...)
	digest := sha256.Sum256(original)
	entered, release := make(chan struct{}), make(chan struct{})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	plan := host.plans["calendar.remote.v1"]
	open := plan.Open
	plan.Open = func(ctx context.Context) (MCPTransport, error) {
		close(entered)
		<-release
		return open(ctx)
	}
	host.plans["calendar.remote.v1"] = plan
	type result struct {
		report      AssemblyReport
		diagnostics []Diagnostic
	}
	done := make(chan result, 1)
	go func() {
		_, report, diagnostics := AssembleCandidateWithReport(data, host, false, 0)
		done <- result{report, diagnostics}
	}()
	waitSignal(t, entered)
	for index := range data {
		data[index] = ' '
	}
	once.Do(func() { close(release) })
	var first result
	select {
	case first = <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("candidate assembly did not complete")
	}
	if len(first.diagnostics) != 0 || first.report.Revision != hex.EncodeToString(digest[:]) {
		t.Fatalf("effective revision changed after parse: %+v %+v", first.report, first.diagnostics)
	}
	host.plans["calendar.remote.v1"] = MCPServerPlan{Binding: plan.Binding, Open: open}
	secondAgent, second, diagnostics := AssembleCandidateContext(context.Background(), original, host, false, 0)
	if len(diagnostics) != 0 || second.Revision != first.report.Revision || opens.Load() != 2 {
		t.Fatal(diagnostics)
	}
	first.report.Release()
	if closes.Load() != 1 {
		t.Fatal("first revision closed another assembly's resource")
	}
	if _, err := secondAgent.Run(context.Background(), agent.Session{ID: "second"}, "lookup"); err != nil {
		t.Fatal(err)
	}
	second.Release()
	if closes.Load() != 2 {
		t.Fatal("second assembly did not retain independent resource ownership")
	}
}

func TestCanceledCandidateDoesNotResolveOrOpenResources(t *testing.T) {
	var opens, closes atomic.Int32
	host := newLifecycleHost(t, &opens, &closes)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	created, _, diagnostics := AssembleCandidateContext(ctx, lifecycleData(t, true, 2), host, false, 0)
	if created != nil || len(diagnostics) == 0 || len(host.events()) != 0 || opens.Load() != 0 {
		t.Fatalf("canceled candidate entered preparation: %+v", diagnostics)
	}
}

func TestUncooperativeExtensionCannotPreventOtherCleanupAttempts(t *testing.T) {
	var opens, closes atomic.Int32
	host := newLifecycleHost(t, &opens, &closes)
	release := make(chan struct{})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	var extensionCloses atomic.Int32
	host.cleanup = func(context.Context, any) error {
		extensionCloses.Add(1)
		<-release
		return nil
	}
	transportClosed := make(chan struct{}, 2)
	for binding, plan := range host.plans {
		original := plan.Open
		plan.Open = func(ctx context.Context) (MCPTransport, error) {
			transport, err := original(ctx)
			return closeFunc(func(ctx context.Context) error {
				err := transport.Close(ctx)
				transportClosed <- struct{}{}
				return err
			}), err
		}
		host.plans[binding] = plan
	}
	_, report, diagnostics := assembleCandidate(context.Background(), lifecycleData(t, true, 2), host, false, 0, shortCandidateOptions())
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	result := report.ReleaseContext(context.Background())
	if !codes(result)["binding/CONFIG_CLEANUP_INCOMPLETE"] {
		t.Fatal(result)
	}
	waitSignal(t, transportClosed)
	waitSignal(t, transportClosed)
	once.Do(func() { close(release) })
	if closes.Load() != 2 {
		t.Fatalf("blocked extension prevented transport cleanup: %d", closes.Load())
	}
}
