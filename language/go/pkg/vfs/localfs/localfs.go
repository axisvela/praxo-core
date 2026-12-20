// Package localfs implements the vfs.Backend contract over a confined local
// directory. All paths are virtual and relative to the backend root.
package localfs

import (
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	pathpkg "path"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strings"

	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/vfs"
)

// Backend is a local-directory vfs.Backend confined to Root.
type Backend struct {
	root    string
	checker *policy.PathChecker
	options Options
}

// New creates a local backend rooted at root with conservative read, grep, and
// result limits. The root is created when absent. Callers that need unbounded
// access must pass zero limits to NewWithOptions explicitly.
func New(root string) (*Backend, error) {
	return NewWithOptions(root, Options{
		MaxReadBytes:     defaultMaxReadBytes,
		MaxGrepFileBytes: defaultMaxGrepFileBytes,
		MaxResults:       defaultMaxResults,
	})
}

func NewWithOptions(root string, options Options) (*Backend, error) {
	if options.MaxReadBytes < 0 || options.MaxGrepFileBytes < 0 || options.MaxResults < 0 {
		return nil, errors.New("vfs/localfs: limits must be nonnegative (zero means unlimited)")
	}
	if strings.TrimSpace(root) == "" {
		return nil, errors.New("vfs/localfs: root is required")
	}
	abs, err := filepath.Abs(root)
	if err != nil {
		return nil, fmt.Errorf("vfs/localfs: root: %w", err)
	}
	if err := os.MkdirAll(abs, 0o700); err != nil {
		return nil, fmt.Errorf("vfs/localfs: create root: %w", err)
	}
	checker, err := policy.NewPathChecker([]policy.PathGrant{{Root: abs, Access: policy.AccessReadWrite}})
	if err != nil {
		return nil, err
	}
	return &Backend{root: abs, checker: checker, options: options}, nil
}

// Root returns the absolute backend root.
func (b *Backend) Root() string { return b.root }

func (b *Backend) resolve(rel string, access policy.PathAccess) (string, error) {
	if filepath.IsAbs(rel) {
		return "", os.ErrPermission
	}
	clean := filepath.Clean(filepath.FromSlash(rel))
	if clean == "." {
		clean = ""
	}
	if err := validateVirtualPath(clean); err != nil {
		return "", err
	}
	abs := filepath.Join(b.root, clean)
	if b.checker != nil && !b.checker.Allowed(abs, access) {
		return "", os.ErrPermission
	}
	return abs, nil
}

func (b *Backend) openRoot() (*os.Root, error) {
	root, err := os.OpenRoot(b.root)
	if err != nil {
		return nil, fmt.Errorf("vfs/localfs: open root: %w", err)
	}
	return root, nil
}

func (b *Backend) rootedName(abs string) (string, error) {
	rel, err := filepath.Rel(b.root, abs)
	if err != nil {
		return "", err
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", os.ErrPermission
	}
	if rel == "." {
		return ".", nil
	}
	return filepath.ToSlash(rel), nil
}

func validateVirtualPath(rel string) error {
	if strings.IndexByte(rel, 0) >= 0 {
		return os.ErrPermission
	}
	if filepath.VolumeName(rel) != "" {
		return os.ErrPermission
	}
	if runtime.GOOS != "windows" {
		return nil
	}
	for _, part := range strings.FieldsFunc(rel, func(r rune) bool { return r == '/' || r == '\\' }) {
		if part == "" || part == "." {
			continue
		}
		if strings.Contains(part, ":") ||
			strings.HasSuffix(part, ".") ||
			strings.HasSuffix(part, " ") {
			return os.ErrPermission
		}
		base := strings.ToUpper(strings.SplitN(part, ".", 2)[0])
		switch base {
		case "CON", "PRN", "AUX", "NUL",
			"COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
			"LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9":
			return os.ErrPermission
		}
	}
	return nil
}

func virtualPath(root, abs string) string {
	rel, err := filepath.Rel(root, abs)
	if err != nil {
		return filepath.ToSlash(abs)
	}
	return filepath.ToSlash(rel)
}

