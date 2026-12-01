package remote

import (
	"encoding/json"
	"os"
	"sort"
	"testing"
)

type protocolFixture struct {
	Candidate struct {
		ProtocolVersion string   `json:"protocolVersion"`
		Capabilities    []string `json:"capabilities"`
		SessionStates   []string `json:"sessionStates"`
		OperationStates []string `json:"operationStates"`
		ErrorCodes      []string `json:"errorCodes"`
	} `json:"candidate"`
	Examples struct {
		CreateSessionRequest CreateSessionRequest `json:"createSessionRequest"`
		Session              Session              `json:"session"`
		SubmitCommandRequest SubmitCommandRequest `json:"submitCommandRequest"`
		OperationSucceeded   Operation            `json:"operationSucceeded"`
		Error                struct {
			Error Error `json:"error"`
		} `json:"error"`
	} `json:"examples"`
}

func loadProtocolFixture(t *testing.T) protocolFixture {
	t.Helper()
	data, err := os.ReadFile("testdata/protocol.json")
	if err != nil {
		t.Fatal(err)
	}
	var fixture protocolFixture
	if err := json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	return fixture
}

func assertStringSet(t *testing.T, name string, got, want []string) {
	t.Helper()
	if len(got) != len(want) {
		t.Fatalf("%s has %d values, want %d", name, len(got), len(want))
	}
	sortedGot := append([]string(nil), got...)
	sortedWant := append([]string(nil), want...)
	sort.Strings(sortedGot)
	sort.Strings(sortedWant)
	for i := range sortedGot {
		if sortedGot[i] != sortedWant[i] {
			t.Fatalf("%s[%d] = %q, want %q", name, i, sortedGot[i], sortedWant[i])
		}
		if i > 0 && sortedGot[i] == sortedGot[i-1] {
			t.Fatalf("%s contains duplicate %q", name, sortedGot[i])
		}
	}
}

func TestProtocolFixtureMatchesRuntime(t *testing.T) {
	fixture := loadProtocolFixture(t)
	if fixture.Candidate.ProtocolVersion != ProtocolVersion {
		t.Fatalf("protocol version = %q, want %q", fixture.Candidate.ProtocolVersion, ProtocolVersion)
	}
	assertStringSet(t, "capabilities", fixture.Candidate.Capabilities, supportedCapabilities())
	assertStringSet(t, "session states", fixture.Candidate.SessionStates, []string{
		string(StateCreating), string(StateReady), string(StateClosing), string(StateClosed),
		string(StateExpired), string(StateFailed), string(StateCleanupUnknown),
	})
	assertStringSet(t, "operation states", fixture.Candidate.OperationStates, []string{
		string(OperationQueued), string(OperationRunning), string(OperationCancelRequested),
		string(OperationSucceeded), string(OperationFailed), string(OperationCanceled),
		string(OperationOutcomeUnknown),
	})
	assertStringSet(t, "error codes", fixture.Candidate.ErrorCodes, []string{
		string(CodeInvalidArgument), string(CodeUnauthenticated), string(CodePermissionDenied),
		string(CodeNotFound), string(CodeConflict), string(CodeCapabilityUnsupported),
		string(CodeResourceExhausted), string(CodeUnavailable), string(CodeDeadlineExceeded),
		string(CodeOutcomeUnknown),
	})
}

func TestProtocolExamplesRoundTrip(t *testing.T) {
	fixture := loadProtocolFixture(t)
	example := fixture.Examples
	if example.CreateSessionRequest.IdempotencyKey == "" || example.CreateSessionRequest.TTLMS <= 0 {
		t.Fatalf("create request = %#v", example.CreateSessionRequest)
	}
	if example.Session.ID == "" || example.Session.State != StateReady || example.Session.CreatedAt.IsZero() {
		t.Fatalf("session = %#v", example.Session)
	}
	if example.SubmitCommandRequest.IdempotencyKey == "" || len(example.SubmitCommandRequest.Argv) == 0 {
		t.Fatalf("submit request = %#v", example.SubmitCommandRequest)
	}
	if example.OperationSucceeded.State != OperationSucceeded || example.OperationSucceeded.ExitCode == nil {
		t.Fatalf("operation = %#v", example.OperationSucceeded)
	}
	if example.Error.Error.Code != CodeOutcomeUnknown || example.Error.Error.OperationID == "" {
		t.Fatalf("error = %#v", example.Error.Error)
	}

	svc := NewService(&immediateBackend{})
	session, err := svc.CreateSession(testContext, "alice", example.CreateSessionRequest)
	if err != nil {
		t.Fatal(err)
	}
	assertStringSet(t, "created capabilities", session.Capabilities, example.CreateSessionRequest.Capabilities)
	op, err := svc.SubmitCommand(testContext, "alice", session.ID, example.SubmitCommandRequest)
	if err != nil {
		t.Fatal(err)
	}
	svc.Start(op.ID)
	final, err := svc.GetOperation(testContext, "alice", op.ID)
	if err != nil {
		t.Fatal(err)
	}
	if final.State != OperationSucceeded || final.ExitCode == nil || *final.ExitCode != 0 {
		t.Fatalf("final = %#v", final)
	}
	if final.Stdout != example.OperationSucceeded.Stdout {
		t.Fatalf("stdout = %q, want %q", final.Stdout, example.OperationSucceeded.Stdout)
	}
}
