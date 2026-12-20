package kelivela

import (
	"context"
	"errors"
	"fmt"
	"path"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/axisvela/kelivela-open/sdk/go"
	"github.com/axisvela/praxo-core-go/adapters/workspace/contract"
	"github.com/axisvela/praxo-core-go/v2/pkg/sandbox"
	"github.com/axisvela/praxo-core-go/v2/pkg/vfs"
)

type Session struct {
	client  *kelivela.Client
	id      string
	cleanup string
}

func (s *Session) ID() string { return s.id }

func (s *Session) Run(ctx context.Context, spec sandbox.Spec, command []string) (sandbox.Result, error) {
	if len(command) == 0 {
		return sandbox.Result{}, errors.New("kelivela: command is required")
	}
	if spec.Image != "" || len(spec.Env) > 0 {
		return sandbox.Result{}, errors.New("kelivela: per-run image and env are unsupported")
	}
	timeout := spec.Timeout
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	op, err := s.client.SubmitOperation(ctx, s.id, newKey("run"), kelivela.SubmitOperationRequest{
		Kind: "command", Argv: command, Dir: spec.WorkDir,
		TimeoutMS: timeout.Milliseconds(),
	})
	if err != nil {
		return sandbox.Result{}, mapError(err)
	}
	op, err = s.client.WaitOperation(ctx, op.ID, timeout+5*time.Second)
	if err != nil {
		return sandbox.Result{}, mapError(err)
	}
	switch op.State {
	case "succeeded":
	case "outcome_unknown", "cancel_requested":
		return sandbox.Result{}, errors.New("kelivela: operation outcome is unknown")
	case "failed":
		message := "kelivela: operation failed"
		if op.Error != nil && op.Error.Message != "" {
			message += ": " + op.Error.Message
		}
		return sandbox.Result{}, errors.New(message)
	case "canceled":
		return sandbox.Result{}, errors.New("kelivela: operation canceled")
	default:
		return sandbox.Result{}, fmt.Errorf("kelivela: unexpected operation state %q", op.State)
	}
	if op.ExitCode == nil {
		return sandbox.Result{}, errors.New("kelivela: operation succeeded without exit code")
	}
	return sandbox.Result{
		ExitCode: *op.ExitCode, Stdout: op.Stdout, Stderr: op.Stderr,
	}, nil
}

func (s *Session) Execute(ctx context.Context, command []string, dir string) (vfs.Result, error) {
	result, err := s.Run(ctx, sandbox.Spec{WorkDir: dir}, command)
	return vfs.Result{ExitCode: result.ExitCode, Stdout: result.Stdout, Stderr: result.Stderr}, err
}

func (s *Session) Read(ctx context.Context, target string) ([]byte, error) {
	data, _, err := s.client.ReadFile(ctx, s.id, target)
	return data, mapError(err)
}

func (s *Session) Write(ctx context.Context, target string, data []byte) error {
	_, err := s.client.WriteFile(ctx, s.id, target, data, "")
	return mapError(err)
}

func (s *Session) List(ctx context.Context, target string) ([]vfs.Entry, error) {
	entries, err := s.client.ListEntries(ctx, s.id, target)
	if err != nil {
		return nil, mapError(err)
	}
	out := make([]vfs.Entry, 0, len(entries))
	for _, entry := range entries {
		out = append(out, vfs.Entry{
			Path: entry.Path, Name: entry.Name, Size: entry.Size, IsDir: entry.IsDir,
		})
	}
	return out, nil
}

func (s *Session) Stat(ctx context.Context, target string) (vfs.Entry, error) {
	if target == "" || target == "." {
		return vfs.Entry{Name: "", IsDir: true}, nil
	}
	if data, _, err := s.client.ReadFile(ctx, s.id, target); err == nil {
		return vfs.Entry{Path: target, Name: path.Base(target), Size: int64(len(data))}, nil
	}
	if _, err := s.client.ListEntries(ctx, s.id, target); err != nil {
		return vfs.Entry{}, mapError(err)
	}
	return vfs.Entry{Path: target, Name: path.Base(target), IsDir: true}, nil
}

