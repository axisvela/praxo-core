module candidate

import praxo
import x.json2

pub const candidate_target_spec_version = '0.3.0'
pub const no_tools_marker = '__praxo_candidate_no_tools__'

pub struct CandidateControls {
pub:
	tool_scope      ?[]string
	allow_no_policy bool
	allow_all_tools bool
}

pub fn candidate_controls(tool_scope ?[]string, allow_no_policy bool, allow_all_tools bool) CandidateControls {
	return CandidateControls{
		tool_scope: tool_scope
		allow_no_policy: allow_no_policy
		allow_all_tools: allow_all_tools
	}
}

pub struct CandidateCause {
pub:
	code    string
	message string
}

pub struct CandidateError {
pub:
	praxo_code string
	category   string
	operation  string
	message    string
	cause      ?CandidateCause
}

pub fn (error CandidateError) projection() map[string]json2.Any {
	mut out := map[string]json2.Any{}
	out['code'] = json2.Any(error.praxo_code)
	out['category'] = json2.Any(error.category)
	out['operation'] = json2.Any(error.operation)
	return out
}

struct CandidateBoundaryEntry {
	code      string
	category  string
	operation string
}

fn ce(code string, category string, operation string) CandidateBoundaryEntry {
	return CandidateBoundaryEntry{
		code: code
		category: category
		operation: operation
	}
}

fn candidate_parse(message string) (string, string, string) {
	parts := message.split('|')
	if parts.len == 0 {
		return '', '', ''
	}
	if parts.len >= 3 {
		return parts[0], parts[1], parts[2..].join('|')
	}
	if parts.len == 2 {
		return parts[0], '', parts[1]
	}
	return parts[0], '', message
}

