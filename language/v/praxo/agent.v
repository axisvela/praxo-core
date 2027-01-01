module praxo

import rand
import time
import x.json2

pub fn echo_invoke(arguments map[string]json2.Any) json2.Any {
	return json2.Any(arguments)
}

@[heap]
pub struct Tool {
pub mut:
	name          string
	description   string
	parameters    map[string]json2.Any
	risk          string
	calls         int
	invoke        fn (arguments map[string]json2.Any) json2.Any = echo_invoke
	invoke_result ?fn (arguments map[string]json2.Any) !json2.Any
}

pub fn (mut tool Tool) call(arguments map[string]json2.Any) json2.Any {
	tool.calls++
	return tool.invoke(arguments)
}

pub fn (mut tool Tool) call_result(arguments map[string]json2.Any) !json2.Any {
	tool.calls++
	if invoke := tool.invoke_result {
		return invoke(arguments)
	}
	return tool.invoke(arguments)
}

pub fn func_tool(name string, description string) &Tool {
	return &Tool{name: name, description: description}
}

fn missing_model_callback(_request Request) !Response {
	return praxo_error('MODEL_ERROR', 'model callback is not configured')
}

pub type DeltaHandler = fn (delta string)
pub type StreamHandler = fn (part StreamPart) !
pub type ModelHandler = fn (kind string, request_value Request) !Response
pub type ModelMiddleware = fn (next ModelHandler) ModelHandler
pub type ToolResultHandler = fn (call_value ToolCall, value json2.Any, failure string)
pub type CancelCheck = fn () bool
pub type AfterRunHook = fn (result_value RunResult, failure string) !

pub struct ToolCallOverride {
pub:
	call     ToolCall
	skip     bool
	response string
}

pub type ToolMiddleware = fn (call_value ToolCall) ToolCallOverride

fn noop_delta(_delta string) {}

fn missing_stream_callback(_request Request, _on_delta DeltaHandler) !Response {
	return praxo_error('MODEL_ERROR', 'model stream callback is not configured')
}

@[heap]
pub struct Model {
pub mut:
	mode            string
	script          []Response
	index           int
	content         string
	primary         &Model = unsafe { nil }
	fallback        &Model = unsafe { nil }
	callback        fn (Request) !Response = missing_model_callback
	stream_callback fn (Request, DeltaHandler) !Response = missing_stream_callback
	has_stream      bool
}

pub fn (mut model Model) generate(_request Request) !Response {
	if model.mode == 'callback' {
		return model.callback(_request)
	}
	if model.mode == 'fallback' {
		if model.primary != unsafe { nil } {
			return model.primary.generate(_request) or {
				if model.fallback != unsafe { nil } {
					return model.fallback.generate(_request)
				}
				return err
			}
		}
		return praxo_error('MODEL_ERROR', 'fallback model is not configured')
	}
	if model.mode == 'static' {
		return Response{message: message_assistant(model.content, []ToolCall{})}
	}
	if model.mode == 'failing' {
		return praxo_error('MODEL_ERROR', 'primary model failed')
	}
	if model.index >= model.script.len {
		return praxo_error('MODEL_ERROR', 'script exhausted')
	}
	result := model.script[model.index]
	model.index++
	return result
}

pub fn (mut model Model) generate_stream(request Request, on_delta DeltaHandler) !Response {
	if model.has_stream {
		return model.stream_callback(request, on_delta)
	}
	result := model.generate(request)!
	if result.message.content != '' {
		on_delta(result.message.content)
	}
	return result
}

pub fn scripted_model(steps []Response) &Model {
	return &Model{mode: 'scripted', script: steps}
}

pub fn callback_model(callback fn (Request) !Response) &Model {
	return &Model{mode: 'callback', callback: callback}
}

pub fn static_model(content string) &Model {
	return &Model{mode: 'static', content: content}
}

pub fn failing_model() &Model {
	return &Model{mode: 'failing'}
}