// Stat implements vfs.Backend.
func (b *Backend) Stat(_ context.Context, path string) (vfs.Entry, error) {
	abs, err := b.resolve(path, policy.AccessRead)
	if err != nil {
		return vfs.Entry{}, err
	}
	root, err := b.openRoot()
	if err != nil {
		return vfs.Entry{}, err
	}
	defer root.Close()
	name, err := b.rootedName(abs)
	if err != nil {
		return vfs.Entry{}, err
	}
	info, err := root.Stat(name)
	if err != nil {
		return vfs.Entry{}, mapErr(err)
	}
	return entryFor(b.root, abs, info), nil
}

// Read implements vfs.Backend.
func (b *Backend) Read(ctx context.Context, path string) ([]byte, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	abs, err := b.resolve(path, policy.AccessRead)
	if err != nil {
		return nil, err
	}
	root, err := b.openRoot()
	if err != nil {
		return nil, err
	}
	defer root.Close()
	name, err := b.rootedName(abs)
	if err != nil {
		return nil, err
	}
	return b.readFile(ctx, root, name, b.options.MaxReadBytes)
}

// Write implements vfs.Backend.
func (b *Backend) Write(ctx context.Context, path string, data []byte) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	abs, err := b.resolve(path, policy.AccessReadWrite)
	if err != nil {
		return err
	}
	root, err := b.openRoot()
	if err != nil {
		return err
	}
	defer root.Close()
	name, err := b.rootedName(abs)
	if err != nil {
		return err
	}
	if info, statErr := root.Stat(name); statErr == nil {
		if !info.Mode().IsRegular() {
			return fmt.Errorf("vfs/localfs: file %q is not regular", name)
		}
	} else if !os.IsNotExist(statErr) {
		return mapErr(statErr)
	}
	if parent := pathpkg.Dir(name); parent != "." {
		if err := root.MkdirAll(parent, 0o700); err != nil {
			return err
		}
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	return mapErr(root.WriteFile(name, data, 0o600))
}