fn candidate_known_map() map[string]CandidateBoundaryEntry {
	return {
		'AGENT_MAX_STEPS': ce('AGENT_MAX_STEPS', 'resource', 'run.execute')
		'AGENT_MAX_TOKENS': ce('AGENT_MAX_TOKENS', 'resource', 'run.execute')
		'AGENT_APPROVAL_DENIED': ce('AGENT_APPROVAL_DENIED', 'governance', '')
		'AGENT_INTERRUPT_UNHANDLED': ce('AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide')
		'AGENT_CONTEXT_BUDGET': ce('AGENT_CONTEXT_BUDGET', 'resource', 'context.prepare')
		'AGENT_SUBAGENT_UPDATE_UNSUPPORTED': ce('AGENT_SUBAGENT_UPDATE_UNSUPPORTED', 'lifecycle', 'subagent.update')
		'AGENT_RUBRIC_FAILED': ce('AGENT_RUBRIC_FAILED', 'governance', 'evaluation.grade')
		'AGENT_INTERRUPT_DECISION_INVALID': ce('AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide')
		'AGENT_MODEL_CALL_LIMIT': ce('AGENT_MODEL_CALL_LIMIT', 'resource', '')
		'AGENT_TOOL_CALL_LIMIT': ce('AGENT_TOOL_CALL_LIMIT', 'resource', 'tool.invoke')
		'AGENT_STRUCTURED_OUTPUT': ce('AGENT_STRUCTURED_OUTPUT', 'model', '')
		'AGENT_TOOL_NOT_SELECTED': ce('AGENT_TOOL_NOT_SELECTED', 'governance', 'tool.authorize')
		'CHECKPOINT_TYPE_NOT_ALLOWED': ce('CHECKPOINT_TYPE_NOT_ALLOWED', 'governance', 'checkpoint.decode')
		'HTTP_BODY_TOO_LARGE': ce('HTTP_BODY_TOO_LARGE', 'resource', 'http.read')
		'PLUGIN_NOT_ACTIVE': ce('PLUGIN_NOT_ACTIVE', 'lifecycle', 'plugin.transition')
		'PLUGIN_INVALID_TRANSITION': ce('PLUGIN_INVALID_TRANSITION', 'lifecycle', 'plugin.transition')
		'PLUGIN_DRAIN_TIMEOUT': ce('PLUGIN_DRAIN_TIMEOUT', 'lifecycle', 'plugin.drain')
		'PLUGIN_DRAIN_CANCELED': ce('PLUGIN_DRAIN_CANCELED', 'lifecycle', 'plugin.drain')
		'PLUGIN_INFLIGHT_UNDERFLOW': ce('PLUGIN_INFLIGHT_UNDERFLOW', 'internal', 'plugin.release')
		'AGENT_ABORTED': ce('AGENT_ABORTED', 'lifecycle', 'run.execute')
		'AGENT_CANCELLED': ce('AGENT_CANCELLED', 'lifecycle', '')
		'AGENT_INVALID_OPTIONS': ce('AGENT_INVALID_OPTIONS', 'configuration', 'run.validate')
		'AGENT_POLICY_DENIED': ce('AGENT_POLICY_DENIED', 'governance', 'policy.authorize')
		'AGENT_TOOL_NOT_ALLOWED': ce('AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize')
		'POLICY_ERROR': ce('POLICY_ERROR', 'governance', '')
		'TOOL_NOT_FOUND': ce('TOOL_NOT_FOUND', 'tool', 'tool.resolve')
		'AGENT_MIDDLEWARE': ce('AGENT_MIDDLEWARE', 'internal', 'middleware.invoke')
		'AGENT_STREAM': ce('AGENT_STREAM', 'lifecycle', '')
		'MODEL_CONFIG': ce('MODEL_CONFIG', 'configuration', 'run.validate')
		'MODEL_HTTP': ce('MODEL_HTTP', 'transport', '')
		'MODEL_RESPONSE': ce('MODEL_RESPONSE', 'model', '')
		'MODEL_STREAM': ce('MODEL_STREAM', 'model', 'model.stream')
		'TOOL_RESULT': ce('TOOL_RESULT', 'tool', 'tool.result')
		'AGENT_OFFLOAD': ce('AGENT_OFFLOAD', 'internal', 'tool.result')
		'PRAXO_ERROR': ce('PRAXO_ERROR', 'internal', 'run.execute')
		'CHECKPOINT_ERROR': ce('CHECKPOINT_ERROR', 'lifecycle', 'checkpoint.store')
		'PLUGIN_INVALID_MANIFEST': ce('PLUGIN_INVALID_MANIFEST', 'configuration', 'plugin.validate')
		'MCP_ERROR': ce('MCP_ERROR', 'transport', 'mcp.call')
		'MCP_PROTOCOL': ce('MCP_PROTOCOL', 'transport', 'mcp.call')
		'MCP_TRANSPORT': ce('MCP_TRANSPORT', 'transport', 'mcp.call')
		'MCP_HANDSHAKE': ce('MCP_HANDSHAKE', 'transport', 'mcp.call')
		'MCP_PAGINATION': ce('MCP_PAGINATION', 'transport', 'mcp.call')
		'MCP_DUPLICATE_TOOL': ce('MCP_DUPLICATE_TOOL', 'configuration', 'mcp.call')
		'MCP_TOOL_ERROR': ce('MCP_TOOL_ERROR', 'tool', 'mcp.call')
		'MCP_RPC': ce('MCP_RPC', 'transport', 'mcp.call')
		'MCP_TIMEOUT': ce('MCP_TIMEOUT', 'transport', 'mcp.call')
		'MCP_CLOSED': ce('MCP_CLOSED', 'lifecycle', 'mcp.call')
		'MCP_CANCELLED': ce('MCP_CANCELLED', 'lifecycle', 'mcp.call')
		'AGENT_MODEL_REQUIRED': ce('AGENT_MODEL_REQUIRED', 'configuration', 'run.validate')
		'AGENT_POLICY_REQUIRED': ce('AGENT_POLICY_REQUIRED', 'configuration', 'run.validate')
		'AGENT_TOOL_SCOPE_REQUIRED': ce('AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate')
		'AGENT_POLICY_FAILED': ce('AGENT_POLICY_FAILED', 'governance', 'policy.authorize')
		'AGENT_MODEL_FAILED': ce('AGENT_MODEL_FAILED', 'model', '')
		'MODEL_OPERATION_UNSUPPORTED': ce('MODEL_OPERATION_UNSUPPORTED', 'model', '')
		'TOOL_ARGUMENTS_INVALID': ce('TOOL_ARGUMENTS_INVALID', 'tool', 'tool.validate')
		'TOOL_INVOCATION_FAILED': ce('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke')
		'AGENT_DEADLINE_EXCEEDED': ce('AGENT_DEADLINE_EXCEEDED', 'lifecycle', '')
		'MIDDLEWARE_FAILED': ce('MIDDLEWARE_FAILED', 'internal', 'middleware.invoke')
		'HOOK_FAILED': ce('HOOK_FAILED', 'internal', 'hook.invoke')
		'SINK_DELIVERY_FAILED': ce('SINK_DELIVERY_FAILED', 'transport', 'sink.emit')
		'STREAM_DELIVERY_FAILED': ce('STREAM_DELIVERY_FAILED', 'transport', 'stream.deliver')
		'EXECUTION_CLEANUP_FAILED': ce('EXECUTION_CLEANUP_FAILED', 'lifecycle', 'run.cleanup')
		'EXECUTION_INTERNAL': ce('EXECUTION_INTERNAL', 'internal', 'run.execute')
	}
}

