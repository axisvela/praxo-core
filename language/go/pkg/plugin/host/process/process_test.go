package process

import (
	"bytes"
	"context"
	"errors"
	"sync"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

func TestStartHealthInvokeRoundtrip(t *testing.T) {
	h := startFake(t)

	payload := []byte(`{"tool":"demo","args":[1,2,3]}`)
	got, err := h.Invoke(context.Background(), "tool.provider", "echo", payload)
	if err != nil {
		t.Fatalf("Invoke echo: %v", err)
	}
	if !bytes.Equal(got, payload) {
		t.Fatalf("echo payload = %q, want %q", got, payload)
	}

	_, err = h.Invoke(context.Background(), "tool.provider", "nope", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != plugin.CodeNotFound {
		t.Fatalf("unknown method error = %v, want CallError NOT_FOUND", err)
	}
}

func TestNilEnvIsIsolatedAndExplicitEnvReplaces(t *testing.T) {
	t.Setenv("PRAXO_TEST_ENV", "inherited")
	t.Setenv("PRAXO_TEST_PARENT_ONLY", "parent")

	isolated := fakeConfig(t)
	isolated.Env = nil
	host := startFakeConfig(t, isolated)
	got, err := host.Invoke(context.Background(), "tool.provider", "env", []byte("PRAXO_TEST_ENV"))
	if err != nil || string(got) != "" {
		t.Fatalf("inherited env = %q err=%v, want empty", got, err)
	}
	got, err = host.Invoke(context.Background(), "tool.provider", "env", []byte("PRAXO_TEST_PARENT_ONLY"))
	if err != nil || string(got) != "" {
		t.Fatalf("parent-only env leaked into default = %q err=%v", got, err)
	}

	replaced := fakeConfig(t, "PRAXO_TEST_ENV=replaced")
	host = startFakeConfig(t, replaced)
	got, err = host.Invoke(context.Background(), "tool.provider", "env", []byte("PRAXO_TEST_ENV"))
	if err != nil || string(got) != "replaced" {
		t.Fatalf("replaced env = %q err=%v, want replaced", got, err)
	}
	got, err = host.Invoke(context.Background(), "tool.provider", "env", []byte("PRAXO_TEST_PARENT_ONLY"))
	if err != nil || string(got) != "" {
		t.Fatalf("parent-only env leaked into replacement = %q err=%v", got, err)
	}
}

func TestInvokeTimeout(t *testing.T) {
	cfg := fakeConfig(t)
	cfg.InvokeTimeout = 150 * time.Millisecond
	h := startFakeConfig(t, cfg)

	_, err := h.Invoke(context.Background(), "tool.provider", "block", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != plugin.CodeTimeout {
		t.Fatalf("timeout error = %v, want CallError TIMEOUT", callErr)
	}

	// A timed-out invocation is terminal: the child is terminated and reaped.
	select {
	case <-h.Exited():
	case <-time.After(5 * time.Second):
		t.Fatal("child was not terminated after host invoke timeout")
	}
}

func TestInvokeContextCancel(t *testing.T) {
	h := startFake(t)

	ctx, cancel := context.WithCancel(context.Background())
	go func() {
		time.Sleep(100 * time.Millisecond)
		cancel()
	}()
	_, err := h.Invoke(ctx, "tool.provider", "block", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != CodeCanceled {
		t.Fatalf("cancel error = %v, want CallError CANCELED", err)
	}
	select {
	case <-h.Exited():
	case <-time.After(5 * time.Second):
		t.Fatal("child was not terminated after invocation cancellation")
	}
}

func TestInvokePreCanceledContextDoesNotTerminateHost(t *testing.T) {
	h := startFake(t)

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := h.Invoke(ctx, "tool.provider", "echo", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != CodeCanceled {
		t.Fatalf("pre-canceled invoke error = %v, want CallError CANCELED", err)
	}

	if err := h.Healthy(context.Background()); err != nil {
		t.Fatalf("host unhealthy after pre-send cancel: %v", err)
	}
	if _, err := h.Invoke(context.Background(), "tool.provider", "echo", []byte("ok")); err != nil {
		t.Fatalf("follow-up invoke after pre-send cancel failed: %v", err)
	}
}

type networkPolicyFunc func(context.Context, []plugin.NetworkPermission) error

func (f networkPolicyFunc) Authorize(ctx context.Context, perms []plugin.NetworkPermission) error {
	return f(ctx, perms)
}

func TestRequireNetworkWithoutPolicyFailsClosed(t *testing.T) {
	cfg := fakeConfig(t)
	cfg.RequireNetwork = true
	cfg.NetworkPermissions = []plugin.NetworkPermission{{Host: "example.com", Port: 443}}
	if _, err := New(cfg); err == nil {
		t.Fatal("New with RequireNetwork and permissions but no policy succeeded, want error")
	}
}

func TestNetworkPolicyAuthorizeCalledOnStart(t *testing.T) {
	called := false
	cfg := fakeConfig(t)
	cfg.NetworkPermissions = []plugin.NetworkPermission{{Host: "example.com", Port: 443}}
	cfg.NetworkPolicy = networkPolicyFunc(func(ctx context.Context, perms []plugin.NetworkPermission) error {
		called = true
		return nil
	})
	h, err := New(cfg)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	if err := h.Start(context.Background()); err != nil {
		t.Fatalf("Start: %v", err)
	}
	defer func() { _ = h.Stop(context.Background()) }()
	if !called {
		t.Fatal("network policy not called during Start")
	}
}

func TestBadTokenRejected(t *testing.T) {
	h, err := New(fakeConfig(t, "FAKE_EXPECT_TOKEN=not-the-host-token"))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	err = h.Start(context.Background())
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != plugin.CodeCapabilityDenied {
		t.Fatalf("Start with bad token = %v, want CallError CAPABILITY_DENIED", err)
	}

	select {
	case <-h.Exited():
	case <-time.After(3 * time.Second):
		t.Fatal("failed-start child was not reaped")
	}
}

func TestCrashDetection(t *testing.T) {
	h := startFake(t)

	if _, err := h.Invoke(context.Background(), "tool.provider", "crash", nil); err == nil {
		t.Fatal("Invoke on crashing plugin succeeded, want error")
	}

	select {
	case <-h.Exited():
	case <-time.After(3 * time.Second):
		t.Fatal("Exited channel not closed after plugin crash")
	}
	if h.ExitError() == nil {
		t.Fatal("ExitError = nil after crash, want non-nil")
	}

	_, err := h.Invoke(context.Background(), "tool.provider", "echo", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) {
		t.Fatalf("post-crash error = %v, want CallError", err)
	}
}

func TestStop(t *testing.T) {
	h := startFake(t)

	if err := h.Stop(context.Background()); err != nil {
		t.Fatalf("Stop: %v", err)
	}
	select {
	case <-h.Exited():
	default:
		t.Fatal("Exited channel open after Stop")
	}

	_, err := h.Invoke(context.Background(), "tool.provider", "echo", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != plugin.CodeNotActive {
		t.Fatalf("post-Stop error = %v, want CallError NOT_ACTIVE", err)
	}

	if err := h.Stop(context.Background()); err != nil {
		t.Fatalf("second Stop: %v", err)
	}
}

// TestCanceledInvocationTerminatesUncooperativeChild proves that a canceled
// invocation cannot leave a child that ignores cooperative shutdown running:
// the host bounds the grace window and then force-terminates and reaps it.
func TestCanceledInvocationTerminatesUncooperativeChild(t *testing.T) {
	h := startFake(t)

	ctx, cancel := context.WithCancel(context.Background())
	errCh := make(chan error, 1)
	go func() {
		_, err := h.Invoke(ctx, "tool.provider", "block", nil)
		errCh <- err
	}()
	time.Sleep(100 * time.Millisecond)
	cancel()

	err := <-errCh
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != CodeCanceled {
		t.Fatalf("canceled invoke error = %v, want CallError CANCELED", err)
	}

	select {
	case <-h.Exited():
	case <-time.After(5 * time.Second):
		t.Fatal("uncooperative child was not terminated after cancellation")
	}
	if h.ExitError() == nil {
		t.Fatal("ExitError = nil after forced termination, want non-nil")
	}
}

// TestTimeoutTerminatesAndReapsChild proves an invocation deadline terminates
// the child and reaps host goroutines rather than leaking a background call.
func TestTimeoutTerminatesAndReapsChild(t *testing.T) {
	h := startFake(t)

	ctx, cancel := context.WithTimeout(context.Background(), 150*time.Millisecond)
	defer cancel()
	start := time.Now()
	_, err := h.Invoke(ctx, "tool.provider", "block", nil)
	var callErr *plugin.CallError
	if !errors.As(err, &callErr) || callErr.Code() != plugin.CodeTimeout {
		t.Fatalf("timed-out invoke error = %v, want CallError TIMEOUT", err)
	}

	select {
	case <-h.Exited():
	case <-time.After(5 * time.Second):
		t.Fatal("child was not terminated and reaped after timeout")
	}
	if elapsed := time.Since(start); elapsed > 3*time.Second {
		t.Fatalf("timeout termination took %v; must be bounded", elapsed)
	}
	if _, err := h.Invoke(context.Background(), "tool.provider", "echo", nil); err == nil {
		t.Fatal("invoke after forced termination succeeded, want error")
	}
}

// TestHostHealthyReflectsProcessState pins the real process-host health signal
// the production assembly gates activation on: an unstarted host is unhealthy,
// a running host is healthy, and a stopped/reaped host is unhealthy again.
func TestHostHealthyReflectsProcessState(t *testing.T) {
	h, err := New(fakeConfig(t))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	if err := h.Healthy(context.Background()); err == nil {
		t.Fatal("an unstarted process host must be unhealthy")
	}
	if err := h.Start(context.Background()); err != nil {
		t.Fatalf("Start: %v", err)
	}
	if err := h.Healthy(context.Background()); err != nil {
		t.Fatalf("a running process host must be healthy: %v", err)
	}
	if err := h.Stop(context.Background()); err != nil {
		t.Fatalf("Stop: %v", err)
	}
	if err := h.Healthy(context.Background()); err == nil {
		t.Fatal("a stopped process host must be unhealthy")
	}
}

// TestConcurrentStartSpawnsOnce pins that two concurrent Start calls reserve the
// lifecycle: exactly one spawns the child, the other fails instead of starting a
// second process that would overwrite h.cmd/h.stdin.
func TestConcurrentStartSpawnsOnce(t *testing.T) {
	h, err := New(fakeConfig(t))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	t.Cleanup(func() { _ = h.Stop(context.Background()) })

	var wg sync.WaitGroup
	results := make(chan error, 2)
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			results <- h.Start(context.Background())
		}()
	}
	wg.Wait()
	close(results)

	succeeded := 0
	for err := range results {
		if err == nil {
			succeeded++
		}
	}
	if succeeded != 1 {
		t.Fatalf("concurrent Start succeeded %d times, want exactly 1", succeeded)
	}
}

// TestStopDuringStartAbandonsChild pins that a Stop racing with an in-flight
// Start does not return while a child spawned by Start keeps running: Start
// observes stopped and abandons the process, and Stop waits for Start first.
func TestStopDuringStartAbandonsChild(t *testing.T) {
	cfg := fakeConfig(t)
	entered := make(chan struct{})
	release := make(chan struct{})
	var once sync.Once
	cfg.limitInstaller = func(pid int, limits plugin.ResourceLimits) (resourceHandle, error) {
		once.Do(func() { close(entered) })
		<-release
		return nil, nil
	}
	h, err := New(cfg)
	if err != nil {
		t.Fatalf("New: %v", err)
	}

	startErr := make(chan error, 1)
	go func() { startErr <- h.Start(context.Background()) }()

	select {
	case <-entered:
	case <-time.After(5 * time.Second):
		t.Fatal("Start never reached limit installation")
	}

	stopDone := make(chan error, 1)
	go func() { stopDone <- h.Stop(context.Background()) }()
	// Give Stop time to observe the in-flight Start and begin waiting.
	time.Sleep(50 * time.Millisecond)
	close(release)

	if err := <-startErr; err == nil {
		t.Fatal("Start that raced with Stop succeeded, want error")
	}
	select {
	case err := <-stopDone:
		if err != nil {
			t.Fatalf("Stop: %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("Stop did not return after Start aborted")
	}
	select {
	case <-h.Exited():
	case <-time.After(3 * time.Second):
		t.Fatal("abandoned child was not reaped")
	}
}
