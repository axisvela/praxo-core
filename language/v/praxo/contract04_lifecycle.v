module praxo

import sync
import time

pub type Contract04ResourceCloser = fn () !
pub type Contract04ResourceClose = fn (int) !

pub struct Contract04OpenResult {
pub:
	resource      int
	has_resource  bool
	error_message string
}

pub type Contract04OpenFn = fn () Contract04OpenResult

pub struct Contract04LifetimeEntry {
mut:
	path      string
	closer    ?Contract04ResourceCloser
	attempted bool
}

@[heap]
struct Contract04SharedDone {
mut:
	mutex   &sync.Mutex = unsafe { nil }
	done    bool
	failed  bool
	message string
}

fn c04_shared_done_record(mut done Contract04SharedDone, failed bool, message string) {
	done.mutex.lock()
	done.done = true
	done.failed = failed
	done.message = message
	done.mutex.unlock()
}

@[heap]
struct Contract04Lease {
mut:
	mutex               &sync.Mutex = unsafe { nil }
	cleanup_timeout_ms  i64
	custom_close        ?Contract04ResourceClose
	resource            int
	open_error          string
	open_finished       bool
	release_requested   bool
	close_started       bool
	close_finished      bool
	close_error         string
}

fn c04_lease_worker(mut lease Contract04Lease) {
	lease.mutex.lock()
	resource := lease.resource
	custom := lease.custom_close
	lease.mutex.unlock()
	mut close_error := ''
	if resource != 0 {
		if closer := custom {
			closer(resource) or { close_error = err.msg() }
		}
	}
	lease.mutex.lock()
	lease.close_error = close_error
	lease.close_finished = true
	lease.mutex.unlock()
}

fn c04_lease_start_close_locked(mut lease Contract04Lease) {
	if !lease.release_requested || !lease.open_finished || lease.close_started {
		return
	}
	lease.close_started = true
	spawn c04_lease_worker(mut lease)
}

fn c04_lease_finish_open(mut lease Contract04Lease, result Contract04OpenResult) {
	lease.mutex.lock()
	lease.resource = if result.has_resource { result.resource } else { 0 }
	lease.open_error = result.error_message
	if result.error_message != '' && !result.has_resource {
		lease.open_error = if result.error_message != '' { result.error_message } else { 'open failed' }
	}
	if result.error_message == '' && !result.has_resource {
		lease.open_error = 'open returned no owned resource'
	}
	lease.open_finished = true
	if lease.open_error != '' {
		lease.release_requested = true
	}
	c04_lease_start_close_locked(mut lease)
	lease.mutex.unlock()
}

fn c04_lease_request_release(mut lease Contract04Lease) {
	lease.mutex.lock()
	lease.release_requested = true
	c04_lease_start_close_locked(mut lease)
	lease.mutex.unlock()
}

fn c04_lease_release_bounded(mut lease Contract04Lease) ! {
	c04_lease_request_release(mut lease)
	deadline := time.now().unix_nano() + lease.cleanup_timeout_ms * 1_000_000
	for {
		lease.mutex.lock()
		if lease.close_finished {
			close_error := lease.close_error
			lease.mutex.unlock()
			if close_error != '' {
				return error('cleanup_failed|${close_error}')
			}
			return
		}
		open_finished := lease.open_finished
		lease.mutex.unlock()
		if !open_finished && time.now().unix_nano() >= deadline {
			return error('cleanup_timeout|cleanup timed out')
		}
		if time.now().unix_nano() >= deadline {
			return error('cleanup_timeout|cleanup timed out')
		}
		time.sleep(2 * time.millisecond)
	}
}

@[heap]
pub struct Contract04ResourceLifetime {
mut:
	mutex              &sync.Mutex = unsafe { nil }
	cleanup_timeout_ms i64
	entries            []Contract04LifetimeEntry
	releasing          bool
	released           bool
	release_cache      []Contract04Diagnostic
}

pub fn contract04_resource_lifetime(cleanup_timeout_ms i64) &Contract04ResourceLifetime {
	mut lifetime := &Contract04ResourceLifetime{
		mutex: sync.new_mutex()
		cleanup_timeout_ms: if cleanup_timeout_ms > 0 { cleanup_timeout_ms } else { 1000 }
	}
	return lifetime
}

fn c04_lifetime_own(mut lifetime Contract04ResourceLifetime, path string, closer Contract04ResourceCloser) ! {
	lifetime.mutex.lock()
	if lifetime.releasing {
		lifetime.mutex.unlock()
		return error('candidate cleanup has already started')
	}
	lifetime.entries << Contract04LifetimeEntry{
		path: path
		closer: closer
	}
	lifetime.mutex.unlock()
}

