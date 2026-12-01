package daytona

import (
	"context"
	"testing"

	"github.com/daytona/clients/sdk-go/pkg/types"
)

type listingSandbox struct {
	sdkSandbox
	entries []*types.FileInfo
}

func (s *listingSandbox) ListFiles(context.Context, string) ([]*types.FileInfo, error) {
	return s.entries, nil
}

func TestRejectUnsafeListings(t *testing.T) {
	for _, entries := range [][]*types.FileInfo{
		{nil}, {{Path: "root", IsDirectory: true}}, {{Path: "outside"}},
		{{Name: "../outside"}}, {{Path: "root/sub/file"}},
		{{Path: "root/file"}, {Path: "root/./file"}},
	} {
		s := &Session{box: &listingSandbox{entries: entries}}
		if _, err := s.List(context.Background(), "root"); err == nil {
			t.Fatalf("List accepted %v", entries)
		}
		if _, err := s.walk(context.Background(), "root"); err == nil {
			t.Fatalf("walk accepted %v", entries)
		}
	}
	s := &Session{box: &listingSandbox{entries: []*types.FileInfo{{Name: "file"}}}}
	entries, err := s.List(context.Background(), "root")
	if err != nil || len(entries) != 1 || entries[0].Path != "root/file" {
		t.Fatalf("entries=%v err=%v", entries, err)
	}
}