pub fn fallback_model(primary &Model, fallback &Model) &Model {
	return &Model{mode: 'fallback', primary: primary, fallback: fallback}
}

pub type PolicyHook = fn (kind string) bool
pub type PolicyActionHook = fn (action Action) Decision
pub type PolicyResultHook = fn (action Action) !Decision

pub const interrupt_approve = 'approve'
pub const interrupt_edit = 'edit'
pub const interrupt_reject = 'reject'
pub const interrupt_respond = 'respond'

pub struct Interrupt {
pub:
	run_id     string
	session_id string
	call       ToolCall
}

pub struct InterruptDecision {
pub:
	action    string
	arguments ?map[string]json2.Any
	response  string
	reason    string
}

pub type InterruptDecisionHandler = fn (interrupt Interrupt) InterruptDecision
pub type InterruptApproval = fn (interrupt Interrupt) bool

struct InterruptResult {
	skip     bool
	response string
	call     ToolCall
}

pub struct AgentOptions {
pub mut:
	model         &Model = unsafe { nil }
	tools         []&Tool
	tool_selection ?ToolSelection
	pii_redaction bool
	structured_output ?StructuredOutput
	model_call_limit int
	tool_call_limit int
	events        &Sink = unsafe { nil }
	system_prompt string
	max_steps     int = 8
	max_tokens    int
	session_id    string = 's1'
	policy        ?PolicyHook
	policy_action ?PolicyActionHook
	policy_result ?PolicyResultHook
	allowed_tools []string
	on_delta      DeltaHandler = noop_delta
	on_stream     ?StreamHandler
	streaming     bool
	interrupt_on  []string
	on_interrupt_decision ?InterruptDecisionHandler
	on_interrupt  ?InterruptApproval
	require_policy bool
	require_tool_scope bool
	model_middleware []ModelMiddleware
	tool_middleware  []ToolMiddleware
	on_tool_result   ?ToolResultHandler
	cancel_check     ?CancelCheck
	after_run        ?AfterRunHook
	deadline_ms      ?i64
	outcome_ledger   ?OutcomeLedger
	lifecycle        ?LifecycleObserver
}

pub fn agent_options(model &Model) AgentOptions {
	return AgentOptions{model: model, max_steps: 8, session_id: 's1'}
}

pub fn tool_spec_for(tool &Tool) ToolSpec {
	return ToolSpec{
		name: tool.name
		description: tool.description
		parameters: tool.parameters
		risk: tool.risk
	}
}

fn tool_specs(tools []&Tool) []ToolSpec {
	mut specs := []ToolSpec{cap: tools.len}
	for tool in tools {
		specs << tool_spec_for(tool)
	}
	return specs
}

fn find_tool_index(tools []&Tool, name string) int {
	for index, tool in tools {
		if tool.name == name {
			return index
		}
	}
	return -1
}

fn emit_event(events &Sink, kind string, session_id string, run_id string, data json2.Any) {
	if events == unsafe { nil } {
		return
	}
	mut sink := unsafe { events }
	sink.emit(Event{kind: kind, session_id: session_id, run_id: run_id, data: data})
}

fn emit_event_checked(events &Sink, kind string, session_id string, run_id string,
	data json2.Any) string {
	if events == unsafe { nil } {
		return ''
	}
	mut sink := unsafe { events }
	sink.last_error = ''
	sink.emit(Event{kind: kind, session_id: session_id, run_id: run_id, data: data})
	return sink.last_error
}

fn emit_stream(options AgentOptions, run_id string, session_id string, kind string,
	step int, data json2.Any) ! {
	handler := options.on_stream or { return }
	part := stream_part(run_id, session_id, kind, step, data, time.now().str())
	handler(part)!
}

fn stream_values_data(prompt string, count int) json2.Any {
	mut data := map[string]json2.Any{}
	data['prompt'] = json2.Any(prompt)
	data['messages'] = json2.Any(f64(count))
	return json2.Any(data)
}

