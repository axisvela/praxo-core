//go:build linux

package process

import (
	"encoding/json"

	"golang.org/x/sys/unix"
)

func fakeRlimitPayload() string {
	var addressSpace, cpu, processes unix.Rlimit
	_ = unix.Getrlimit(unix.RLIMIT_AS, &addressSpace)
	_ = unix.Getrlimit(unix.RLIMIT_CPU, &cpu)
	_ = unix.Getrlimit(unix.RLIMIT_NPROC, &processes)
	raw, _ := json.Marshal(map[string]int64{
		"as_mb":       int64(addressSpace.Cur) / (1024 * 1024),
		"cpu_seconds": int64(cpu.Cur),
		"nproc":       int64(processes.Cur),
	})
	return string(raw)
}
