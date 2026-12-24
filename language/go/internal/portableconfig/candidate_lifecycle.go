package portableconfig

import (
	"context"
	"errors"
	"sync"
	"time"
)

type MCPTransport interface {
	Close(context.Context) error
}

type MCPServerPlan struct {
	Binding MCPServerBinding
	Open    func(context.Context) (MCPTransport, error)
}

type MCPServerPlanner interface {
	PlanMCPServer(id, binding string) (MCPServerPlan, error)
}

type ContextExtensionCleaner interface {
	CleanupContext(context.Context, any) error
}

type candidateOptions struct {
	openTimeout    time.Duration
	cleanupTimeout time.Duration
}

func defaultCandidateOptions() candidateOptions {
	return candidateOptions{openTimeout: 5 * time.Second, cleanupTimeout: time.Second}
}

type cleanupEntry struct {
	path  []string
	close func(context.Context) error
}

type candidateLifetime struct {
	ctx         context.Context
	options     candidateOptions
	plans       []MCPServerPlan
	planPaths   [][]string
	entries     []cleanupEntry
	once        sync.Once
	done        chan struct{}
	diagnostics []Diagnostic
}

func newCandidateLifetime(ctx context.Context, options candidateOptions) *candidateLifetime {
	return &candidateLifetime{ctx: ctx, options: options, done: make(chan struct{})}
}

func cleanupDiagnostic(err error, path []string) Diagnostic {
	code := "CONFIG_CLEANUP_FAILED"
	if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
		code = "CONFIG_CLEANUP_INCOMPLETE"
	}
	return diag("binding", code, path, "candidate resource cleanup did not complete successfully")
}

func (l *candidateLifetime) cleanup(ctx context.Context) []Diagnostic {
	waitCtx, cancel := context.WithTimeout(ctx, l.options.cleanupTimeout)
	defer cancel()
	l.once.Do(func() {
		go func() {
			defer close(l.done)
			cleanupCtx, cancel := context.WithTimeout(context.Background(), l.options.cleanupTimeout)
			defer cancel()
			for index := len(l.entries) - 1; index >= 0; index-- {
				entry := l.entries[index]
				result := make(chan error, 1)
				go func() { result <- entry.close(cleanupCtx) }()
				select {
				case err := <-result:
					if err != nil {
						l.diagnostics = append(l.diagnostics, cleanupDiagnostic(err, entry.path))
					}
				case <-cleanupCtx.Done():
					l.diagnostics = append(l.diagnostics, cleanupDiagnostic(cleanupCtx.Err(), entry.path))
				}
			}
		}()
	})
	select {
	case <-l.done:
		owned := append([]Diagnostic(nil), l.diagnostics...)
		for index := range owned {
			owned[index].Path = append([]string(nil), owned[index].Path...)
		}
		return owned
	case <-waitCtx.Done():
		return []Diagnostic{cleanupDiagnostic(waitCtx.Err(), nil)}
	}
}

func (l *candidateLifetime) attach(report *AssemblyReport) {
	if len(l.entries) == 0 {
		return
	}
	report.ReleaseContext = l.cleanup
	report.Release = func() { _ = l.cleanup(context.Background()) }
}

func (l *candidateLifetime) fail(report AssemblyReport, primary Diagnostic) (AssemblyReport, []Diagnostic) {
	l.attach(&report)
	diagnostics := []Diagnostic{primary}
	if len(l.entries) > 0 {
		diagnostics = append(diagnostics, l.cleanup(context.Background())...)
	}
	return report, diagnostics
}

type transportLease struct {
	mu       sync.Mutex
	ready    chan struct{}
	closed   chan struct{}
	closing  bool
	resource MCPTransport
	openErr  error
	closeErr error
	once     sync.Once
	budget   time.Duration
}

func (t *transportLease) finish(resource MCPTransport, err error) {
	t.mu.Lock()
	t.resource, t.openErr = resource, err
	closing := t.closing
	close(t.ready)
	t.mu.Unlock()
	if closing {
		t.startClose()
	}
}

func (t *transportLease) startClose() {
	t.once.Do(func() {
		go func() {
			defer close(t.closed)
			if nilBinding(t.resource) {
				return
			}
			ctx, cancel := context.WithTimeout(context.Background(), t.budget)
			defer cancel()
			t.closeErr = t.resource.Close(ctx)
		}()
	})
}

func (t *transportLease) close(ctx context.Context) error {
	t.mu.Lock()
	t.closing = true
	t.mu.Unlock()
	select {
	case <-t.ready:
		t.startClose()
	default:
		select {
		case <-t.ready:
			t.startClose()
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	select {
	case <-t.closed:
		return t.closeErr
	case <-ctx.Done():
		return ctx.Err()
	}
}

func (l *candidateLifetime) open() []Diagnostic {
	if l.ctx.Err() != nil {
		return []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", nil, "candidate preparation was canceled")}
	}
	for index, plan := range l.plans {
		if err := l.ctx.Err(); err != nil {
			return []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", l.planPaths[index], "candidate preparation was canceled")}
		}
		if plan.Open == nil {
			continue
		}
		lease := &transportLease{
			ready: make(chan struct{}), closed: make(chan struct{}),
			budget: l.options.cleanupTimeout,
		}
		l.entries = append(l.entries, cleanupEntry{path: l.planPaths[index], close: lease.close})
		ctx, cancel := context.WithTimeout(l.ctx, l.options.openTimeout)
		go func() {
			resource, err := plan.Open(ctx)
			lease.finish(resource, err)
		}()
		var err error
		select {
		case <-lease.ready:
			err = lease.openErr
			if err == nil && nilBinding(lease.resource) {
				err = errors.New("missing transport")
			}
			if ctx.Err() != nil {
				err = ctx.Err()
			}
		case <-ctx.Done():
			err = ctx.Err()
		}
		cancel()
		if err != nil {
			return []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", l.planPaths[index], "candidate MCP transport preparation failed")}
		}
	}
	return nil
}

func (l *candidateLifetime) ownExtension(binder Binder, installed any) {
	if nilBinding(installed) {
		return
	}
	l.entries = append(l.entries, cleanupEntry{path: []string{"extensions"}, close: func(ctx context.Context) error {
		if cleaner, ok := binder.(ContextExtensionCleaner); ok {
			return cleaner.CleanupContext(ctx, installed)
		}
		return binder.(ExtensionCleaner).Cleanup(installed)
	}})
}
