package cubesandbox

import (
	"context"
	"errors"
	"testing"

	sdk "github.com/tencentcloud/CubeSandbox/sdk/go"
)

type listingSandbox struct {
	sdkSandbox
	entries []sdk.FileEntry
	err     error
	removed []string
}

func (s *listingSandbox) List(context.Context, string) ([]sdk.FileEntry, error) {
	return s.entries, s.err
}

func (s *listingSandbox) Remove(_ context.Context, target string) error {
	s.removed = append(s.removed, target)
	return nil
}

func TestUnsafeRecursiveDeleteDoesNotRemove(t *testing.T) {
	for _, target := range []string{"root", "outside", "root/../outside", "root/sub/file", ""} {
		box := &listingSandbox{
			sdkSandbox: &fakeSandbox{files: map[string][]byte{"root/file": nil}},
			entries:    []sdk.FileEntry{{Path: target, Type: "FILE_TYPE_DIRECTORY"}},
		}
		s := &Session{box: box}
		if err := s.Delete(context.Background(), "root", true); err == nil || len(box.removed) != 0 {
			t.Fatalf("target=%q err=%v removed=%v", target, err, box.removed)
		}
	}
	box := &listingSandbox{sdkSandbox: &fakeSandbox{files: map[string][]byte{"root/file": nil}}, err: errors.New("listing failed")}
	if err := (&Session{box: box}).Delete(context.Background(), "root", true); err == nil || len(box.removed) != 0 {
		t.Fatalf("err=%v removed=%v", err, box.removed)
	}
}

func TestListFallbackAndCancellation(t *testing.T) {
	box := &listingSandbox{entries: []sdk.FileEntry{{Name: "file"}}}
	s := &Session{box: box}
	entries, err := s.List(context.Background(), "root")
	if err != nil || len(entries) != 1 || entries[0].Path != "root/file" {
		t.Fatalf("entries=%v err=%v", entries, err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := s.List(ctx, "root"); !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
}
