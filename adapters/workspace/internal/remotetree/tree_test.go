package remotetree

import (
	"context"
	"errors"
	"fmt"
	"path"
	"strings"
	"testing"
)

func TestChild(t *testing.T) {
	for _, test := range []struct {
		parent, target, name, want string
	}{
		{".", "file", "", "file"},
		{"/root", "/root/file", "", "/root/file"},
		{"root", "", "file", "root/file"},
		{"/", "/file", "", "/file"},
	} {
		got, err := Child(test.parent, test.target, test.name)
		if err != nil || got != test.want {
			t.Fatalf("Child(%q, %q, %q) = %q, %v", test.parent, test.target, test.name, got, err)
		}
	}
	for _, target := range []string{"", "root", "root/.", "root/..", "root/../outside", "root/sub/file", "/root/file", "root-sibling/file", "root/evil\\file", "root/evil\x00file"} {
		if _, err := Child("root", target, ""); err == nil {
			t.Errorf("accepted invalid child %q", target)
		}
	}
	for _, name := range []string{"", ".", "..", "../outside", "/outside", "sub/file", "sub\\file"} {
		if _, err := Child("root", "", name); err == nil {
			t.Errorf("accepted invalid name %q", name)
		}
	}
}

type node struct {
	path string
	dir  bool
}

func walk(ctx context.Context, list func(context.Context, string) ([]node, error), dirs bool) ([]node, error) {
	return Walk(ctx, "root", list, func(n node) string { return n.path }, func(n node) bool { return n.dir }, dirs)
}

func TestWalkBudgets(t *testing.T) {
	t.Run("depth", func(t *testing.T) {
		calls := 0
		out, err := walk(context.Background(), func(_ context.Context, parent string) ([]node, error) {
			calls++
			return []node{{path.Join(parent, "dir"), true}}, nil
		}, false)
		if err == nil || !strings.Contains(err.Error(), "depth") || out != nil || calls != MaxDepth+1 {
			t.Fatalf("out=%v err=%v calls=%d", out, err, calls)
		}
	})
	t.Run("nodes", func(t *testing.T) {
		calls := 0
		out, err := walk(context.Background(), func(_ context.Context, parent string) ([]node, error) {
			calls++
			count := MaxNodes
			if parent != "root" {
				count = 1
			}
			entries := make([]node, count)
			for i := range entries {
				entries[i] = node{path.Join(parent, fmt.Sprint(i)), i == 0}
			}
			return entries, nil
		}, true)
		if err == nil || !strings.Contains(err.Error(), "node budget") || out != nil || calls != 2 {
			t.Fatalf("out=%v err=%v calls=%d", out, err, calls)
		}
	})
}

func TestWalkRejectsInvalidListings(t *testing.T) {
	for _, entries := range [][]node{
		{{"root", true}}, {{"outside", true}}, {{"root/../outside", true}},
		{{"root/file", false}, {"root/./file", false}},
	} {
		calls := 0
		out, err := walk(context.Background(), func(context.Context, string) ([]node, error) {
			calls++
			return entries, nil
		}, true)
		if err == nil || out != nil || calls != 1 {
			t.Fatalf("entries=%v out=%v err=%v calls=%d", entries, out, err, calls)
		}
	}
}

func TestWalkCancellationAndPostorder(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := walk(ctx, func(context.Context, string) ([]node, error) {
		t.Fatal("listed after cancellation")
		return nil, nil
	}, false)
	if !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
	ctx, cancel = context.WithCancel(context.Background())
	_, err = walk(ctx, func(context.Context, string) ([]node, error) {
		cancel()
		return []node{{"root/file", false}}, nil
	}, false)
	if !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
	out, err := walk(context.Background(), func(_ context.Context, parent string) ([]node, error) {
		if parent == "root" {
			return []node{{"root/dir", true}}, nil
		}
		return []node{{"root/dir/file", false}}, nil
	}, true)
	if err != nil || len(out) != 2 || out[0].path != "root/dir/file" || out[1].path != "root/dir" {
		t.Fatalf("out=%v err=%v", out, err)
	}
}