fn candidate_multi_map() map[string][]string {
	return {
		'AGENT_APPROVAL_DENIED': ['approval.decide', 'tool.authorize']
		'AGENT_MODEL_CALL_LIMIT': ['model.generate', 'model.stream']
		'AGENT_STRUCTURED_OUTPUT': ['model.generate', 'model.stream', 'middleware.invoke']
		'AGENT_CANCELLED': ['run.execute', 'model.generate', 'model.stream', 'tool.invoke']
		'POLICY_ERROR': ['policy.authorize', 'run.validate']
		'AGENT_STREAM': ['model.stream', 'stream.deliver']
		'MODEL_HTTP': ['model.generate', 'model.stream']
		'MODEL_RESPONSE': ['model.generate', 'model.stream']
		'AGENT_MODEL_FAILED': ['model.generate', 'model.stream']
		'MODEL_OPERATION_UNSUPPORTED': ['model.generate', 'model.stream']
		'AGENT_DEADLINE_EXCEEDED': ['run.execute', 'model.generate', 'model.stream', 'tool.invoke']
	}
}

fn candidate_fallback_map() map[string]CandidateBoundaryEntry {
	return {
		'run.validate': ce('AGENT_INVALID_OPTIONS', 'configuration', 'run.validate')
		'policy.authorize': ce('AGENT_POLICY_FAILED', 'governance', 'policy.authorize')
		'model.generate': ce('AGENT_MODEL_FAILED', 'model', 'model.generate')
		'model.stream': ce('AGENT_MODEL_FAILED', 'model', 'model.stream')
		'tool.resolve': ce('TOOL_NOT_FOUND', 'tool', 'tool.resolve')
		'tool.validate': ce('TOOL_ARGUMENTS_INVALID', 'tool', 'tool.validate')
		'tool.invoke': ce('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke')
		'tool.result': ce('TOOL_RESULT', 'tool', 'tool.result')
		'middleware.invoke': ce('MIDDLEWARE_FAILED', 'internal', 'middleware.invoke')
		'hook.invoke': ce('HOOK_FAILED', 'internal', 'hook.invoke')
		'sink.emit': ce('SINK_DELIVERY_FAILED', 'transport', 'sink.emit')
		'stream.deliver': ce('STREAM_DELIVERY_FAILED', 'transport', 'stream.deliver')
		'run.cleanup': ce('EXECUTION_CLEANUP_FAILED', 'lifecycle', 'run.cleanup')
	}
}

