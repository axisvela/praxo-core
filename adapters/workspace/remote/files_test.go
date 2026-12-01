package remote

import (
	"net/http/httptest"
	"testing"
)

func TestFileRoundTripAndList(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")

	entry, err := svc.WriteFile(testContext, "alice", session.ID, "work/note.txt", []byte("hello"))
	if err != nil {
		t.Fatal(err)
	}
	if entry.Path != "work/note.txt" || entry.Size != 5 || entry.IsDir {
		t.Fatalf("entry = %#v", entry)
	}
	data, readEntry, err := svc.ReadFile(testContext, "alice", session.ID, "work/note.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "hello" || readEntry.Size != 5 {
		t.Fatalf("data = %q entry = %#v", data, readEntry)
	}
	root, err := svc.ListEntries(testContext, "alice", session.ID, "")
	if err != nil {
		t.Fatal(err)
	}
	if len(root) != 1 || root[0].Path != "work" || !root[0].IsDir {
		t.Fatalf("root = %#v", root)
	}
	nested, err := svc.ListEntries(testContext, "alice", session.ID, "work")
	if err != nil {
		t.Fatal(err)
	}
	if len(nested) != 1 || nested[0].Path != "work/note.txt" || nested[0].IsDir {
		t.Fatalf("nested = %#v", nested)
	}
}

func TestFilePathContainment(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	for _, target := range []string{"../escape", "/absolute", "C:/win", `a\b`, "..", "."} {
		_, err := svc.WriteFile(testContext, "alice", session.ID, target, []byte("x"))
		requireCode(t, err, CodeInvalidArgument)
	}
	root, err := svc.ListEntries(testContext, "alice", session.ID, "")
	if err != nil {
		t.Fatal(err)
	}
	if len(root) != 0 {
		t.Fatalf("root = %#v, want empty", root)
	}
}

func TestFileCapabilityDenied(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session, err := svc.CreateSession(testContext, "alice", CreateSessionRequest{
		IdempotencyKey: "s1",
		TTLMS:          60000,
		Capabilities:   []string{CapabilityCommandsRun},
	})
	if err != nil {
		t.Fatal(err)
	}
	_, err = svc.WriteFile(testContext, "alice", session.ID, "note.txt", []byte("x"))
	requireCode(t, err, CodePermissionDenied)
	_, _, err = svc.ReadFile(testContext, "alice", session.ID, "note.txt")
	requireCode(t, err, CodePermissionDenied)
}

func TestFileSizeLimit(t *testing.T) {
	svc := NewService(&immediateBackend{})
	session := mustCreateSession(t, svc, "alice", "s1")
	data := make([]byte, (4<<20)+1)
	_, err := svc.WriteFile(testContext, "alice", session.ID, "large.bin", data)
	requireCode(t, err, CodeResourceExhausted)
}

func TestFileSessionIsolation(t *testing.T) {
	svc := NewService(&immediateBackend{})
	first := mustCreateSession(t, svc, "alice", "s1")
	second := mustCreateSession(t, svc, "alice", "s2")
	if _, err := svc.WriteFile(testContext, "alice", first.ID, "shared.txt", []byte("first")); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.WriteFile(testContext, "alice", second.ID, "shared.txt", []byte("second")); err != nil {
		t.Fatal(err)
	}
	firstData, _, err := svc.ReadFile(testContext, "alice", first.ID, "shared.txt")
	if err != nil {
		t.Fatal(err)
	}
	secondData, _, err := svc.ReadFile(testContext, "alice", second.ID, "shared.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(firstData) != "first" || string(secondData) != "second" {
		t.Fatalf("first = %q second = %q", firstData, secondData)
	}
}

func TestHTTPFileRoundTrip(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")

	session, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	entry, err := client.WriteFile(testContext, session.ID, "work/note.txt", []byte("hello"))
	if err != nil {
		t.Fatal(err)
	}
	if entry.Path != "work/note.txt" || entry.Size != 5 {
		t.Fatalf("entry = %#v", entry)
	}
	data, readEntry, err := client.ReadFile(testContext, session.ID, "work/note.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "hello" || readEntry.Size != 5 {
		t.Fatalf("data = %q entry = %#v", data, readEntry)
	}
	entries, err := client.ListEntries(testContext, session.ID, "work")
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Path != "work/note.txt" {
		t.Fatalf("entries = %#v", entries)
	}
	_, _, err = client.ReadFile(testContext, session.ID, "../escape")
	requireCode(t, err, CodeInvalidArgument)
}
