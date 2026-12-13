// Package service is an experimental, local-only portable-config service.
// It is intentionally narrow: the caller supplies trusted bindings, and the
// definition never supplies URLs, commands, or module paths.
package service

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"

	"github.com/axisvela/praxo-core/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core/v2/pkg/agent"
)

const maxRequestBytes = 1 << 20

// Service owns one assembled, governed agent.
type Service struct {
	agent *agent.Agent
}

// New assembles one definition with trusted host bindings.
func New(config []byte, binder portableconfig.Binder, allowNoPolicy bool, maxStepsCeiling int) (*Service, error) {
	created, diagnostics := portableconfig.AssembleWithBinder(config, binder, allowNoPolicy, maxStepsCeiling)
	if len(diagnostics) > 0 {
		first := diagnostics[0]
		return nil, fmt.Errorf("%s: %s", first.Code, first.Message)
	}
	return &Service{agent: created}, nil
}

// Handler serves POST /run with a JSON {"prompt": "..."} body.
func (s *Service) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/run", s.run)
	return mux
}

type runRequest struct {
	Prompt string `json:"prompt"`
}

type runResponse struct {
	Output string `json:"output"`
	Steps  int    `json:"steps"`
}

type errorResponse struct {
	Error string `json:"error"`
}

func (s *Service) run(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, errorResponse{Error: "method not allowed"})
		return
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, maxRequestBytes+1))
	if err != nil || len(body) > maxRequestBytes {
		writeJSON(w, http.StatusRequestEntityTooLarge, errorResponse{Error: "request too large"})
		return
	}
	var request runRequest
	if err := json.Unmarshal(body, &request); err != nil {
		writeJSON(w, http.StatusBadRequest, errorResponse{Error: "invalid request"})
		return
	}
	prompt := strings.TrimSpace(request.Prompt)
	if prompt == "" {
		writeJSON(w, http.StatusBadRequest, errorResponse{Error: "prompt is required"})
		return
	}
	result, err := s.agent.RunWithContext(r.Context(), agent.Session{ID: "service"}, prompt, nil)
	if err != nil {
		writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "run failed"})
		return
	}
	writeJSON(w, http.StatusOK, runResponse{Output: result.Output, Steps: result.Steps})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("content-type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

// ErrNotLocal is returned by ListenAndServe when the bind address is not a
// loopback address. Network serving is intentionally limited to local use.
var ErrNotLocal = errors.New("service: listen address must be loopback")

// ListenAndServe is a local-only convenience wrapper. Production hosting,
// authentication, TLS, and multi-tenant isolation are explicitly out of scope.
func (s *Service) ListenAndServe(address string) error {
	host := address
	if index := strings.LastIndex(address, ":"); index >= 0 {
		host = address[:index]
	}
	if host != "127.0.0.1" && host != "localhost" && host != "[::1]" {
		return ErrNotLocal
	}
	server := &http.Server{Addr: address, Handler: s.Handler()}
	return server.ListenAndServe()
}