fn candidate_boundaries_map() map[string]CandidateBoundaryEntry {
	return {
		'run.validate.policy': ce('AGENT_POLICY_REQUIRED', 'configuration', 'run.validate')
		'run.validate.scope': ce('AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate')
		'run.validate.model': ce('AGENT_MODEL_REQUIRED', 'configuration', 'run.validate')
		'run.validate.invalid': ce('AGENT_INVALID_OPTIONS', 'configuration', 'run.validate')
		'missing-model': ce('AGENT_MODEL_REQUIRED', 'configuration', 'run.validate')
		'missing-policy': ce('AGENT_POLICY_REQUIRED', 'configuration', 'run.validate')
		'omitted-scope': ce('AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate')
		'invalid-options': ce('AGENT_INVALID_OPTIONS', 'configuration', 'run.validate')
		'policy-denial': ce('AGENT_POLICY_DENIED', 'governance', 'policy.authorize')
		'policy-failure': ce('AGENT_POLICY_FAILED', 'governance', 'policy.authorize')
		'policy.authorize': ce('AGENT_POLICY_FAILED', 'governance', 'policy.authorize')
		'out-of-scope': ce('AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize')
		'approval-denial': ce('AGENT_APPROVAL_DENIED', 'governance', 'approval.decide')
		'approval-handler-missing': ce('AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide')
		'approval-invalid': ce('AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide')
		'model-failure': ce('AGENT_MODEL_FAILED', 'model', 'model.generate')
		'model-invalid-response': ce('MODEL_RESPONSE', 'model', 'model.generate')
		'model-unsupported': ce('MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream')
		'model.unsupported': ce('MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream')
		'model.generate': ce('AGENT_MODEL_FAILED', 'model', 'model.generate')
		'model.stream': ce('AGENT_MODEL_FAILED', 'model', 'model.stream')
		'tool-missing': ce('TOOL_NOT_FOUND', 'tool', 'tool.resolve')
		'tool-invalid-arguments': ce('TOOL_ARGUMENTS_INVALID', 'tool', 'tool.validate')
		'tool-failure': ce('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke')
		'tool-result-failure': ce('TOOL_RESULT', 'tool', 'tool.result')
		'tool.invoke': ce('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke')
		'tool.result': ce('TOOL_RESULT', 'tool', 'tool.result')
		'step-limit': ce('AGENT_MAX_STEPS', 'resource', 'run.execute')
		'token-limit': ce('AGENT_MAX_TOKENS', 'resource', 'run.execute')
		'context-limit': ce('AGENT_CONTEXT_BUDGET', 'resource', 'context.prepare')
		'model-call-limit': ce('AGENT_MODEL_CALL_LIMIT', 'resource', 'model.generate')
		'tool-call-limit': ce('AGENT_TOOL_CALL_LIMIT', 'resource', 'tool.invoke')
		'cancel': ce('AGENT_CANCELLED', 'lifecycle', 'run.execute')
		'abort': ce('AGENT_ABORTED', 'lifecycle', 'run.execute')
		'deadline': ce('AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute')
		'middleware-failure': ce('MIDDLEWARE_FAILED', 'internal', 'middleware.invoke')
		'hook-failure': ce('HOOK_FAILED', 'internal', 'hook.invoke')
		'sink-failure': ce('SINK_DELIVERY_FAILED', 'transport', 'sink.emit')
		'sink.emit': ce('SINK_DELIVERY_FAILED', 'transport', 'sink.emit')
		'provider-stream-failure': ce('MODEL_STREAM', 'model', 'model.stream')
		'stream-delivery-failure': ce('STREAM_DELIVERY_FAILED', 'transport', 'stream.deliver')
		'stream.deliver': ce('STREAM_DELIVERY_FAILED', 'transport', 'stream.deliver')
		'cleanup-failure': ce('EXECUTION_CLEANUP_FAILED', 'lifecycle', 'run.cleanup')
		'run.cleanup': ce('EXECUTION_CLEANUP_FAILED', 'lifecycle', 'run.cleanup')
		'internal-failure': ce('EXECUTION_INTERNAL', 'internal', 'run.execute')
		'run.execute': ce('EXECUTION_INTERNAL', 'internal', 'run.execute')
	}
}

fn candidate_error_from(code string, category string, operation string, message string,
	cause ?CandidateCause) CandidateError {
	return CandidateError{
		praxo_code: code
		category: category
		operation: operation
		message: message
		cause: cause
	}
}

fn candidate_error_to_ierror(value CandidateError) IError {
	return error('${value.praxo_code}|${value.operation}|${value.message}')
}

fn candidate_classified_to_ierror(value CandidateError) IError {
	return candidate_error_to_ierror(value)
}

pub fn candidate_classify(err IError, operation string) CandidateError {
	message := err.msg()
	code, stated, text := candidate_parse(message)
	cause := CandidateCause{
		code: code
		message: text
	}
	known := candidate_known_map()
	if entry := known[code] {
		if entry.operation != '' {
			return candidate_error_from(code, entry.category, entry.operation, text, cause)
		}
		if stated != '' {
			multi := candidate_multi_map()
			operations := multi[code] or { []string{} }
			if stated in operations {
				return candidate_error_from(code, entry.category, stated, text, cause)
			}
		}
	}
	fallback := candidate_fallback_map()
	if entry := fallback[operation] {
		return candidate_error_from(entry.code, entry.category, operation, text, cause)
	}
	return candidate_error_from('EXECUTION_INTERNAL', 'internal', 'run.execute', text, cause)
}

