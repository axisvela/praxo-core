//go:build !linux

package process

import "github.com/axisvela/praxo-core-go/v2/pkg/plugin"

func preExecCommand(path string, args []string, limits plugin.ResourceLimits,
	require, seam bool) (string, []string, bool, error) {
	return path, args, false, nil
}

func preExecHandle(pid int) resourceHandle { return nil }
