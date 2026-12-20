// Package service is an experimental, local-only portable-config service.
// It is intentionally narrow: the caller supplies trusted bindings, and the
// definition never supplies URLs, commands, or module paths.
package service

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/axisvela/praxo-core-go/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
)

const (
	maxRequestBytes      = 1 << 20
	maxConfigBytes       = 1 << 20
	bodyReadTimeout      = 5 * time.Second
	defaultRunTimeout    = 30 * time.Second
	defaultMaxConcurrent = 8
)

// Options hardens the local prototype. They are not a production hosting
// contract: authentication is a single bearer token, and there is no tenant
// isolation or remote extension installation.
type Options struct {
	BearerToken     string
	RunTimeout      time.Duration
	BodyReadTimeout time.Duration
	MaxConcurrent   int
}

type assembled struct {
	agent *agent.Agent
	// dispose releases extension resources owned by this assembly.
	dispose func()

	mu       sync.Mutex
	refs     int
	retired  bool
	disposed bool
}

func (a *assembled) acquire() bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.disposed {
		return false
	}
	a.refs++
	return true
}

func (a *assembled) releaseRef() {
	dispose := a.markReleased()
	if dispose != nil {
		dispose()
	}
}

func (a *assembled) retire() {
	dispose := a.markRetired()
	if dispose != nil {
		dispose()
	}
}

func (a *assembled) markReleased() func() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.refs--
	if a.refs == 0 && a.retired && !a.disposed {
		a.disposed = true
		return a.dispose
	}
	return nil
}

func (a *assembled) markRetired() func() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.retired = true
	if a.refs == 0 && !a.disposed {
		a.disposed = true
		return a.dispose
	}
	return nil
}

// Service owns one assembled, governed agent.
type Service struct {
	agent           atomic.Pointer[assembled]
	binder          portableconfig.Binder
	allowNoPolicy   bool
	maxStepsCeiling int
	bearerToken     string
	runTimeout      time.Duration
	bodyReadTimeout time.Duration
	runSemaphore    chan struct{}
}

// New assembles one definition with trusted host bindings and default limits.
func New(config []byte, binder portableconfig.Binder, allowNoPolicy bool, maxStepsCeiling int) (*Service, error) {
	return NewWithOptions(config, binder, allowNoPolicy, maxStepsCeiling, Options{})
}

// NewWithOptions assembles one definition and applies local prototype limits.
func NewWithOptions(config []byte, binder portableconfig.Binder, allowNoPolicy bool,
	maxStepsCeiling int, options Options) (*Service, error) {
	created, report, diagnostics := portableconfig.AssembleWithReport(config, binder, allowNoPolicy, maxStepsCeiling)
	if len(diagnostics) > 0 {
		first := diagnostics[0]
		return nil, fmt.Errorf("%s: %s", first.Code, first.Message)
	}
	timeout := options.RunTimeout
	if timeout <= 0 {
		timeout = defaultRunTimeout
	}
	concurrent := options.MaxConcurrent
	if concurrent <= 0 {
		concurrent = defaultMaxConcurrent
	}
	readTimeout := options.BodyReadTimeout
	if readTimeout <= 0 {
		readTimeout = bodyReadTimeout
	}
	service := &Service{
		binder:          binder,
		allowNoPolicy:   allowNoPolicy,
		maxStepsCeiling: maxStepsCeiling,
		bearerToken:     options.BearerToken,
		runTimeout:      timeout,
		bodyReadTimeout: readTimeout,
		runSemaphore:    make(chan struct{}, concurrent),
	}
	service.agent.Store(&assembled{agent: created, dispose: report.Release})
	return service, nil
}

