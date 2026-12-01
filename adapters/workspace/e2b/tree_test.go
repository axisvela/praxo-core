package e2b

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestUnsafeRecursiveDeleteDoesNotRemove(t *testing.T) {
	for _, entry := range []entryInfo{
		{Path: "root", Type: "directory"}, {Path: "outside"},
		{Name: "../outside"}, {Name: "."}, {Name: ""},
		{Path: "root/sub/file"}, {Path: "root/../outside"},
	} {
		t.Run(entry.Path+entry.Name, func(t *testing.T) {
			removed := 0
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch {
				case strings.HasSuffix(r.URL.Path, "/Stat"):
					json.NewEncoder(w).Encode(map[string]any{"entry": entryInfo{Path: "root", Type: "directory"}})
				case strings.HasSuffix(r.URL.Path, "/ListDir"):
					json.NewEncoder(w).Encode(map[string]any{"entries": []entryInfo{entry}})
				case strings.HasSuffix(r.URL.Path, "/Remove"):
					removed++
				}
			}))
			defer server.Close()
			s := &Session{cfg: Config{EnvdURL: server.URL}, http: server.Client()}
			if err := s.Delete(context.Background(), "root", true); err == nil || removed != 0 {
				t.Fatalf("entry=%v err=%v removed=%d", entry, err, removed)
			}
		})
	}
}

func TestRecursiveDeletePreflightFailure(t *testing.T) {
	removed := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.HasSuffix(r.URL.Path, "/Stat"):
			json.NewEncoder(w).Encode(map[string]any{"entry": entryInfo{Type: "directory"}})
		case strings.HasSuffix(r.URL.Path, "/ListDir"):
			var request struct{ Path string }
			json.NewDecoder(r.Body).Decode(&request)
			if request.Path == "root" {
				json.NewEncoder(w).Encode(map[string]any{"entries": []entryInfo{{Name: "file"}, {Name: "dir", Type: "directory"}}})
			} else {
				http.Error(w, "failed", http.StatusInternalServerError)
			}
		case strings.HasSuffix(r.URL.Path, "/Remove"):
			removed++
		}
	}))
	defer server.Close()
	s := &Session{cfg: Config{EnvdURL: server.URL}, http: server.Client()}
	if err := s.Delete(context.Background(), "root", true); err == nil || removed != 0 {
		t.Fatalf("err=%v removed=%d", err, removed)
	}
}
