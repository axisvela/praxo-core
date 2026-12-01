package remote

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
)

const (
	maxBodyBytes     = 1 << 20
	maxResponseBytes = 4 << 20
	basePath         = "/workspace/v1"
)

type Authenticator interface {
	Authenticate(r *http.Request) (Principal, error)
}

type bearerAuthenticator struct {
	tokens map[string]Principal
}

func NewBearerAuthenticator(tokens map[string]Principal) Authenticator {
	copied := make(map[string]Principal, len(tokens))
	for token, principal := range tokens {
		copied[token] = principal
	}
	return bearerAuthenticator{tokens: copied}
}

func (a bearerAuthenticator) Authenticate(r *http.Request) (Principal, error) {
	header := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if !strings.HasPrefix(header, prefix) {
		return "", fmt.Errorf("remote workspace: missing bearer token")
	}
	principal, ok := a.tokens[strings.TrimPrefix(header, prefix)]
	if !ok || principal == "" {
		return "", fmt.Errorf("remote workspace: unknown bearer token")
	}
	return principal, nil
}

type authedHandler func(http.ResponseWriter, *http.Request, Principal)

type handler struct {
	service *Service
	auth    Authenticator
}

func NewHandler(service *Service, auth Authenticator) http.Handler {
	if auth == nil {
		auth = rejectAll{}
	}
	h := &handler{service: service, auth: auth}
	mux := http.NewServeMux()
	mux.HandleFunc("GET "+basePath+"/info", h.info)
	mux.HandleFunc("POST "+basePath+"/sessions", h.withAuth(h.createSession))
	mux.HandleFunc("GET "+basePath+"/sessions/{id}", h.withAuth(h.getSession))
	mux.HandleFunc("POST "+basePath+"/sessions/{id}/attach", h.withAuth(h.attachSession))
	mux.HandleFunc("POST "+basePath+"/sessions/{id}/close", h.withAuth(h.closeSession))
	mux.HandleFunc("POST "+basePath+"/sessions/{id}/operations", h.withAuth(h.submitCommand))
	mux.HandleFunc("GET "+basePath+"/sessions/{id}/files", h.withAuth(h.readFile))
	mux.HandleFunc("PUT "+basePath+"/sessions/{id}/files", h.withAuth(h.writeFile))
	mux.HandleFunc("GET "+basePath+"/sessions/{id}/entries", h.withAuth(h.listEntries))
	mux.HandleFunc("DELETE "+basePath+"/sessions/{id}/files", h.withAuth(h.deleteFile))
	mux.HandleFunc("GET "+basePath+"/operations/{id}", h.withAuth(h.getOperation))
	mux.HandleFunc("POST "+basePath+"/operations/{id}/cancel", h.withAuth(h.cancel))
	return mux
}

type rejectAll struct{}

func (rejectAll) Authenticate(*http.Request) (Principal, error) {
	return "", fmt.Errorf("remote workspace: authentication is not configured")
}

func (h *handler) withAuth(fn authedHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		principal, err := h.auth.Authenticate(r)
		if err != nil || principal == "" {
			writeError(w, &Error{Code: CodeUnauthenticated, Message: "authentication failed"})
			return
		}
		fn(w, r, principal)
	}
}

func (h *handler) info(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, h.service.Info())
}

func (h *handler) createSession(w http.ResponseWriter, r *http.Request, principal Principal) {
	var req CreateSessionRequest
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, err)
		return
	}
	key, err := requestIdempotencyKey(r, req.IdempotencyKey)
	if err != nil {
		writeError(w, err)
		return
	}
	req.IdempotencyKey = key
	session, err := h.service.CreateSession(r.Context(), principal, req)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, session)
}

