package remote

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"path"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/axisvela/praxo-core/v2/pkg/sandbox"
	"github.com/axisvela/praxo-core/v2/pkg/vfs"
)

const (
	maxWalkDepth    = 32
	maxWalkEntries  = 2000
	maxGlobResults  = 1000
	maxGrepResults  = 1000
	pollInitial     = 10 * time.Millisecond
	pollMax         = 250 * time.Millisecond
	cleanupDeadline = 5 * time.Second
)

type RemoteSession struct {
	client *Client
	id     string
}

var (
	_ vfs.Backend     = (*RemoteSession)(nil)
	_ vfs.Executor    = (*RemoteSession)(nil)
	_ sandbox.Sandbox = (*RemoteSession)(nil)
)

func (c *Client) Session(id string) *RemoteSession {
	return &RemoteSession{client: c, id: id}
}

func (s *RemoteSession) ID() string {
	return s.id
}

func (s *RemoteSession) Run(ctx context.Context, spec sandbox.Spec, command []string) (sandbox.Result, error) {
	if len(command) == 0 {
		return sandbox.Result{}, newError(CodeInvalidArgument, "command is required")
	}
	if spec.Image != "" {
		return sandbox.Result{}, newError(CodeCapabilityUnsupported, "per-call image is not supported")
	}
	if len(spec.Env) > 0 {
		return sandbox.Result{}, newError(CodeCapabilityUnsupported, "per-call environment is not supported")
	}
	op, err := s.client.SubmitCommand(ctx, s.id, SubmitCommandRequest{
		IdempotencyKey: newOperationKey(),
		Argv:           append([]string(nil), command...),
		Dir:            spec.WorkDir,
		TimeoutMS:      spec.Timeout.Milliseconds(),
	})
	if err != nil {
		return sandbox.Result{}, err
	}
	final, waitErr := s.awaitOperation(ctx, op.ID)
	if waitErr != nil {
		cleanup, cancel := context.WithTimeout(context.Background(), cleanupDeadline)
		cancelled, cancelErr := s.client.Cancel(cleanup, op.ID, newOperationKey())
		cancel()
		if cancelErr == nil {
			switch cancelled.State {
			case OperationSucceeded:
				return resultFromOperation(cancelled), nil
			case OperationOutcomeUnknown:
				return sandbox.Result{}, operationError(cancelled)
			}
		}
		return sandbox.Result{}, fmt.Errorf("remote workspace: operation %s: %w", op.ID, waitErr)
	}
	if final.State != OperationSucceeded {
		return sandbox.Result{}, operationError(final)
	}
	return resultFromOperation(final), nil
}

func resultFromOperation(op Operation) sandbox.Result {
	exitCode := 0
	if op.ExitCode != nil {
		exitCode = *op.ExitCode
	}
	return sandbox.Result{ExitCode: exitCode, Stdout: op.Stdout, Stderr: op.Stderr}
}

func (s *RemoteSession) Execute(ctx context.Context, command []string, dir string) (vfs.Result, error) {
	result, err := s.Run(ctx, sandbox.Spec{WorkDir: dir}, command)
	return vfs.Result{ExitCode: result.ExitCode, Stdout: result.Stdout, Stderr: result.Stderr}, err
}

func (s *RemoteSession) Stat(ctx context.Context, target string) (vfs.Entry, error) {
	if target == "" || target == "." {
		return vfs.Entry{Path: "", Name: "", IsDir: true}, nil
	}
	clean, err := cleanFilePath(target, true)
	if err != nil {
		return vfs.Entry{}, err
	}
	if _, listErr := s.client.ListEntries(ctx, s.id, clean); listErr == nil {
		return vfs.Entry{Path: clean, Name: path.Base(clean), IsDir: true}, nil
	}
	_, entry, err := s.client.ReadFile(ctx, s.id, clean)
	if err != nil {
		return vfs.Entry{}, mapVfsError(err)
	}
	return vfs.Entry{Path: entry.Path, Name: entry.Name, Size: entry.Size}, nil
}

func (s *RemoteSession) Read(ctx context.Context, target string) ([]byte, error) {
	data, _, err := s.client.ReadFile(ctx, s.id, target)
	return data, mapVfsError(err)
}

func (s *RemoteSession) Write(ctx context.Context, target string, data []byte) error {
	_, err := s.client.WriteFile(ctx, s.id, target, data, "")
	return mapVfsError(err)
}

func (s *RemoteSession) WriteVersioned(ctx context.Context, target string, data []byte, expectedVersion string) (FileEntry, error) {
	entry, err := s.client.WriteFile(ctx, s.id, target, data, expectedVersion)
	return entry, mapVfsError(err)
}

func (s *RemoteSession) List(ctx context.Context, target string) ([]vfs.Entry, error) {
	entries, err := s.client.ListEntries(ctx, s.id, target)
	if err != nil {
		return nil, mapVfsError(err)
	}
	out := make([]vfs.Entry, 0, len(entries))
	for _, entry := range entries {
		out = append(out, vfs.Entry{Path: entry.Path, Name: entry.Name, Size: entry.Size, IsDir: entry.IsDir})
	}
	return out, nil
}

