//go:build linux

package process

import (
	"fmt"
	"math"
	"os/exec"
	"strings"

	"github.com/axisvela/praxo-core-go/v2/pkg/plugin"
)

// preExecCommand wraps a limited Linux plugin in a trusted POSIX shell that
// applies rlimits before exec. This closes the post-spawn window in which the
// child (or a descendant it creates immediately) could otherwise run before a
// parent-installed prlimit. The test seam bypasses the wrapper so injected
// installer outcomes keep their existing semantics.
func preExecCommand(path string, args []string, limits plugin.ResourceLimits,
	require, seam bool) (string, []string, bool, error) {
	if !require || seam || limits.IsZero() {
		return path, args, false, nil
	}
	shell, err := exec.LookPath("sh")
	if err != nil {
		return "", nil, false, fmt.Errorf(
			"pluginrt/process: RequireLimits needs a POSIX shell for pre-exec limits: %w", err)
	}
	script, err := limitScript(limits)
	if err != nil {
		return "", nil, false, err
	}
	argv := make([]string, 0, len(args)+4)
	argv = append(argv, "-c", script, "--", path)
	argv = append(argv, args...)
	return shell, argv, true, nil
}

// nprocLimitScript defines set_nproc, which applies RLIMIT_NPROC across shell
// dialects. dash uses a different ulimit flag than bash for the process count;
// the POSIX /proc readback confirms the process limit actually changed so an
// unsupported flag cannot masquerade as a successful limit.
const nprocLimitScript = `set_nproc() {
  n=$1
  if ulimit -u "$n" 2>/dev/null; then
    return 0
  fi
  if ulimit -p "$n" 2>/dev/null && [ "$(awk '/^Max processes/{print $3; exit}' /proc/self/limits 2>/dev/null)" = "$n" ]; then
    return 0
  fi
  return 1
}
`

func limitScript(limits plugin.ResourceLimits) (string, error) {
	var script strings.Builder
	if limits.MemoryMB > 0 {
		mb := int64(limits.MemoryMB)
		if mb > math.MaxInt64/1024 {
			return "", fmt.Errorf("pluginrt/process: memory limit %d MB overflows", limits.MemoryMB)
		}
		fmt.Fprintf(&script, "ulimit -v %d || exit 125\n", mb*1024)
	}
	if limits.MaxProcesses > 0 {
		script.WriteString(nprocLimitScript)
		fmt.Fprintf(&script, "set_nproc %d || exit 125\n", limits.MaxProcesses)
	}
	if limits.CPUSeconds > 0 {
		fmt.Fprintf(&script, "ulimit -t %d || exit 125\n", limits.CPUSeconds)
	}
	script.WriteString("exec \"$@\"\n")
	return script.String(), nil
}

func preExecHandle(pid int) resourceHandle {
	return &rlimitResourceHandle{pid: pid}
}