// Reload assembles a replacement definition atomically. In-flight runs keep the
// previous agent; failed reloads leave the current agent active.
func (s *Service) Reload(config []byte) error {
	created, report, diagnostics := portableconfig.AssembleWithReport(config, s.binder, s.allowNoPolicy, s.maxStepsCeiling)
	if len(diagnostics) > 0 {
		return fmt.Errorf("%s: %s", diagnostics[0].Code, diagnostics[0].Message)
	}
	next := &assembled{agent: created, dispose: report.Release}
	previous := s.agent.Swap(next)
	if previous != nil {
		previous.retire()
	}
	return nil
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

func (s *Service) authorized(r *http.Request) bool {
	if s.bearerToken == "" {
		return true
	}
	header := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if !strings.HasPrefix(header, prefix) {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(header[len(prefix):]), []byte(s.bearerToken)) == 1
}

func (s *Service) run(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, errorResponse{Error: "method not allowed"})
		return
	}
	if !s.authorized(r) {
		w.Header().Set("WWW-Authenticate", "Bearer")
		writeJSON(w, http.StatusUnauthorized, errorResponse{Error: "unauthorized"})
		return
	}
	body, readErr := readRequestBody(w, r, s.bodyReadTimeout)
	if readErr != nil {
		if readErr == errBodyReadTimeout {
			writeJSON(w, http.StatusRequestTimeout, errorResponse{Error: "request body timed out"})
			return
		}
		writeJSON(w, http.StatusRequestEntityTooLarge, errorResponse{Error: "request too large"})
		return
	}
	select {
	case s.runSemaphore <- struct{}{}:
		defer func() { <-s.runSemaphore }()
	default:
		writeJSON(w, http.StatusTooManyRequests, errorResponse{Error: "too many concurrent runs"})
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
	ctx, cancel := context.WithTimeout(r.Context(), s.runTimeout)
	defer cancel()
	current := s.agent.Load()
	if current == nil || !current.acquire() {
		writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "run failed"})
		return
	}
	defer current.releaseRef()
	result, err := current.agent.RunWithContext(ctx, agent.Session{ID: "service"}, prompt, nil)
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) || errors.Is(ctx.Err(), context.DeadlineExceeded) {
			writeJSON(w, http.StatusGatewayTimeout, errorResponse{Error: "run timed out"})
			return
		}
		writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "run failed"})
		return
	}
	writeJSON(w, http.StatusOK, runResponse{Output: result.Output, Steps: result.Steps})
}

var errBodyReadTimeout = errors.New("service: request body read timed out")

func readRequestBody(w http.ResponseWriter, r *http.Request, timeout time.Duration) ([]byte, error) {
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(timeout))
	body, err := io.ReadAll(io.LimitReader(r.Body, maxRequestBytes+1))
	if err != nil {
		var timeout interface{ Timeout() bool }
		if errors.As(err, &timeout) && timeout.Timeout() {
			return nil, errBodyReadTimeout
		}
		return nil, err
	}
	if len(body) > maxRequestBytes {
		return nil, errBodyTooLarge
	}
	return body, nil
}

var errBodyTooLarge = errors.New("service: request body too large")

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("content-type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

// ErrNotLocal is returned by ListenAndServe/ListenAndServeTLS when the bind
// address is not a loopback address.
var ErrNotLocal = errors.New("service: listen address must be loopback")

func loopbackAddress(address string) bool {
	host := address
	if index := strings.LastIndex(address, ":"); index >= 0 {
		host = address[:index]
	}
	return host == "127.0.0.1" || host == "localhost" || host == "[::1]"
}

// ListenAndServe is a local-only convenience wrapper.
func (s *Service) ListenAndServe(address string) error {
	if !loopbackAddress(address) {
		return ErrNotLocal
	}
	server := &http.Server{
		Addr: address, Handler: s.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       bodyReadTimeout,
		WriteTimeout:      defaultRunTimeout,
	}
	return server.ListenAndServe()
}

// ListenAndServeTLS is a local-only TLS wrapper. Certificate management and
// rotation remain host responsibilities.
func (s *Service) ListenAndServeTLS(address, certFile, keyFile string) error {
	if !loopbackAddress(address) {
		return ErrNotLocal
	}
	server := &http.Server{
		Addr: address, Handler: s.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       bodyReadTimeout,
		WriteTimeout:      defaultRunTimeout,
	}
	return server.ListenAndServeTLS(certFile, keyFile)
}
