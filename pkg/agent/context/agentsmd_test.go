package agentcontext

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLoadAgentsMDOrderAndHeaders(t *testing.T) {
	dir := t.TempDir()
	a := filepath.Join(dir, "AGENTS.md")
	b := filepath.Join(dir, "EXTRA.md")
	if err := os.WriteFile(a, []byte("first"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(b, []byte("second"), 0o600); err != nil {
		t.Fatal(err)
	}
	got, err := LoadAgentsMD(a, b)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(got, "## AGENTS.md: "+a) || !strings.Contains(got, "first") {
		t.Fatalf("first file missing: %q", got)
	}
	if strings.Index(got, "first") > strings.Index(got, "second") {
		t.Fatalf("file order changed: %q", got)
	}
}

func TestLoadAgentsMDMissingFile(t *testing.T) {
	if _, err := LoadAgentsMD(filepath.Join(t.TempDir(), "missing.md")); err == nil {
		t.Fatal("missing file accepted")
	}
}

func TestLoadAgentsMDBounded(t *testing.T) {
	p := filepath.Join(t.TempDir(), "AGENTS.md")
	if err := os.WriteFile(p, []byte(strings.Repeat("x", MaxAgentsMDBytes*2)), 0o600); err != nil {
		t.Fatal(err)
	}
	got, err := LoadAgentsMD(p)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) > MaxAgentsMDBytes+32 {
		t.Fatalf("loaded %d bytes, want bounded", len(got))
	}
	if !strings.Contains(got, "[truncated]") {
		t.Fatal("truncation marker missing")
	}
}

type agentsMDCountingReader struct {
	read int
	fill byte
}

func (r *agentsMDCountingReader) Read(p []byte) (int, error) {
	for i := range p {
		p[i] = r.fill
	}
	r.read += len(p)
	return len(p), nil
}

func TestLoadAgentsMDReadBudget(t *testing.T) {
	for _, fill := range []byte{'x', ' '} {
		t.Run(fmt.Sprintf("%q", fill), func(t *testing.T) {
			r := &agentsMDCountingReader{fill: fill}
			opened := 0
			got, err := loadAgentsMD([]string{"first", "second", "unreachable"}, func(p string) (io.ReadCloser, error) {
				opened++
				if p == "first" {
					return io.NopCloser(strings.NewReader("  first  \n")), nil
				}
				if p != "second" {
					t.Fatalf("opened path after truncation: %s", p)
				}
				return io.NopCloser(r), nil
			})
			if err != nil {
				t.Fatal(err)
			}
			if r.read+len("  first  \n") != MaxAgentsMDBytes+1 {
				t.Fatalf("total read = %d, want %d", r.read+len("  first  \n"), MaxAgentsMDBytes+1)
			}
			if opened != 2 || !strings.HasSuffix(got, "\n[truncated]") || len(got) > MaxAgentsMDBytes+len("\n[truncated]") {
				t.Fatalf("opened = %d, output length = %d, truncated = %v", opened, len(got), strings.HasSuffix(got, "\n[truncated]"))
			}
		})
	}
}

func TestLoadAgentsMDExactOutputBoundaries(t *testing.T) {
	for _, delta := range []int{-1, 0, 1, 1000} {
		t.Run(fmt.Sprint(delta), func(t *testing.T) {
			paths := []string{"first", "second"}
			first := "## AGENTS.md: first\nfirst"
			header := "## AGENTS.md: second\n"
			text := strings.Repeat("x", MaxAgentsMDBytes-len(first)-2-len(header)+delta)
			got, err := loadAgentsMD(paths, func(p string) (io.ReadCloser, error) {
				if p == "first" {
					return io.NopCloser(strings.NewReader("\n first \t")), nil
				}
				return io.NopCloser(strings.NewReader(text)), nil
			})
			if err != nil {
				t.Fatal(err)
			}
			want := first + "\n\n" + header + text
			if len(want) > MaxAgentsMDBytes {
				want = want[:MaxAgentsMDBytes] + "\n[truncated]"
			}
			if got != want {
				t.Fatalf("output differs at boundary %d: got length %d, want %d", delta, len(got), len(want))
			}
		})
	}
}

type agentsMDReadError struct {
	err    error
	closed bool
}

func (r *agentsMDReadError) Read([]byte) (int, error) { return 0, r.err }
func (r *agentsMDReadError) Close() error {
	r.closed = true
	return nil
}

func TestLoadAgentsMDReadError(t *testing.T) {
	want := errors.New("read failed")
	r := &agentsMDReadError{err: want}
	got, err := loadAgentsMD([]string{"first", "broken"}, func(p string) (io.ReadCloser, error) {
		if p == "first" {
			return io.NopCloser(strings.NewReader("first")), nil
		}
		return r, nil
	})
	if got != "" || !errors.Is(err, want) || !strings.Contains(err.Error(), "agent: read AGENTS.md broken:") || !r.closed {
		t.Fatalf("got = %q, error = %v, closed = %v", got, err, r.closed)
	}
}

func TestLoadAgentsMDRejectsNonRegularFiles(t *testing.T) {
	for _, p := range []string{t.TempDir(), os.DevNull} {
		got, err := LoadAgentsMD(p)
		var pathErr *os.PathError
		if got != "" || !errors.As(err, &pathErr) {
			t.Fatalf("LoadAgentsMD(%q) = %q, %v; want a path error", p, got, err)
		}
	}
}

func TestLoadAgentsMDMissingFileDiscardsEarlierOutput(t *testing.T) {
	p := filepath.Join(t.TempDir(), "AGENTS.md")
	if err := os.WriteFile(p, []byte("first"), 0o600); err != nil {
		t.Fatal(err)
	}
	got, err := LoadAgentsMD(" ", p, p+".missing")
	if got != "" || !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("got = %q, error = %v", got, err)
	}
}
