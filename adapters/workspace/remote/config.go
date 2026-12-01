package remote

import (
	"fmt"
	"net"
	"net/url"
	"strings"
	"time"
)

const (
	SessionModeCreate = "create"
	SessionModeAttach = "attach"
	CleanupDestroy    = "destroy"
	CleanupDetach     = "detach"
	FilesRead         = "read"
	FilesReadWrite    = "read-write"
	NetworkDeny       = "deny"
)

const (
	maxSessionTTL     = 24 * time.Hour
	maxCommandTimeout = time.Hour
	maxOutputBytes    = 16 << 20
)

type Config struct {
	Endpoint       string
	SessionMode    string
	SessionID      string
	Template       string
	TTL            time.Duration
	Cleanup        string
	Files          string
	Execute        bool
	Network        string
	CommandTimeout time.Duration
	MaxOutputBytes int64
}

func (c Config) Validate() error {
	parsed, err := url.Parse(c.Endpoint)
	if err != nil {
		return fmt.Errorf("remote workspace: endpoint: %w", err)
	}
	if parsed.Host == "" {
		return fmt.Errorf("remote workspace: endpoint host is required")
	}
	if parsed.User != nil {
		return fmt.Errorf("remote workspace: endpoint must not embed credentials")
	}
	if parsed.RawQuery != "" || parsed.Fragment != "" {
		return fmt.Errorf("remote workspace: endpoint must not include query or fragment")
	}
	switch parsed.Scheme {
	case "https":
	case "http":
		if !isLoopback(parsed.Hostname()) {
			return fmt.Errorf("remote workspace: plain http is limited to loopback")
		}
	default:
		return fmt.Errorf("remote workspace: unsupported endpoint scheme %q", parsed.Scheme)
	}
	switch c.SessionMode {
	case SessionModeCreate:
		if c.SessionID != "" {
			return fmt.Errorf("remote workspace: create mode must not set a session id")
		}
	case SessionModeAttach:
		if c.SessionID == "" {
			return fmt.Errorf("remote workspace: attach mode requires a session id")
		}
	default:
		return fmt.Errorf("remote workspace: unsupported session mode %q", c.SessionMode)
	}
	if c.TTL <= 0 || c.TTL > maxSessionTTL {
		return fmt.Errorf("remote workspace: ttl must be within (0, %s]", maxSessionTTL)
	}
	switch c.Cleanup {
	case CleanupDestroy:
	case CleanupDetach:
		if c.SessionMode == SessionModeCreate {
			return fmt.Errorf("remote workspace: created sessions must be destroyed")
		}
	default:
		return fmt.Errorf("remote workspace: unsupported cleanup %q", c.Cleanup)
	}
	switch c.Files {
	case FilesRead, FilesReadWrite:
	default:
		return fmt.Errorf("remote workspace: unsupported files mode %q", c.Files)
	}
	if c.Network != NetworkDeny {
		return fmt.Errorf("remote workspace: only network deny is supported")
	}
	if c.CommandTimeout <= 0 || c.CommandTimeout > maxCommandTimeout {
		return fmt.Errorf("remote workspace: command timeout must be within (0, %s]", maxCommandTimeout)
	}
	if c.MaxOutputBytes <= 0 || c.MaxOutputBytes > maxOutputBytes {
		return fmt.Errorf("remote workspace: max output bytes must be within (0, %d]", maxOutputBytes)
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