fn stream_updates_data(count int, tool string) json2.Any {
	mut data := map[string]json2.Any{}
	data['messages'] = json2.Any(f64(count))
	data['tool'] = json2.Any(tool)
	return json2.Any(data)
}

fn stream_task_start_data(name string, arguments map[string]json2.Any) json2.Any {
	mut data := map[string]json2.Any{}
	data['status'] = json2.Any('start')
	data['name'] = json2.Any(name)
	data['arguments'] = json2.Any(arguments.clone())
	return json2.Any(data)
}

fn stream_task_end_data(name string, result_value json2.Any, failure string) json2.Any {
	mut data := map[string]json2.Any{}
	data['status'] = json2.Any('end')
	data['name'] = json2.Any(name)
	data['result'] = result_value
	if failure != '' {
		data['error'] = json2.Any(failure)
	}
	return json2.Any(data)
}

fn stream_result_data(result_value RunResult) json2.Any {
	mut data := map[string]json2.Any{}
	data['runId'] = json2.Any(result_value.run_id)
	data['output'] = json2.Any(result_value.output)
	data['steps'] = json2.Any(f64(result_value.steps))
	data['inputTokens'] = json2.Any(f64(result_value.usage.input_tokens))
	data['outputTokens'] = json2.Any(f64(result_value.usage.output_tokens))
	return json2.Any(data)
}

fn is_cancelled(options AgentOptions) bool {
	if check := options.cancel_check {
		return check()
	}
	return false
}

fn cancelled_error() IError {
	return error('AGENT_CANCELLED|run.execute|agent: execution cancelled')
}

fn deadline_error() IError {
	return error('AGENT_DEADLINE_EXCEEDED|run.execute|agent: execution deadline exceeded')
}

fn outcome_reason_from_error(value IError) string {
	parts := value.msg().split('|')
	if parts.len >= 2 && parts[0].len > 0 {
		if parts[0] == 'MODEL_ERROR' {
			return 'AGENT_MODEL_FAILED'
		}
		return parts[0]
	}
	return 'EXECUTION_INTERNAL'
}

fn record_outcome(options AgentOptions, run_id string, session_id string, state string,
	reason string) ! {
	ledger := options.outcome_ledger or { return }
	record := OutcomeRecord{
		run_id: run_id
		session_id: session_id
		state: state
		reason: reason
		effect_certainty: effect_unknown
		retry_authorized: false
	}
	ledger(record)!
}

fn finish_run_failure(options AgentOptions, session_id string, run_id string, input_error IError,
	invoke_after_run bool, report_failure bool) IError {
	mut final_error := input_error
	code := praxo.error_code(final_error)
	if deadline_expired() && (code == 'AGENT_CANCELLED' || code == 'AGENT_ABORTED') {
		final_error = deadline_error()
	}
	if invoke_after_run {
		cleanup_error := call_after_run(options, RunResult{}, final_error.msg())
		if cleanup_error != '' {
			final_error = attach_secondary(final_error, error(cleanup_error))
		}
	}
	if praxo.error_code(final_error) == 'AGENT_CANCELLED' {
		emit_cancellation_projection(options, run_id, session_id)
	}
	if report_failure {
		mut data := map[string]json2.Any{}
		data['error'] = json2.Any(final_error.msg())
		emit_event_checked(options.events, 'run.failed', session_id, run_id, json2.Any(data))
	}
	reason := outcome_reason_from_error(final_error)
	mut state := 'failed'
	if reason == 'AGENT_CANCELLED' || reason == 'AGENT_ABORTED' {
		state = 'cancelled'
	}
	record_outcome(options, run_id, session_id, state, reason) or {
		final_error = attach_secondary(final_error, err)
	}
	return final_error
}

fn emit_cancellation_projection(options AgentOptions, run_id string, session_id string) {
	mut data := map[string]json2.Any{}
	data['status'] = json2.Any('cancelled')
	data['reason'] = json2.Any('AGENT_CANCELLED')
	emit_stream(options, run_id, session_id, 'values', 0, json2.Any(data)) or { return }
}

