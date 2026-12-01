// Package e2b adapts E2B sandboxes to the workspace evaluation contract.
// It uses the E2B platform REST API and the envd Connect/JSON endpoints.
package e2b

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"regexp"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/axisvela/praxo-core/adapters/workspace/contract"
	"github.com/axisvela/praxo-core/adapters/workspace/internal/remotetree"
	"github.com/axisvela/praxo-core/v2/pkg/sandbox"
	"github.com/axisvela/praxo-core/v2/pkg/vfs"
)

const (
	defaultPlatformURL = "https://api.e2b.app"
	defaultEnvdURL     = "https://sandbox.e2b.app"
	defaultTemplate    = "base"
	defaultEnvdPort    = 49983
	defaultTimeout     = 300 * time.Second
	maxProcessFrame    = 4 << 20
	maxProcessOutput   = 16 << 20
	maxDownloadBytes   = 64 << 20
)

// Config configures the E2B adapter.
type Config struct {
	APIKey          string
	PlatformURL     string
	EnvdURL         string
	HTTP            *http.Client
	DefaultTemplate string
	EnvdPort        int
	Timeout         time.Duration
}

func (c Config) withDefaults() Config {
	if c.PlatformURL == "" {
		c.PlatformURL = defaultPlatformURL
	}
	if c.EnvdURL == "" {
		c.EnvdURL = defaultEnvdURL
	}
	if c.HTTP == nil {
		c.HTTP = &http.Client{Timeout: 120 * time.Second}
	}
	if c.DefaultTemplate == "" {
		c.DefaultTemplate = defaultTemplate
	}
	if c.EnvdPort <= 0 {
		c.EnvdPort = defaultEnvdPort
	}
	if c.Timeout <= 0 {
		c.Timeout = defaultTimeout
	}
	return c
}

// Provider creates and attaches to E2B sandboxes.
type Provider struct {
	cfg  Config
	http *http.Client
}

// New returns an E2B provider.
func New(cfg Config) (*Provider, error) {
	cfg = cfg.withDefaults()
	if cfg.APIKey == "" {
		return nil, errors.New("e2b: API key is required")
	}
	cfg.HTTP = sameOriginHTTP(cfg.HTTP)
	return &Provider{cfg: cfg, http: cfg.HTTP}, nil
}

// sameOriginHTTP returns a copy of client whose redirects stay on the original
// scheme and host. Credentials travel in custom headers (X-API-Key,
// X-Access-Token), which the standard library does not strip on cross-origin
// redirects the way it strips Authorization.
func sameOriginHTTP(client *http.Client) *http.Client {
	copy := *client
	previous := client.CheckRedirect
	copy.CheckRedirect = func(req *http.Request, via []*http.Request) error {
		if previous != nil {
			if err := previous(req, via); err != nil {
				return err
			}
		}
		return sameOriginRedirect(req, via)
	}
	return &copy
}

func sameOriginRedirect(req *http.Request, via []*http.Request) error {
	if len(via) >= 10 {
		return errors.New("e2b: stopped after 10 redirects")
	}
	if len(via) == 0 {
		return nil
	}
	previous := via[len(via)-1]
	if req.URL.Scheme != previous.URL.Scheme ||
		req.URL.Host != previous.URL.Host {
		return errors.New("e2b: refusing cross-origin redirect")
	}
	return nil
}

// Create implements contract.Provider.
func (p *Provider) Create(ctx context.Context, spec contract.Spec) (contract.Session, error) {
	body := map[string]any{"templateID": p.template(spec)}
	timeout := p.timeout(spec.Timeout)
	body["timeout"] = int(timeout.Seconds())
	if len(spec.Env) > 0 {
		body["envVars"] = spec.Env
	}
	if len(spec.Metadata) > 0 {
		body["metadata"] = spec.Metadata
	}
	var response sandboxInfo
	if err := p.platform(ctx, http.MethodPost, "/v2/sandboxes", body, &response); err != nil {
		return nil, err
	}
	return p.session(response, spec)
}

// Attach implements contract.Provider.
func (p *Provider) Attach(ctx context.Context, id string) (contract.Session, error) {
	var response sandboxInfo
	body := map[string]any{"timeout": int(p.cfg.Timeout.Seconds())}
	if err := p.platform(ctx, http.MethodPost, "/v2/sandboxes/"+url.PathEscape(id)+"/connect", body, &response); err != nil {
		return nil, err
	}
	return p.session(response, contract.Spec{})
}

func (p *Provider) session(info sandboxInfo, spec contract.Spec) (contract.Session, error) {
	if info.SandboxID == "" {
		return nil, errors.New("e2b: create response is missing sandboxID")
	}
	if info.EnvdAccessToken == "" {
		return nil, errors.New("e2b: create response is missing envdAccessToken")
	}
	return &Session{
		id:    info.SandboxID,
		token: info.EnvdAccessToken,
		cfg:   p.cfg,
		http:  p.http,
		spec:  spec,
	}, nil
}

