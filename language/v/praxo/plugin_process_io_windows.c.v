module praxo

import os
import time

fn C.SetNamedPipeHandleState(voidptr, &u32, voidptr, voidptr) bool

fn plugin_process_write(mut process os.Process, text string, deadline time.Time) ! {
	if process.wdata == unsafe { nil } {
		return PluginProcessError{ code: 'INTERNAL', message: 'plugin: input stream closed' }
	}
	data := unsafe { &os.WProcess(process.wdata) }
	plugin_process_write_handle(data.child_stdin_write, text, deadline)!
}

fn plugin_process_write_handle(handle voidptr, text string, deadline time.Time) ! {
	mut mode := u32(C.PIPE_NOWAIT)
	if !C.SetNamedPipeHandleState(handle, &mode, unsafe { nil }, unsafe { nil }) {
		return PluginProcessError{ code: 'INTERNAL', message: 'plugin: cannot configure nonblocking input' }
	}
	mut offset := 0
	for offset < text.len {
		if time.now() >= deadline {
			return PluginProcessError{ code: 'TIMEOUT', message: 'plugin: invocation timed out' }
		}
		remaining := text.len - offset
		chunk := if remaining > 4096 { 4096 } else { remaining }
		mut written := u32(0)
		ok := unsafe { C.WriteFile(handle, text.str + offset, u32(chunk), &written, nil) }
		if !ok {
			code := C.GetLastError()
			if code !in [u32(C.ERROR_NO_DATA), u32(C.ERROR_PIPE_BUSY)] {
				return PluginProcessError{ code: 'INTERNAL', message: 'plugin: input write failed' }
			}
		}
		if written > u32(chunk) {
			return PluginProcessError{ code: 'INTERNAL', message: 'plugin: invalid input write count' }
		}
		offset += int(written)
		if written == 0 {
			time.sleep(2 * time.millisecond)
		}
	}
}
