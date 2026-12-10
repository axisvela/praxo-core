package localfs

import (
	"context"
	"net"
	"path/filepath"
	"strings"
	"testing"
)

func TestUnboundedRejectsNonregularFiles(t *testing.T) {
	b, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if data, err := b.Read(context.Background(), "."); err == nil || data != nil || !strings.Contains(err.Error(), "not regular") {
		t.Fatalf("Read directory = %q, %v", data, err)
	}

	root := t.TempDir()
	listener, err := net.Listen("unix", filepath.Join(root, "socket"))
	if err != nil {
		t.Skipf("unix sockets unavailable: %v", err)
	}
	defer listener.Close()
	ub, err := New(root)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ub.Read(context.Background(), "socket"); err == nil || !strings.Contains(err.Error(), "not regular") {
		t.Fatalf("Read socket = %v", err)
	}
}