func (p *Provider) template(spec contract.Spec) string {
	if spec.Image != "" {
		return spec.Image
	}
	return p.cfg.DefaultTemplate
}

func (p *Provider) timeout(value time.Duration) time.Duration {
	if value > 0 {
		return value
	}
	return p.cfg.Timeout
}

type sandboxInfo struct {
	SandboxID       string `json:"sandboxID"`
	EnvdAccessToken string `json:"envdAccessToken"`
}

// Session is one E2B sandbox.
type Session struct {
	id     string
	token  string
	cfg    Config
	http   *http.Client
	spec   contract.Spec
	closed atomic.Bool
}

// ID implements contract.Session.
func (s *Session) ID() string { return s.id }

// Run implements sandbox.Sandbox.
func (s *Session) Run(ctx context.Context, spec sandbox.Spec, command []string) (sandbox.Result, error) {
	if s.closed.Load() {
		return sandbox.Result{}, contract.ErrClosed
	}
	if len(command) == 0 {
		return sandbox.Result{}, errors.New("e2b: command is required")
	}
	envs := spec.Env
	if len(envs) == 0 {
		envs = s.spec.Env
	}
	workDir := spec.WorkDir
	if workDir == "" {
		workDir = s.spec.WorkDir
	}
	payload := map[string]any{
		"process": map[string]any{
			"cmd":  command[0],
			"args": command[1:],
			"envs": envs,
			"cwd":  workDir,
		},
		"stdin": false,
	}
	frame, err := connectFrame(payload)
	if err != nil {
		return sandbox.Result{}, err
	}
	headers := s.envdHeaders()
	headers.Set("Content-Type", "application/connect+json")
	headers.Set("Connect-Protocol-Version", "1")
	if spec.Timeout > 0 {
		headers.Set("Connect-Timeout-Ms", strconv.FormatInt(spec.Timeout.Milliseconds(), 10))
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, s.cfg.EnvdURL+"/process.Process/Start", bytes.NewReader(frame))
	if err != nil {
		return sandbox.Result{}, err
	}
	request.Header = headers
	response, err := s.http.Do(request)
	if err != nil {
		return sandbox.Result{}, err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 1<<20))
		return sandbox.Result{}, fmt.Errorf("e2b: process start: %s: %s", response.Status, strings.TrimSpace(string(body)))
	}
	result, err := decodeProcess(response.Body)
	if err != nil {
		return sandbox.Result{}, err
	}
	return result, nil
}

// Stat implements vfs.Backend.
func (s *Session) Stat(ctx context.Context, target string) (vfs.Entry, error) {
	var response struct {
		Entry entryInfo `json:"entry"`
	}
	if err := s.envdJSON(ctx, "/filesystem.Filesystem/Stat", map[string]any{"path": target}, &response); err != nil {
		return vfs.Entry{}, err
	}
	return response.Entry.entry(target), nil
}

// Read implements vfs.Backend.
func (s *Session) Read(ctx context.Context, target string) ([]byte, error) {
	if s.closed.Load() {
		return nil, contract.ErrClosed
	}
	query := url.Values{"path": []string{target}}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, s.cfg.EnvdURL+"/files?"+query.Encode(), nil)
	if err != nil {
		return nil, err
	}
	request.Header = s.envdHeaders()
	response, err := s.http.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusNotFound {
		return nil, vfs.ErrNotFound
	}
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 1<<20))
		return nil, fmt.Errorf("e2b: download: %s: %s", response.Status, strings.TrimSpace(string(body)))
	}
	return readBounded(response.Body, maxDownloadBytes)
}

func readBounded(reader io.Reader, limit int64) ([]byte, error) {
	data, err := io.ReadAll(io.LimitReader(reader, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, fmt.Errorf("e2b: download exceeds %d bytes", limit)
	}
	return data, nil
}

// Write implements vfs.Backend.
func (s *Session) Write(ctx context.Context, target string, data []byte) error {
	if s.closed.Load() {
		return contract.ErrClosed
	}
	query := url.Values{"path": []string{target}}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, s.cfg.EnvdURL+"/files?"+query.Encode(), bytes.NewReader(data))
	if err != nil {
		return err
	}
	request.Header = s.envdHeaders()
	request.Header.Set("Content-Type", "application/octet-stream")
	response, err := s.http.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 1<<20))
		return fmt.Errorf("e2b: upload: %s: %s", response.Status, strings.TrimSpace(string(body)))
	}
	return nil
}

// List implements vfs.Backend.
func (s *Session) List(ctx context.Context, target string) ([]vfs.Entry, error) {
	entries, err := s.listEntries(ctx, target)
	if err != nil {
		return nil, err
	}
	out := make([]vfs.Entry, 0, len(entries))
	for _, item := range entries {
		out = append(out, item.entry(item.Path))
	}
	return out, nil
}

