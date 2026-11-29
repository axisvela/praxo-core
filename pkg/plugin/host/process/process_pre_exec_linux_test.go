//go:build linux

package process

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core/v2/pkg/plugin"
)

func TestPreExecLimitsApplyBeforeExec(t *testing.T) {
	cfg := fakeConfig(t)
	cfg.RequireLimits = true
	cfg.Limits = plugin.ResourceLimits{CPUSeconds: 30}
	h := startFakeConfig(t, cfg)

	payload, err := h.Invoke(context.Background(), "tool.provider", "rlimit", nil)
	if err != nil {
		t.Fatalf("rlimit: %v", err)
	}
	var got map[string]int64
	if err := json.Unmarshal(payload, &got); err != nil {
		t.Fatalf("rlimit payload: %v", err)
	}
	if got["cpu_seconds"] != 30 {
		t.Fatalf("RLIMIT_CPU = %d, want 30", got["cpu_seconds"])
	}
}

func TestLimitScriptIncludesDimensions(t *testing.T) {
	script, err := limitScript(plugin.ResourceLimits{
		MemoryMB: 256, CPUSeconds: 30, MaxProcesses: 64,
	})
	if err != nil {
		t.Fatal(err)
	}
	for _, expected := range []string{
		"ulimit -v 262144", "ulimit -u 64", "ulimit -t 30", `exec "$@"`,
	} {
		if !strings.Contains(script, expected) {
			t.Fatalf("limit script %q is missing %q", script, expected)
		}
	}
}
