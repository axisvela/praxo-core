package remote

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

var testContext = context.Background()

type immediateBackend struct {
	calls     atomic.Int32
	stopCalls atomic.Int32
}

func (b *immediateBackend) Execute(_ context.Context, req ExecRequest) (ExecResult, error) {
	b.calls.Add(1)
	return ExecResult{ExitCode: 0, Stdout: strings.Join(req.Argv, " ")}, nil
}

func (b *immediateBackend) Stop(context.Context, string, string) (bool, error) {
	b.stopCalls.Add(1)
	return true, nil
}

type blockingBackend struct {
	calls    atomic.Int32
	effects  atomic.Int32
	confirm  bool
	started  chan struct{}
	done     chan struct{}
	release  chan struct{}
	startOne sync.Once
	doneOnce sync.Once
}

func newBlockingBackend(confirm bool) *blockingBackend {
	return &blockingBackend{
		confirm: confirm,
		started: make(chan struct{}),
		done:    make(chan struct{}),
		release: make(chan struct{}),
	}
}

func (b *blockingBackend) Execute(_ context.Context, _ ExecRequest) (ExecResult, error) {
	b.calls.Add(1)
	b.startOne.Do(func() { close(b.started) })
	<-b.release
	if !b.confirm {
		b.effects.Add(1)
	}
	b.doneOnce.Do(func() { close(b.done) })
	return ExecResult{ExitCode: 0}, nil
}

func (b *blockingBackend) Stop(context.Context, string, string) (bool, error) {
	if !b.confirm {
		return false, nil
	}
	close(b.release)
	return true, nil
}

func mustCreateSession(t *testing.T, svc *Service, principal Principal, key string) Session {
	t.Helper()
	session, err := svc.CreateSession(testContext, principal, CreateSessionRequest{IdempotencyKey: key, TTLMS: 60000})
	if err != nil {
		t.Fatalf("create session: %v", err)
	}
	return session
}

func mustSubmit(t *testing.T, svc *Service, principal Principal, sessionID, key string, argv ...string) Operation {
	t.Helper()
	op, err := svc.SubmitCommand(testContext, principal, sessionID, SubmitCommandRequest{IdempotencyKey: key, Argv: argv})
	if err != nil {
		t.Fatalf("submit command: %v", err)
	}
	return op
}

func requireCode(t *testing.T, err error, want ErrorCode) {
	t.Helper()
	code, ok := ErrorCodeOf(err)
	if !ok || code != want {
		t.Fatalf("error = %v, want code %s", err, want)
	}
}

func TestConfigValidation(t *testing.T) {
	valid := Config{
		Endpoint:       "https://workspace.example.com",
		SessionMode:    SessionModeCreate,
		TTL:            time.Minute,
		Cleanup:        CleanupDestroy,
		Files:          FilesRead,
		Network:        NetworkDeny,
		CommandTimeout: 10 * time.Second,
		MaxOutputBytes: 1 << 20,
	}
	if err := valid.Validate(); err != nil {
		t.Fatalf("valid config rejected: %v", err)
	}
	cases := map[string]Config{
		"insecure remote":  {Endpoint: "http://workspace.example.com", SessionMode: SessionModeCreate, TTL: time.Minute, Cleanup: CleanupDestroy, Files: FilesRead, Network: NetworkDeny, CommandTimeout: time.Second, MaxOutputBytes: 1024},
		"missing session":  {Endpoint: "https://x.example.com", SessionMode: SessionModeAttach, TTL: time.Minute, Cleanup: CleanupDetach, Files: FilesRead, Network: NetworkDeny, CommandTimeout: time.Second, MaxOutputBytes: 1024},
		"detach on create": {Endpoint: "https://x.example.com", SessionMode: SessionModeCreate, TTL: time.Minute, Cleanup: CleanupDetach, Files: FilesRead, Network: NetworkDeny, CommandTimeout: time.Second, MaxOutputBytes: 1024},
		"allow network":    {Endpoint: "https://x.example.com", SessionMode: SessionModeCreate, TTL: time.Minute, Cleanup: CleanupDestroy, Files: FilesRead, Network: "allow", CommandTimeout: time.Second, MaxOutputBytes: 1024},
		"zero ttl":         {Endpoint: "https://x.example.com", SessionMode: SessionModeCreate, TTL: 0, Cleanup: CleanupDestroy, Files: FilesRead, Network: NetworkDeny, CommandTimeout: time.Second, MaxOutputBytes: 1024},
	}
	for name, cfg := range cases {
		if err := cfg.Validate(); err == nil {
			t.Fatalf("%s: expected validation error", name)
		}
	}
}