fn call_after_run(options AgentOptions, result_value RunResult, failure string) string {
	if hook := options.after_run {
		hook(result_value, failure) or { return err.msg() }
	}
	return ''
}

fn observe_tool_result(options AgentOptions, call_value ToolCall, value json2.Any, failure string) {
	if handler := options.on_tool_result {
		handler(call_value, value, failure)
	}
}

fn model_call_handler(options AgentOptions) ModelHandler {
	return ModelHandler(fn [options] (kind string, request_value Request) !Response {
		mut model := options.model
		if kind == 'stream' {
			return model.generate_stream(request_value, options.on_delta)
		}
		return model.generate(request_value)
	})
}

fn authorize_action(options AgentOptions, action_value Action) ! {
	if hook := options.policy_result {
		decision_value := hook(action_value) or {
			message := err.msg()
			parts := message.split('|')
			if parts.len > 0 && (parts[0] == 'POLICY_ERROR' || parts[0] == 'AGENT_POLICY_FAILED' ||
				parts[0] == 'AGENT_POLICY_DENIED' || parts[0] == 'AGENT_CANCELLED' ||
				parts[0] == 'AGENT_DEADLINE_EXCEEDED') {
				return err
			}
			return praxo_error('POLICY_ERROR', 'agent: policy backend failed')
		}
		if !decision_value.allowed {
			return praxo_error('AGENT_POLICY_DENIED', 'agent: ${action_value.kind} denied')
		}
		return
	}
	if hook := options.policy_action {
		if !hook(action_value).allowed {
			return praxo_error('AGENT_POLICY_DENIED', 'agent: ${action_value.kind} denied')
		}
		return
	}
	if hook := options.policy {
		if !hook(action_value.kind) {
			return praxo_error('AGENT_POLICY_DENIED', 'agent: ${action_value.kind} denied')
		}
	}
}

fn authorize(options AgentOptions, action_value Action, action_id string) ! {
	if options.policy_result == none && options.policy_action == none && options.policy == none {
		return
	}
	attempt_id := next_lifecycle_attempt(action_id, 'policy')
	observe_lifecycle(options, lifecycle_policy, lifecycle_start, action_id, attempt_id, '')
	authorize_action(options, action_value) or {
		observe_lifecycle(options, lifecycle_policy, lifecycle_end, action_id, attempt_id, err.msg())
		return err
	}
	observe_lifecycle(options, lifecycle_policy, lifecycle_end, action_id, attempt_id, '')
}

