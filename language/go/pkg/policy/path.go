package policy

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

// PathAccess is a filesystem access level.
type PathAccess string

const (
	// AccessRead permits reading.
	AccessRead PathAccess = "read"
	// AccessWrite permits writing.
	AccessWrite PathAccess = "write"
	// AccessReadWrite permits reading and writing.
	AccessReadWrite PathAccess = "readwrite"
)

// PathGrant grants one filesystem subtree an access level. Roots are resolved
// at construction, so a symlinked root is compared by its real path.
type PathGrant struct {
	Root   string     `json:"root"`
	Access PathAccess `json:"access"`
}

// PathChecker is a deny-by-default filesystem containment check. It resolves
// symlinks on the target and on every grant root before comparing, so a
// symlink cannot move a path outside an allowed root.
type PathChecker struct {
	grants []PathGrant
}

// NewPathChecker resolves the grant roots and returns a checker. An empty
// grant set denies every path.
func NewPathChecker(grants []PathGrant) (*PathChecker, error) {
	out := make([]PathGrant, 0, len(grants))
	for _, g := range grants {
		if g.Root == "" {
			return nil, errors.New("policy: path grant root is required")
		}
		if !validPathAccess(g.Access) {
			return nil, fmt.Errorf("policy: invalid grant access %q", g.Access)
		}
		root, err := resolvePath(g.Root)
		if err != nil {
			return nil, err
		}
		out = append(out, PathGrant{Root: root, Access: g.Access})
	}
	return &PathChecker{grants: out}, nil
}

// Check reports whether target may be used at the requested access level.
// A denial is not an error: callers should inspect Decision.Allowed. An error
// means the path could not be resolved safely (fail closed).
func (c *PathChecker) Check(target string, need PathAccess) (Decision, error) {
	if !validPathAccess(need) {
		return Decision{}, fmt.Errorf("policy: invalid requested access %q", need)
	}
	if c == nil || len(c.grants) == 0 {
		return Decision{Allowed: false, Reason: "no allowed roots"}, nil
	}
	resolved, err := resolvePath(target)
	if err != nil {
		return Decision{}, err
	}
	matched := ""
	for _, g := range c.grants {
		if !within(g.Root, resolved) {
			continue
		}
		matched = g.Root
		if g.Access.allows(need) {
			return Decision{Allowed: true, Reason: "path within " + g.Root}, nil
		}
	}
	if matched != "" {
		return Decision{Allowed: false, Reason: "path within " + matched + " but the grant is insufficient"}, nil
	}
	return Decision{Allowed: false, Reason: "path outside allowed roots"}, nil
}

// Allowed reports whether target may be used at the requested access level.
func (c *PathChecker) Allowed(target string, need PathAccess) bool {
	d, err := c.Check(target, need)
	return err == nil && d.Allowed
}

func validPathAccess(a PathAccess) bool {
	switch a {
	case AccessRead, AccessWrite, AccessReadWrite:
		return true
	default:
		return false
	}
}

func (a PathAccess) allows(need PathAccess) bool {
	switch need {
	case AccessRead:
		return a == AccessRead || a == AccessReadWrite
	case AccessWrite:
		return a == AccessWrite || a == AccessReadWrite
	case AccessReadWrite:
		return a == AccessReadWrite
	default:
		return false
	}
}

func within(root, target string) bool {
	if runtime.GOOS == "windows" {
		root = strings.ToLower(root)
		target = strings.ToLower(target)
	}
	rel, err := filepath.Rel(root, target)
	if err != nil {
		return false
	}
	return rel == "." || (rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)))
}

func resolvePath(p string) (string, error) {
	abs, err := absoluteRaw(p)
	if err != nil {
		return "", fmt.Errorf("policy: resolve %s: %w", p, err)
	}
	return resolveComponents(abs, 0)
}

const maxResolveSteps = 256

func absoluteRaw(p string) (string, error) {
	if filepath.IsAbs(p) {
		return p, nil
	}
	cwd, err := os.Getwd()
	if err != nil {
		return "", err
	}
	if runtime.GOOS == "windows" && len(p) > 0 && (p[0] == '\\' || p[0] == '/') {
		if volume := filepath.VolumeName(cwd); volume != "" {
			return volume + string(filepath.Separator) + strings.TrimLeft(p, `\/`), nil
		}
	}
	return cwd + string(filepath.Separator) + p, nil
}

func resolveComponents(raw string, steps int) (string, error) {
	if steps > maxResolveSteps {
		return "", fmt.Errorf("policy: resolve %s: too many components", raw)
	}
	slash := filepath.ToSlash(raw)
	prefix, rest := splitPrefix(slash)
	if prefix == "" {
		return "", fmt.Errorf("policy: resolve %s: path is not absolute", raw)
	}
	parts := strings.Split(rest, "/")
	resolved := prefix
	for i, part := range parts {
		switch part {
		case "", ".":
			continue
		case "..":
			resolved = parentOf(resolved)
			continue
		}
		candidate := joinSlash(resolved, part)
		info, err := os.Lstat(filepath.FromSlash(candidate))
		if err != nil {
			if os.IsNotExist(err) {
				resolved = candidate
				continue
			}
			return "", fmt.Errorf("policy: resolve %s: %w", candidate, err)
		}
		target, linkErr := os.Readlink(filepath.FromSlash(candidate))
		isLink := info.Mode()&os.ModeSymlink != 0
		if isLink && linkErr != nil {
			return "", fmt.Errorf("policy: resolve %s: %w", candidate, linkErr)
		}
		if isLink || linkErr == nil {
			targetSlash := filepath.ToSlash(target)
			if !filepath.IsAbs(filepath.FromSlash(targetSlash)) && !strings.HasPrefix(targetSlash, "//") {
				targetSlash = joinSlash(parentOf(candidate), targetSlash)
			}
			return resolveComponents(joinTail(targetSlash, parts[i+1:]), steps+1)
		}
		real, err := filepath.EvalSymlinks(filepath.FromSlash(candidate))
		if err != nil {
			return "", fmt.Errorf("policy: resolve %s: %w", candidate, err)
		}
		resolved = filepath.ToSlash(real)
	}
	return filepath.FromSlash(resolved), nil
}

func splitPrefix(path string) (string, string) {
	if len(path) >= 2 && path[1] == ':' {
		prefix := path[:2]
		rest := path[2:]
		if strings.HasPrefix(rest, "/") {
			prefix += "/"
			rest = rest[1:]
		}
		return prefix, rest
	}
	if runtime.GOOS == "windows" && strings.HasPrefix(path, "//") {
		parts := strings.SplitN(path[2:], "/", 3)
		if len(parts) >= 2 {
			prefix := "//" + parts[0] + "/" + parts[1]
			if len(parts) == 3 {
				return prefix, parts[2]
			}
			return prefix, ""
		}
		return path, ""
	}
	if strings.HasPrefix(path, "/") {
		return "/", path[1:]
	}
	return "", path
}

func parentOf(path string) string {
	prefix, rest := splitPrefix(path)
	if rest == "" {
		return prefix
	}
	if index := strings.LastIndex(rest, "/"); index >= 0 {
		return prefix + rest[:index]
	}
	return prefix
}

func joinSlash(base, child string) string {
	if base == "" {
		return child
	}
	if strings.HasSuffix(base, "/") {
		return base + child
	}
	return base + "/" + child
}

func joinTail(base string, tail []string) string {
	for _, part := range tail {
		if part == "" {
			continue
		}
		base = joinSlash(base, part)
	}
	return base
}