func TestQueuedCancelPreventsBackendExecution(t *testing.T) {
	backend := &immediateBackend{}
	svc := NewService(backend)
	session := mustCreateSession(t, svc, "alice", "s1")
	op := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "hi")

	canceled, err := svc.Cancel(testContext, "alice", op.ID, "cancel-key")
	if err != nil {
		t.Fatal(err)
	}
	if canceled.State != OperationCanceled {
		t.Fatalf("state = %s, want canceled", canceled.State)
	}
	svc.Start(op.ID)
	if backend.calls.Load() != 0 || backend.stopCalls.Load() != 0 {
		t.Fatalf("backend calls = %d stops = %d, want 0", backend.calls.Load(), backend.stopCalls.Load())
	}
}

func TestRunningCancelWaitsForConfirmedStop(t *testing.T) {
	backend := newBlockingBackend(true)
	svc := NewService(backend)
	session := mustCreateSession(t, svc, "alice", "s1")
	op := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "hi")
	go svc.Start(op.ID)
	<-backend.started

	canceled, err := svc.Cancel(testContext, "alice", op.ID, "cancel-key")
	if err != nil {
		t.Fatal(err)
	}
	if canceled.State != OperationCanceled {
		t.Fatalf("state = %s, want canceled", canceled.State)
	}
	<-backend.done
	final, err := svc.GetOperation(testContext, "alice", op.ID)
	if err != nil {
		t.Fatal(err)
	}
	if final.State != OperationCanceled {
		t.Fatalf("final state = %s, want canceled", final.State)
	}
	if backend.effects.Load() != 0 {
		t.Fatalf("effects = %d, want 0", backend.effects.Load())
	}
}

func TestUnconfirmedStopIsNotReportedAsCanceled(t *testing.T) {
	backend := newBlockingBackend(false)
	svc := NewService(backend)
	session := mustCreateSession(t, svc, "alice", "s1")
	op := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "hi")
	go svc.Start(op.ID)
	<-backend.started

	unknown, err := svc.Cancel(testContext, "alice", op.ID, "cancel-key")
	if err != nil {
		t.Fatal(err)
	}
	if unknown.State != OperationOutcomeUnknown {
		t.Fatalf("state = %s, want outcome_unknown", unknown.State)
	}
	close(backend.release)
	<-backend.done
	final, err := svc.GetOperation(testContext, "alice", op.ID)
	if err != nil {
		t.Fatal(err)
	}
	if final.State != OperationOutcomeUnknown {
		t.Fatalf("final state = %s, want outcome_unknown", final.State)
	}
}

func TestIdempotentSubmitAndConflict(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	first := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "a")
	second := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "a")
	if first.ID != second.ID {
		t.Fatalf("ids = %s and %s, want equal", first.ID, second.ID)
	}
	_, err := svc.SubmitCommand(testContext, "alice", session.ID, SubmitCommandRequest{IdempotencyKey: "c1", Argv: []string{"echo", "b"}})
	requireCode(t, err, CodeConflict)
}

func TestOwnershipIsolation(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	op := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "a")

	_, err := svc.GetSession(testContext, "bob", session.ID)
	requireCode(t, err, CodeNotFound)
	_, err = svc.SubmitCommand(testContext, "bob", session.ID, SubmitCommandRequest{IdempotencyKey: "c2", Argv: []string{"echo"}})
	requireCode(t, err, CodeNotFound)
	_, err = svc.GetOperation(testContext, "bob", op.ID)
	requireCode(t, err, CodeNotFound)
	_, err = svc.Cancel(testContext, "bob", op.ID, "cancel-bob")
	requireCode(t, err, CodeNotFound)
}