fn apply_interrupt(options AgentOptions, call ToolCall, run_id string,
	session_id string) !InterruptResult {
	if call.name !in options.interrupt_on {
		return InterruptResult{call: call}
	}
	if options.on_interrupt_decision == none && options.on_interrupt == none {
		return praxo_error('AGENT_INTERRUPT_UNHANDLED', 'agent: approval handler not configured: ${call.name}')
	}
	mut data := map[string]json2.Any{}
	data['name'] = json2.Any(call.name)
	data['arguments'] = json2.Any(call.arguments)
	emit_event(options.events, 'tool.interrupt', session_id, run_id, json2.Any(data))
	snapshot_json := encode_json(json2.Any(call.arguments))
	interrupt_args := as_object(parse_json(snapshot_json) or { map[string]json2.Any{} })
	interrupt := Interrupt{
		run_id: run_id
		session_id: session_id
		call: ToolCall{...call, arguments: interrupt_args}
	}
	if handler := options.on_interrupt_decision {
		interrupt_decision := handler(interrupt)
		if encode_json(json2.Any(call.arguments)) != snapshot_json
			|| encode_json(json2.Any(interrupt.call.arguments)) != snapshot_json {
			return praxo_error('AGENT_APPROVAL_DENIED', 'agent: tool call denied by approval: ${call.name}: arguments changed after approval')
		}
		if interrupt_decision.action == interrupt_approve {
			return InterruptResult{call: call}
		}
		if interrupt_decision.action == interrupt_edit {
			if arguments := interrupt_decision.arguments {
				return InterruptResult{call: ToolCall{...call, arguments: arguments.clone()}}
			}
			return praxo_error('AGENT_INTERRUPT_DECISION_INVALID', 'agent: edit requires arguments')
		}
		if interrupt_decision.action == interrupt_reject {
			return praxo_error('AGENT_APPROVAL_DENIED', 'agent: tool call denied by approval: ${call.name}: ${interrupt_decision.reason}')
		}
		if interrupt_decision.action == interrupt_respond {
			return InterruptResult{
				skip: true
				response: interrupt_decision.response
				call: call
			}
		}
		return praxo_error('AGENT_INTERRUPT_DECISION_INVALID', 'agent: invalid interrupt decision: ${interrupt_decision.action}')
	}
	approval := options.on_interrupt or {
		return praxo_error('AGENT_INTERRUPT_UNHANDLED', 'agent: approval handler not configured: ${call.name}')
	}
	approved := approval(interrupt)
	if encode_json(json2.Any(call.arguments)) != snapshot_json
		|| encode_json(json2.Any(interrupt.call.arguments)) != snapshot_json {
		return praxo_error('AGENT_APPROVAL_DENIED', 'agent: tool call denied by approval: ${call.name}: arguments changed after approval')
	}
	if !approved {
		return praxo_error('AGENT_APPROVAL_DENIED', 'agent: tool call denied by approval: ${call.name}')
	}
	return InterruptResult{call: call}
}

