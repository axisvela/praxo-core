package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"time"

	"github.com/axisvela/praxo-core-go/adapters/kelivela"
)

func main() {
	if err := run(context.Background()); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(ctx context.Context) error {
	files := map[string][]byte{}
	closed := false
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		target := r.URL.Query().Get("path")
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes":
			writeJSON(w, map[string]any{"id": "sbx-demo", "state": "creating"})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/sandboxes/sbx-demo":
			state := "ready"
			if closed {
				state = "closed"
			}
			writeJSON(w, map[string]any{"id": "sbx-demo", "state": state})
		case r.Method == http.MethodPut && r.URL.Path == "/sandbox/v1/sandboxes/sbx-demo/files":
			var body map[string]string
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				http.Error(w, err.Error(), http.StatusBadRequest)
				return
			}
			data, err := base64.StdEncoding.DecodeString(body["contentBase64"])
			if err != nil {
				http.Error(w, err.Error(), http.StatusBadRequest)
				return
			}
			files[target] = data
			writeJSON(w, map[string]any{"path": target, "name": target, "size": len(data)})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/sandboxes/sbx-demo/files":
			writeJSON(w, map[string]any{
				"path":          target,
				"contentBase64": base64.StdEncoding.EncodeToString(files[target]),
			})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/sandboxes/sbx-demo/entries":
			entries := make([]map[string]any, 0, len(files))
			for name, data := range files {
				entries = append(entries, map[string]any{
					"path": name, "name": name, "size": len(data),
				})
			}
			writeJSON(w, map[string]any{"entries": entries})
		case r.Method == http.MethodDelete:
			delete(files, target)
			w.WriteHeader(http.StatusNoContent)
		case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes/sbx-demo/operations":
			writeJSON(w, map[string]any{"id": "op-demo", "state": "queued"})
		case r.Method == http.MethodGet && r.URL.Path == "/sandbox/v1/operations/op-demo":
			writeJSON(w, map[string]any{
				"id": "op-demo", "state": "succeeded", "exitCode": 0,
				"stdout": "ok\n",
			})
		case r.Method == http.MethodPost && r.URL.Path == "/sandbox/v1/sandboxes/sbx-demo/close":
			closed = true
			writeJSON(w, map[string]any{"id": "sbx-demo", "state": "closed"})
		default:
			w.WriteHeader(http.StatusNotFound)
			writeJSON(w, map[string]any{
				"error": map[string]any{"code": "NOT_FOUND", "message": "missing"},
			})
		}
	}))
	defer server.Close()

	client, err := kelivela.New(kelivela.Config{
		Endpoint:        server.URL,
		Token:           "demo-token",
		TemplateID:      "go",
		TemplateVersion: "1.25",
		TTL:             time.Minute,
		Cleanup:         kelivela.CleanupDestroy,
	})
	if err != nil {
		return err
	}
	session, err := client.Open(ctx, "open-demo")
	if err != nil {
		return err
	}
	if err := session.Write(ctx, "notes.txt", []byte("hello from KELIVELA")); err != nil {
		return err
	}
	data, err := session.Read(ctx, "notes.txt")
	if err != nil {
		return err
	}
	if string(data) != "hello from KELIVELA" {
		return fmt.Errorf("unexpected content: %q", data)
	}
	entries, err := session.List(ctx, "")
	if err != nil {
		return err
	}
	if len(entries) != 1 || entries[0].Name != "notes.txt" {
		return fmt.Errorf("unexpected entries: %+v", entries)
	}
	result, err := session.Execute(ctx, []string{"sh", "-c", "printf ok"}, "")
	if err != nil {
		return err
	}
	if result.Stdout != "ok\n" {
		return fmt.Errorf("unexpected output: %q", result.Stdout)
	}
	if err := session.Close(ctx); err != nil {
		return err
	}
	if !closed {
		return fmt.Errorf("close was not confirmed")
	}
	fmt.Println("kelivela example: ok")
	return nil
}

func writeJSON(w http.ResponseWriter, value any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(value)
}
