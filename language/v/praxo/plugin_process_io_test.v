module praxo

import time

fn test_windows_pipe_write_budget() {
	$if windows {
		mut reader := voidptr(unsafe { nil })
		mut writer := voidptr(unsafe { nil })
		assert C.CreatePipe(&reader, &writer, unsafe { nil }, 4096)
		defer {
			C.CloseHandle(reader)
			C.CloseHandle(writer)
		}
		started := time.now()
		mut timed_out := false
		plugin_process_write_handle(writer, 'x'.repeat(1024 * 1024),
			started.add(100 * time.millisecond)) or {
			timed_out = err.msg().contains('TIMEOUT')
		}
		assert timed_out
		assert time.since(started) < 2 * time.second
	}
}

fn test_windows_pipe_write_progress() {
	$if windows {
		mut reader := voidptr(unsafe { nil })
		mut writer := voidptr(unsafe { nil })
		assert C.CreatePipe(&reader, &writer, unsafe { nil }, 4096)
		defer {
			C.CloseHandle(reader)
			C.CloseHandle(writer)
		}
		plugin_process_write_handle(writer, 'hello', time.now().add(time.second)) or {
			panic(err)
		}
		mut bytes := []u8{len: 5}
		mut count := u32(0)
		assert unsafe { C.ReadFile(reader, bytes.data, 5, &count, nil) }
		assert count == 5
		assert bytes.bytestr() == 'hello'
	}
}
