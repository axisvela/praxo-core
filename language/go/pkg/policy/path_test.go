package policy

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestPathCheckerReadInsideRoot(t *testing.T) {
	root := t.TempDir()
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(root, "a.txt"), AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if !d.Allowed {
		t.Fatalf("denied in-root read: %+v", d)
	}
}

func TestPathCheckerDeniesWriteWithReadGrant(t *testing.T) {
	root := t.TempDir()
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessRead}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(root, "a.txt"), AccessWrite)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("read grant allowed a write")
	}
}

func TestPathCheckerWriteGrant(t *testing.T) {
	root := t.TempDir()
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(root, "a.txt"), AccessWrite)
	if err != nil {
		t.Fatal(err)
	}
	if !d.Allowed {
		t.Fatal("write grant denied a write")
	}
}

func TestPathCheckerDeniesSiblingPrefix(t *testing.T) {
	base := t.TempDir()
	root := filepath.Join(base, "root")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	outside := filepath.Join(base, "root-evil")
	if err := os.MkdirAll(outside, 0o755); err != nil {
		t.Fatal(err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(outside, "x.txt"), AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("sibling prefix was treated as inside the root")
	}
}

func TestPathCheckerDeniesWindowsDriveRootRelative(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("Windows drive-root-relative path semantics")
	}
	cwd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: cwd, Access: AccessRead}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(`\outside\file.txt`, AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("drive-root-relative path was treated as inside the working directory")
	}
}

func TestPathCheckerDeniesTraversal(t *testing.T) {
	base := t.TempDir()
	root := filepath.Join(base, "root")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(root, "..", "outside", "x.txt"), AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("traversal outside the root was allowed")
	}
}

func TestPathCheckerNonExistentInsideRoot(t *testing.T) {
	root := t.TempDir()
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(root, "new", "dir", "file.txt"), AccessWrite)
	if err != nil {
		t.Fatal(err)
	}
	if !d.Allowed {
		t.Fatalf("non-existent in-root path denied: %+v", d)
	}
}

func TestPathCheckerSymlinkEscape(t *testing.T) {
	root := t.TempDir()
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "secret.txt"), []byte("secret"), 0o600); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(root, "link")
	if err := os.Symlink(outside, link); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(link, "secret.txt"), AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("symlink escape was allowed")
	}
}

func TestPathCheckerRootSymlink(t *testing.T) {
	real := t.TempDir()
	alias := filepath.Join(t.TempDir(), "alias")
	if err := os.Symlink(real, alias); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: alias, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(real, "file.txt"), AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if !d.Allowed {
		t.Fatal("resolved root symlink did not match the real root")
	}
}

func TestPathCheckerDanglingSymlinkEscape(t *testing.T) {
	root := t.TempDir()
	outside := t.TempDir()
	link := filepath.Join(root, "link")
	if err := os.Symlink(filepath.Join(outside, "new.txt"), link); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(link, AccessWrite)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("dangling symlink escape was allowed")
	}
}

func TestPathCheckerSymlinkCycleFailsClosed(t *testing.T) {
	root := t.TempDir()
	a := filepath.Join(root, "a")
	b := filepath.Join(root, "b")
	if err := os.Symlink(b, a); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	if err := os.Symlink(a, b); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(a, AccessWrite)
	if err == nil && d.Allowed {
		t.Fatal("symlink cycle was allowed")
	}
}

func TestPathCheckerSymlinkParentEscape(t *testing.T) {
	root := t.TempDir()
	outside := t.TempDir()
	subdir := filepath.Join(outside, "subdir")
	if err := os.MkdirAll(subdir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(outside, "secret.txt"), []byte("secret"), 0o600); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(root, "link")
	if err := os.Symlink(subdir, link); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(
		link+string(filepath.Separator)+".."+string(filepath.Separator)+"secret.txt",
		AccessRead,
	)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("link parent escape was allowed")
	}
}

func TestPathCheckerDanglingAncestorEscape(t *testing.T) {
	root := t.TempDir()
	outside := t.TempDir()
	link := filepath.Join(root, "dangling")
	if err := os.Symlink(filepath.Join(outside, "missing"), link); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(link, "child.txt"), AccessWrite)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("dangling ancestor escape was allowed")
	}
}

func TestPathCheckerJunctionMissingTargetEscape(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("windows junction test")
	}
	root := t.TempDir()
	outside := t.TempDir()
	subdir := filepath.Join(outside, "subdir")
	if err := os.MkdirAll(subdir, 0o755); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(root, "link")
	if err := exec.Command("cmd", "/c", "mklink", "/J", link, subdir).Run(); err != nil {
		t.Skipf("junction unavailable: %v", err)
	}
	t.Cleanup(func() { _ = exec.Command("cmd", "/c", "rmdir", link).Run() })
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(link, "new.txt"), AccessWrite)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("junction missing-target escape was allowed")
	}
}

func TestPathCheckerEmptyGrantsDeny(t *testing.T) {
	c, err := NewPathChecker(nil)
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(t.TempDir(), "x"), AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if d.Allowed {
		t.Fatal("empty grant set allowed a path")
	}
}

func TestPathCheckerInvalidAccess(t *testing.T) {
	if _, err := NewPathChecker([]PathGrant{{Root: t.TempDir(), Access: PathAccess("execute")}}); err == nil {
		t.Fatal("invalid grant access accepted")
	}
	c, err := NewPathChecker([]PathGrant{{Root: t.TempDir(), Access: AccessRead}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.Check(filepath.Join(t.TempDir(), "x"), PathAccess("execute")); err == nil {
		t.Fatal("invalid requested access accepted")
	}
}

func TestPathCheckerRejectsNULByte(t *testing.T) {
	root := t.TempDir()
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(filepath.Join(root, "bad\x00name"), AccessRead)
	if err == nil && d.Allowed {
		t.Fatal("path containing a NUL byte was allowed")
	}
}

func TestPathCheckerDeniesDriveRelativePath(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("windows-only drive-relative check")
	}
	root := t.TempDir()
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	d, err := c.Check(`C:evil.txt`, AccessRead)
	if err == nil && d.Allowed {
		t.Fatal("drive-relative path was allowed")
	}
}

func TestPathCheckerWindowsCaseInsensitive(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("windows-only case check")
	}
	root := t.TempDir()
	c, err := NewPathChecker([]PathGrant{{Root: root, Access: AccessReadWrite}})
	if err != nil {
		t.Fatal(err)
	}
	target := filepath.Join(strings.ToUpper(root), "File.txt")
	d, err := c.Check(target, AccessRead)
	if err != nil {
		t.Fatal(err)
	}
	if !d.Allowed {
		t.Fatal("case-different path inside the root was denied")
	}
}
