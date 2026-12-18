module praxo

import os
import time

fn plugin_process_write(mut process os.Process, text string, deadline time.Time) ! {
	if time.now() >= deadline {
		return PluginProcessError{ code: 'TIMEOUT', message: 'plugin: invocation timed out' }
	}
	process.stdin_write(text)
}
