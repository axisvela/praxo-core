package remote

import (
	"context"
	"net/http"
	"net/url"
)

func (c *Client) AttachSession(ctx context.Context, id string) (Session, error) {
	var session Session
	err := c.do(ctx, http.MethodPost, "/sessions/"+url.PathEscape(id)+"/attach", nil, nil, &session)
	return session, err
}

func (c *Client) Open(ctx context.Context, cfg Config, idempotencyKey string) (*RemoteSession, error) {
	if err := cfg.Validate(); err != nil {
		return nil, err
	}
	switch cfg.SessionMode {
	case SessionModeCreate:
		if idempotencyKey == "" {
			return nil, newError(CodeInvalidArgument, "idempotency key is required for create mode")
		}
		session, err := c.CreateSession(ctx, CreateSessionRequest{
			IdempotencyKey: idempotencyKey,
			Template:       cfg.Template,
			TTLMS:          cfg.TTL.Milliseconds(),
			Capabilities:   capabilitiesFor(cfg),
		})
		if err != nil {
			return nil, err
		}
		return c.Session(session.ID), nil
	case SessionModeAttach:
		session, err := c.AttachSession(ctx, cfg.SessionID)
		if err != nil {
			return nil, err
		}
		return c.Session(session.ID), nil
	default:
		return nil, newError(CodeInvalidArgument, "unsupported session mode %q", cfg.SessionMode)
	}
}

func capabilitiesFor(cfg Config) []string {
	caps := []string{CapabilityFilesRead}
	if cfg.Files == FilesReadWrite {
		caps = append(caps, CapabilityFilesWrite)
	}
	if cfg.Execute {
		caps = append(caps, CapabilityCommandsRun)
	}
	return caps
}