func TestUnsupportedCapability(t *testing.T) {
	svc := NewService(&immediateBackend{})
	_, err := svc.CreateSession(testContext, "alice", CreateSessionRequest{
		IdempotencyKey: "s1",
		TTLMS:          60000,
		Capabilities:   []string{"tty"},
	})
	requireCode(t, err, CodeCapabilityUnsupported)
}

func TestExpiredSessionRejectsNewOperations(t *testing.T) {
	svc := NewService(&immediateBackend{})
	current := time.Now().UTC()
	svc.now = func() time.Time { return current }
	session := mustCreateSession(t, svc, "alice", "s1")
	current = current.Add(61 * time.Second)
	_, err := svc.SubmitCommand(testContext, "alice", session.ID, SubmitCommandRequest{IdempotencyKey: "c1", Argv: []string{"echo"}})
	requireCode(t, err, CodeConflict)
}

func newTestClient(t *testing.T, serverURL, token string) *Client {
	t.Helper()
	parsed, err := url.Parse(serverURL)
	if err != nil {
		t.Fatal(err)
	}
	client, err := NewClient(ClientConfig{BaseURL: parsed, Token: token})
	if err != nil {
		t.Fatal(err)
	}
	return client
}

func waitOperation(t *testing.T, client *Client, id string) Operation {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		op, err := client.GetOperation(testContext, id)
		if err != nil {
			t.Fatal(err)
		}
		if op.State.terminal() {
			return op
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("operation %s did not reach a terminal state", id)
	return Operation{}
}

func TestHTTPRoundTrip(t *testing.T) {
	backend := &immediateBackend{}
	svc := NewService(backend)
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")

	info, err := client.Info(testContext)
	if err != nil {
		t.Fatal(err)
	}
	if info.ProtocolVersion != ProtocolVersion {
		t.Fatalf("protocol = %s, want %s", info.ProtocolVersion, ProtocolVersion)
	}
	session, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s-http", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	op, err := client.SubmitCommand(testContext, session.ID, SubmitCommandRequest{IdempotencyKey: "c-http", Argv: []string{"echo", "hi"}})
	if err != nil {
		t.Fatal(err)
	}
	final := waitOperation(t, client, op.ID)
	if final.State != OperationSucceeded {
		t.Fatalf("state = %s, want succeeded", final.State)
	}
	if final.Stdout != "echo hi" {
		t.Fatalf("stdout = %q", final.Stdout)
	}
}

func TestHTTPRequiresAuthentication(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "wrong")
	_, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	requireCode(t, err, CodeUnauthenticated)
}

func TestHTTPIdempotentRetryReusesOperation(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")
	session, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	req := SubmitCommandRequest{IdempotencyKey: "c1", Argv: []string{"echo", "a"}}
	first, err := client.SubmitCommand(testContext, session.ID, req)
	if err != nil {
		t.Fatal(err)
	}
	second, err := client.SubmitCommand(testContext, session.ID, req)
	if err != nil {
		t.Fatal(err)
	}
	if first.ID != second.ID {
		t.Fatalf("ids = %s and %s, want equal", first.ID, second.ID)
	}
}

func TestClientDoesNotFollowRedirects(t *testing.T) {
	var hits atomic.Int32
	target := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		hits.Add(1)
	}))
	defer target.Close()
	redirect := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL, http.StatusFound)
	}))
	defer redirect.Close()

	client := newTestClient(t, redirect.URL, "token")
	_, err := client.Info(testContext)
	if err == nil {
		t.Fatal("expected redirect to fail")
	}
	if hits.Load() != 0 {
		t.Fatalf("redirect target hits = %d, want 0", hits.Load())
	}
}
