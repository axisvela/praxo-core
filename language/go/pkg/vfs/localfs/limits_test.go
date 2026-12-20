package localfs

import (
	"context"
	"errors"
	"io"
	"math"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/vfs"
)

func TestNewWithOptionsValidation(t *testing.T) {
	for _, options := range []Options{
		{MaxReadBytes: -1},
		{MaxGrepFileBytes: -1},
		{MaxResults: -1},
	} {
		root := filepath.Join(t.TempDir(), "absent")
		if b, err := NewWithOptions(root, options); err == nil || b != nil {
			t.Fatalf("NewWithOptions(%+v) = %v, %v", options, b, err)
		}
		if _, err := os.Stat(root); !errors.Is(err, os.ErrNotExist) {
			t.Fatalf("invalid options created root: %v", err)
		}
	}
	if _, err := NewWithOptions("", Options{}); err == nil {
		t.Fatal("empty root accepted")
	}
}

func TestReadAndGrepByteLimits(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	legacy, err := New(root)
	if err != nil {
		t.Fatal(err)
	}
	want := Options{MaxReadBytes: defaultMaxReadBytes, MaxGrepFileBytes: defaultMaxGrepFileBytes, MaxResults: defaultMaxResults}
	if legacy.options != want {
		t.Fatalf("New limits = %+v; want %+v", legacy.options, want)
	}
	if err := legacy.Write(ctx, "a.txt", []byte("xxxx")); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name    string
		options Options
		readErr bool
		grepErr bool
	}{
		{name: "unlimited"},
		{name: "read over", options: Options{MaxReadBytes: 3}, readErr: true},
		{name: "grep over", options: Options{MaxGrepFileBytes: 3}, grepErr: true},
		{name: "exact", options: Options{MaxReadBytes: 4, MaxGrepFileBytes: 4}},
		{name: "below", options: Options{MaxReadBytes: 5, MaxGrepFileBytes: 5}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			b, err := NewWithOptions(root, tc.options)
			if err != nil {
				t.Fatal(err)
			}
			data, err := b.Read(ctx, "a.txt")
			if (err != nil) != tc.readErr || (tc.readErr && data != nil) || (!tc.readErr && string(data) != "xxxx") {
				t.Fatalf("Read = %q, %v", data, err)
			}
			for _, path := range []string{"a.txt", "."} {
				matches, err := b.Grep(ctx, "x", path)
				if (err != nil) != tc.grepErr || (tc.grepErr && matches != nil) || (!tc.grepErr && len(matches) != 1) {
					t.Fatalf("Grep(%q) = %v, %v", path, matches, err)
				}
				if tc.grepErr && !strings.Contains(err.Error(), "limit") {
					t.Fatalf("Grep limit error = %v", err)
				}
			}
		})
	}
}

