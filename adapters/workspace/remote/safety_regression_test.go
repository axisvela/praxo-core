package remote

import "testing"

func TestSubmitRejectsSessionWithoutExecuteCapability(t *testing.T) {
	backend := &immediateBackend{}
	svc := NewService(backend)
	session, err := svc.CreateSession(testContext, "alice", CreateSessionRequest{
		IdempotencyKey: "read-only",
		TTLMS:          60000,
		Capabilities:   []string{CapabilityFilesRead},
	})
	if err != nil {
		t.Fatal(err)
	}
	op, err := svc.SubmitCommand(testContext, "alice", session.ID, SubmitCommandRequest{
		IdempotencyKey: "command",
		Argv:           []string{"echo", "denied"},
	})
	if err == nil {
		svc.Start(op.ID)
	}
	if backend.calls.Load() != 0 {
		t.Errorf("backend calls = %d, want 0", backend.calls.Load())
	}
	requireCode(t, err, CodePermissionDenied)
}

func TestCloseRejectsUnconfirmedStop(t *testing.T) {
	backend := newBlockingBackend(false)
	svc := NewService(backend)
	session := mustCreateSession(t, svc, "alice", "session")
	if _, err := svc.WriteFile(testContext, "alice", session.ID, "note.txt", []byte("keep"), ""); err != nil {
		t.Fatal(err)
	}
	op := mustSubmit(t, svc, "alice", session.ID, "command", "sleep")
	finished := make(chan struct{})
	go func() {
		defer close(finished)
		svc.Start(op.ID)
	}()
	t.Cleanup(func() {
		close(backend.release)
		<-finished
	})
	<-backend.started
	unknown, err := svc.Cancel(testContext, "alice", op.ID, "cancel")
	if err != nil {
		t.Fatal(err)
	}
	if unknown.State != OperationOutcomeUnknown {
		t.Fatalf("state = %s, want outcome_unknown", unknown.State)
	}

	_, err = svc.CloseSession(testContext, "alice", session.ID, "close")
	requireCode(t, err, CodeConflict)
	current, err := svc.GetSession(testContext, "alice", session.ID)
	if err != nil {
		t.Fatal(err)
	}
	if current.State != StateReady {
		t.Fatalf("session state = %s, want ready", current.State)
	}
	data, _, err := svc.ReadFile(testContext, "alice", session.ID, "note.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "keep" {
		t.Fatalf("file = %q, want keep", data)
	}
}

func TestSubmitIdempotencyBindsSession(t *testing.T) {
	backend := &immediateBackend{}
	svc := NewService(backend)
	first := mustCreateSession(t, svc, "alice", "session-1")
	second := mustCreateSession(t, svc, "alice", "session-2")
	req := SubmitCommandRequest{IdempotencyKey: "command", Argv: []string{"echo", "one"}}
	original, err := svc.SubmitCommand(testContext, "alice", first.ID, req)
	if err != nil {
		t.Fatal(err)
	}
	for _, target := range []string{second.ID, "missing-session"} {
		t.Run(target, func(t *testing.T) {
			replayed, err := svc.SubmitCommand(testContext, "alice", target, req)
			if err == nil {
				t.Fatalf("target %s returned operation %s for session %s", target, replayed.ID, replayed.SessionID)
			}
			requireCode(t, err, CodeConflict)
		})
	}
	replayed, err := svc.SubmitCommand(testContext, "alice", first.ID, req)
	if err != nil {
		t.Fatal(err)
	}
	if replayed.ID != original.ID || replayed.SessionID != first.ID {
		t.Fatalf("same-session replay = %#v, want original %s", replayed, original.ID)
	}
	if backend.calls.Load() != 0 {
		t.Fatalf("backend calls = %d, want 0", backend.calls.Load())
	}
}