func (h *handler) getSession(w http.ResponseWriter, r *http.Request, principal Principal) {
	session, err := h.service.GetSession(r.Context(), principal, r.PathValue("id"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, session)
}

func (h *handler) attachSession(w http.ResponseWriter, r *http.Request, principal Principal) {
	session, err := h.service.AttachSession(r.Context(), principal, r.PathValue("id"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, session)
}

func (h *handler) closeSession(w http.ResponseWriter, r *http.Request, principal Principal) {
	key, err := requestIdempotencyKey(r, "")
	if err != nil {
		writeError(w, err)
		return
	}
	session, err := h.service.CloseSession(r.Context(), principal, r.PathValue("id"), key)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, session)
}

func (h *handler) submitCommand(w http.ResponseWriter, r *http.Request, principal Principal) {
	var req SubmitCommandRequest
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, err)
		return
	}
	key, err := requestIdempotencyKey(r, req.IdempotencyKey)
	if err != nil {
		writeError(w, err)
		return
	}
	req.IdempotencyKey = key
	op, err := h.service.SubmitCommand(r.Context(), principal, r.PathValue("id"), req)
	if err != nil {
		writeError(w, err)
		return
	}
	go h.service.Start(op.ID)
	writeJSON(w, http.StatusAccepted, op)
}

func (h *handler) getOperation(w http.ResponseWriter, r *http.Request, principal Principal) {
	op, err := h.service.GetOperation(r.Context(), principal, r.PathValue("id"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, op)
}

func (h *handler) cancel(w http.ResponseWriter, r *http.Request, principal Principal) {
	key, err := requestIdempotencyKey(r, "")
	if err != nil {
		writeError(w, err)
		return
	}
	op, err := h.service.Cancel(r.Context(), principal, r.PathValue("id"), key)
	if err != nil {
		writeError(w, err)
		return
	}
	status := http.StatusAccepted
	if op.State.terminal() {
		status = http.StatusOK
	}
	writeJSON(w, status, op)
}

func requestIdempotencyKey(r *http.Request, bodyKey string) (string, error) {
	header := r.Header.Get("Idempotency-Key")
	if header != "" && bodyKey != "" && header != bodyKey {
		return "", newError(CodeInvalidArgument, "idempotency key mismatch")
	}
	key := header
	if key == "" {
		key = bodyKey
	}
	if key == "" {
		return "", newError(CodeInvalidArgument, "idempotency key is required in the Idempotency-Key header")
	}
	return key, nil
}

func decodeJSON(w http.ResponseWriter, r *http.Request, out any) error {
	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
	if err := json.NewDecoder(r.Body).Decode(out); err != nil {
		return newError(CodeInvalidArgument, "invalid request body")
	}
	return nil
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, err error) {
	code, ok := ErrorCodeOf(err)
	if !ok {
		code = CodeUnavailable
	}
	payload := &Error{Code: code, Message: err.Error()}
	if typed, ok := err.(*Error); ok {
		payload = typed
	}
	writeJSON(w, statusFor(code), struct {
		Error *Error `json:"error"`
	}{Error: payload})
}

func statusFor(code ErrorCode) int {
	switch code {
	case CodeInvalidArgument:
		return http.StatusBadRequest
	case CodeUnauthenticated:
		return http.StatusUnauthorized
	case CodePermissionDenied:
		return http.StatusForbidden
	case CodeNotFound:
		return http.StatusNotFound
	case CodeConflict, CodeOutcomeUnknown:
		return http.StatusConflict
	case CodeCapabilityUnsupported:
		return http.StatusUnprocessableEntity
	case CodeResourceExhausted:
		return http.StatusTooManyRequests
	case CodeDeadlineExceeded:
		return http.StatusGatewayTimeout
	default:
		return http.StatusServiceUnavailable
	}
}

type ClientConfig struct {
	BaseURL    *url.URL
	Token      string
	HTTPClient *http.Client
}

type Client struct {
	base  *url.URL
	token string
	http  *http.Client
}

func NewClient(cfg ClientConfig) (*Client, error) {
	if cfg.BaseURL == nil || cfg.BaseURL.Host == "" {
		return nil, fmt.Errorf("remote workspace: base URL is required")
	}
	if cfg.BaseURL.Scheme != "https" && cfg.BaseURL.Scheme != "http" {
		return nil, fmt.Errorf("remote workspace: unsupported base URL scheme %q", cfg.BaseURL.Scheme)
	}
	if cfg.Token == "" {
		return nil, fmt.Errorf("remote workspace: token is required")
	}
	base := *cfg.BaseURL
	client := &http.Client{}
	if cfg.HTTPClient != nil {
		client = cfg.HTTPClient
	}
	cloned := *client
	cloned.CheckRedirect = func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	}
	return &Client{base: &base, token: cfg.Token, http: &cloned}, nil
}