func (s *RemoteSession) Delete(ctx context.Context, target string, recursive bool) error {
	return mapVfsError(s.client.DeleteFile(ctx, s.id, target, recursive))
}

func (s *RemoteSession) Glob(ctx context.Context, pattern string) ([]string, error) {
	re, err := globRegexp(pattern)
	if err != nil {
		return nil, err
	}
	var out []string
	err = s.walk(ctx, "", func(p string) error {
		if !re.MatchString(p) {
			return nil
		}
		out = append(out, p)
		if len(out) > maxGlobResults {
			return newError(CodeResourceExhausted, "glob exceeded %d results", maxGlobResults)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Strings(out)
	return out, nil
}

func (s *RemoteSession) Grep(ctx context.Context, pattern, target string) ([]vfs.Match, error) {
	re, err := regexp.Compile(pattern)
	if err != nil {
		return nil, err
	}
	var out []vfs.Match
	err = s.walk(ctx, target, func(p string) error {
		data, _, err := s.client.ReadFile(ctx, s.id, p)
		if err != nil {
			return mapVfsError(err)
		}
		for i, line := range strings.Split(string(data), "\n") {
			if !re.MatchString(line) {
				continue
			}
			out = append(out, vfs.Match{Path: p, Line: i + 1, Text: line})
			if len(out) > maxGrepResults {
				return newError(CodeResourceExhausted, "grep exceeded %d results", maxGrepResults)
			}
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

type walkItem struct {
	path  string
	depth int
}

func (s *RemoteSession) walk(ctx context.Context, root string, visit func(string) error) error {
	queue := []walkItem{{path: root}}
	seen := 0
	for len(queue) > 0 {
		if err := ctx.Err(); err != nil {
			return err
		}
		item := queue[0]
		queue = queue[1:]
		entries, err := s.client.ListEntries(ctx, s.id, item.path)
		if err != nil {
			if code, ok := ErrorCodeOf(err); ok && code == CodeNotFound && item.depth == 0 && root != "" {
				if _, _, readErr := s.client.ReadFile(ctx, s.id, root); readErr != nil {
					return mapVfsError(readErr)
				}
				return visit(root)
			}
			return mapVfsError(err)
		}
		for _, entry := range entries {
			seen++
			if seen > maxWalkEntries {
				return newError(CodeResourceExhausted, "walk exceeded %d entries", maxWalkEntries)
			}
			if entry.IsDir {
				if item.depth+1 > maxWalkDepth {
					return newError(CodeResourceExhausted, "walk exceeded depth %d", maxWalkDepth)
				}
				queue = append(queue, walkItem{path: entry.Path, depth: item.depth + 1})
				continue
			}
			if err := visit(entry.Path); err != nil {
				return err
			}
		}
	}
	return nil
}

func (s *RemoteSession) awaitOperation(ctx context.Context, id string) (Operation, error) {
	interval := pollInitial
	for {
		op, err := s.client.GetOperation(ctx, id)
		if err != nil {
			return Operation{}, err
		}
		if op.State.terminal() {
			return op, nil
		}
		select {
		case <-ctx.Done():
			return op, ctx.Err()
		case <-time.After(interval):
		}
		if interval < pollMax {
			interval *= 2
			if interval > pollMax {
				interval = pollMax
			}
		}
	}
}

func operationError(op Operation) error {
	if op.Error != nil {
		cloned := *op.Error
		cloned.OperationID = op.ID
		return &cloned
	}
	return &Error{Code: CodeUnavailable, Message: fmt.Sprintf("operation ended %s", op.State), OperationID: op.ID}
}

func mapVfsError(err error) error {
	if err == nil {
		return nil
	}
	if code, ok := ErrorCodeOf(err); ok && code == CodeNotFound {
		return vfs.ErrNotFound
	}
	return err
}

func globRegexp(pattern string) (*regexp.Regexp, error) {
	var b strings.Builder
	b.WriteString("^")
	for i := 0; i < len(pattern); i++ {
		switch pattern[i] {
		case '*':
			if i+1 < len(pattern) && pattern[i+1] == '*' {
				if i+2 < len(pattern) && pattern[i+2] == '/' {
					b.WriteString("(?:.*/)?")
					i += 2
				} else {
					b.WriteString(".*")
					i++
				}
			} else {
				b.WriteString("[^/]*")
			}
		case '?':
			b.WriteString("[^/]")
		default:
			b.WriteString(regexp.QuoteMeta(string(pattern[i])))
		}
	}
	b.WriteString("$")
	return regexp.Compile(b.String())
}

func newOperationKey() string {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return fmt.Sprintf("run-%d", time.Now().UnixNano())
	}
	return hex.EncodeToString(raw[:])
}