// List implements vfs.Backend.
func (b *Backend) List(ctx context.Context, path string) ([]vfs.Entry, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	abs, err := b.resolve(path, policy.AccessRead)
	if err != nil {
		return nil, err
	}
	root, err := b.openRoot()
	if err != nil {
		return nil, err
	}
	defer root.Close()
	name, err := b.rootedName(abs)
	if err != nil {
		return nil, err
	}
	dir, err := root.Open(name)
	if err != nil {
		return nil, mapErr(err)
	}
	defer dir.Close()
	var out []vfs.Entry
	for {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		batch, readErr := dir.ReadDir(256)
		for _, e := range batch {
			if err := ctx.Err(); err != nil {
				return nil, err
			}
			if b.options.MaxResults > 0 && len(out) >= b.options.MaxResults {
				return nil, fmt.Errorf("vfs/localfs: list exceeded %d results", b.options.MaxResults)
			}
			info, err := e.Info()
			if err != nil {
				return nil, mapErr(err)
			}
			out = append(out, entryFor(b.root, filepath.Join(abs, e.Name()), info))
		}
		if errors.Is(readErr, io.EOF) {
			break
		}
		if readErr != nil {
			return nil, mapErr(readErr)
		}
		if len(batch) == 0 {
			break
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out, nil
}

// Delete implements vfs.Backend.
func (b *Backend) Delete(_ context.Context, path string, recursive bool) error {
	abs, err := b.resolve(path, policy.AccessReadWrite)
	if err != nil {
		return err
	}
	if abs == b.root {
		return errors.New("vfs/localfs: refusing to delete the root")
	}
	root, err := b.openRoot()
	if err != nil {
		return err
	}
	defer root.Close()
	name, err := b.rootedName(abs)
	if err != nil {
		return err
	}
	if recursive {
		return mapErr(root.RemoveAll(name))
	}
	return mapErr(root.Remove(name))
}

// Glob implements vfs.Backend.
func (b *Backend) Glob(ctx context.Context, pattern string) ([]string, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	re, err := globRegexp(pattern)
	if err != nil {
		return nil, err
	}
	root, err := b.openRoot()
	if err != nil {
		return nil, err
	}
	defer root.Close()
	var out []string
	err = fs.WalkDir(root.FS(), ".", func(p string, entry fs.DirEntry, walkErr error) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		if walkErr != nil || entry.IsDir() {
			return nil
		}
		p = filepath.ToSlash(p)
		if re.MatchString(p) {
			if b.options.MaxResults > 0 && len(out) >= b.options.MaxResults {
				return fmt.Errorf("vfs/localfs: glob exceeded %d results", b.options.MaxResults)
			}
			out = append(out, p)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Strings(out)
	return out, nil
}

// Grep implements vfs.Backend.
func (b *Backend) Grep(ctx context.Context, pattern, path string) ([]vfs.Match, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	re, err := regexp.Compile(pattern)
	if err != nil {
		return nil, err
	}
	abs, err := b.resolve(path, policy.AccessRead)
	if err != nil {
		return nil, err
	}
	root, err := b.openRoot()
	if err != nil {
		return nil, err
	}
	defer root.Close()
	name, err := b.rootedName(abs)
	if err != nil {
		return nil, err
	}
	info, err := root.Stat(name)
	if err != nil {
		return nil, mapErr(err)
	}
	var out []vfs.Match
	add := func(p string) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		p = filepath.ToSlash(p)
		if _, err := b.resolve(p, policy.AccessRead); err != nil {
			return err
		}
		data, err := b.readFile(ctx, root, p, b.options.MaxGrepFileBytes)
		if err != nil {
			if b.options.bounded() || ctx.Err() != nil {
				return err
			}
			return nil
		}
		for i, line := range strings.Split(string(data), "\n") {
			if err := ctx.Err(); err != nil {
				return err
			}
			if re.MatchString(line) {
				if b.options.MaxResults > 0 && len(out) >= b.options.MaxResults {
					return fmt.Errorf("vfs/localfs: grep exceeded %d results", b.options.MaxResults)
				}
				out = append(out, vfs.Match{Path: p, Line: i + 1, Text: line})
			}
		}
		return nil
	}
	if info.IsDir() {
		err = fs.WalkDir(root.FS(), name, func(p string, entry fs.DirEntry, walkErr error) error {
			if err := ctx.Err(); err != nil {
				return err
			}
			if walkErr != nil || entry.IsDir() {
				return nil
			}
			if err := add(p); err != nil {
				if errors.Is(err, vfs.ErrNotFound) {
					return nil
				}
				return err
			}
			return nil
		})
	} else {
		err = add(name)
	}
	if err != nil {
		return nil, err
	}
	return out, nil
}

func entryFor(root, abs string, info os.FileInfo) vfs.Entry {
	return vfs.Entry{
		Path:    virtualPath(root, abs),
		Name:    info.Name(),
		Size:    info.Size(),
		Mode:    info.Mode().String(),
		IsDir:   info.IsDir(),
		ModTime: info.ModTime().UTC(),
	}
}

func mapErr(err error) error {
	if err == nil {
		return nil
	}
	if os.IsNotExist(err) {
		return fmt.Errorf("%w: %v", vfs.ErrNotFound, err)
	}
	return err
}

func globRegexp(pattern string) (*regexp.Regexp, error) {
	p := filepath.ToSlash(pattern)
	var b strings.Builder
	b.WriteString("^")
	for i := 0; i < len(p); i++ {
		switch p[i] {
		case '*':
			if i+1 < len(p) && p[i+1] == '*' {
				b.WriteString(".*")
				i++
			} else {
				b.WriteString("[^/]*")
			}
		case '?':
			b.WriteString("[^/]")
		default:
			b.WriteString(regexp.QuoteMeta(string(p[i])))
		}
	}
	b.WriteString("$")
	return regexp.Compile(b.String())
}