pub fn candidate_failure(boundary string, cause ?IError) !CandidateError {
	boundaries := candidate_boundaries_map()
	entry := boundaries[boundary] or {
		return error('candidate: unknown execution boundary: ${boundary}')
	}
	if value := cause {
		code, _, text := candidate_parse(value.msg())
		known := candidate_known_map()
		if _ := known[code] {
			return candidate_classify(value, entry.operation)
		}
		stored := CandidateCause{
			code: code
			message: text
		}
		return candidate_error_from(entry.code, entry.category, entry.operation, text, stored)
	}
	return candidate_error_from(entry.code, entry.category, entry.operation, entry.code, none)
}

pub fn candidate_project(err IError) map[string]json2.Any {
	return candidate_classify(err, 'run.execute').projection()
}

fn candidate_project_message(message string) map[string]json2.Any {
	return candidate_classify(error(message), 'run.execute').projection()
}

pub struct Candidate {
pub mut:
	base     praxo.AgentOptions
	controls CandidateControls
	names    []string
	tools    []&praxo.Tool
}

fn candidate_validate_controls(controls CandidateControls) ! {
	if controls.allow_all_tools && controls.tool_scope != none {
		return candidate_error_to_ierror(candidate_error_from('AGENT_INVALID_OPTIONS', 'configuration',
			'run.validate', 'candidate: scope and all-tools opt-out conflict', none))
	}
	if scope := controls.tool_scope {
		for name in scope {
			if name == '' {
				return candidate_error_to_ierror(candidate_error_from('AGENT_INVALID_OPTIONS',
					'configuration', 'run.validate', 'candidate: scope names must be nonempty strings',
					none))
			}
		}
	}
}

pub fn assemble_candidate(base praxo.AgentOptions, controls CandidateControls) !Candidate {
	candidate_validate_controls(controls)!
	mut names := []string{}
	if controls.allow_all_tools {
		for tool in base.tools {
			names << tool.name
		}
	} else if scope := controls.tool_scope {
		for name in scope {
			names << name
		}
	}
	if base.allowed_tools.len > 0 {
		mut kept := []string{}
		for name in names {
			if name in base.allowed_tools {
				kept << name
			}
		}
		names = kept.clone()
	}
	mut pinned := []&praxo.Tool{}
	for tool in base.tools {
		if tool.name in names {
			pinned << tool
		}
	}
	for index := 1; index < pinned.len; index++ {
		current := pinned[index]
		mut position := index
		for position > 0 && pinned[position - 1].name > current.name {
			pinned[position] = pinned[position - 1]
			position--
		}
		pinned[position] = current
	}
	return Candidate{
		base: base
		controls: controls
		names: names
		tools: pinned
	}
}

fn candidate_wrap_model(source &praxo.Model) &praxo.Model {
	return &praxo.Model{
		mode: 'callback'
		has_stream: true
		callback: fn [source] (request praxo.Request) !praxo.Response {
			mut target := unsafe { source }
			response := target.generate(request) or {
				return candidate_classified_to_ierror(candidate_classify(err, 'model.generate'))
			}
			return response
		}
		stream_callback: fn [source] (request praxo.Request, on_delta praxo.DeltaHandler) !praxo.Response {
			mut target := unsafe { source }
			if !target.has_stream {
				return candidate_error_to_ierror(candidate_error_from('MODEL_OPERATION_UNSUPPORTED',
					'model', 'model.stream', 'candidate: streaming unsupported', none))
			}
			response := target.generate_stream(request, on_delta) or {
				return candidate_classified_to_ierror(candidate_classify(err, 'model.stream'))
			}
			return response
		}
	}
}