fn run_agent_inner(options AgentOptions, session_value Session, run_id string, prompt string,
	mut messages []Message) !RunResult {
	emit_stream(options, run_id, session_value.id, 'values', 0,
		stream_values_data(prompt, messages.len)) or { return err }
	emit_event(options.events, 'run.started', session_value.id, run_id, json2.null)
	max_steps := if options.max_steps > 0 { options.max_steps } else { 8 }
	mut total := usage(0, 0)
	mut limit := call_limit(options.model_call_limit, options.tool_call_limit)
	for step := 1; step <= max_steps; step++ {
		if deadline_expired() {
			return deadline_error()
		}
		if is_cancelled(options) {
			return cancelled_error()
		}
		mut specs := tool_specs(options.tools)
		if options.allowed_tools.len > 0 {
			mut filtered := []ToolSpec{cap: specs.len}
			for spec in specs {
				if spec.name in options.allowed_tools {
					filtered << spec
				}
			}
			specs = filtered.clone()
		}
		if selection := options.tool_selection {
			specs = select_tools(selection, specs)
		}
		mut model_messages := messages.clone()
		if options.pii_redaction {
			model_messages = []Message{cap: messages.len}
			for msg in messages {
				mut blocks := []ContentBlock{cap: msg.content_blocks.len}
				for block in msg.content_blocks {
					blocks << ContentBlock{...block, text: pii_redact(block.text)}
				}
				mut tool_calls := []ToolCall{cap: msg.tool_calls.len}
				for call in msg.tool_calls {
					redacted := redact_value(call.arguments)
					if redacted is map[string]json2.Any {
						tool_calls << ToolCall{...call, arguments: redacted as map[string]json2.Any}
					} else {
						tool_calls << call
					}
				}
				model_messages << Message{...msg, content: pii_redact(msg.content), content_blocks: blocks, tool_calls: tool_calls}
			}
		}
		model_action_id := '${run_id}:model:${step}'
		observe_lifecycle(options, lifecycle_model_action, lifecycle_start, model_action_id, '', '')
		limit.model_call() or {
			observe_lifecycle(options, lifecycle_model_action, lifecycle_end, model_action_id, '', err.msg())
			return err
		}
		authorize(options, action('model.generate', session_value.id, '', map[string]json2.Any{}), model_action_id) or {
			observe_lifecycle(options, lifecycle_model_action, lifecycle_end, model_action_id, '', err.msg())
			return err
		}
		if deadline_expired() {
			deadline_failure := deadline_error()
			observe_lifecycle(options, lifecycle_model_action, lifecycle_end, model_action_id, '', deadline_failure.msg())
			return deadline_failure
		}
		mut model_call := model_call_handler(options)
		for index := options.model_middleware.len - 1; index >= 0; index-- {
			model_call = options.model_middleware[index](model_call)
		}
		kind := if options.streaming { 'stream' } else { 'generate' }
		model_attempt_id := next_lifecycle_attempt(model_action_id, 'model')
		observe_lifecycle(options, lifecycle_model_attempt, lifecycle_start, model_action_id, model_attempt_id, '')
		result := model_call(kind, request(model_messages, specs)) or {
			effective := if deadline_expired() { deadline_error() } else { err }
			observe_lifecycle(options, lifecycle_model_attempt, lifecycle_end, model_action_id, model_attempt_id, effective.msg())
			observe_lifecycle(options, lifecycle_model_action, lifecycle_end, model_action_id, '', effective.msg())
			return effective
		}
		if deadline_expired() {
			deadline_failure := deadline_error()
			observe_lifecycle(options, lifecycle_model_attempt, lifecycle_end, model_action_id, model_attempt_id, deadline_failure.msg())
			observe_lifecycle(options, lifecycle_model_action, lifecycle_end, model_action_id, '', deadline_failure.msg())
			return deadline_failure
		}
		observe_lifecycle(options, lifecycle_model_attempt, lifecycle_end, model_action_id, model_attempt_id, '')
		observe_lifecycle(options, lifecycle_model_action, lifecycle_end, model_action_id, '', '')
		emit_stream(options, run_id, session_value.id, 'messages', step,
			json2.Any(message_wire(result.message))) or { return err }
		total = usage_plus(total, result.usage)
		if options.max_tokens > 0 && total.input_tokens + total.output_tokens > options.max_tokens {
			return praxo_error('AGENT_MAX_TOKENS', 'token budget exceeded')
		}
		if result.message.tool_calls.len == 0 {
			if deadline_expired() {
				return deadline_error()
			}
			mut output := result.message.content
			if structured := options.structured_output {
				validated, code := structured.apply(output)
				if code != '' {
					return praxo_error(code, 'structured output validation failed')
				}
				output = validated
			}
			return run_result(run_id, output, step, total)
		}
		mut effective_calls := []ToolCall{cap: result.message.tool_calls.len}
		mut tool_messages := []Message{cap: result.message.tool_calls.len}
		mut first_error := ''
		existing_count := messages.len + 1
		for call_index, call_value in result.message.tool_calls {
			if deadline_expired() {
				return deadline_error()
			}
			tool_action_id := '${run_id}:tool:${step}:${call_index}'
			mut active := call_value
			if options.allowed_tools.len > 0 && active.name !in options.allowed_tools {
				return praxo_error('AGENT_TOOL_NOT_ALLOWED', 'agent: tool ${active.name} is not allowed')
			}
			authorize(options, action('tool.invoke', session_value.id, active.name, active.arguments.clone()), tool_action_id)!
			if selection := options.tool_selection {
				check_tool_selected(selection, active.name)!
			}
			limit.tool_call()!
			interrupted := apply_interrupt(options, active, run_id, session_value.id)!
			active = interrupted.call
			mut skip := interrupted.skip
			mut response := interrupted.response
			if !skip {
				for middleware in options.tool_middleware {
					override := middleware(active)
					active = override.call
					if override.skip {
						skip = true
						response = override.response
						break
					}
				}
			}
			effective_calls << active
			if active.name != call_value.name
				|| !json_equals(json2.Any(active.arguments), json2.Any(call_value.arguments)) {
				if options.allowed_tools.len > 0 && active.name !in options.allowed_tools {
					return praxo_error('AGENT_TOOL_NOT_ALLOWED', 'agent: tool ${active.name} is not allowed')
				}
				authorize(options, action('tool.invoke', session_value.id, active.name, active.arguments.clone()), tool_action_id)!
			}
			if skip {
				emit_stream(options, run_id, session_value.id, 'tasks', step,
					stream_task_end_data(active.name, json2.Any(response), '')) or {
					if first_error != '' {
						return error(first_error)
					}
					return err
				}
				tool_messages << message_tool(encode_json(json2.Any(response)), active.id)
				observe_tool_result(options, active, json2.Any(response), '')
				emit_stream(options, run_id, session_value.id, 'updates', step,
					stream_updates_data(existing_count + tool_messages.len, active.name)) or {
					if first_error != '' {
						return error(first_error)
					}
					return err
				}
				continue
			}
			index := find_tool_index(options.tools, active.name)
			if index < 0 {
				return praxo_error('TOOL_NOT_FOUND', 'tool not found: ${active.name}')
			}
			mut data := map[string]json2.Any{}
			data['name'] = json2.Any(active.name)
			data['arguments'] = json2.Any(active.arguments)
			emit_event(options.events, 'tool.call', session_value.id, run_id, json2.Any(data))
			emit_stream(options, run_id, session_value.id, 'tasks', step,
				stream_task_start_data(active.name, active.arguments)) or {
				if first_error != '' {
					return error(first_error)
				}
				return err
			}
			observe_lifecycle(options, lifecycle_tool_action, lifecycle_start, tool_action_id, '', '')
			tool_attempt_id := next_lifecycle_attempt(tool_action_id, 'tool')
			observe_lifecycle(options, lifecycle_tool_attempt, lifecycle_start, tool_action_id, tool_attempt_id, '')
			mut tool := options.tools[index]
			mut failure_text := ''
			mut value := tool.call_result(active.arguments) or {
				failure_text = err.msg()
				json2.null
			}
			if deadline_expired() {
				deadline_failure := deadline_error()
				observe_lifecycle(options, lifecycle_tool_attempt, lifecycle_end, tool_action_id, tool_attempt_id, deadline_failure.msg())
				observe_lifecycle(options, lifecycle_tool_action, lifecycle_end, tool_action_id, '', deadline_failure.msg())
				return deadline_failure
			}
			if failure_text != '' {
				raw_tool_failure := error(failure_text).msg()
				observe_lifecycle(options, lifecycle_tool_attempt, lifecycle_end, tool_action_id, tool_attempt_id, raw_tool_failure)
				observe_lifecycle(options, lifecycle_tool_action, lifecycle_end, tool_action_id, '', raw_tool_failure)
				classified := praxo_error('TOOL_INVOCATION_FAILED', failure_text)
				observe_tool_result(options, active, json2.null, classified.msg())
				if first_error == '' {
					first_error = classified.msg()
				}
				emit_stream(options, run_id, session_value.id, 'tasks', step,
					stream_task_end_data(active.name, json2.null, classified.msg())) or {
					return error(first_error)
				}
				continue
			}
			observe_lifecycle(options, lifecycle_tool_attempt, lifecycle_end, tool_action_id, tool_attempt_id, '')
			observe_lifecycle(options, lifecycle_tool_action, lifecycle_end, tool_action_id, '', '')
			emit_stream(options, run_id, session_value.id, 'tasks', step,
				stream_task_end_data(active.name, value, '')) or {
				if first_error != '' {
					return error(first_error)
				}
				return err
			}
			if options.pii_redaction {
				value = redact_value(value)
			}
			tool_messages << message_tool(encode_json(value), active.id)
			observe_tool_result(options, active, value, '')
			emit_stream(options, run_id, session_value.id, 'updates', step,
				stream_updates_data(existing_count + tool_messages.len, active.name)) or {
				if first_error != '' {
					return error(first_error)
				}
				return err
			}
		}
		messages << Message{
			role: role_assistant
			content: result.message.content
			content_blocks: result.message.content_blocks
			tool_calls: effective_calls
		}
		messages << tool_messages
		if first_error != '' {
			return error(first_error)
		}
	}
	return praxo_error('AGENT_MAX_STEPS', 'maximum steps exceeded')
}