func (s *Session) Delete(ctx context.Context, target string, recursive bool) error {
	err := s.client.DeleteFile(ctx, s.id, target, recursive)
	if err != nil && !errors.Is(mapError(err), vfs.ErrNotFound) {
		return mapError(err)
	}
	return nil
}

func (s *Session) Glob(ctx context.Context, pattern string) ([]string, error) {
	re, err := globRegexp(pattern)
	if err != nil {
		return nil, err
	}
	var out []string
	err = s.walk(ctx, "", func(target string) error {
		if re.MatchString(target) {
			out = append(out, target)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Strings(out)
	return out, nil
}

func (s *Session) Grep(ctx context.Context, pattern, target string) ([]vfs.Match, error) {
	re, err := regexp.Compile(pattern)
	if err != nil {
		return nil, err
	}
	var out []vfs.Match
	err = s.walk(ctx, target, func(file string) error {
		data, err := s.Read(ctx, file)
		if err != nil {
			return err
		}
		for index, line := range strings.Split(string(data), "\n") {
			if re.MatchString(line) {
				out = append(out, vfs.Match{Path: file, Line: index + 1, Text: line})
			}
		}
		return nil
	})
	return out, err
}

func (s *Session) walk(ctx context.Context, root string, visit func(string) error) error {
	queue := []string{root}
	for len(queue) > 0 {
		current := queue[0]
		queue = queue[1:]
		entries, err := s.client.ListEntries(ctx, s.id, current)
		if err != nil {
			if errors.Is(mapError(err), vfs.ErrNotFound) && root != "" {
				return visit(root)
			}
			return mapError(err)
		}
		for _, entry := range entries {
			if entry.IsDir {
				queue = append(queue, entry.Path)
			} else if err := visit(entry.Path); err != nil {
				return err
			}
		}
	}
	return nil
}

func (s *Session) Upload(ctx context.Context, target string, data []byte) error {
	return s.Write(ctx, target, data)
}

func (s *Session) Download(ctx context.Context, target string) ([]byte, error) {
	return s.Read(ctx, target)
}

func (s *Session) Close(ctx context.Context) error {
	if s.cleanup == CleanupDetach {
		return nil
	}
	if _, err := s.client.CloseSandbox(ctx, s.id, newKey("close")); err != nil {
		return mapError(err)
	}
	sandbox, err := s.client.WaitSandboxClosed(ctx, s.id, 30*time.Second)
	if err != nil {
		return mapError(err)
	}
	if sandbox.State != "closed" {
		return errors.New("kelivela: sandbox destruction was not confirmed")
	}
	return nil
}

func mapError(err error) error {
	if err == nil {
		return nil
	}
	var api *kelivela.APIError
	if errors.As(err, &api) {
		switch api.Code {
		case "NOT_FOUND":
			return vfs.ErrNotFound
		case "CAPABILITY_UNSUPPORTED":
			return vfs.ErrUnsupported
		}
	}
	return err
}

var (
	_ contract.Session = (*Session)(nil)
	_ vfs.Backend      = (*Session)(nil)
	_ vfs.Executor     = (*Session)(nil)
	_ sandbox.Sandbox  = (*Session)(nil)
)

func globRegexp(pattern string) (*regexp.Regexp, error) {
	var builder strings.Builder
	builder.WriteString("^")
	for index := 0; index < len(pattern); index++ {
		switch pattern[index] {
		case '*':
			if index+1 < len(pattern) && pattern[index+1] == '*' {
				index++
				if index+1 < len(pattern) && pattern[index+1] == '/' {
					index++
					builder.WriteString("(?:.*/)?")
				} else {
					builder.WriteString(".*")
				}
			} else {
				builder.WriteString("[^/]*")
			}
		case '?':
			builder.WriteString("[^/]")
		default:
			builder.WriteString(regexp.QuoteMeta(pattern[index : index+1]))
		}
	}
	builder.WriteString("$")
	return regexp.Compile(builder.String())
}
