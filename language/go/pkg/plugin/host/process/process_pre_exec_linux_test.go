//go:build linux

package process

import (
	"context"
	"encoding/json"
	"os/exec"
	"strconv"
	"strings"
	"testing"

	"golang.org/x/sys/unix"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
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

func TestPreExecProcessLimitAppliesWithSystemShell(t *testing.T) {
	shell, err := exec.LookPath("sh")
	if err != nil {
		t.Skip("no POSIX sh available")
	}
	var limit unix.Rlimit
	if err := unix.Getrlimit(unix.RLIMIT_NPROC, &limit); err != nil {
		t.Skipf("RLIMIT_NPROC unavailable: %v", err)
	}
	const infinity = ^uint64(0)
	const maxInt32 = uint64(1<<31 - 1)
	usable := func(value uint64) bool {
		return value > 0 && value != infinity && value <= maxInt32
	}
	var target uint64
	switch {
	case usable(limit.Cur):
		target = limit.Cur
	case usable(limit.Max):
		target = limit.Max
	default:
		target = 1 << 20
	}
	if target < 4096 {
		raised := uint64(4096)
		if usable(limit.Max) && limit.Max < raised {
			raised = limit.Max
		}
		if raised > target && (limit.Max == infinity || raised <= limit.Max) {
			target = raised
		}
	}
	script, err := limitScript(plugin.ResourceLimits{MaxProcesses: int(target)})
	if err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command(shell, "-c", script, "--", "sh", "-c",
		`awk '/^Max processes/{print $3; exit}' /proc/self/limits 2>/dev/null`)
	out, err := cmd.Output()
	if err != nil {
		t.Fatalf("process limit script failed under %s: %v", shell, err)
	}
	if got := strings.TrimSpace(string(out)); got != strconv.FormatUint(target, 10) {
		t.Fatalf("RLIMIT_NPROC = %q, want %d", got, target)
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
		"ulimit -v 262144", "ulimit -t 30", `exec "$@"`,
		"set_nproc 64", `ulimit -u "$n"`, `ulimit -p "$n"`,
		"/proc/self/limits",
	} {
		if !strings.Contains(script, expected) {
			t.Fatalf("limit script %q is missing %q", script, expected)
		}
	}
}