fn finish_run_lifecycle(options AgentOptions, session_id string, run_id string,
	input_error IError, invoke_after_run bool, report_failure bool) IError {
	final_error := finish_run_failure(options, session_id, run_id, input_error, invoke_after_run, report_failure)
	observe_lifecycle(options, lifecycle_run, lifecycle_end, '', '', final_error.msg())
	return final_error
}

pub fn run_agent(options AgentOptions, session_value Session, prompt string) !RunResult {
	if timeout := options.deadline_ms {
		if timeout <= 0 {
			return deadline_error()
		}
	}
	if options.require_policy && options.policy == none && options.policy_action == none && options.policy_result == none {
		return praxo_error('AGENT_INVALID_OPTIONS', 'agent: require policy: policy is required')
	}
	if options.require_tool_scope && options.allowed_tools.len == 0 {
		return praxo_error('AGENT_INVALID_OPTIONS', 'agent: require tool scope: allowed_tools must not be empty')
	}
	if options.model == unsafe { nil } {
		return praxo_error('MODEL_ERROR', 'model is not configured')
	}
	mut scope := DeadlineScope{}
	if timeout := options.deadline_ms {
		scope = deadline_scope(timeout)
	}
	run_id := 'run-${time.now().unix_nano()}-${rand.u64()}'
	mut correlation_scope := enter_correlation(run_id, session_value.id)
	scope_state_ref := scope_state()
	mut lifecycle_run_scope := enter_lifecycle_scope(run_id, scope_state_ref.correlation_current.root_run_id,
		scope_state_ref.correlation_current.parent_run_id, session_value.id)
	result := run_agent_body(options, session_value, run_id, prompt) or {
		lifecycle_run_scope.close()
		correlation_scope.close()
		scope.close()
		return err
	}
	lifecycle_run_scope.close()
	correlation_scope.close()
	scope.close()
	return result
}