func (c *Client) Info(ctx context.Context) (Info, error) {
	var info Info
	err := c.do(ctx, http.MethodGet, "/info", nil, nil, &info)
	return info, err
}

func (c *Client) CreateSession(ctx context.Context, req CreateSessionRequest) (Session, error) {
	if req.IdempotencyKey == "" {
		return Session{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	var session Session
	err := c.do(ctx, http.MethodPost, "/sessions", nil, req, &session)
	return session, err
}

func (c *Client) GetSession(ctx context.Context, id string) (Session, error) {
	var session Session
	err := c.do(ctx, http.MethodGet, "/sessions/"+url.PathEscape(id), nil, nil, &session)
	return session, err
}

func (c *Client) CloseSession(ctx context.Context, id, idempotencyKey string) (Session, error) {
	if idempotencyKey == "" {
		return Session{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	var session Session
	err := c.doKey(ctx, http.MethodPost, "/sessions/"+url.PathEscape(id)+"/close", nil, idempotencyKey, nil, &session)
	return session, err
}

func (c *Client) SubmitCommand(ctx context.Context, sessionID string, req SubmitCommandRequest) (Operation, error) {
	if req.IdempotencyKey == "" {
		return Operation{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	var op Operation
	err := c.do(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/operations", nil, req, &op)
	return op, err
}

func (c *Client) GetOperation(ctx context.Context, id string) (Operation, error) {
	var op Operation
	err := c.do(ctx, http.MethodGet, "/operations/"+url.PathEscape(id), nil, nil, &op)
	return op, err
}

func (c *Client) Cancel(ctx context.Context, id, idempotencyKey string) (Operation, error) {
	if idempotencyKey == "" {
		return Operation{}, newError(CodeInvalidArgument, "idempotency key is required")
	}
	var op Operation
	err := c.doKey(ctx, http.MethodPost, "/operations/"+url.PathEscape(id)+"/cancel", nil, idempotencyKey, nil, &op)
	return op, err
}

func (c *Client) do(ctx context.Context, method, path string, query url.Values, in, out any) error {
	return c.doKey(ctx, method, path, query, "", in, out)
}

func (c *Client) doKey(ctx context.Context, method, path string, query url.Values, idempotencyKey string, in, out any) error {
	u := c.base.JoinPath(basePath + path)
	if len(query) > 0 {
		u.RawQuery = query.Encode()
	}
	var body io.Reader
	if in != nil {
		data, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(data)
	}
	req, err := http.NewRequestWithContext(ctx, method, u.String(), body)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	if idempotencyKey != "" {
		req.Header.Set("Idempotency-Key", idempotencyKey)
	}
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBytes))
	if err != nil {
		return err
	}
	if resp.StatusCode >= http.StatusMultipleChoices {
		return decodeError(resp.StatusCode, data)
	}
	if out != nil && len(data) > 0 {
		if err := json.Unmarshal(data, out); err != nil {
			return fmt.Errorf("remote workspace: decode response: %w", err)
		}
	}
	return nil
}

func decodeError(status int, data []byte) error {
	var envelope struct {
		Error *Error `json:"error"`
	}
	if err := json.Unmarshal(data, &envelope); err == nil && envelope.Error != nil && envelope.Error.Code != "" {
		return envelope.Error
	}
	return &Error{Code: codeForStatus(status), Message: fmt.Sprintf("unexpected status %d", status)}
}

func codeForStatus(status int) ErrorCode {
	switch status {
	case http.StatusBadRequest:
		return CodeInvalidArgument
	case http.StatusUnauthorized:
		return CodeUnauthenticated
	case http.StatusForbidden:
		return CodePermissionDenied
	case http.StatusNotFound:
		return CodeNotFound
	case http.StatusConflict:
		return CodeConflict
	case http.StatusUnprocessableEntity:
		return CodeCapabilityUnsupported
	case http.StatusTooManyRequests:
		return CodeResourceExhausted
	case http.StatusGatewayTimeout:
		return CodeDeadlineExceeded
	default:
		return CodeUnavailable
	}
}