fn c04_open_worker(mut lease Contract04Lease, opener Contract04OpenFn) {
	result := opener()
	c04_lease_finish_open(mut lease, result)
}

fn c04_lifetime_open_owned(mut lifetime Contract04ResourceLifetime, path string,
	open_timeout_ms i64, opener Contract04OpenFn, close_fn ?Contract04ResourceClose,
	failure_stage string, failure_code string) !int {
	if open_timeout_ms <= 0 {
		return c04_config_failure(failure_stage, failure_code, path,
			'candidate preparation bounds are unavailable')
	}
	mut lease := &Contract04Lease{
		mutex: sync.new_mutex()
		cleanup_timeout_ms: lifetime.cleanup_timeout_ms
		custom_close: close_fn
	}
	lease_ref := lease
	c04_lifetime_own(mut lifetime, path, fn [lease_ref] () ! {
		mut target := lease_ref
		c04_lease_release_bounded(mut target)!
	})!
	spawn c04_open_worker(mut lease, opener)
	deadline := time.now().unix_nano() + open_timeout_ms * 1_000_000
	mut finished := false
	for time.now().unix_nano() < deadline {
		lease.mutex.lock()
		finished = lease.open_finished
		lease.mutex.unlock()
		if finished {
			break
		}
		time.sleep(2 * time.millisecond)
	}
	if !finished {
		lease.mutex.lock()
		finished = lease.open_finished
		lease.mutex.unlock()
	}
	if !finished {
		c04_lease_request_release(mut lease)
		return c04_config_failure(failure_stage, failure_code, path,
			'candidate resource preparation timed out')
	}
	lease.mutex.lock()
	resource := lease.resource
	open_error := lease.open_error
	lease.mutex.unlock()
	if open_error != '' || resource == 0 {
		c04_lease_request_release(mut lease)
		return c04_config_failure(failure_stage, failure_code, path,
			'candidate resource preparation failed')
	}
	return resource
}

fn c04_closer_worker(mut done_state Contract04SharedDone, closer Contract04ResourceCloser) {
	closer() or {
		c04_shared_done_record(mut done_state, true, err.msg())
		return
	}
	c04_shared_done_record(mut done_state, false, '')
}

pub fn (mut lifetime Contract04ResourceLifetime) release() []Contract04Diagnostic {
	return c04_lifetime_release(mut lifetime)
}

fn c04_lifetime_release(mut lifetime Contract04ResourceLifetime) []Contract04Diagnostic {
	lifetime.mutex.lock()
	if lifetime.released {
		cached := lifetime.release_cache.clone()
		lifetime.mutex.unlock()
		return cached
	}
	lifetime.releasing = true
	lifetime.released = true
	lifetime.mutex.unlock()
	mut diagnostics := []Contract04Diagnostic{}
	mut index := lifetime.entries.len - 1
	for index >= 0 {
		lifetime.mutex.lock()
		entry := lifetime.entries[index]
		already := lifetime.entries[index].attempted
		lifetime.entries[index].attempted = true
		lifetime.mutex.unlock()
		if !already {
			mut done_state := &Contract04SharedDone{mutex: sync.new_mutex()}
			if closer := entry.closer {
				spawn c04_closer_worker(mut done_state, closer)
			} else {
				c04_shared_done_record(mut done_state, false, '')
			}
			deadline := time.now().unix_nano() + lifetime.cleanup_timeout_ms * 1_000_000
			mut done := false
			for time.now().unix_nano() < deadline {
				done_state.mutex.lock()
				done = done_state.done
				done_state.mutex.unlock()
				if done {
					break
				}
				time.sleep(2 * time.millisecond)
			}
			if !done {
				done_state.mutex.lock()
				done = done_state.done
				done_state.mutex.unlock()
			}
			if !done {
				diagnostics << contract04_diag('binding', contract04_cleanup_incomplete, entry.path,
					'candidate resource cleanup did not complete successfully')
			} else {
				done_state.mutex.lock()
				failed := done_state.failed
				message := done_state.message
				done_state.mutex.unlock()
				if failed {
					if message.starts_with('cleanup_timeout') || message.starts_with('cleanup_incomplete') {
						diagnostics << contract04_diag('binding', contract04_cleanup_incomplete, entry.path,
							'candidate resource cleanup did not complete successfully')
					} else {
						diagnostics << contract04_diag('binding', contract04_cleanup_failed, entry.path,
							'candidate resource cleanup did not complete successfully')
					}
				}
			}
		}
		index--
	}
	lifetime.mutex.lock()
	lifetime.release_cache = diagnostics.clone()
	lifetime.mutex.unlock()
	return diagnostics
}
