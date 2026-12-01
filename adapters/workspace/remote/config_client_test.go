package remote

import (
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"github.com/axisvela/praxo-core/v2/pkg/sandbox"
)

func testConfig(endpoint string) Config {
	return Config{
		Endpoint:       endpoint,
		SessionMode:    SessionModeCreate,
		TTL:            time.Minute,
		Cleanup:        CleanupDestroy,
		Files:          FilesReadWrite,
		Execute:        true,
		Network:        NetworkDeny,
		CommandTimeout: 10 * time.Second,
		MaxOutputBytes: 1 << 20,
	}
}

func TestOpenFromConfigCreatesGovernedSession(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")

	session, err := client.Open(testContext, testConfig(server.URL), "open-create")
	if err != nil {
		t.Fatal(err)
	}
	metadata, err := client.GetSession(testContext, session.ID())
	if err != nil {
		t.Fatal(err)
	}
	for _, capability := range []string{CapabilityFilesRead, CapabilityFilesWrite, CapabilityCommandsRun} {
		if !containsString(metadata.Capabilities, capability) {
			t.Fatalf("capabilities = %#v, missing %s", metadata.Capabilities, capability)
		}
	}
	if err := session.Write(testContext, "note.txt", []byte("hello")); err != nil {
		t.Fatal(err)
	}
	result, err := session.Run(testContext, sandbox.Spec{}, []string{"echo", "ok"})
	if err != nil {
		t.Fatal(err)
	}
	if result.Stdout != "echo ok" {
		t.Fatalf("stdout = %q", result.Stdout)
	}
}

func TestOpenFromConfigAttaches(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{"token": "alice"})))
	defer server.Close()
	client := newTestClient(t, server.URL, "token")

	created, err := client.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	cfg := testConfig(server.URL)
	cfg.SessionMode = SessionModeAttach
	cfg.SessionID = created.ID
	cfg.Cleanup = CleanupDetach
	session, err := client.Open(testContext, cfg, "")
	if err != nil {
		t.Fatal(err)
	}
	if err := session.Write(testContext, "attached.txt", []byte("ok")); err != nil {
		t.Fatal(err)
	}
}

func TestAttachRequiresMatchingPrincipal(t *testing.T) {
	svc := NewService(&immediateBackend{})
	server := httptest.NewServer(NewHandler(svc, NewBearerAuthenticator(map[string]Principal{
		"alice-token": "alice",
		"bob-token":   "bob",
	})))
	defer server.Close()
	alice := newTestClient(t, server.URL, "alice-token")
	bob := newTestClient(t, server.URL, "bob-token")

	created, err := alice.CreateSession(testContext, CreateSessionRequest{IdempotencyKey: "s1", TTLMS: 60000})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := bob.AttachSession(testContext, created.ID); err == nil {
		t.Fatal("expected cross-principal attach to fail")
	} else {
		requireCode(t, err, CodeNotFound)
	}
}

func TestOpenFromConfigRejectsInvalidConfig(t *testing.T) {
	base, err := url.Parse("https://workspace.example.com")
	if err != nil {
		t.Fatal(err)
	}
	client, err := NewClient(ClientConfig{BaseURL: base, Token: "token"})
	if err != nil {
		t.Fatal(err)
	}
	cfg := testConfig("https://workspace.example.com")
	cfg.Network = "allow"
	if _, err := client.Open(testContext, cfg, "key"); err == nil {
		t.Fatal("expected invalid config to fail")
	}
}

func containsString(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}
