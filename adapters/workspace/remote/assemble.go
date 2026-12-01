package remote

import (
	"context"

	"github.com/axisvela/praxo-core/v2/pkg/tool"
	"github.com/axisvela/praxo-core/v2/pkg/vfs/vfstools"
)

type Assembly struct {
	Session *RemoteSession
	Tools   []tool.Tool

	cleanup string
}

func (c *Client) Assemble(ctx context.Context, cfg Config, idempotencyKey string) (*Assembly, error) {
	session, err := c.Open(ctx, cfg, idempotencyKey)
	if err != nil {
		return nil, err
	}
	return &Assembly{
		Session: session,
		Tools:   filterTools(vfstools.Tools(session), cfg),
		cleanup: cfg.Cleanup,
	}, nil
}

func (a *Assembly) Close(ctx context.Context, idempotencyKey string) error {
	if a == nil || a.Session == nil || a.cleanup == CleanupDetach {
		return nil
	}
	_, err := a.Session.client.CloseSession(ctx, a.Session.id, idempotencyKey)
	return err
}

func filterTools(tools []tool.Tool, cfg Config) []tool.Tool {
	allowed := map[string]bool{
		"fs.list": true,
		"fs.read": true,
		"fs.glob": true,
		"fs.grep": true,
	}
	if cfg.Files == FilesReadWrite {
		allowed["fs.write"] = true
		allowed["fs.edit"] = true
		allowed["fs.delete"] = true
	}
	if cfg.Execute {
		allowed["fs.execute"] = true
	}
	out := make([]tool.Tool, 0, len(tools))
	for _, item := range tools {
		if allowed[item.Name()] {
			out = append(out, item)
		}
	}
	return out
}
