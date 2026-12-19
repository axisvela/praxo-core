module praxo

import os
import time

#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

fn C.fcntl(int, int, ...int) int
fn C.write(int, voidptr, usize) isize

fn plugin_process_write(mut process os.Process, text string, deadline time.Time) ! {
	fd := process.stdio_fd[0]
	flags := C.fcntl(fd, C.F_GETFL)
	if flags < 0 || C.fcntl(fd, C.F_SETFL, flags | C.O_NONBLOCK) < 0 {
		return PluginProcessError{ code: 'INTERNAL', message: 'plugin: cannot configure nonblocking input' }
	}
	mut offset := 0
	for offset < text.len {
		if time.now() >= deadline {
			return PluginProcessError{ code: 'TIMEOUT', message: 'plugin: invocation timed out' }
		}
		remaining := text.len - offset
		chunk := if remaining > 4096 { 4096 } else { remaining }
		count := unsafe { C.write(fd, text.str + offset, usize(chunk)) }
		if count > 0 {
			offset += int(count)
		} else {
			code := C.errno
			if count < 0 && code !in [C.EAGAIN, C.EWOULDBLOCK, C.EINTR] {
				return PluginProcessError{ code: 'INTERNAL', message: 'plugin: input write failed' }
			}
			time.sleep(2 * time.millisecond)
		}
	}
}
