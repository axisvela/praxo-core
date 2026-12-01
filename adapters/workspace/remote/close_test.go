package remote

import "testing"

func TestCloseRejectsQueuedOperation(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	op := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "one")

	_, err := svc.CloseSession(testContext, "alice", session.ID, "close-1")
	requireCode(t, err, CodeConflict)

	if _, err := svc.Cancel(testContext, "alice", op.ID, "cancel-1"); err != nil {
		t.Fatal(err)
	}
	closed, err := svc.CloseSession(testContext, "alice", session.ID, "close-2")
	if err != nil {
		t.Fatal(err)
	}
	if closed.State != StateClosed {
		t.Fatalf("state = %s, want closed", closed.State)
	}
}

func TestCloseRejectsRunningOperation(t *testing.T) {
	backend := newBlockingBackend(true)
	svc := NewService(backend)
	session := mustCreateSession(t, svc, "alice", "s1")
	op := mustSubmit(t, svc, "alice", session.ID, "c1", "sleep")
	go svc.Start(op.ID)
	<-backend.started

	_, err := svc.CloseSession(testContext, "alice", session.ID, "close-1")
	requireCode(t, err, CodeConflict)

	if _, err := svc.Cancel(testContext, "alice", op.ID, "cancel-1"); err != nil {
		t.Fatal(err)
	}
	<-backend.done
	closed, err := svc.CloseSession(testContext, "alice", session.ID, "close-2")
	if err != nil {
		t.Fatal(err)
	}
	if closed.State != StateClosed {
		t.Fatalf("state = %s, want closed", closed.State)
	}
}
