package remote

import (
	"context"
	"errors"
	"path"
	"sync"

	"github.com/axisvela/praxo-core/adapters/workspace/contract"
	"github.com/axisvela/praxo-core/v2/pkg/sandbox"
	"github.com/axisvela/praxo-core/v2/pkg/vfs"
)

type SessionLifecycle interface {
	Create(ctx context.Context, sessionID, template string) error
	Close(ctx context.Context, sessionID string) error
}

type ProviderBridge struct {
	provider contract.Provider
	mu       sync.Mutex
	sessions map[string]contract.Session
}

func NewProviderBridge(provider contract.Provider) *ProviderBridge {
	return &ProviderBridge{provider: provider, sessions: map[string]contract.Session{}}
}

func NewServiceWithProvider(provider contract.Provider) *Service {
	bridge := NewProviderBridge(provider)
	service := newService(bridge, NewMemoryLedger(), NewMemoryOperationStore())
	service.files = bridge
	service.lifecycle = bridge
	return service
}

func (b *ProviderBridge) Create(ctx context.Context, sessionID, template string) error {
	session, err := b.provider.Create(ctx, contract.Spec{Image: template})
	if err != nil {
		return providerError(err)
	}
	b.mu.Lock()
	b.sessions[sessionID] = session
	b.mu.Unlock()
	return nil
}

func (b *ProviderBridge) Close(ctx context.Context, sessionID string) error {
	session, err := b.session(sessionID)
	if err != nil {
		return err
	}
	if err := session.Close(ctx); err != nil {
		return providerError(err)
	}
	b.mu.Lock()
	delete(b.sessions, sessionID)
	b.mu.Unlock()
	return nil
}

func (b *ProviderBridge) Execute(ctx context.Context, req ExecRequest) (ExecResult, error) {
	session, err := b.session(req.SessionID)
	if err != nil {
		return ExecResult{}, err
	}
	result, err := session.Run(ctx, sandbox.Spec{
		WorkDir: req.Dir,
		Timeout: req.Timeout,
	}, req.Argv)
	if err != nil {
		return ExecResult{}, providerError(err)
	}
	return ExecResult{
		ExitCode: result.ExitCode,
		Stdout:   result.Stdout,
		Stderr:   result.Stderr,
	}, nil
}

func (b *ProviderBridge) Stop(context.Context, string, string) (bool, error) {
	return false, nil
}

func (b *ProviderBridge) Read(sessionID, target string) ([]byte, string, bool) {
	session, err := b.session(sessionID)
	if err != nil {
		return nil, "", false
	}
	data, err := session.Read(context.Background(), target)
	if err != nil {
		return nil, "", false
	}
	return data, "", true
}

func (b *ProviderBridge) Write(sessionID, target string, data []byte, expectedVersion string) (FileEntry, error) {
	if expectedVersion != "" {
		return FileEntry{}, newError(CodeConflict, "provider backend does not support expectedVersion")
	}
	session, err := b.session(sessionID)
	if err != nil {
		return FileEntry{}, err
	}
	if err := session.Write(context.Background(), target, data); err != nil {
		return FileEntry{}, providerError(err)
	}
	return FileEntry{Path: target, Name: path.Base(target), Size: int64(len(data))}, nil
}

func (b *ProviderBridge) List(sessionID, root string) ([]FileEntry, bool, error) {
	session, err := b.session(sessionID)
	if err != nil {
		return nil, false, err
	}
	entries, err := session.List(context.Background(), root)
	if err != nil {
		if errors.Is(err, vfs.ErrNotFound) || errors.Is(err, contract.ErrNotFound) {
			return nil, false, nil
		}
		return nil, false, providerError(err)
	}
	out := make([]FileEntry, 0, len(entries))
	for _, entry := range entries {
		out = append(out, FileEntry{
			Path:  entry.Path,
			Name:  entry.Name,
			IsDir: entry.IsDir,
			Size:  entry.Size,
		})
	}
	return out, true, nil
}

func (b *ProviderBridge) Delete(sessionID, target string, recursive bool) (bool, error) {
	session, err := b.session(sessionID)
	if err != nil {
		return false, err
	}
	if err := session.Delete(context.Background(), target, recursive); err != nil {
		if errors.Is(err, vfs.ErrNotFound) || errors.Is(err, contract.ErrNotFound) {
			return false, nil
		}
		return false, providerError(err)
	}
	return true, nil
}

func (b *ProviderBridge) DeleteSession(sessionID string) {
	b.mu.Lock()
	delete(b.sessions, sessionID)
	b.mu.Unlock()
}

func (b *ProviderBridge) session(sessionID string) (contract.Session, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	session, ok := b.sessions[sessionID]
	if !ok {
		return nil, newError(CodeNotFound, "provider session not found")
	}
	return session, nil
}

func providerError(err error) error {
	switch {
	case errors.Is(err, contract.ErrNotFound), errors.Is(err, vfs.ErrNotFound):
		return newError(CodeNotFound, "not found")
	case errors.Is(err, contract.ErrClosed):
		return newError(CodeConflict, "session closed")
	case errors.Is(err, contract.ErrNotSupported):
		return newError(CodeCapabilityUnsupported, "%s", err.Error())
	default:
		return newError(CodeUnavailable, "provider: %s", err.Error())
	}
}