// Delete implements vfs.Backend.
func (s *Session) Delete(ctx context.Context, target string, recursive bool) error {
	if s.closed.Load() {
		return contract.ErrClosed
	}
	if recursive {
		info, err := s.Stat(ctx, target)
		if err != nil {
			return err
		}
		if info.IsDir {
			entries, err := remotetree.Walk(ctx, target, s.listEntries, func(e entryInfo) string { return e.Path }, func(e entryInfo) bool { return e.isDir() }, true)
			if err != nil {
				return err
			}
			for _, item := range entries {
				if err := s.Delete(ctx, item.Path, false); err != nil && !errors.Is(err, vfs.ErrNotFound) {
					return err
				}
			}
		}
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	return s.envdJSON(ctx, "/filesystem.Filesystem/Remove", map[string]any{"path": target}, nil)
}

// Glob implements vfs.Backend.
func (s *Session) Glob(ctx context.Context, pattern string) ([]string, error) {
	entries, err := s.walk(ctx, ".")
	if err != nil {
		return nil, err
	}
	var out []string
	for _, item := range entries {
		relative := strings.TrimPrefix(path.Clean(item.Path), "./")
		ok, err := path.Match(pattern, relative)
		if err != nil {
			return nil, err
		}
		if ok {
			out = append(out, relative)
		}
	}
	return out, nil
}

// Grep implements vfs.Backend.
func (s *Session) Grep(ctx context.Context, pattern, target string) ([]vfs.Match, error) {
	re, err := regexp.Compile(pattern)
	if err != nil {
		return nil, err
	}
	entries, err := s.walk(ctx, target)
	if err != nil {
		return nil, err
	}
	var out []vfs.Match
	for _, item := range entries {
		data, err := s.Read(ctx, item.Path)
		if err != nil {
			return nil, err
		}
		for index, line := range strings.Split(string(data), "\n") {
			if re.MatchString(line) {
				out = append(out, vfs.Match{Path: item.Path, Line: index + 1, Text: line})
			}
		}
	}
	return out, nil
}

// Upload implements contract.Session.
func (s *Session) Upload(ctx context.Context, target string, data []byte) error {
	return s.Write(ctx, target, data)
}

// Download implements contract.Session.
func (s *Session) Download(ctx context.Context, target string) ([]byte, error) {
	return s.Read(ctx, target)
}

// Close implements contract.Session.
func (s *Session) Close(ctx context.Context) error {
	if !s.closed.CompareAndSwap(false, true) {
		return nil
	}
	if err := s.platform(ctx, http.MethodDelete, "/v2/sandboxes/"+url.PathEscape(s.id), nil, nil); err != nil {
		// Leave the session closeable again so a retry can complete cleanup
		// instead of reporting success while the remote sandbox still runs.
		s.closed.Store(false)
		return err
	}
	return nil
}

// Pause implements contract.Pauser.
func (s *Session) Pause(ctx context.Context) error {
	if s.closed.Load() {
		return contract.ErrClosed
	}
	return s.platform(ctx, http.MethodPost, "/v2/sandboxes/"+url.PathEscape(s.id)+"/pause", nil, nil)
}

// Resume implements contract.Pauser.
func (s *Session) Resume(ctx context.Context) error {
	if s.closed.Load() {
		return contract.ErrClosed
	}
	return s.platform(ctx, http.MethodPost, "/v2/sandboxes/"+url.PathEscape(s.id)+"/resume", nil, nil)
}

func (s *Session) listEntries(ctx context.Context, target string) ([]entryInfo, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	var response struct {
		Entries []entryInfo `json:"entries"`
	}
	if err := s.envdJSON(ctx, "/filesystem.Filesystem/ListDir", map[string]any{"path": target, "depth": 1}, &response); err != nil {
		return nil, err
	}
	if len(response.Entries) > remotetree.MaxNodes {
		return nil, errors.New("workspace: listing node budget exceeded")
	}
	seen := map[string]bool{}
	for index := range response.Entries {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		item := &response.Entries[index]
		child, err := remotetree.Child(target, item.Path, item.Name)
		if err != nil {
			return nil, err
		}
		if seen[child] {
			return nil, errors.New("workspace: duplicate listing entry")
		}
		seen[child] = true
		item.Path = child
	}
	return response.Entries, nil
}

func (s *Session) walk(ctx context.Context, target string) ([]entryInfo, error) {
	return remotetree.Walk(ctx, target, s.listEntries, func(e entryInfo) string { return e.Path }, func(e entryInfo) bool { return e.isDir() }, false)
}

func (s *Session) envdHeaders() http.Header {
	headers := http.Header{}
	headers.Set("E2b-Sandbox-Id", s.id)
	headers.Set("E2b-Sandbox-Port", strconv.Itoa(s.cfg.EnvdPort))
	headers.Set("X-Access-Token", s.token)
	return headers
}
