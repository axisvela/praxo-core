module praxo

import time

pub const lifecycle_run = 'run'
pub const lifecycle_policy = 'policy'
pub const lifecycle_model_action = 'modelAction'
pub const lifecycle_model_attempt = 'modelAttempt'
pub const lifecycle_tool_action = 'toolAction'
pub const lifecycle_tool_attempt = 'toolAttempt'

pub const lifecycle_start = 'start'
pub const lifecycle_end = 'end'

pub const lifecycle_outcome_completed = 'completed'
pub const lifecycle_outcome_policy_denied = 'policy-denied'
pub const lifecycle_outcome_failed = 'failed'
pub const lifecycle_outcome_cancelled = 'cancelled'
pub const lifecycle_outcome_timeout = 'timeout'
pub const lifecycle_outcome_unknown = 'unknown'

pub type LifecycleObserver = fn (event LifecycleEvent)

pub struct LifecycleError {
pub:
	code      string
	category  string
	operation string
}

pub struct LifecycleEvent {
pub mut:
	kind          string
	phase         string
	run_id        string
	root_run_id   string
	parent_run_id string
	action_id     string
	attempt_id    string
	session_id    string
	at_ns         i64
	outcome       string
	error         ?LifecycleError
}

struct LifecycleScope {
mut:
	previous_active bool
	previous_run    string
	previous_root   string
	previous_parent string
	previous_session string
	entered         bool
}

fn enter_lifecycle_scope(run_id string, root_run_id string, parent_run_id string,
	session_id string) LifecycleScope {
	mut state := scope_state()
	mut scope := LifecycleScope{
		previous_active: state.lifecycle_scope_active
		previous_run: state.lifecycle_scope_run_id
		previous_root: state.lifecycle_scope_root_run_id
		previous_parent: state.lifecycle_scope_parent_run_id
		previous_session: state.lifecycle_scope_session_id
		entered: true
	}
	state.lifecycle_scope_active = true
	state.lifecycle_scope_run_id = run_id
	state.lifecycle_scope_root_run_id = root_run_id
	state.lifecycle_scope_parent_run_id = parent_run_id
	state.lifecycle_scope_session_id = session_id
	state.lifecycle_scope_sequence = 0
	return scope
}

fn (mut scope LifecycleScope) close() {
	if !scope.entered {
		return
	}
	mut state := scope_state()
	state.lifecycle_scope_active = scope.previous_active
	state.lifecycle_scope_run_id = scope.previous_run
	state.lifecycle_scope_root_run_id = scope.previous_root
	state.lifecycle_scope_parent_run_id = scope.previous_parent
	state.lifecycle_scope_session_id = scope.previous_session
	scope.entered = false
}

fn next_lifecycle_attempt(action_id string, attempt_kind string) string {
	mut state := scope_state()
	if !state.lifecycle_scope_active || action_id == '' {
		return ''
	}
	state.lifecycle_scope_sequence++
	return '${action_id}:${attempt_kind}:${state.lifecycle_scope_sequence}'
}

fn lifecycle_operation(kind string) string {
	match kind {
		lifecycle_policy { return 'policy.authorize' }
		lifecycle_model_action, lifecycle_model_attempt { return 'model.generate' }
		lifecycle_tool_action, lifecycle_tool_attempt { return 'tool.invoke' }
		else { return 'run.execute' }
	}
}

fn lifecycle_cancellable(operation string) bool {
	return operation in ['run.execute', 'model.generate', 'model.stream', 'tool.invoke']
}