fn run_agent_body(options AgentOptions, session_value Session, run_id string, prompt string) !RunResult {
	observe_lifecycle(options, lifecycle_run, lifecycle_start, '', '', '')
	mut messages := []Message{}
	messages << session_value.messages
	if options.system_prompt != '' {
		messages.insert(0, message(role_system, options.system_prompt))
	}
	messages << message(role_user, prompt)
	result := run_agent_inner(options, session_value, run_id, prompt, mut messages) or {
		return finish_run_lifecycle(options, session_value.id, run_id, err, true, true)
	}
	if deadline_expired() {
		return finish_run_lifecycle(options, session_value.id, run_id, deadline_error(), true, true)
	}
	cleanup_error := call_after_run(options, result, '')
	if is_cancelled(options) {
		return finish_run_lifecycle(options, session_value.id, run_id, cancelled_error(), false, true)
	}
	if cleanup_error != '' {
		return finish_run_lifecycle(options, session_value.id, run_id, error(cleanup_error), false, true)
	}
	if deadline_expired() {
		return finish_run_lifecycle(options, session_value.id, run_id, deadline_error(), false, true)
	}
	emit_stream(options, run_id, session_value.id, 'checkpoint', result.steps,
		stream_result_data(result)) or {
		return finish_run_lifecycle(options, session_value.id, run_id, err, false, true)
	}
	delivery_error := emit_event_checked(options.events, 'run.completed', session_value.id, run_id,
		json2.null)
	if delivery_error != '' {
		return finish_run_lifecycle(options, session_value.id, run_id, error(delivery_error), false, false)
	}
	record_outcome(options, run_id, session_value.id, 'succeeded', 'OK') or {
		observe_lifecycle(options, lifecycle_run, lifecycle_end, '', '', err.msg())
		return err
	}
	observe_lifecycle(options, lifecycle_run, lifecycle_end, '', '', '')
	return result
}
