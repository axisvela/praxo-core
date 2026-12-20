package kelivela

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/axisvela/kelivela-open/sdk/go"
	"github.com/axisvela/praxo-core-go/adapters/workspace/contract"
)

type Config struct {
	Endpoint        string
	Token           string
	TemplateID      string
	TemplateVersion string
	TTL             time.Duration
	Capabilities    []string
	Requirements    kelivela.Controls
	HTTP            *http.Client
	Cleanup         string
}

const (
	CleanupDetach  = "detach"
	CleanupDestroy = "destroy"
)

type Client struct {
	client *kelivela.Client
	cfg    Config
}

func New(cfg Config) (*Client, error) {
	if err := cfg.validate(); err != nil {
		return nil, err
	}
	if cfg.HTTP == nil {
		cfg.HTTP = &http.Client{Timeout: 30 * time.Second}
	}
	return &Client{client: kelivela.New(cfg.Endpoint, cfg.Token, cfg.HTTP), cfg: cfg}, nil
}

func (c Config) validate() error {
	parsed, err := url.Parse(c.Endpoint)
	if err != nil || parsed.Host == "" {
		return errors.New("kelivela: endpoint is invalid")
	}
	if parsed.User != nil || parsed.RawQuery != "" || parsed.ForceQuery || parsed.Fragment != "" {
		return errors.New("kelivela: endpoint must not contain credentials, query or fragment")
	}
	switch parsed.Scheme {
	case "https":
	case "http":
		if !isLoopback(parsed.Hostname()) {
			return errors.New("kelivela: plain http is limited to loopback")
		}
	default:
		return errors.New("kelivela: endpoint must use https or loopback http")
	}
	if c.Token == "" || c.TemplateID == "" || c.TemplateVersion == "" {
		return errors.New("kelivela: token, template id and version are required")
	}
	if c.TTL <= 0 || c.TTL > 24*time.Hour {
		return errors.New("kelivela: ttl must be within (0, 24h]")
	}
	switch c.Cleanup {
	case CleanupDestroy, CleanupDetach:
	default:
		return errors.New("kelivela: cleanup must be destroy or detach")
	}
	return nil
}

func isLoopback(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func (c *Client) Open(ctx context.Context, key string) (*Session, error) {
	if key == "" {
		return nil, errors.New("kelivela: idempotency key is required")
	}
	sandbox, err := c.client.CreateSandbox(ctx, key, kelivela.CreateSandboxRequest{
		TemplateID: c.cfg.TemplateID, TemplateVersion: c.cfg.TemplateVersion,
		TTLSeconds: int64(c.cfg.TTL.Seconds()), Capabilities: c.cfg.Capabilities,
		Requirements: c.cfg.Requirements,
	})
	if err != nil {
		return nil, err
	}
	sandbox, err = c.client.WaitSandbox(ctx, sandbox.ID, 30*time.Second)
	if err != nil {
		return nil, err
	}
	if sandbox.State != "ready" {
		return nil, fmt.Errorf("kelivela: sandbox is %s", sandbox.State)
	}
	return &Session{client: c.client, id: sandbox.ID, cleanup: c.cfg.Cleanup}, nil
}

func (c *Client) Attach(ctx context.Context, id string) (*Session, error) {
	sandbox, err := c.client.AttachSandbox(ctx, id)
	if err != nil {
		return nil, err
	}
	return &Session{client: c.client, id: sandbox.ID, cleanup: c.cfg.Cleanup}, nil
}

func (c *Client) Info(ctx context.Context) (kelivela.Info, error) {
	return c.client.Info(ctx)
}

var _ contract.Session = (*Session)(nil)