fn lifecycle_boundary_class(operation string) LifecycleError {
	match operation {
		'policy.authorize' {
			return LifecycleError{code: 'AGENT_POLICY_FAILED', category: 'governance', operation: operation}
		}
		'tool.resolve' {
			return LifecycleError{code: 'TOOL_NOT_FOUND', category: 'tool', operation: operation}
		}
		'tool.validate' {
			return LifecycleError{code: 'TOOL_ARGUMENTS_INVALID', category: 'tool', operation: operation}
		}
		'tool.invoke' {
			return LifecycleError{code: 'TOOL_INVOCATION_FAILED', category: 'tool', operation: operation}
		}
		'tool.result' {
			return LifecycleError{code: 'TOOL_RESULT', category: 'tool', operation: operation}
		}
		'model.generate', 'model.stream' {
			return LifecycleError{code: 'AGENT_MODEL_FAILED', category: 'model', operation: operation}
		}
		'middleware.invoke' {
			return LifecycleError{code: 'MIDDLEWARE_FAILED', category: 'internal', operation: operation}
		}
		'hook.invoke' {
			return LifecycleError{code: 'HOOK_FAILED', category: 'internal', operation: operation}
		}
		'sink.emit' {
			return LifecycleError{code: 'SINK_DELIVERY_FAILED', category: 'transport', operation: operation}
		}
		'stream.deliver' {
			return LifecycleError{code: 'STREAM_DELIVERY_FAILED', category: 'transport', operation: operation}
		}
		'run.cleanup' {
			return LifecycleError{code: 'EXECUTION_CLEANUP_FAILED', category: 'lifecycle', operation: operation}
		}
		else {
			return LifecycleError{code: 'EXECUTION_INTERNAL', category: 'internal', operation: 'run.execute'}
		}
	}
}

fn lifecycle_error_code(failure string) string {
	parts := failure.split('|')
	if parts.len > 0 {
		return parts[0]
	}
	return ''
}

fn lifecycle_classify_error(code string, operation string) LifecycleError {
	match code {
		'AGENT_MAX_STEPS' {
			return LifecycleError{code: 'AGENT_MAX_STEPS', category: 'resource', operation: 'run.execute'}
		}
		'AGENT_MAX_TOKENS' {
			return LifecycleError{code: 'AGENT_MAX_TOKENS', category: 'resource', operation: 'run.execute'}
		}
		'AGENT_APPROVAL_DENIED' {
			return LifecycleError{
				code: 'AGENT_APPROVAL_DENIED'
				category: 'governance'
				operation: 'approval.decide'
			}
		}
		'AGENT_POLICY_DENIED' {
			return LifecycleError{code: 'AGENT_POLICY_DENIED', category: 'governance', operation: 'policy.authorize'}
		}
		'AGENT_POLICY_FAILED' {
			return LifecycleError{code: 'AGENT_POLICY_FAILED', category: 'governance', operation: 'policy.authorize'}
		}
		'AGENT_INTERRUPT_UNHANDLED' {
			return LifecycleError{
				code: 'AGENT_INTERRUPT_UNHANDLED'
				category: 'configuration'
				operation: 'approval.decide'
			}
		}
		'AGENT_CANCELLED' {
			if lifecycle_cancellable(operation) {
				return LifecycleError{code: 'AGENT_CANCELLED', category: 'lifecycle', operation: operation}
			}
		}
		'AGENT_DEADLINE_EXCEEDED' {
			if lifecycle_cancellable(operation) {
				return LifecycleError{
					code: 'AGENT_DEADLINE_EXCEEDED'
					category: 'lifecycle'
					operation: operation
				}
			}
		}
		else {}
	}
	return lifecycle_boundary_class(operation)
}

fn lifecycle_outcome(code string) string {
	match code {
		'AGENT_POLICY_DENIED', 'AGENT_APPROVAL_DENIED' { return lifecycle_outcome_policy_denied }
		'AGENT_CANCELLED' { return lifecycle_outcome_cancelled }
		'AGENT_DEADLINE_EXCEEDED' { return lifecycle_outcome_timeout }
		else { return lifecycle_outcome_failed }
	}
}

fn observe_lifecycle(options AgentOptions, kind string, phase string, action_id string,
	attempt_id string, failure string) {
	observer := options.lifecycle or { return }
	mut event := LifecycleEvent{
		kind: kind
		phase: phase
		action_id: action_id
		attempt_id: attempt_id
		at_ns: time.now().unix_nano()
	}
	state := scope_state()
	if state.lifecycle_scope_active {
		event.run_id = state.lifecycle_scope_run_id
		event.root_run_id = state.lifecycle_scope_root_run_id
		event.parent_run_id = state.lifecycle_scope_parent_run_id
		event.session_id = state.lifecycle_scope_session_id
	}
	if failure != '' {
		code := lifecycle_error_code(failure)
		class := lifecycle_classify_error(code, lifecycle_operation(kind))
		event.outcome = lifecycle_outcome(code)
		event.error = class
	} else if phase == lifecycle_end {
		event.outcome = lifecycle_outcome_completed
	}
	observer(event)
}