fn candidate_wrap_sink(target &praxo.Sink) &praxo.Sink {
	return &praxo.Sink{
		handler: fn [target] (event praxo.Event) ! {
			mut forwarded := event
			if event.kind == 'run.failed' {
				message := praxo.get_string(event.data, 'error') or { '' }
				forwarded = praxo.Event{
					kind: event.kind
					session_id: event.session_id
					run_id: event.run_id
					data: json2.Any(candidate_project_message(message))
				}
			}
			if handler := target.handler {
				handler(forwarded) or {
					code, _, text := candidate_parse(err.msg())
					cause := CandidateCause{
						code: code
						message: text
					}
					return candidate_classified_to_ierror(candidate_error_from('SINK_DELIVERY_FAILED',
						'transport', 'sink.emit', text, cause))
				}
				return
			}
			mut sink := unsafe { target }
			sink.emit(forwarded)
			if sink.last_error != '' {
				code, _, text := candidate_parse(sink.last_error)
				cause := CandidateCause{
					code: code
					message: text
				}
				return candidate_classified_to_ierror(candidate_error_from('SINK_DELIVERY_FAILED',
					'transport', 'sink.emit', text, cause))
			}
		}
	}
}

fn (value Candidate) effective() !praxo.AgentOptions {
	controls := value.controls
	candidate_validate_controls(controls)!
	if value.base.model == unsafe { nil } {
		return candidate_error_to_ierror(candidate_error_from('AGENT_MODEL_REQUIRED',
			'configuration', 'run.validate', 'candidate: model required', none))
	}
	has_policy := value.base.policy != none || value.base.policy_action != none ||
		value.base.policy_result != none
	if !has_policy && (!controls.allow_no_policy || value.base.require_policy) {
		return candidate_error_to_ierror(candidate_error_from('AGENT_POLICY_REQUIRED',
			'configuration', 'run.validate', 'candidate: policy required', none))
	}
	has_scope := controls.tool_scope != none
	if !has_scope && (!controls.allow_all_tools || value.base.require_tool_scope) {
		return candidate_error_to_ierror(candidate_error_from('AGENT_TOOL_SCOPE_REQUIRED',
			'configuration', 'run.validate', 'candidate: tool scope required', none))
	}
	mut names := value.names.clone()
	mut effective := value.base
	effective.require_policy = false
	effective.require_tool_scope = false
	effective.tools = value.tools.clone()
	effective.interrupt_on = value.base.interrupt_on.clone()
	if names.len == 0 {
		effective.allowed_tools = [no_tools_marker]
	} else {
		effective.allowed_tools = names.clone()
	}
	effective.model = candidate_wrap_model(value.base.model)
	if hook := value.base.policy_result {
		effective.policy_result = fn [hook] (action praxo.Action) !praxo.Decision {
			decision := hook(action) or {
				return candidate_classified_to_ierror(candidate_classify(err, 'policy.authorize'))
			}
			return decision
		}
	}
	if value.base.events != unsafe { nil } {
		effective.events = candidate_wrap_sink(value.base.events)
	}
	if handler := value.base.on_stream {
		effective.on_stream = fn [handler] (part praxo.StreamPart) ! {
			handler(part) or {
				code, _, text := candidate_parse(err.msg())
				cause := CandidateCause{
					code: code
					message: text
				}
				return candidate_error_to_ierror(candidate_error_from('STREAM_DELIVERY_FAILED',
					'transport', 'stream.deliver', text, cause))
			}
		}
	}
	return effective
}

pub fn (value Candidate) run(session_value praxo.Session, prompt string) !praxo.RunResult {
	effective := value.effective()!
	result := praxo.run_agent(effective, session_value, prompt) or {
		classified := candidate_classified_to_ierror(candidate_classify(err, 'run.execute'))
		praxo.transfer_secondary(err, classified)
		return classified
	}
	if effective.events != unsafe { nil } && effective.events.last_error != '' {
		code, _, text := candidate_parse(effective.events.last_error)
		cause := CandidateCause{
			code: code
			message: text
		}
		return candidate_error_to_ierror(candidate_error_from('SINK_DELIVERY_FAILED', 'transport',
			'sink.emit', text, cause))
	}
	return result
}

pub const released_spec_version_value = '0.3.0'
pub const effect_certainties = ['committed', 'no-effect', 'unknown']
pub const execution_states = ['completed', 'cancelled', 'failed']

pub struct EffectEvidence {
pub:
	effect_verified     bool
	pre_effect_verified bool
	retry_safe          bool
}