func TestResultLimits(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	for _, name := range []string{"a", "b"} {
		if err := os.WriteFile(filepath.Join(root, name), []byte("x\nx"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	for _, limit := range []int{0, 1, 2, 3, 4, 5} {
		b, err := NewWithOptions(root, Options{MaxResults: limit})
		if err != nil {
			t.Fatal(err)
		}
		paths, err := b.Glob(ctx, "*")
		wantErr := limit > 0 && limit < 2
		if (err != nil) != wantErr || (wantErr && paths != nil) || (!wantErr && len(paths) != 2) {
			t.Fatalf("Glob limit %d = %v, %v", limit, paths, err)
		}
		for _, path := range []string{"a", "."} {
			want := 2
			if path == "." {
				want = 4
			}
			matches, err := b.Grep(ctx, "x", path)
			wantErr := limit > 0 && limit < want
			if (err != nil) != wantErr || (wantErr && matches != nil) || (!wantErr && len(matches) != want) {
				t.Fatalf("Grep %q limit %d = %v, %v", path, limit, matches, err)
			}
		}
	}
}

func TestListRespectsResultCapAndCancellation(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	for _, name := range []string{"a", "b"} {
		if err := os.WriteFile(filepath.Join(root, name), []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	limited, err := NewWithOptions(root, Options{MaxResults: 1})
	if err != nil {
		t.Fatal(err)
	}
	if entries, err := limited.List(ctx, "."); err == nil || entries != nil || !strings.Contains(err.Error(), "exceeded") {
		t.Fatalf("List limit = %v, %v", entries, err)
	}
	unlimited, err := NewWithOptions(root, Options{MaxResults: 4})
	if err != nil {
		t.Fatal(err)
	}
	entries, err := unlimited.List(ctx, ".")
	if err != nil || len(entries) != 2 {
		t.Fatalf("List = %v, %v", entries, err)
	}
	cancelled, cancel := context.WithCancel(ctx)
	cancel()
	if entries, err := unlimited.List(cancelled, "."); !errors.Is(err, context.Canceled) || entries != nil {
		t.Fatalf("cancelled List = %v, %v", entries, err)
	}
}

func TestExplicitUnboundedGrepHasNoResultCap(t *testing.T) {
	b, err := NewWithOptions(t.TempDir(), Options{})
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	if err := b.Write(ctx, "a", []byte(strings.Repeat("x\n", 100001))); err != nil {
		t.Fatal(err)
	}
	matches, err := b.Grep(ctx, "x", "a")
	if err != nil || len(matches) != 100001 {
		t.Fatalf("Grep returned %d matches, %v", len(matches), err)
	}
}

func TestNewAppliesSafeResultCap(t *testing.T) {
	b, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	if err := b.Write(ctx, "a", []byte(strings.Repeat("x\n", defaultMaxResults+1))); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Grep(ctx, "x", "a"); err == nil || !strings.Contains(err.Error(), "exceeded") {
		t.Fatalf("Grep with default limits = %v, want a result-cap error", err)
	}
}

func TestBoundedRejectsNonregularFiles(t *testing.T) {
	for _, options := range []Options{{MaxReadBytes: 1}, {MaxGrepFileBytes: 1}, {MaxResults: 1}} {
		b, err := NewWithOptions(t.TempDir(), options)
		if err != nil {
			t.Fatal(err)
		}
		if data, err := b.Read(context.Background(), "."); err == nil || data != nil {
			t.Fatalf("Read directory = %q, %v", data, err)
		}
	}
	root := t.TempDir()
	listener, err := net.Listen("unix", filepath.Join(root, "socket"))
	if err != nil {
		t.Skipf("unix sockets unavailable: %v", err)
	}
	defer listener.Close()
	b, err := NewWithOptions(root, Options{MaxResults: 1})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := b.Read(context.Background(), "socket"); err == nil || !strings.Contains(err.Error(), "not regular") {
		t.Fatalf("Read socket = %v", err)
	}
	for _, path := range []string{"socket", "."} {
		if matches, err := b.Grep(context.Background(), "x", path); err == nil || matches != nil || !strings.Contains(err.Error(), "not regular") {
			t.Fatalf("Grep socket %q = %v, %v", path, matches, err)
		}
	}
}

func TestBoundedReadPathCompatibility(t *testing.T) {
	b, err := NewWithOptions(t.TempDir(), Options{MaxReadBytes: 4, MaxGrepFileBytes: 4})
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	if data, err := b.Read(ctx, "missing"); !errors.Is(err, vfs.ErrNotFound) || data != nil {
		t.Fatalf("Read missing = %q, %v", data, err)
	}
	if matches, err := b.Grep(ctx, "x", "missing"); !errors.Is(err, vfs.ErrNotFound) || matches != nil {
		t.Fatalf("Grep missing = %v, %v", matches, err)
	}
	if err := b.Write(ctx, "target", []byte("xxxx")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("target", filepath.Join(b.Root(), "link")); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	if data, err := b.Read(ctx, "link"); err != nil || string(data) != "xxxx" {
		t.Fatalf("Read link = %q, %v", data, err)
	}
	if matches, err := b.Grep(ctx, "x", "link"); err != nil || len(matches) != 1 {
		t.Fatalf("Grep link = %v, %v", matches, err)
	}
}

type readerFunc func([]byte) (int, error)

func (f readerFunc) Read(p []byte) (int, error) { return f(p) }

func TestReadContentBoundsGrowingSource(t *testing.T) {
	read := 0
	source := readerFunc(func(p []byte) (int, error) {
		n := copy(p, "xx")
		read += n
		return n, nil
	})
	data, err := readContent(context.Background(), source, 4)
	if err == nil || data != nil || read != 5 || !strings.Contains(err.Error(), "limit") {
		t.Fatalf("readContent = %q, %v after %d bytes", data, err, read)
	}
}

func TestReadContentBoundaries(t *testing.T) {
	for _, limit := range []int64{0, 3, 4, math.MaxInt64} {
		data, err := readContent(context.Background(), strings.NewReader("xxx"), limit)
		if err != nil || string(data) != "xxx" {
			t.Fatalf("limit %d = %q, %v", limit, data, err)
		}
	}
	if data, err := readContent(context.Background(), strings.NewReader(""), 1); err != nil || len(data) != 0 {
		t.Fatalf("empty read = %q, %v", data, err)
	}
	wantErr := errors.New("read failed")
	source := readerFunc(func(p []byte) (int, error) { return copy(p, "x"), wantErr })
	if data, err := readContent(context.Background(), source, 4); !errors.Is(err, wantErr) || data != nil {
		t.Fatalf("failed read = %q, %v", data, err)
	}
}

func TestReadContentCancellation(t *testing.T) {
	for _, limit := range []int64{0, 1, 4} {
		for _, readErr := range []error{nil, io.EOF} {
			ctx, cancel := context.WithCancel(context.Background())
			source := readerFunc(func(p []byte) (int, error) {
				cancel()
				return copy(p, "x"), readErr
			})
			if data, err := readContent(ctx, source, limit); !errors.Is(err, context.Canceled) || data != nil {
				t.Fatalf("limit %d cancellation = %q, %v", limit, data, err)
			}
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	source := readerFunc(func([]byte) (int, error) {
		t.Fatal("read after cancellation")
		return 0, nil
	})
	if _, err := readContent(ctx, source, 1); !errors.Is(err, context.Canceled) {
		t.Fatalf("canceled read = %v", err)
	}
}
