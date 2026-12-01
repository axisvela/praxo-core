package remote

import "testing"

func TestCloseRequiresIdempotencyKey(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	_, err := svc.CloseSession(testContext, "alice", session.ID, "")
	requireCode(t, err, CodeInvalidArgument)
}

func TestCloseIdempotencyAndConflict(t *testing.T) {
	svc := NewService(&immediateBackend{})
	first := mustCreateSession(t, svc, "alice", "s1")
	second := mustCreateSession(t, svc, "alice", "s2")

	closed, err := svc.CloseSession(testContext, "alice", first.ID, "close-1")
	if err != nil {
		t.Fatal(err)
	}
	if closed.State != StateClosed {
		t.Fatalf("state = %s, want closed", closed.State)
	}
	again, err := svc.CloseSession(testContext, "alice", first.ID, "close-1")
	if err != nil {
		t.Fatal(err)
	}
	if again.State != StateClosed {
		t.Fatalf("state = %s, want closed", again.State)
	}
	_, err = svc.CloseSession(testContext, "alice", second.ID, "close-1")
	requireCode(t, err, CodeConflict)
}

func TestCancelRequiresIdempotencyKey(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	op := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "a")
	_, err := svc.Cancel(testContext, "alice", op.ID, "")
	requireCode(t, err, CodeInvalidArgument)
}

func TestCancelIdempotencyAndConflict(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	first := mustSubmit(t, svc, "alice", session.ID, "c1", "echo", "a")
	second := mustSubmit(t, svc, "alice", session.ID, "c2", "echo", "b")

	canceled, err := svc.Cancel(testContext, "alice", first.ID, "cancel-1")
	if err != nil {
		t.Fatal(err)
	}
	if canceled.State != OperationCanceled {
		t.Fatalf("state = %s, want canceled", canceled.State)
	}
	again, err := svc.Cancel(testContext, "alice", first.ID, "cancel-1")
	if err != nil {
		t.Fatal(err)
	}
	if again.State != OperationCanceled {
		t.Fatalf("state = %s, want canceled", again.State)
	}
	_, err = svc.Cancel(testContext, "alice", second.ID, "cancel-1")
	requireCode(t, err, CodeConflict)
}