pub struct CandidateOutcome {
pub:
	execution_state  string
	reason_code      string
	effect_certainty string
	retry_authorized bool
}

pub fn candidate_released_spec_version() string {
	return released_spec_version_value
}

pub fn candidate_effect_certainties() []string {
	return effect_certainties.clone()
}

pub fn candidate_execution_states() []string {
	return execution_states.clone()
}

pub fn candidate_effects(evidence EffectEvidence) !CandidateOutcome {
	if evidence.effect_verified && evidence.pre_effect_verified {
		return error('contradictory_effect_evidence')
	}
	mut certainty := 'unknown'
	if evidence.effect_verified {
		certainty = 'committed'
	} else if evidence.pre_effect_verified {
		certainty = 'no-effect'
	}
	return CandidateOutcome{
		execution_state: 'failed'
		reason_code: ''
		effect_certainty: certainty
		retry_authorized: evidence.effect_verified && evidence.retry_safe
	}
}

pub fn candidate_outcome(state string, reason_code string, evidence EffectEvidence) !CandidateOutcome {
	if state !in execution_states {
		return error('invalid execution state: ${state}')
	}
	if reason_code == '' {
		return error('missing reason code')
	}
	effects := candidate_effects(evidence)!
	return CandidateOutcome{
		execution_state: state
		reason_code: reason_code
		effect_certainty: effects.effect_certainty
		retry_authorized: effects.retry_authorized
	}
}

pub fn candidate_metric_labels(labels map[string]string) !map[string]string {
	for key in labels.keys() {
		if key !in ['code', 'category', 'operation'] {
			return error('unbounded metric label: ${key}')
		}
	}
	code := labels['code'] or { return error('missing metric label: code') }
	category := labels['category'] or { return error('missing metric label: category') }
	operation := labels['operation'] or { return error('missing metric label: operation') }
	known := candidate_known_map()
	entry := known[code] or { return error('unknown metric code: ${code}') }
	if entry.category != category {
		return error('metric category mismatch: ${code}')
	}
	mut operations := if entry.operation != '' {
		[entry.operation]
	} else {
		[]string{}
	}
	if entry.operation == '' {
		multi := candidate_multi_map()
		operations = multi[code] or { []string{} }
	}
	if operation !in operations {
		return error('metric operation mismatch: ${code}')
	}
	mut bounded := map[string]string{}
	bounded['code'] = code
	bounded['category'] = category
	bounded['operation'] = operation
	return bounded
}

pub fn candidate_model_middleware(base praxo.AgentOptions,
	middleware []praxo.ModelMiddleware) praxo.AgentOptions {
	mut options := base
	options.model_middleware = middleware
	return options
}

pub fn candidate_tool_middleware(base praxo.AgentOptions,
	middleware []praxo.ToolMiddleware) praxo.AgentOptions {
	mut options := base
	options.tool_middleware = middleware
	return options
}

pub fn candidate_on_tool_result(base praxo.AgentOptions,
	handler praxo.ToolResultHandler) praxo.AgentOptions {
	mut options := base
	options.on_tool_result = handler
	return options
}

pub fn candidate_on_stream(base praxo.AgentOptions,
	handler praxo.StreamHandler) praxo.AgentOptions {
	mut options := base
	options.on_stream = handler
	return options
}

pub fn candidate_cancellation(base praxo.AgentOptions, check praxo.CancelCheck) praxo.AgentOptions {
	mut options := base
	options.cancel_check = check
	return options
}

pub fn candidate_after_run(base praxo.AgentOptions, hook praxo.AfterRunHook) praxo.AgentOptions {
	mut options := base
	options.after_run = hook
	return options
}

pub fn candidate_deadline(base praxo.AgentOptions, deadline_ms ?i64) praxo.AgentOptions {
	mut options := base
	options.deadline_ms = deadline_ms
	return options
}

pub fn candidate_outcome_ledger(base praxo.AgentOptions, ledger praxo.OutcomeLedger) praxo.AgentOptions {
	mut options := base
	options.outcome_ledger = ledger
	return options
}

pub fn candidate_secondary_errors(err IError) []string {
	return praxo.secondary_errors(err)
}

pub fn candidate_attach_secondary(primary IError, secondary IError) IError {
	return praxo.attach_secondary(primary, secondary)
}
