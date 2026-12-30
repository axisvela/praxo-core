@[has_globals]
module main

import candidate
import net.http
import os
import praxo
import praxo.experimental
import praxo.experimental.portableshared
import praxo.spec04suite
import time
import x.json2

__global (
	candidate_captured  []praxo.Event
	candidate_seen      []string
	candidate_policy_result_calls int
	execution_proposal  praxo.Message
	execution_messages  []praxo.Message
	execution_observed  []string
	execution_trace     []string
	execution_events    []string
	execution_cancelled bool
	execution_streams   []praxo.StreamPart
	execution_projection_trace []string
	execution_stream_fail bool
	execution_after_run int
	deadline_test_remaining i64
	deadline_test_owned bool
	cancel_flag bool
	shared_calls        int
	shared_model_calls  int
	shared_mcp_matched  bool
	shared_hint_base_url string
	shared_hint_credential_env string
	shared_hint_timeout_ms int
	shared_extension_events []string
	pii_captured []praxo.Event
	tool_spec_seen []praxo.ToolSpec
	otel_metric_body string
	otel_metric_calls int
	contract_redirect_hits int
	contract_target_hits int
	contract_stall_hits int
	corr_model_seen []praxo.ExecutionCorrelation
	corr_policy_seen []praxo.ExecutionCorrelation
	corr_middleware_seen []praxo.ExecutionCorrelation
	corr_model_middleware_seen []praxo.ExecutionCorrelation
	corr_tool_seen []praxo.ExecutionCorrelation
	corr_parent_after []praxo.ExecutionCorrelation
	corr_child_seen []praxo.ExecutionCorrelation
	corr_child_error string
)

fn candidate_capture_event(event praxo.Event) ! {
	candidate_captured << event
}

fn pii_capture_event(event praxo.Event) ! {
	pii_captured << event
}

fn candidate_failing_event(event praxo.Event) ! {
	candidate_seen << event.kind
	return error('sink boom')
}

fn otel_long_body() string {
	mut body := ''
	for _ in 0 .. 600 {
		body += 'x'
	}
	return body
}

fn test_json() {
	value := praxo.parse_json('{"name":"echo","input":{"text":"hi"}}') or { panic(err) }
	assert praxo.get_string(value, 'name') or { '' } == 'echo'
	other := praxo.parse_json('{"input":{"text":"hi"},"name":"echo"}') or { panic(err) }
	assert praxo.json_equals(value, other)
	encoded := praxo.encode_json(value)
	roundtrip := praxo.parse_json(encoded) or { panic(err) }
	assert praxo.json_equals(value, roundtrip)
}

fn test_toolcall() {
	call := praxo.parse_tool_call('{"name":"echo","input":{"text":"hi"}}') or {
		panic('json call missing')
	}
	assert call.name == 'echo'
	assert praxo.parse_tool_call('plain text') == none
	xml := praxo.parse_tool_call('<tool_call name="echo">{"text":"hi"}</tool_call>') or {
		panic('xml call missing')
	}
	assert xml.name == 'echo'
	tag := praxo.parse_tool_call('<echo.echo>{"text":"hi"}</echo.echo>') or {
		panic('tag call missing')
	}
	assert tag.name == 'echo.echo'
	plain := praxo.parse_tool_call('echo.run {"text":"hi"}') or { panic('plain call missing') }
	assert plain.name == 'echo.run'
	stripped := praxo.strip_tool_call_markup('hello<tool_call name="echo">{"text":"hi"}</tool_call>world')
	assert stripped == 'helloworld'
}

fn test_jsonschema() {
	schema := praxo.parse_json('{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}') or {
		panic(err)
	}
	valid := praxo.parse_json('{"name":"ok"}') or { panic(err) }
	assert praxo.validate_schema(schema, valid).len == 0
	empty := praxo.parse_json('{}') or { panic(err) }
	errors := praxo.validate_schema(schema, empty)
	assert errors.len == 1
	assert errors[0].path == '$.name'
	pattern := praxo.parse_json('{"type":"string","pattern":"^a+$"}') or { panic(err) }
	assert praxo.validate_schema(pattern, json2.Any('aaa')).len == 0
	assert praxo.validate_schema(pattern, json2.Any('b')).len == 1
	array_schema := praxo.parse_json('{"type":"array","items":{"type":"object","properties":{"values":{"type":"array","items":{"type":"integer"}}},"required":["values"]}}') or { panic(err) }
	invalid := praxo.parse_json('[{"values":[1,"bad"]},{}]') or { panic(err) }
	array_errors := praxo.validate_schema(array_schema, invalid)
	assert array_errors.len == 2
	assert array_errors[0].path == '$[0].values[1]'
	assert array_errors[1].path == '$[1].values'
	untyped := praxo.parse_json('{"enum":["a",null,{"x":1},[1]]}') or { panic(err) }
	assert praxo.validate_schema(untyped, json2.Any('a')).len == 0
	assert praxo.validate_schema(untyped, json2.null).len == 0
	assert praxo.validate_schema(untyped, praxo.parse_json('{"x":1.0}') or { panic(err) }).len == 0
	assert praxo.validate_schema(untyped, praxo.parse_json('[1.0]') or { panic(err) }).len == 0
	assert praxo.validate_schema(untyped, json2.Any('b')).len == 1
	empty_enum := praxo.parse_json('{"enum":[]}') or { panic(err) }
	assert praxo.validate_schema(empty_enum, json2.Any('b')).len == 0
	number_enum := praxo.parse_json('{"type":"number","enum":[1]}') or { panic(err) }
	assert praxo.validate_schema(number_enum, json2.Any(1.0)).len == 0
	assert praxo.validate_schema(number_enum, json2.Any(true)).len == 1
	object_enum := praxo.parse_json('{"type":"object","enum":[{"x":1}]}') or { panic(err) }
	assert praxo.validate_schema(object_enum, praxo.parse_json('{"x":1.0}') or { panic(err) }).len == 0
}

fn test_plugin() {
	raw := '{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0","kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},"protocol":"jsonrpc-2","capabilities":["echo"],"permissions":{},"limits":{},"health":{},"isolation":"process"}'
	manifest := praxo.parse_manifest(raw) or { panic(err) }
	assert manifest.id == 'com.example.echo'
	mut invalid := false
	praxo.parse_manifest(raw + '{}') or {
		invalid = true
		praxo.Manifest{}
	}
	assert invalid
}

fn test_memory() {
	mut store := praxo.memory_store()
	store.put('s1', praxo.memory_record('m1', 'event', 'Alpha', '2026-01-01T00:00:00Z'))
	store.put('s1', praxo.memory_record('m2', 'event', 'beta', '2026-01-02T00:00:00Z'))
	store.put('s1', praxo.memory_record('m3', 'decision', 'ALPHABET', '2026-01-03T00:00:00Z'))
	records := store.search('s1', 'alpha', 10)
	assert records.len == 2
	assert records[0].id == 'm3'
	assert records[1].id == 'm1'
	assert store.search('s1', 'alpha', 1)[0].id == 'm3'
	assert store.search('s2', 'alpha', 10).len == 0
}

fn test_checkpoint() {
	mut allow := praxo.checkpoint_allowlist()
	allow.register('spec.payload') or { panic(err) }
	value := praxo.parse_json('{"value":"x"}') or { panic(err) }
	data := allow.marshal('spec.payload', value) or { panic(err) }
	decoded := allow.unmarshal(data) or { panic(err) }
	assert praxo.json_equals(decoded, value)
	mut code := ''
	allow.marshal('spec.missing', json2.null) or {
		code = praxo.error_code(err)
		''
	}
	assert code == 'CHECKPOINT_TYPE_NOT_ALLOWED'
}

fn rejects_empty_path_grant() bool {
	_ := praxo.path_checker([praxo.PathGrant{root: '', access: 'read'}]) or {
		return true
	}
	return false
}

fn test_path_normalization() {
	assert praxo.normalize_path('../allowed/secret') == '../allowed/secret'
	assert praxo.normalize_path('../../allowed/secret') == '../../allowed/secret'
	assert praxo.normalize_path('../dir/../../allowed/secret') == '../../allowed/secret'
	assert praxo.normalize_path('dir/../allowed/secret') == 'allowed/secret'
	assert praxo.normalize_path('/../../allowed/secret') == '/allowed/secret'
	checker := praxo.path_checker([praxo.PathGrant{root: 'allowed', access: 'read'}]) or {
		panic(err)
	}
	assert !praxo.path_allowed(checker, '../allowed/secret', 'read')
	assert !praxo.path_allowed(checker, '../../allowed/secret', 'read')
	assert !praxo.path_allowed(checker, '../dir/../../allowed/secret', 'read')
	assert praxo.path_allowed(checker, 'dir/../allowed/secret', 'read')
	assert rejects_empty_path_grant()
	current := praxo.path_checker([praxo.PathGrant{root: '.', access: 'read'}]) or {
		panic(err)
	}
	assert praxo.path_allowed(current, 'inside/file', 'read')
	assert !praxo.path_allowed(current, '/outside', 'read')
	assert !praxo.path_allowed(current, '../outside', 'read')
	$if !windows {
		root_checker := praxo.path_checker([praxo.PathGrant{root: '/', access: 'read'}]) or {
			panic(err)
		}
		assert praxo.path_allowed(root_checker, '/outside', 'read')
	}
}

fn test_context() {
	messages := [
		praxo.message('system', 'sys'),
		praxo.message('user', 'message 0'),
		praxo.message('user', 'message 1'),
	]
	assert praxo.estimate_tokens(messages) == 16
	output, ok := praxo.compact_context(praxo.context_budget(0, 0), messages)
	assert ok
	assert output.len == 3
}

fn tool_spec_capture(request praxo.Request) !praxo.Response {
	tool_spec_seen = request.tools.clone()
	return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}),
		praxo.usage(0, 0))
}

fn test_tool_spec_provider() {
	tool_spec_seen = []praxo.ToolSpec{}
	model := praxo.callback_model(tool_spec_capture)
	mut tool := praxo.func_tool('custom', 'Custom')
	tool.parameters = {'type': json2.Any('object')}
	tool.risk = 'read'
	mut options := praxo.agent_options(model)
	options.tools = [tool]
	result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'go') or {
		panic(err)
	}
	assert result.output == 'done'
	assert tool_spec_seen.len == 1
	assert tool_spec_seen[0].name == 'custom'
	assert (tool_spec_seen[0].parameters['type'] or { json2.Any('') }).str() == 'object'
	assert tool_spec_seen[0].risk == 'read'
}

fn test_pii() {
	assert praxo.pii_redact('email a@b.com') == 'email [REDACTED:email]'
	assert praxo.pii_redact('ssn 123-45-6789') == 'ssn [REDACTED:ssn]'
	assert praxo.pii_redact('Contact a@b.com. Then a@b.com, a@b.com! (a@b.com).') == 'Contact [REDACTED:email]. Then [REDACTED:email], [REDACTED:email]! ([REDACTED:email]).'
	assert praxo.pii_redact('a@b.com...') == '[REDACTED:email]...'
	assert praxo.pii_redact('call 415-555-2671') == 'call [REDACTED:phone]'
	assert praxo.pii_redact('call +1 (415) 555-2671.') == 'call [REDACTED:phone].'
	assert praxo.pii_redact('version 1.2.3') == 'version 1.2.3'
	pii_captured = []praxo.Event{}
	target := &praxo.Sink{handler: pii_capture_event}
	mut sink := praxo.pii_redacted_sink(target)
	original := praxo.Event{
		kind: 'tool.call'
		session_id: 's1'
		run_id: 'r1'
		data: json2.Any({
			'email': json2.Any('a@b.com')
			'nested': json2.Any({
				'ssn': json2.Any('123-45-6789')
			})
		})
	}
	sink.emit(original)
	assert pii_captured.len == 1
	assert pii_captured[0].kind == 'tool.call'
	assert pii_captured[0].session_id == 's1'
	assert pii_captured[0].run_id == 'r1'
	assert (praxo.get_string(pii_captured[0].data, 'email') or { '' }) == '[REDACTED:email]'
	nested := praxo.get_object(pii_captured[0].data, 'nested')
	assert (praxo.get_string(nested, 'ssn') or { '' }) == '[REDACTED:ssn]'
	assert (praxo.get_string(original.data, 'email') or { '' }) == 'a@b.com'

	mut deep := json2.Any({
		'value': json2.Any('a@b.com')
	})
	for _ in 0 .. 33 {
		deep = json2.Any({'nested': deep})
	}
	mut items := []json2.Any{cap: 4096}
	for _ in 0 .. 4096 {
		items << json2.Any('x')
	}
	large := []u8{len: (1 << 20) + 1, init: `x`}.bytestr()
	cases := [
		json2.Any({'value': json2.Any(large)}),
		json2.Any({'items': json2.Any(items)}),
		deep,
	]
	for data in cases {
		pii_captured = []praxo.Event{}
		bad_target := &praxo.Sink{handler: pii_capture_event}
		mut bad := praxo.pii_redacted_sink(bad_target)
		bad.emit(praxo.Event{
			kind: 'tool.call'
			session_id: 's1'
			run_id: 'r1'
			data: data
		})
		assert bad.last_error.starts_with('POLICY_ERROR')
		assert pii_captured.len == 0
	}
}

fn test_agent() {
	model := praxo.scripted_model([
		praxo.response(praxo.message_assistant('hello', []praxo.ToolCall{}), praxo.usage(0, 0)),
	])
	sink := &praxo.Sink{}
	mut options := praxo.agent_options(model)
	options.events = sink
	result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'hello') or {
		panic(err)
	}
	assert result.output == 'hello'
	assert result.steps == 1
	assert sink.kinds == ['run.started', 'run.completed']
}

fn test_run_ids() {
	model := praxo.static_model('ok')
	first := praxo.run_agent(praxo.agent_options(model), praxo.session('s1', []praxo.Message{}), 'hi') or { panic(err) }
	second := praxo.run_agent(praxo.agent_options(model), praxo.session('s1', []praxo.Message{}), 'hi') or { panic(err) }
	assert first.run_id != second.run_id
}

fn test_agent_tool() {
	model := praxo.scripted_model([
		praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'echo', {'text': json2.Any('hi')}),
		]), praxo.usage(0, 0)),
		praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0)),
	])
	tool := praxo.func_tool('echo', 'Echo')
	sink := &praxo.Sink{}
	mut options := praxo.agent_options(model)
	options.tools = [tool]
	options.events = sink
	result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'use') or {
		panic(err)
	}
	assert result.output == 'done'
	assert tool.calls == 1
	assert sink.kinds == ['run.started', 'tool.call', 'run.completed']
}

fn consumer_model(req praxo.Request) !praxo.Response {
	assert req.tools.len == 1
	assert req.tools[0].name == 'echo'
	assert req.messages[0].content == 'use'
	if req.messages.len == 1 {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'echo', {'text': json2.Any('hi')}),
		]), praxo.usage(2, 3))
	}
	assert req.messages.len == 3
	assert req.messages[1].tool_calls[0].id == 'c1'
	assert req.messages[2].role == praxo.role_tool
	assert req.messages[2].tool_id == 'c1'
	value := praxo.parse_json(req.messages[2].content)!
	assert praxo.get_string(value, 'text') or { '' } == 'hi'
	return praxo.response(praxo.message_assistant('custom done', []praxo.ToolCall{}), praxo.usage(4, 5))
}

fn consumer_failure(_req praxo.Request) !praxo.Response {
	return praxo.praxo_error('MODEL_ERROR', 'consumer failed')
}

fn selection_model(req praxo.Request) !praxo.Response {
	assert req.tools.len == 1
	assert req.tools[0].name == 'echo'
	if req.messages.len == 1 {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'echo', {}),
		]), praxo.usage(0, 0))
	}
	return praxo.response(praxo.message_assistant('', [
		praxo.tool_call('c2', 'denied', {}),
	]), praxo.usage(0, 0))
}

fn empty_selection_model(req praxo.Request) !praxo.Response {
	assert req.tools.len == 0
	return praxo.response(praxo.message_assistant('', [
		praxo.tool_call('c1', 'echo', {}),
	]), praxo.usage(0, 0))
}

fn default_selection_model(req praxo.Request) !praxo.Response {
	assert req.tools.len == 2
	assert req.tools[0].name == 'echo'
	assert req.tools[1].name == 'denied'
	if req.messages.len == 1 {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'denied', {}),
		]), praxo.usage(0, 0))
	}
	return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0))
}

fn test_agent_tool_selection() {
	allowed := praxo.func_tool('echo', 'Echo')
	denied := praxo.func_tool('denied', 'Denied')
	sink := &praxo.Sink{}
	mut options := praxo.agent_options(praxo.callback_model(selection_model))
	options.tools = [allowed, denied]
	options.tool_selection = praxo.tool_selection(['echo'])
	options.events = sink
	mut code := ''
	praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'use') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_NOT_SELECTED'
	assert allowed.calls == 1
	assert denied.calls == 0
	assert sink.kinds == ['run.started', 'tool.call', 'run.failed']

	mut empty_options := praxo.agent_options(praxo.callback_model(empty_selection_model))
	empty_options.tools = [allowed]
	empty_options.tool_selection = praxo.tool_selection([]string{})
	code = ''
	praxo.run_agent(empty_options, praxo.session('s1', []praxo.Message{}), 'use') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_NOT_SELECTED'
	assert allowed.calls == 1

	mut default_options := praxo.agent_options(praxo.callback_model(default_selection_model))
	default_options.tools = [allowed, denied]
	result := praxo.run_agent(default_options, praxo.session('s1', []praxo.Message{}), 'use') or {
		panic(err)
	}
	assert result.output == 'done'
	assert denied.calls == 1
}

fn test_callback_model() {
	tool := praxo.func_tool('echo', 'Echo')
	sink := &praxo.Sink{}
	mut options := praxo.agent_options(praxo.callback_model(consumer_model))
	options.tools = [tool]
	options.events = sink
	result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'use') or { panic(err) }
	assert result.output == 'custom done'
	assert result.steps == 2
	assert result.usage.input_tokens == 6
	assert result.usage.output_tokens == 8
	assert tool.calls == 1
	assert sink.kinds == ['run.started', 'tool.call', 'run.completed']

	failure_sink := &praxo.Sink{}
	mut failure_options := praxo.agent_options(praxo.callback_model(consumer_failure))
	failure_options.events = failure_sink
	mut failed := false
	praxo.run_agent(failure_options, praxo.session('s1', []praxo.Message{}), 'use') or {
		failed = true
		assert praxo.error_code(err) == 'MODEL_ERROR'
		assert err.msg().contains('consumer failed')
		praxo.RunResult{}
	}
	assert failed
	assert failure_sink.kinds == ['run.started', 'run.failed']

	fallback := praxo.fallback_model(praxo.callback_model(consumer_failure), praxo.static_model('fallback'))
	fallback_result := praxo.run_agent(praxo.agent_options(fallback), praxo.session('s1', []praxo.Message{}), 'use') or { panic(err) }
	assert fallback_result.output == 'fallback'
}

fn privacy_model(req praxo.Request) !praxo.Response {
	assert req.messages[0].content == 'system [REDACTED:email]'
	assert req.messages[1].content == 'history [REDACTED:ssn]'
	assert req.messages[1].content_blocks[0].text == '[REDACTED:email]'
	assert req.messages[2].content == 'prompt [REDACTED:email].'
	if req.messages.len == 3 {
		return praxo.response(praxo.message_assistant('assistant a@b.com', [
			praxo.tool_call('c1', 'echo', {'nested': json2.Any([json2.Any('Contact a@b.com.')])}),
		]), praxo.usage(0, 0))
	}
	assert req.messages[3].content == 'assistant [REDACTED:email]'
	assert !(req.messages[3].tool_calls[0].arguments['nested'] or { json2.null }).str().contains('a@b.com')
	assert (req.messages[3].tool_calls[0].arguments['nested'] or { json2.null }).str().contains('[REDACTED:email]')
	value := praxo.parse_json(req.messages[4].content)!
	assert praxo.encode_json(value).contains('Contact [REDACTED:email].')
	assert !praxo.encode_json(value).contains('a@b.com')
	return praxo.response(praxo.message_assistant('final a@b.com', []praxo.ToolCall{}), praxo.usage(0, 0))
}

fn plain_privacy_model(req praxo.Request) !praxo.Response {
	assert req.messages[0].content == 'a@b.com'
	return praxo.response(praxo.message_assistant('ok', []praxo.ToolCall{}), praxo.usage(0, 0))
}

fn repair_output(_text string) string {
	return '{"name":"repaired"}'
}

fn corr_policy(action praxo.Action) praxo.Decision {
	seen := praxo.current_correlation() or { panic('missing correlation') }
	corr_policy_seen << seen
	if corr_child_error == 'deny' {
		return praxo.decision(false, 'denied')
	}
	return praxo.decision(true, '')
}

fn corr_tool_middleware(call praxo.ToolCall) praxo.ToolCallOverride {
	seen := praxo.current_correlation() or { panic('missing correlation') }
	corr_middleware_seen << seen
	return praxo.ToolCallOverride{call: call}
}

fn corr_model_middleware(next praxo.ModelHandler) praxo.ModelHandler {
	return fn [next] (kind string, request praxo.Request) !praxo.Response {
		seen := praxo.current_correlation() or { panic('missing correlation') }
		corr_model_middleware_seen << seen
		return next(kind, request)
	}
}

fn corr_child_model(_request praxo.Request) !praxo.Response {
	seen := praxo.current_correlation() or { panic('missing correlation') }
	corr_child_seen << seen
	return praxo.response(praxo.message_assistant('child', []praxo.ToolCall{}),
		praxo.usage(0, 0))
}

fn corr_fail_model(_request praxo.Request) !praxo.Response {
	_ := praxo.current_correlation() or { panic('missing correlation') }
	return praxo.praxo_error('MODEL_ERROR', 'correlation failure')
}

fn test_execution_correlation() {
	assert praxo.current_correlation() == none
	corr_model_seen = []praxo.ExecutionCorrelation{}
	corr_policy_seen = []praxo.ExecutionCorrelation{}
	corr_middleware_seen = []praxo.ExecutionCorrelation{}
	corr_model_middleware_seen = []praxo.ExecutionCorrelation{}
	corr_tool_seen = []praxo.ExecutionCorrelation{}
	corr_parent_after = []praxo.ExecutionCorrelation{}
	corr_child_seen = []praxo.ExecutionCorrelation{}
	corr_child_error = ''
	model := praxo.callback_model(fn (request praxo.Request) !praxo.Response {
		seen := praxo.current_correlation() or { panic('missing correlation') }
		corr_model_seen << seen
		if request.messages.len == 1 {
			return praxo.response(praxo.message_assistant('', [
				praxo.tool_call('c1', 'echo', {'text': json2.Any('hi')}),
			]), praxo.usage(0, 0))
		}
		return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	})
	mut tool := praxo.func_tool('echo', 'Echo')
	tool.invoke = fn (_arguments map[string]json2.Any) json2.Any {
		seen := praxo.current_correlation() or { panic('missing correlation') }
		corr_tool_seen << seen
		return json2.Any('ok')
	}
	mut options := praxo.agent_options(model)
	options.tools = [tool]
	options.allowed_tools = ['echo']
	options.max_steps = 4
	options.policy_action = corr_policy
	options.tool_middleware = [corr_tool_middleware]
	options.model_middleware = [corr_model_middleware]
	result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'go') or {
		panic(err)
	}
	assert praxo.current_correlation() == none
	assert corr_model_seen.len >= 1 && corr_policy_seen.len >= 1
	assert corr_middleware_seen.len == 1 && corr_model_middleware_seen.len >= 1
	assert corr_tool_seen.len == 1
	for seen in corr_model_seen {
		assert seen.run_id == result.run_id && seen.root_run_id == result.run_id
		assert seen.parent_run_id == '' && seen.session_id == 's1'
	}
	for seen in corr_policy_seen {
		assert seen.run_id == result.run_id && seen.root_run_id == result.run_id
		assert seen.parent_run_id == '' && seen.session_id == 's1'
	}
	for seen in corr_middleware_seen {
		assert seen.run_id == result.run_id && seen.root_run_id == result.run_id
		assert seen.parent_run_id == '' && seen.session_id == 's1'
	}
	for seen in corr_model_middleware_seen {
		assert seen.run_id == result.run_id && seen.root_run_id == result.run_id
		assert seen.parent_run_id == '' && seen.session_id == 's1'
	}
	for seen in corr_tool_seen {
		assert seen.run_id == result.run_id && seen.root_run_id == result.run_id
		assert seen.parent_run_id == '' && seen.session_id == 's1'
	}

	corr_child_error = 'ok'
	mut child_options := praxo.agent_options(
		praxo.callback_model(corr_child_model))
	child_options.policy_action = corr_policy
	parent_model := praxo.callback_model(fn [child_options] (_request praxo.Request) !praxo.Response {
		seen := praxo.current_correlation() or { panic('missing correlation') }
		corr_model_seen << seen
		_ := praxo.run_agent(child_options,
			praxo.session('child-session', []praxo.Message{}), 'child') or {
			panic(err)
		}
		after := praxo.current_correlation() or { panic('missing correlation') }
		corr_parent_after << after
		return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	})
	corr_model_seen = []praxo.ExecutionCorrelation{}
	corr_policy_seen = []praxo.ExecutionCorrelation{}
	parent_result := praxo.run_agent(praxo.agent_options(parent_model),
		praxo.session('parent-session', []praxo.Message{}), 'go') or { panic(err) }
	assert praxo.current_correlation() == none
	assert corr_model_seen.len == 1 && corr_parent_after.len == 1
	assert corr_model_seen[0].run_id == parent_result.run_id
	assert corr_model_seen[0].root_run_id == parent_result.run_id
	assert corr_model_seen[0].parent_run_id == ''
	assert corr_model_seen[0].session_id == 'parent-session'
	assert corr_parent_after[0] == corr_model_seen[0]
	assert corr_child_seen.len == 1
	assert corr_child_seen[0].run_id != parent_result.run_id
	assert corr_child_seen[0].run_id != ''
	assert corr_child_seen[0].root_run_id == parent_result.run_id
	assert corr_child_seen[0].parent_run_id == parent_result.run_id
	assert corr_child_seen[0].session_id == 'child-session'

	mut failed := false
	praxo.run_agent(praxo.agent_options(praxo.callback_model(corr_fail_model)),
		praxo.session('fail', []praxo.Message{}), 'go') or {
		failed = praxo.error_code(err) == 'MODEL_ERROR'
		praxo.RunResult{}
	}
	assert failed
	assert praxo.current_correlation() == none

	corr_child_error = 'deny'
	corr_child_seen = []praxo.ExecutionCorrelation{}
	corr_parent_after = []praxo.ExecutionCorrelation{}
	mut deny_child_options := praxo.agent_options(
		praxo.callback_model(corr_child_model))
	deny_child_options.policy_action = corr_policy
	deny_parent_model := praxo.callback_model(fn [deny_child_options] (_request praxo.Request) !praxo.Response {
		_ := praxo.current_correlation() or { panic('missing correlation') }
		praxo.run_agent(deny_child_options,
			praxo.session('deny-child', []praxo.Message{}), 'child') or {
			corr_child_error = praxo.error_code(err)
			praxo.RunResult{}
		}
		after := praxo.current_correlation() or { panic('missing correlation') }
		corr_parent_after << after
		return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	})
	deny_parent_result := praxo.run_agent(praxo.agent_options(deny_parent_model),
		praxo.session('deny-parent', []praxo.Message{}), 'go') or { panic(err) }
	assert corr_child_error == 'AGENT_POLICY_DENIED'
	assert corr_parent_after.len == 1
	assert corr_parent_after[0].run_id == deny_parent_result.run_id
	assert corr_parent_after[0].parent_run_id == ''
	assert praxo.current_correlation() == none
}

fn test_agent_middleware() {
	history := praxo.Message{role: praxo.role_user, content: 'history 123-45-6789', content_blocks: [praxo.content_block('text', 'a@b.com')]}
	session := praxo.session('s1', [history])
	tool := praxo.func_tool('echo', 'Echo')
	mut options := praxo.agent_options(praxo.callback_model(privacy_model))
	options.system_prompt = 'system a@b.com'
	options.pii_redaction = true
	options.tools = [tool]
	for _ in 0 .. 2 {
		result := praxo.run_agent(options, session, 'prompt a@b.com.') or { panic(err) }
		assert result.output == 'final a@b.com'
	}
	assert session.messages[0].content == 'history 123-45-6789'
	assert session.messages[0].content_blocks[0].text == 'a@b.com'
	praxo.run_agent(praxo.agent_options(praxo.callback_model(plain_privacy_model)), praxo.session('s1', []praxo.Message{}), 'a@b.com') or { panic(err) }

	schema := praxo.parse_json('{"type":"object","required":["name"]}') or { panic(err) }
	mut structured := praxo.agent_options(praxo.static_model('{"name":"valid"}'))
	structured.structured_output = praxo.structured_output(schema, 0, none)
	result := praxo.run_agent(structured, praxo.session('s1', []praxo.Message{}), '') or { panic(err) }
	assert result.output == '{"name":"valid"}'
	structured.model = praxo.static_model('invalid')
	sink := &praxo.Sink{}
	structured.events = sink
	mut code := ''
	praxo.run_agent(structured, praxo.session('s1', []praxo.Message{}), '') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_STRUCTURED_OUTPUT'
	assert sink.kinds == ['run.started', 'run.failed']
	structured.structured_output = praxo.structured_output(schema, 1, repair_output)
	repaired := praxo.run_agent(structured, praxo.session('s1', []praxo.Message{}), '') or { panic(err) }
	assert repaired.output == '{"name":"repaired"}'
	array_schema := praxo.parse_json('{"type":"array","items":{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}}') or { panic(err) }
	structured.structured_output = praxo.structured_output(array_schema, 0, none)
	structured.model = praxo.static_model('[{"name":"valid"}]')
	valid_array := praxo.run_agent(structured, praxo.session('s1', []praxo.Message{}), '') or { panic(err) }
	assert valid_array.output == '[{"name":"valid"}]'
	structured.model = praxo.static_model('[{"name":"valid"},{"name":42}]')
	code = ''
	praxo.run_agent(structured, praxo.session('s1', []praxo.Message{}), '') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_STRUCTURED_OUTPUT'
}

fn limit_model(req praxo.Request) !praxo.Response {
	if req.messages.len == 1 {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'echo', {}),
			praxo.tool_call('c2', 'echo', {}),
		]), praxo.usage(0, 0))
	}
	return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0))
}

fn test_agent_call_limits() {
	tool := praxo.func_tool('echo', 'Echo')
	sink := &praxo.Sink{}
	mut options := praxo.agent_options(praxo.callback_model(limit_model))
	options.tools = [tool]
	options.events = sink
	options.tool_call_limit = 1
	for _ in 0 .. 2 {
		mut code := ''
		praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'use') or {
			code = praxo.error_code(err)
			praxo.RunResult{}
		}
		assert code == 'AGENT_TOOL_CALL_LIMIT'
	}
	assert tool.calls == 2
	assert sink.kinds == ['run.started', 'tool.call', 'run.failed', 'run.started', 'tool.call', 'run.failed']
	options.tool_call_limit = 0
	options.model_call_limit = 1
	model := praxo.scripted_model([
		praxo.response(praxo.message_assistant('', [praxo.tool_call('c1', 'echo', {})]), praxo.usage(0, 0)),
		praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0)),
	])
	options.model = model
	mut code := ''
	praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'use') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_MODEL_CALL_LIMIT'
	assert model.index == 1
	result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'use') or { panic(err) }
	assert result.output == 'done'
	options.model = praxo.callback_model(limit_model)
	options.model_call_limit = 0
	result2 := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'use') or { panic(err) }
	assert result2.output == 'done'
}

struct OversizedHttpHandler {}

fn (mut handler OversizedHttpHandler) handle(req http.Request) http.Response {
	_ = req
	mut response := http.Response{
		body: 'x'.repeat(16 * 1024 * 1024 + 1)
	}
	response.set_status(.ok)
	return response
}

struct ContractHttpHandler {}

fn (mut handler ContractHttpHandler) handle(req http.Request) http.Response {
	path := req.url.all_before('?')
	if path.starts_with('/target') {
		contract_target_hits++
		return http.new_response(status: .ok, body: '{}')
	}
	if path.starts_with('/redirect') {
		contract_redirect_hits++
		return http.new_response(status: .found, header: http.new_header(key: .location, value: '/target'))
	}
	if path.starts_with('/timeout') {
		contract_stall_hits++
		time.sleep(2 * time.second)
		return http.new_response(status: .ok, body: '{}')
	}
	if path.starts_with('/accepted') {
		return http.new_response(status: .created, body: '{}')
	}
	if path.starts_with('/stream') {
		body := 'data: {"choices":[{"delta":{"content":"hello"}}]}\n\n' +
			'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n' +
			'data: [DONE]\n\n'
		return http.new_response(status: .ok, body: body, header: http.new_header(key: .content_type, value: 'text/event-stream'))
	}
	body := '{"choices":[{"message":{"role":"assistant","content":"hello"},"finish_reason":"stop"}],"usage":{"prompt_tokens":2,"completion_tokens":3}}'
	return http.new_response(status: .ok, body: body, header: http.new_header(key: .content_type, value: 'application/json'))
}

fn test_http_response_budget() {
	mut server := &http.Server{
		addr: '127.0.0.1:0'
		accept_timeout: 500 * time.millisecond
		handler: OversizedHttpHandler{}
		show_startup_message: false
	}
	serve_thread := spawn server.listen_and_serve()
	server.wait_till_running() or { panic(err) }
	defer {
		server.stop()
		serve_thread.wait()
	}
	adapter := praxo.openai_compatible_with_options('http://${server.addr}', 'test-model', praxo.OpenAIOptions{})
	request := praxo.Request{
		messages: [praxo.message(praxo.role_user, 'hi')]
	}
	mut code := ''
	adapter.generate(request) or {
		code = praxo.error_code(err)
		praxo.Response{}
	}
	assert code == 'PROVIDER_HTTP'
}

fn test_http_default_transport_contract() {
	contract_redirect_hits = 0
	contract_target_hits = 0
	contract_stall_hits = 0
	mut server := &http.Server{
		addr: '127.0.0.1:0'
		accept_timeout: 500 * time.millisecond
		handler: ContractHttpHandler{}
		show_startup_message: false
	}
	serve_thread := spawn server.listen_and_serve()
	server.wait_till_running() or { panic(err) }
	defer {
		server.stop()
		serve_thread.wait()
	}
	base := 'http://${server.addr}'
	request := praxo.Request{
		messages: [praxo.message(praxo.role_user, 'hi')]
	}
	success_adapter := praxo.openai_compatible_with_options(base, 'test-model', praxo.OpenAIOptions{
		timeout: 5
	})
	success := success_adapter.generate(request) or { panic(err) }
	assert success.message.content == 'hello'
	assert success.usage.input_tokens == 2
	assert success.usage.output_tokens == 3

	redirect_adapter := praxo.openai_compatible_with_options('${base}/redirect', 'test-model', praxo.OpenAIOptions{
		timeout: 5
	})
	mut code := ''
	redirect_adapter.generate(request) or {
		code = praxo.error_code(err)
		praxo.Response{}
	}
	assert code == 'PROVIDER_HTTP'
	assert contract_redirect_hits == 1
	assert contract_target_hits == 0

	stream_adapter := praxo.openai_compatible_with_options('${base}/stream', 'test-model', praxo.OpenAIOptions{
		timeout: 5
	})
	deltas := chan string{cap: 8}
	stream_result := stream_adapter.generate_stream(request, fn [deltas] (delta string) {
		deltas <- delta
	}) or { panic(err) }
	assert stream_result.message.content == 'hello'
	assert <-deltas == 'hello'
	stream_redirect := praxo.openai_compatible_with_options('${base}/redirect', 'test-model', praxo.OpenAIOptions{
		timeout: 5
	})
	mut stream_code := ''
	stream_redirect.generate_stream(request, fn (delta string) {
		_ = delta
	}) or {
		stream_code = praxo.error_code(err)
		praxo.Response{}
	}
	assert stream_code == 'PROVIDER_HTTP'
	assert contract_redirect_hits == 2
	assert contract_target_hits == 0

	event := praxo.Event{
		kind: 'tool.call'
		session_id: 's1'
		run_id: 'run-123'
		data: json2.Any({'name': json2.Any('echo')})
	}
	accepted_harmovela := praxo.new_harmovela_sink('${base}/accepted', praxo.HarmovelaOptions{
		timeout: 5
	})
	accepted_harmovela.emit(event) or { panic(err) }
	redirect_harmovela := praxo.new_harmovela_sink('${base}/redirect', praxo.HarmovelaOptions{
		timeout: 5
	})
	mut harmovela_code := ''
	redirect_harmovela.emit(event) or {
		harmovela_code = praxo.error_code(err)
	}
	assert harmovela_code == 'HARMOVELA_HTTP'
	assert contract_redirect_hits == 3
	assert contract_target_hits == 0

	accepted_otel := praxo.new_otel_sink('${base}/accepted', praxo.OtelOptions{
		timeout: 5
	})
	accepted_otel.emit(event) or { panic(err) }
	redirect_otel := praxo.new_otel_sink('${base}/redirect', praxo.OtelOptions{
		timeout: 5
	})
	mut otel_code := ''
	redirect_otel.emit(event) or {
		otel_code = praxo.error_code(err)
	}
	assert otel_code == 'OTEL_HTTP'
	assert contract_redirect_hits == 4
	assert contract_target_hits == 0

	accepted_metrics := praxo.new_otel_metrics('${base}/accepted', praxo.OtelOptions{
		timeout: 5
	})
	accepted_metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or { panic(err) }
	redirect_metrics := praxo.new_otel_metrics('${base}/redirect', praxo.OtelOptions{
		timeout: 5
	})
	mut metrics_code := ''
	redirect_metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or {
		metrics_code = praxo.error_code(err)
	}
	assert metrics_code == 'OTEL_HTTP'
	assert contract_redirect_hits == 5
	assert contract_target_hits == 0

	timeout_adapter := praxo.openai_compatible_with_options('${base}/timeout', 'test-model', praxo.OpenAIOptions{
		timeout: 1
	})
	started := time.now()
	mut timeout_code := ''
	timeout_adapter.generate(request) or {
		timeout_code = praxo.error_code(err)
		praxo.Response{}
	}
	elapsed_ms := time.since(started).milliseconds()
	assert timeout_code == 'PROVIDER_HTTP'
	assert elapsed_ms < 1800
	assert contract_stall_hits >= 1

	timeout_harmovela := praxo.new_harmovela_sink('${base}/timeout', praxo.HarmovelaOptions{
		timeout: 1
	})
	mut harmovela_timeout := ''
	timeout_harmovela.emit(event) or {
		harmovela_timeout = praxo.error_code(err)
	}
	assert harmovela_timeout == 'HARMOVELA_HTTP'

	timeout_otel := praxo.new_otel_sink('${base}/timeout', praxo.OtelOptions{
		timeout: 1
	})
	mut otel_timeout := ''
	timeout_otel.emit(event) or {
		otel_timeout = praxo.error_code(err)
	}
	assert otel_timeout == 'OTEL_HTTP'

	timeout_metrics := praxo.new_otel_metrics('${base}/timeout', praxo.OtelOptions{
		timeout: 1
	})
	mut metrics_timeout := ''
	timeout_metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or {
		metrics_timeout = praxo.error_code(err)
	}
	assert metrics_timeout == 'OTEL_HTTP'
}

fn test_openai_compatible() {
	transport := fn (_base_url string, _api_key string, path string, payload map[string]json2.Any) !map[string]json2.Any {
		assert path == '/chat/completions'
		assert praxo.get_string(payload, 'model') or { '' } == 'test-model'
		assert praxo.get_string(payload, 'tool_choice') or { '' } == 'auto'
		messages := praxo.get_array(payload, 'messages')
		assert messages.len == 4
		assistant := praxo.as_object(messages[2])
		calls := praxo.get_array(assistant, 'tool_calls')
		assert calls.len == 1
		function_value := praxo.get_object(calls[0], 'function')
		assert praxo.get_string(function_value, 'name') or { '' } == 'echo'
		arguments_text := praxo.get_string(function_value, 'arguments') or { '' }
		arguments := praxo.parse_json(arguments_text) or { panic(err) }
		assert praxo.get_string(arguments, 'text') or { '' } == 'hi'
		tool_message := praxo.as_object(messages[3])
		assert praxo.get_string(tool_message, 'tool_call_id') or { '' } == 'call-1'
		tools := praxo.get_array(payload, 'tools')
		assert tools.len == 1
		tool_function := praxo.get_object(praxo.as_object(tools[0]), 'function')
		assert praxo.get_string(tool_function, 'name') or { '' } == 'echo'
		parameters := praxo.get_object(tool_function, 'parameters')
		assert praxo.get_string(parameters, 'type') or { '' } == 'object'
		data := praxo.parse_json('{"choices":[{"message":{"role":"assistant","content":"hello","tool_calls":[{"id":"call-1","type":"function","function":{"name":"echo","arguments":"{\\"text\\":\\"hi\\"}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":7,"completion_tokens":3}}') or { panic(err) }
		return praxo.as_object(data)
	}
	adapter := praxo.openai_compatible_with_options('https://example.test/v1/', 'test-model', praxo.OpenAIOptions{
		api_key: 'secret'
		transport: transport
	})
	request := praxo.Request{
		messages: [
			praxo.message(praxo.role_system, 'sys'),
			praxo.message(praxo.role_user, 'hi'),
			praxo.message_assistant('', [
				praxo.tool_call('call-1', 'echo', {'text': json2.Any('hi')}),
			]),
			praxo.message_tool('{"ok":true}', 'call-1'),
		]
		tools: [praxo.ToolSpec{name: 'echo', description: 'Echo'}]
		tool_choice: 'auto'
	}
	result := adapter.generate(request) or { panic(err) }
	assert result.message.content == 'hello'
	assert result.message.tool_calls.len == 1
	assert result.message.tool_calls[0].id == 'call-1'
	assert result.message.tool_calls[0].name == 'echo'
	text := result.message.tool_calls[0].arguments['text'] or { json2.Any('') }
	assert praxo.as_string(text) or { '' } == 'hi'
	assert result.usage.input_tokens == 7
	assert result.usage.output_tokens == 3

	mut model := praxo.openai_compatible_model(adapter)
	wrapped := model.generate(request) or { panic(err) }
	assert wrapped.message.content == 'hello'

	stream_transport := fn (_base_url string, _api_key string, path string, payload map[string]json2.Any) !string {
		assert path == '/chat/completions'
		assert praxo.get_bool(payload, 'stream', false)
		return [
			r'data: {"choices":[{"delta":{"content":"he"}}]}',
			r'data: {"choices":[{"delta":{"content":"llo"}}]}',
			r'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call-1","function":{"name":"ec","arguments":"{\"text\":"}}]}}]}',
			r'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"ho","arguments":"\"hi\"}"}}]}}],"usage":{"prompt_tokens":4,"completion_tokens":2}}',
			r'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}',
			'data: [DONE]',
		].join('\n\n') + '\n\n'
	}
	stream_adapter := praxo.openai_compatible_with_options('https://example.test/v1', 'test-model', praxo.OpenAIOptions{
		stream_transport: stream_transport
	})
	mut streaming_model := praxo.openai_compatible_model(stream_adapter)
	mut options := praxo.agent_options(streaming_model)
	options.streaming = true
	options.on_delta = fn (delta string) {}
	stream_result := streaming_model.generate_stream(request, options.on_delta) or { panic(err) }
	assert stream_result.message.content == 'hello'
	assert stream_result.message.tool_calls.len == 1
	assert stream_result.message.tool_calls[0].id == 'call-1'
	assert stream_result.message.tool_calls[0].name == 'echo'
	stream_text := stream_result.message.tool_calls[0].arguments['text'] or { json2.Any('') }
	assert praxo.as_string(stream_text) or { '' } == 'hi'
	assert stream_result.usage.input_tokens == 4
	assert stream_result.usage.output_tokens == 2

	agent_stream_transport := fn (_base_url string, _api_key string, _path string, _payload map[string]json2.Any) !string {
		return [
			r'data: {"choices":[{"delta":{"content":"ok"}}]}',
			r'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
			'data: [DONE]',
		].join('\n\n') + '\n\n'
	}
	agent_stream_adapter := praxo.openai_compatible_with_options('https://example.test/v1', 'm', praxo.OpenAIOptions{
		stream_transport: agent_stream_transport
	})
	mut agent_stream_model := praxo.openai_compatible_model(agent_stream_adapter)
	mut agent_stream_options := praxo.agent_options(agent_stream_model)
	agent_stream_options.streaming = true
	agent_stream_options.on_delta = fn (delta string) {}
	agent_stream_result := praxo.run_agent(agent_stream_options, praxo.session('s1', []praxo.Message{}), 'go') or { panic(err) }
	assert agent_stream_result.output == 'ok'

	invalid := fn (_base_url string, _api_key string, _path string, _payload map[string]json2.Any) !map[string]json2.Any {
		data := praxo.parse_json('{"choices":[{"message":{"content":"","tool_calls":[{"id":"call-1","function":{"name":"echo","arguments":"not json"}}]}}]}') or { panic(err) }
		return praxo.as_object(data)
	}
	invalid_adapter := praxo.openai_compatible_with_options('https://example.test/v1', 'm', praxo.OpenAIOptions{
		transport: invalid
	})
	mut invalid_code := ''
	invalid_adapter.generate(request) or {
		invalid_code = praxo.error_code(err)
		praxo.Response{}
	}
	assert invalid_code == 'PROVIDER_JSON'

	missing := praxo.openai_compatible('', 'm')
	mut missing_code := ''
	missing.generate(request) or {
		missing_code = praxo.error_code(err)
		praxo.Response{}
	}
	assert missing_code == 'PROVIDER_HTTP'

	http_transport := fn (_base_url string, _api_key string, _path string, _payload map[string]json2.Any) !map[string]json2.Any {
		return praxo.praxo_error('PROVIDER_HTTP', 'provider returned HTTP 500')
	}
	http_adapter := praxo.openai_compatible_with_options('https://example.test/v1', 'm', praxo.OpenAIOptions{
		transport: http_transport
	})
	mut http_code := ''
	http_adapter.generate(request) or {
		http_code = praxo.error_code(err)
		praxo.Response{}
	}
	assert http_code == 'PROVIDER_HTTP'
}

fn test_anthropic_compatible() {
	transport := fn (_base_url string, path string, payload map[string]json2.Any, headers map[string]string) !map[string]json2.Any {
		assert path == '/v1/messages'
		assert (headers['x-api-key'] or { '' }) == 'secret'
		assert (headers['anthropic-version'] or { '' }) == '2023-06-01'
		assert praxo.get_string(payload, 'model') or { '' } == 'test-model'
		assert praxo.get_string(payload, 'system') or { '' } == 'sys'
		assert praxo.get_int(payload, 'max_tokens', 0) == 1024
		messages := praxo.get_array(payload, 'messages')
		assert messages.len == 3
		assistant := praxo.as_object(messages[1])
		assert praxo.get_string(assistant, 'role') or { '' } == 'assistant'
		assistant_content := praxo.as_array(praxo.get(assistant, 'content') or { json2.null })
		assert praxo.get_string(praxo.as_object(assistant_content[0]), 'type') or { '' } == 'tool_use'
		tool_message := praxo.as_object(messages[2])
		assert praxo.get_string(tool_message, 'role') or { '' } == 'user'
		result_content := praxo.as_array(praxo.get(tool_message, 'content') or { json2.null })
		assert praxo.get_string(praxo.as_object(result_content[0]), 'tool_use_id') or { '' } == 'call-1'
		tools := praxo.get_array(payload, 'tools')
		assert tools.len == 1
		assert praxo.get_string(praxo.as_object(tools[0]), 'name') or { '' } == 'echo'
		data := praxo.parse_json('{"content":[{"type":"text","text":"hello"},{"type":"tool_use","id":"tool-1","name":"echo","input":{"text":"hi"}}],"usage":{"input_tokens":5,"output_tokens":6}}') or { panic(err) }
		return praxo.as_object(data)
	}
	adapter := praxo.anthropic_compatible_with_options('https://api.anthropic.com/', 'test-model', praxo.AnthropicOptions{
		api_key: 'secret'
		transport: transport
	})
	request := praxo.Request{
		messages: [
			praxo.message(praxo.role_system, 'sys'),
			praxo.message(praxo.role_user, 'hi'),
			praxo.message_assistant('', [
				praxo.tool_call('call-1', 'echo', {'text': json2.Any('hi')}),
			]),
			praxo.message_tool('{"ok":true}', 'call-1'),
		]
		tools: [praxo.tool_spec('echo', 'Echo')]
		tool_choice: 'auto'
	}
	result := adapter.generate(request) or { panic(err) }
	assert result.message.content == 'hello'
	assert result.message.tool_calls.len == 1
	assert result.message.tool_calls[0].id == 'tool-1'
	assert result.message.tool_calls[0].name == 'echo'
	assert result.usage.input_tokens == 5
	assert result.usage.output_tokens == 6

	mut model := praxo.anthropic_compatible_model(adapter)
	wrapped := model.generate(request) or { panic(err) }
	assert wrapped.message.content == 'hello'

	missing := praxo.anthropic_compatible('https://api.anthropic.com', 'test-model')
	mut missing_code := ''
	missing.generate(request) or {
		missing_code = praxo.error_code(err)
		praxo.Response{}
	}
	assert missing_code == 'MODEL_CONFIG'
}

fn test_gemini_compatible() {
	transport := fn (_base_url string, path string, payload map[string]json2.Any, headers map[string]string) !map[string]json2.Any {
		assert path == '/v1beta/models/test-model:generateContent'
		assert (headers['x-goog-api-key'] or { '' }) == 'secret'
		contents := praxo.get_array(payload, 'contents')
		assert contents.len == 3
		assistant := praxo.as_object(contents[1])
		assert praxo.get_string(assistant, 'role') or { '' } == 'model'
		parts := praxo.get_array(assistant, 'parts')
		assert praxo.get_string(praxo.get_object(parts[0], 'functionCall'), 'name') or { '' } == 'echo'
		tool_message := praxo.as_object(contents[2])
		assert praxo.get_string(tool_message, 'role') or { '' } == 'user'
		tool_parts := praxo.get_array(tool_message, 'parts')
		assert praxo.get_string(praxo.get_object(tool_parts[0], 'functionResponse'), 'name') or { '' } == 'echo'
		system := praxo.get_object(payload, 'system_instruction')
		assert praxo.get_array(system, 'parts').len == 1
		tools := praxo.get_array(payload, 'tools')
		assert tools.len == 1
		declarations := praxo.get_array(praxo.as_object(tools[0]), 'functionDeclarations')
		assert declarations.len == 1
		data := praxo.parse_json('{"candidates":[{"content":{"parts":[{"text":"hello"},{"functionCall":{"name":"echo","args":{"text":"hi"}}}]}}],"usageMetadata":{"promptTokenCount":5,"candidatesTokenCount":6}}') or { panic(err) }
		return praxo.as_object(data)
	}
	adapter := praxo.gemini_compatible_with_options('https://generativelanguage.googleapis.com/', 'test-model', praxo.GeminiOptions{
		api_key: 'secret'
		transport: transport
	})
	request := praxo.Request{
		messages: [
			praxo.message(praxo.role_system, 'sys'),
			praxo.message(praxo.role_user, 'hi'),
			praxo.message_assistant('', [
				praxo.tool_call('call-1', 'echo', {'text': json2.Any('hi')}),
			]),
			praxo.message_tool('{"ok":true}', 'call-1'),
		]
		tools: [praxo.tool_spec('echo', 'Echo')]
		tool_choice: 'auto'
	}
	result := adapter.generate(request) or { panic(err) }
	assert result.message.content == 'hello'
	assert result.message.tool_calls.len == 1
	assert result.message.tool_calls[0].id == 'call-1'
	assert result.message.tool_calls[0].name == 'echo'
	assert result.usage.input_tokens == 5
	assert result.usage.output_tokens == 6

	mut model := praxo.gemini_compatible_model(adapter)
	wrapped := model.generate(request) or { panic(err) }
	assert wrapped.message.content == 'hello'

	stream_events := [
		'data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}',
		'data: {"candidates":[{"content":{"parts":[{"text":"llo"},{"functionCall":{"name":"echo","args":{"text":"hi"}}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":4,"candidatesTokenCount":2}}',
	]
	stream_text := stream_events.join('\n\n')
	stream_transport := fn [stream_text] (_base_url string, _api_key string, path string, _payload map[string]json2.Any) !string {
		assert path.contains(':streamGenerateContent')
		assert path.contains('alt=sse')
		return stream_text
	}
	stream_adapter := praxo.gemini_compatible_with_options('https://generativelanguage.googleapis.com', 'test-model', praxo.GeminiOptions{
		api_key: 'secret'
		stream_transport: stream_transport
	})
	deltas := chan string{cap: 8}
	stream_result := stream_adapter.generate_stream(request, fn [deltas] (delta string) {
		deltas <- delta
	}) or { panic(err) }
	assert <-deltas == 'he'
	assert <-deltas == 'llo'
	assert stream_result.message.content == 'hello'
	assert stream_result.message.tool_calls[0].name == 'echo'
	assert praxo.get_string(stream_result.message.tool_calls[0].arguments, 'text') or { '' } == 'hi'
	assert stream_result.usage.input_tokens == 4
	assert stream_result.usage.output_tokens == 2

	incomplete_events := [
		'data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}',
		'data: {"candidates":[{"content":{"parts":[{"text":"llo"}]}}],"usageMetadata":{"promptTokenCount":4,"candidatesTokenCount":2}}',
	]
	incomplete_text := incomplete_events.join('\n\n')
	incomplete_transport := fn [incomplete_text] (_base_url string, _api_key string, path string, _payload map[string]json2.Any) !string {
		return incomplete_text
	}
	incomplete_adapter := praxo.gemini_compatible_with_options('https://generativelanguage.googleapis.com', 'test-model', praxo.GeminiOptions{
		api_key: 'secret'
		stream_transport: incomplete_transport
	})
	mut incomplete_code := ''
	incomplete_adapter.generate_stream(request, fn (delta string) {}) or {
		incomplete_code = praxo.error_code(err)
		praxo.Response{}
	}
	assert incomplete_code == 'MODEL_STREAM'

	missing := praxo.gemini_compatible('https://generativelanguage.googleapis.com', 'test-model')
	mut missing_code := ''
	missing.generate(request) or {
		missing_code = praxo.error_code(err)
		praxo.Response{}
	}
	assert missing_code == 'MODEL_CONFIG'
}

fn test_harmovela() {
	transport := fn (_base_url string, path string, body string, headers map[string]string) !praxo.HarmovelaResponse {
		assert path == '/events'
		assert headers['content-type'] == 'application/json'
		envelope := praxo.parse_json(body) or { panic(err) }
		assert praxo.get_string(envelope, 'spec_version') or { '' } == '0.2'
		assert praxo.get_string(envelope, 'id') or { '' } == 'run-123-1700000000123456789'
		assert praxo.get_string(envelope, 'type') or { '' } == 'tool.call'
		assert praxo.get_string(envelope, 'source') or { '' } == 'praxo-core'
		assert praxo.get_string(envelope, 'created_at') or { '' } == '2023-11-14T22:13:20.123456789Z'
		payload := praxo.get_object(envelope, 'payload')
		assert praxo.get_string(payload, 'name') or { '' } == 'echo'
		assert praxo.get_string(payload, 'session_id') or { '' } == 's1'
		assert praxo.get_string(payload, 'run_id') or { '' } == 'run-123'
		return praxo.HarmovelaResponse{status: 204}
	}
	sink := praxo.new_harmovela_sink('http://127.0.0.1:8790/aep/api/', praxo.HarmovelaOptions{
		transport: transport
		clock: fn () i64 { return 1700000000123456789 }
	})
	event := praxo.Event{
		kind: 'tool.call'
		session_id: 's1'
		run_id: 'run-123'
		data: json2.Any({'name': json2.Any('echo')})
	}
	sink.emit(event) or { panic(err) }

	noop := fn (_base_url string, _path string, _body string, _headers map[string]string) !praxo.HarmovelaResponse {
		return praxo.HarmovelaResponse{status: 200}
	}
	mut wrapped := praxo.harmovela_sink('http://127.0.0.1:8790/aep/api', praxo.HarmovelaOptions{
		transport: noop
		clock: fn () i64 { return 1700000000000000000 }
	})
	wrapped.emit(praxo.Event{kind: 'run.started', session_id: 's1'})
	assert wrapped.last_error == ''

	failing := fn (_base_url string, _path string, _body string, _headers map[string]string) !praxo.HarmovelaResponse {
		return praxo.HarmovelaResponse{status: 500, body: 'boom'}
	}
	fail_sink := praxo.new_harmovela_sink('http://127.0.0.1:8790/aep/api', praxo.HarmovelaOptions{
		transport: failing
	})
	mut failure := ''
	fail_sink.emit(event) or {
		failure = err.msg()
	}
	assert failure.contains('HARMOVELA_HTTP')
	assert failure.contains('500')
	assert failure.contains('boom')

	missing_sink := praxo.new_harmovela_sink('', praxo.HarmovelaOptions{
		transport: noop
	})
	mut missing := ''
	missing_sink.emit(event) or {
		missing = praxo.error_code(err)
	}
	assert missing == 'HARMOVELA_URL'
}

fn test_otel_sink() {
	transport := fn (endpoint string, body string, headers map[string]string) !praxo.OtelResponse {
		assert endpoint == 'https://otel.test/v1/traces'
		assert (headers['content-type'] or { '' }) == 'application/json'
		envelope := praxo.parse_json(body) or { panic(err) }
		resource_spans := praxo.get_array(envelope, 'resourceSpans')
		assert resource_spans.len == 1
		scope_spans := praxo.get_array(praxo.as_object(resource_spans[0]), 'scopeSpans')
		assert scope_spans.len == 1
		spans := praxo.get_array(praxo.as_object(scope_spans[0]), 'spans')
		assert spans.len == 1
		span := praxo.as_object(spans[0])
		assert praxo.get_string(span, 'name') or { '' } == 'praxo.tool.call'
		trace_id := praxo.get_string(span, 'traceId') or { '' }
		span_id := praxo.get_string(span, 'spanId') or { '' }
		assert trace_id.len == 32
		assert span_id.len == 16
		assert praxo.get_string(span, 'startTimeUnixNano') or { '' } == '1794294000000000000'
		attributes := praxo.get_array(span, 'attributes')
		assert attributes.len > 0
		for attribute in attributes {
			key := praxo.get_string(praxo.as_object(attribute), 'key') or { '' }
			assert key != 'praxo.session.id'
			assert key != 'praxo.run.id'
		}
		return praxo.OtelResponse{status: 200}
	}
	sink := praxo.new_otel_sink('https://otel.test/v1/traces', praxo.OtelOptions{
		allowed_data_keys: ['name']
		transport: transport
		clock: fn () i64 { return 1794294000000000000 }
	})
	event := praxo.Event{
		kind: 'tool.call'
		session_id: 's1'
		run_id: 'run-123'
		data: json2.Any({'name': json2.Any('echo'), 'secret': json2.Any('hidden')})
	}
	sink.emit(event) or { panic(err) }
	sink.emit(event) or { panic(err) }

	correlated_transport := fn (endpoint string, body string, headers map[string]string) !praxo.OtelResponse {
		assert endpoint == 'https://otel.test/v1/traces'
		envelope := praxo.parse_json(body) or { panic(err) }
		resource_spans := praxo.get_array(envelope, 'resourceSpans')
		scope_spans := praxo.get_array(praxo.as_object(resource_spans[0]), 'scopeSpans')
		spans := praxo.get_array(praxo.as_object(scope_spans[0]), 'spans')
		span := praxo.as_object(spans[0])
		mut saw_session := false
		mut saw_run := false
		for attribute in praxo.get_array(span, 'attributes') {
			key := praxo.get_string(praxo.as_object(attribute), 'key') or { '' }
			if key == 'praxo.session.id' {
				saw_session = true
			}
			if key == 'praxo.run.id' {
				saw_run = true
			}
		}
		assert saw_session
		assert saw_run
		return praxo.OtelResponse{status: 200}
	}
	correlated_sink := praxo.new_otel_sink('https://otel.test/v1/traces', praxo.OtelOptions{
		include_correlation_ids: true
		transport: correlated_transport
		clock: fn () i64 { return 1794294000000000000 }
	})
	correlated_sink.emit(event) or { panic(err) }

	missing := praxo.new_otel_sink('', praxo.OtelOptions{ transport: transport })
	mut missing_code := ''
	missing.emit(event) or {
		missing_code = praxo.error_code(err)
	}
	assert missing_code == 'OTEL_URL'

	failing := fn (_endpoint string, _body string, _headers map[string]string) !praxo.OtelResponse {
		return praxo.OtelResponse{status: 503, body: 'unavailable'}
	}
	fail_sink := praxo.new_otel_sink('https://otel.test/v1/traces', praxo.OtelOptions{
		transport: failing
	})
	mut failure := ''
	fail_sink.emit(event) or {
		failure = err.msg()
	}
	assert failure.contains('OTEL_HTTP')
	assert failure.contains('503')
	assert failure.contains('unavailable')

	long_body := otel_long_body()
	long_failing := fn [long_body] (_endpoint string, _body string, _headers map[string]string) !praxo.OtelResponse {
		return praxo.OtelResponse{status: 500, body: long_body}
	}
	long_sink := praxo.new_otel_sink('https://otel.test/v1/traces', praxo.OtelOptions{
		transport: long_failing
	})
	mut long_failure := ''
	long_sink.emit(event) or {
		long_failure = err.msg()
	}
	assert long_failure.contains('OTEL_HTTP')
	assert long_failure.len < 600

	mut wrapped := praxo.otel_sink('https://otel.test/v1/traces', praxo.OtelOptions{
		transport: transport
		clock: fn () i64 { return 1794294000000000000 }
	})
	wrapped.emit(event)
	assert wrapped.last_error == ''

	otel_metric_body = ''
	otel_metric_calls = 0
	metric_transport := fn (endpoint string, body string, headers map[string]string) !praxo.OtelResponse {
		assert endpoint == 'https://otel.test/v1/metrics'
		assert (headers['content-type'] or { '' }) == 'application/json'
		otel_metric_body = body
		otel_metric_calls++
		return praxo.OtelResponse{status: 200}
	}
	metrics := praxo.new_otel_metrics('https://otel.test/v1/metrics', praxo.OtelOptions{
		service_name: 'praxo-test'
		transport: metric_transport
		clock: fn () i64 { return 1794294000000000000 }
	})
	metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or { panic(err) }
	assert otel_metric_calls == 1
	metric_payload := praxo.parse_json(otel_metric_body) or { panic(err) }
	resource_metrics := praxo.get_array(metric_payload, 'resourceMetrics')
	assert resource_metrics.len == 1
	resource_metric := praxo.as_object(resource_metrics[0])
	resource_value := praxo.as_object(resource_metric['resource'] or { json2.Any('') })
	resource_attributes := praxo.get_array(resource_value, 'attributes')
	assert resource_attributes.len == 1
	service_attribute := praxo.as_object(resource_attributes[0])
	assert praxo.get_string(service_attribute, 'key') or { '' } == 'service.name'
	service_value := praxo.as_object(service_attribute['value'] or { json2.Any('') })
	assert praxo.get_string(service_value, 'stringValue') or { '' } == 'praxo-test'
	scope_metrics := praxo.get_array(resource_metric, 'scopeMetrics')
	metric := praxo.as_object(praxo.get_array(praxo.as_object(scope_metrics[0]), 'metrics')[0])
	assert praxo.get_string(metric, 'name') or { '' } == 'praxo.execution.failures'
	assert praxo.get_string(metric, 'unit') or { '' } == '{failure}'
	sum := praxo.as_object(metric['sum'] or { json2.Any('') })
	assert praxo.get_int(sum, 'aggregationTemporality', 0) == 2
	assert praxo.get_bool(sum, 'isMonotonic', false)
	point := praxo.as_object(praxo.get_array(sum, 'dataPoints')[0])
	assert praxo.get_string(point, 'asInt') or { '' } == '1'
	assert praxo.get_string(point, 'startTimeUnixNano') or { '' } == '1794294000000000000'
	assert praxo.get_string(point, 'timeUnixNano') or { '' } == '1794294000000000000'
	metric_attributes := praxo.get_array(point, 'attributes')
	assert metric_attributes.len == 3
	mut seen_labels := map[string]string{}
	for item in metric_attributes {
		attribute := praxo.as_object(item)
		key := praxo.get_string(attribute, 'key') or { '' }
		value := praxo.as_object(attribute['value'] or { json2.Any('') })
		seen_labels[key] = praxo.get_string(value, 'stringValue') or { '' }
	}
	assert seen_labels['code'] == 'AGENT_MAX_STEPS'
	assert seen_labels['category'] == 'resource'
	assert seen_labels['operation'] == 'run.execute'

	otel_metric_calls = 0
	reject_metrics := praxo.new_otel_metrics('https://otel.test/v1/metrics', praxo.OtelOptions{
		transport: metric_transport
	})
	mut rejected_extra := false
	reject_metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
		'run_id': 'run-123'
	}) or {
		rejected_extra = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	assert rejected_extra
	mut rejected_raw := false
	reject_metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'message': 'raw secret'
	}) or {
		rejected_raw = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	assert rejected_raw
	mut rejected_empty := false
	reject_metrics.record_failure({
		'code': ''
		'category': 'resource'
		'operation': 'run.execute'
	}) or {
		rejected_empty = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	assert rejected_empty
	assert otel_metric_calls == 0

	failing_metrics := praxo.new_otel_metrics('https://otel.test/v1/metrics', praxo.OtelOptions{
		transport: fn (_endpoint string, _body string, _headers map[string]string) !praxo.OtelResponse {
			return praxo.OtelResponse{status: 503, body: otel_long_body()}
		}
	})
	mut metric_http_code := ''
	mut metric_http_message := ''
	failing_metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or {
		metric_http_code = praxo.error_code(err)
		metric_http_message = err.msg()
	}
	assert metric_http_code == 'OTEL_HTTP'
	assert metric_http_message.contains('503')
	assert metric_http_message.len < 600

	missing_metrics := praxo.new_otel_metrics('', praxo.OtelOptions{ transport: metric_transport })
	mut metric_url_code := ''
	missing_metrics.record_failure({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or {
		metric_url_code = praxo.error_code(err)
	}
	assert metric_url_code == 'OTEL_URL'
}

fn test_retriever() {
	retriever := praxo.func_retriever(fn (query string, limit int) ![]praxo.Document {
		return [praxo.document('doc-1', '${query}:${limit}')]
	})
	documents := praxo.retrieve_documents(retriever.retrieve, 'hello', 3) or { panic(err) }
	assert documents.len == 1
	assert documents[0].id == 'doc-1'
	assert documents[0].content == 'hello:3'
	second := retriever.retrieve_documents('hello', 2) or { panic(err) }
	assert second[0].content == 'hello:2'
	mut code := ''
	praxo.retrieve_documents(retriever.retrieve, 'hello', -1) or {
		code = praxo.error_code(err)
		[]praxo.Document{}
	}
	assert code == 'RETRIEVER_INVALID'
}

fn test_delegation() {
	runner := fn (request praxo.SubagentRequest) !praxo.SubagentResult {
		return praxo.subagent_result('task-1', request.agent_id, 'done')
	}
	mut manager := praxo.subagent_manager(runner)
	manager.clock = fn () i64 { return 1700000000123456789 }
	task := manager.run(praxo.subagent_request_mode('parent', 'child', 'look up', 'fork')) or {
		panic(err)
	}
	assert task.status == 'completed'
	assert task.mode == 'fork'
	assert task.output == 'done'
	assert task.error == ''
	assert task.created_at == '2023-11-14T22:13:20.123456789Z'
	direct := praxo.subagent_run(runner, praxo.subagent_request('parent', 'child', 'look up')) or {
		panic(err)
	}
	assert direct.status == 'completed'

	failing := fn (_request praxo.SubagentRequest) !praxo.SubagentResult {
		return praxo.praxo_error('BOOM', 'boom')
	}
	failing_manager := praxo.subagent_manager(failing)
	failed := failing_manager.run(praxo.subagent_request('parent', 'child', 'look up')) or {
		panic(err)
	}
	assert failed.status == 'failed'
	assert failed.error == 'BOOM'

	generic := fn (_request praxo.SubagentRequest) !praxo.SubagentResult {
		return error('bad')
	}
	generic_manager := praxo.subagent_manager(generic)
	generic_task := generic_manager.run(praxo.subagent_request('parent', 'child', 'look up')) or {
		panic(err)
	}
	assert generic_task.status == 'failed'
	assert generic_task.error == 'SUBAGENT_ERROR'

	mut code := ''
	manager.run(praxo.SubagentRequest{ parent_session_id: '', agent_id: 'child' }) or {
		code = praxo.error_code(err)
		praxo.SubagentTask{}
	}
	assert code == 'SUBAGENT_INVALID'
	code = ''
	manager.run(praxo.SubagentRequest{ parent_session_id: 'parent', agent_id: '' }) or {
		code = praxo.error_code(err)
		praxo.SubagentTask{}
	}
	assert code == 'SUBAGENT_INVALID'
	code = ''
	missing_manager := &praxo.SubagentManager{}
	missing_manager.run(praxo.subagent_request('parent', 'child', 'look up')) or {
		code = praxo.error_code(err)
		praxo.SubagentTask{}
	}
	assert code == 'SUBAGENT_INVALID'
}

fn test_mcp() {
	transport := fn (method string, params map[string]json2.Any) !map[string]json2.Any {
		match method {
			'initialize' {
				mut result := map[string]json2.Any{}
				result['protocolVersion'] = json2.Any('2024-11-05')
				return result
			}
			'tools/list' {
				mut schema := map[string]json2.Any{}
				schema['type'] = json2.Any('object')
				mut tool := map[string]json2.Any{}
				tool['name'] = json2.Any('echo')
				tool['description'] = json2.Any('Echo input')
				tool['inputSchema'] = json2.Any(schema)
				mut tools := map[string]json2.Any{}
				tools['tools'] = json2.Any([tool])
				return tools
			}
			'tools/call' {
				mut text := map[string]json2.Any{}
				text['type'] = json2.Any('text')
				text['text'] = json2.Any('ok')
				mut result := map[string]json2.Any{}
				result['content'] = json2.Any([text])
				return result
			}
			else {
				return map[string]json2.Any{}
			}
		}
	}
	mut client := praxo.mcp_client(praxo.McpOptions{ transport: transport }) or { panic(err) }
	tools := client.list_tools() or { panic(err) }
	assert tools.len == 1
	assert (praxo.as_string(tools[0]['name'] or { json2.Any('') }) or { '' }) == 'echo'
	value := client.call_tool('echo', map[string]json2.Any{}) or { panic(err) }
	assert (praxo.as_string(value) or { '' }) == 'ok'
	client.close()
}

fn test_plugin_process() {
	python := os.find_abs_path_of_executable('python3') or {
		os.find_abs_path_of_executable('python') or { 'python' }
	}
	mut fixture := 'language/v/tests/fixtures/process_plugin.py'
	if !os.exists(fixture) {
		fixture = 'tests/fixtures/process_plugin.py'
	}
	mut host := praxo.start_plugin_process(praxo.PluginProcessConfig{
		plugin_id: 'com.example.echo'
		path: python
		args: [fixture]
		invoke_timeout: 2 * time.second
		grace_period: 2 * time.second
	}) or { panic(err) }
	path_value := host.invoke('tool.provider', 'env', 'PATH'.bytes()) or { panic(err) }
	assert path_value.len == 0
	token_value := host.invoke('tool.provider', 'env', 'PRAXOVELA_PLUGIN_TOKEN'.bytes()) or { panic(err) }
	assert token_value.len > 0
	host.stop()
	mut explicit_host := praxo.start_plugin_process(praxo.PluginProcessConfig{
		plugin_id: 'com.example.echo'
		path: python
		args: [fixture]
		env: { 'PRAXO_TEST_ENV': 'replaced' }
		invoke_timeout: 2 * time.second
		grace_period: 2 * time.second
	}) or { panic(err) }
	value := explicit_host.invoke('tool.provider', 'env', 'PRAXO_TEST_ENV'.bytes()) or { panic(err) }
	assert value == 'replaced'.bytes()
	parent := explicit_host.invoke('tool.provider', 'env', 'PATH'.bytes()) or { panic(err) }
	assert parent.len == 0
	explicit_host.stop()
	mut slow_host := praxo.start_plugin_process(praxo.PluginProcessConfig{
		plugin_id: 'com.example.echo'
		path: python
		args: [fixture]
		invoke_timeout: 200 * time.millisecond
		grace_period: 200 * time.millisecond
	}) or { panic(err) }
	mut timed_out := false
	_ := slow_host.invoke('tool.provider', 'block', []) or {
		timed_out = err.msg().contains('TIMEOUT')
		[]u8{}
	}
	assert timed_out
	assert !slow_host.active
	slow_host.stop()
}

fn allow_all_policy(_kind string) bool {
	return true
}

fn test_agent_safe_defaults() {
	model := praxo.static_model('ok')

	mut options := praxo.agent_options(model)
	options.require_policy = true
	mut code := ''
	praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'hello') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_INVALID_OPTIONS'

	options = praxo.agent_options(model)
	options.require_policy = true
	options.policy = allow_all_policy
	policy_result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'hello') or { panic(err) }
	assert policy_result.output == 'ok'

	options = praxo.agent_options(model)
	options.require_tool_scope = true
	code = ''
	praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'hello') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_INVALID_OPTIONS'

	options = praxo.agent_options(model)
	options.require_tool_scope = true
	options.allowed_tools = ['echo']
	scope_result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'hello') or { panic(err) }
	assert scope_result.output == 'ok'

	defaults := praxo.agent_options(model)
	assert !defaults.require_policy
	assert !defaults.require_tool_scope
	assert defaults.allowed_tools.len == 0
	default_result := praxo.run_agent(defaults, praxo.session('s1', []praxo.Message{}), 'hello') or { panic(err) }
	assert default_result.output == 'ok'
}

fn hitl_model(request praxo.Request) !praxo.Response {
	last := request.messages[request.messages.len - 1]
	if last.role == praxo.role_tool {
		return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	}
	return praxo.response(praxo.message_assistant('', [
		praxo.tool_call('write-note-1', 'write_note', {
			'text': json2.Any('hello')
			'visibility': json2.Any('public')
		}),
	]), praxo.usage(0, 0))
}

fn hitl_policy(action praxo.Action) praxo.Decision {
	if action.kind == 'model.generate' {
		return praxo.decision(true, '')
	}
	if action.kind == 'tool.invoke' {
		visibility := praxo.as_string(action.arguments['visibility'] or { json2.null }) or { '' }
		return praxo.decision(action.tool_name == 'write_note' && visibility == 'public',
			'only public notes are permitted')
	}
	return praxo.decision(false, 'unsupported action')
}

fn hitl_run(decision praxo.InterruptDecision, with_handler bool) (string, int, string, []string) {
	mut tool := praxo.func_tool('write_note', 'Write a short note with the requested visibility.')
	tool.invoke = fn (_arguments map[string]json2.Any) json2.Any {
		return json2.Any('written')
	}
	mut options := praxo.agent_options(praxo.callback_model(hitl_model))
	options.tools = [tool]
	options.allowed_tools = ['write_note']
	options.max_steps = 3
	options.policy_action = hitl_policy
	options.interrupt_on = ['write_note']
	if with_handler {
		options.on_interrupt_decision = fn [decision] (_interrupt praxo.Interrupt) praxo.InterruptDecision {
			return decision
		}
	}
	sink := &praxo.Sink{}
	options.events = sink
	mut failure := ''
	result := praxo.run_agent(options, praxo.session('hitl', []praxo.Message{}), 'Write a note.') or {
		failure = praxo.error_code(err)
		praxo.RunResult{}
	}
	return result.output, tool.calls, failure, sink.kinds
}

fn test_agent_hitl_approve() {
	output, calls, failure, kinds := hitl_run(praxo.InterruptDecision{
		action: praxo.interrupt_approve
	}, true)
	assert failure == ''
	assert output == 'done'
	assert calls == 1
	assert kinds == ['run.started', 'tool.interrupt', 'tool.call', 'run.completed']
}

fn test_agent_hitl_edit_reauth_denied() {
	output, calls, failure, kinds := hitl_run(praxo.InterruptDecision{
		action: praxo.interrupt_edit
		arguments: {
			'text': json2.Any('hello')
			'visibility': json2.Any('private')
		}
	}, true)
	assert failure == 'AGENT_POLICY_DENIED'
	assert output == ''
	assert calls == 0
	assert kinds == ['run.started', 'tool.interrupt', 'run.failed']
}

fn test_agent_hitl_reject() {
	output, calls, failure, kinds := hitl_run(praxo.InterruptDecision{
		action: praxo.interrupt_reject
		reason: 'not allowed'
	}, true)
	assert failure == 'AGENT_APPROVAL_DENIED'
	assert output == ''
	assert calls == 0
	assert kinds == ['run.started', 'tool.interrupt', 'run.failed']
}

fn test_agent_hitl_respond() {
	output, calls, failure, kinds := hitl_run(praxo.InterruptDecision{
		action: praxo.interrupt_respond
		response: 'skipped'
	}, true)
	assert failure == ''
	assert output == 'done'
	assert calls == 0
	assert kinds == ['run.started', 'tool.interrupt', 'run.completed']
}

fn test_agent_hitl_unhandled() {
	output, calls, failure, kinds := hitl_run(praxo.InterruptDecision{}, false)
	assert failure == 'AGENT_INTERRUPT_UNHANDLED'
	assert output == ''
	assert calls == 0
	assert kinds == ['run.started', 'run.failed']
}

fn test_agent_hitl_invalid() {
	_, invalid_calls, invalid_failure, invalid_kinds := hitl_run(praxo.InterruptDecision{
		action: 'bogus'
	}, true)
	assert invalid_failure == 'AGENT_INTERRUPT_DECISION_INVALID'
	assert invalid_calls == 0
	assert invalid_kinds == ['run.started', 'tool.interrupt', 'run.failed']
	_, edit_calls, edit_failure, edit_kinds := hitl_run(praxo.InterruptDecision{
		action: praxo.interrupt_edit
	}, true)
	assert edit_failure == 'AGENT_INTERRUPT_DECISION_INVALID'
	assert edit_calls == 0
	assert edit_kinds == ['run.started', 'tool.interrupt', 'run.failed']
}

fn candidate_error_code(err IError) string {
	return praxo.error_code(err)
}

fn candidate_classified(err IError) candidate.CandidateError {
	return candidate.candidate_classify(err, 'run.execute')
}

fn candidate_error_operation(err IError) string {
	return candidate_classified(err).operation
}

fn candidate_tool_model(request praxo.Request) !praxo.Response {
	if request.messages.len == 1 {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'echo', {}),
		]), praxo.usage(0, 0))
	}
	return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0))
}

fn candidate_empty_scope_model(request praxo.Request) !praxo.Response {
	assert request.tools.len == 0
	return praxo.response(praxo.message_assistant('', [
		praxo.tool_call('c1', 'echo', {}),
	]), praxo.usage(0, 0))
}

fn candidate_echo_only_model(request praxo.Request) !praxo.Response {
	assert request.tools.len == 1
	assert request.tools[0].name == 'echo'
	return praxo.response(praxo.message_assistant('', [
		praxo.tool_call('c1', 'late', {}),
	]), praxo.usage(0, 0))
}

fn candidate_late_tool_model(request praxo.Request) !praxo.Response {
	if request.messages.len == 1 {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'late', {}),
		]), praxo.usage(0, 0))
	}
	return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0))
}

fn candidate_binding_model(request praxo.Request) !praxo.Response {
	tool_spec_seen = request.tools.clone()
	if request.messages.len == 1 {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('c1', 'echo', {}),
		]), praxo.usage(0, 0))
	}
	return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0))
}

fn candidate_secret_model(_request praxo.Request) !praxo.Response {
	return praxo.praxo_error('MODEL_ERROR', 'secret')
}

fn candidate_secret_stream(_request praxo.Request, _on_delta praxo.DeltaHandler) !praxo.Response {
	return praxo.praxo_error('MODEL_ERROR', 'secret stream')
}

fn deny_all_policy(_kind string) bool {
	return false
}

fn test_candidate_governance() {
	base := praxo.agent_options(praxo.static_model('ok'))

	requires_policy := candidate.assemble_candidate(base, candidate.candidate_controls(none,
		false, false)) or { panic(err) }
	mut code := ''
	requires_policy.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_REQUIRED'

	policy_opt_out := candidate.assemble_candidate(base, candidate.candidate_controls(none,
		true, false)) or { panic(err) }
	code = ''
	policy_opt_out.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_SCOPE_REQUIRED'

	mut forced_policy := praxo.agent_options(praxo.static_model('ok'))
	forced_policy.require_policy = true
	forced := candidate.assemble_candidate(forced_policy, candidate.candidate_controls([]string{},
		true, false)) or { panic(err) }
	code = ''
	forced.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_REQUIRED'

	mut required_scope := praxo.agent_options(praxo.static_model('ok'))
	required_scope.policy = allow_all_policy
	required_scope.require_tool_scope = true
	required_empty := candidate.assemble_candidate(required_scope, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	required_result := required_empty.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		panic(err)
	}
	assert required_result.output == 'ok'

	mut governed := praxo.agent_options(praxo.static_model('ok'))
	governed.policy = allow_all_policy
	empty_scope := candidate.assemble_candidate(governed, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	empty_result := empty_scope.run(praxo.session('s1', []praxo.Message{}), 'go') or { panic(err) }
	assert empty_result.output == 'ok'

	tool := praxo.func_tool('echo', 'Echo')
	mut zero := praxo.agent_options(praxo.callback_model(candidate_empty_scope_model))
	zero.tools = [tool]
	zero.policy = allow_all_policy
	zero_scope := candidate.assemble_candidate(zero, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	code = ''
	zero_scope.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_NOT_ALLOWED'
	assert tool.calls == 0
}

fn test_candidate_snapshot() {
	early := praxo.func_tool('echo', 'Echo')
	late := praxo.func_tool('late', 'Late')

	mut opts := praxo.agent_options(praxo.callback_model(candidate_echo_only_model))
	opts.tools = [early]
	opts.policy = allow_all_policy
	snapshot := candidate.assemble_candidate(opts, candidate.candidate_controls(none,
		false, true)) or { panic(err) }
	opts.tools = [early, late]
	mut code := ''
	snapshot.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_NOT_ALLOWED'
	assert early.calls == 0
	assert late.calls == 0

	mut empty_opts := praxo.agent_options(praxo.callback_model(candidate_late_tool_model))
	empty_opts.policy = allow_all_policy
	empty_snapshot := candidate.assemble_candidate(empty_opts, candidate.candidate_controls(none,
		false, true)) or { panic(err) }
	empty_opts.tools = [late]
	code = ''
	empty_snapshot.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_NOT_ALLOWED'
	assert late.calls == 0

	mut refreshed := praxo.agent_options(praxo.callback_model(candidate_late_tool_model))
	refreshed.tools = [early, late]
	refreshed.policy = allow_all_policy
	fresh := candidate.assemble_candidate(refreshed, candidate.candidate_controls(none,
		false, true)) or { panic(err) }
	fresh_result := fresh.run(praxo.session('s1', []praxo.Message{}), 'go') or { panic(err) }
	assert fresh_result.output == 'done'
	assert late.calls == 1

	mut retained_opts := praxo.agent_options(praxo.callback_model(candidate_late_tool_model))
	retained_opts.tools = [early, late]
	retained_opts.allowed_tools = ['echo']
	retained_opts.policy = allow_all_policy
	mut retained := candidate.assemble_candidate(retained_opts, candidate.candidate_controls(none,
		false, true)) or { panic(err) }
	retained.base.allowed_tools = []
	code = ''
	retained.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_NOT_ALLOWED'
	assert late.calls == 1
}

fn test_candidate_tool_binding() {
	for all_tools in [false, true] {
		original := praxo.func_tool('echo', 'Original echo')
		replacement := praxo.func_tool('echo', 'Replacement echo')
		alpha := praxo.func_tool('alpha', 'Alpha')
		mut opts := praxo.agent_options(praxo.callback_model(candidate_binding_model))
		opts.tools = [original, alpha]
		opts.policy = allow_all_policy
		controls := if all_tools {
			candidate.candidate_controls(none, false, true)
		} else {
			candidate.candidate_controls(['echo', 'alpha'], false, false)
		}
		assembled := candidate.assemble_candidate(opts, controls) or { panic(err) }
		opts.tools = [replacement, alpha]
		opts.tools << praxo.func_tool('late', 'Late')
		tool_spec_seen = []praxo.ToolSpec{}
		result := assembled.run(praxo.session('s1', []praxo.Message{}), 'go') or { panic(err) }
		assert result.output == 'done'
		assert tool_spec_seen.len == 2
		assert tool_spec_seen[0].name == 'alpha'
		assert tool_spec_seen[1].name == 'echo'
		assert tool_spec_seen[1].description == 'Original echo'
		assert original.calls == 1
		assert replacement.calls == 0
	}
}

fn test_candidate_entry_copy() {
	original := praxo.static_model('original')
	mut opts := praxo.agent_options(original)
	opts.policy = allow_all_policy
	mut assembled := candidate.assemble_candidate(opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	opts.model = praxo.failing_model()
	first := assembled.run(praxo.session('s1', []praxo.Message{}), 'go') or { panic(err) }
	assert first.output == 'original'
	assembled.base.policy = none
	mut code := ''
	assembled.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_REQUIRED'

	mut source := praxo.agent_options(praxo.static_model('kept'))
	source.policy = allow_all_policy
	retained := candidate.assemble_candidate(source, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	source.policy = none
	source.model = praxo.failing_model()
	retained_result := retained.run(praxo.session('s1', []praxo.Message{}), 'go') or { panic(err) }
	assert retained_result.output == 'kept'
}

fn test_candidate_opt_outs() {
	base := praxo.agent_options(praxo.static_model('ok'))
	all_only := candidate.assemble_candidate(base, candidate.candidate_controls(none,
		false, true)) or { panic(err) }
	mut code := ''
	all_only.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_REQUIRED'

	mut all_required := praxo.agent_options(praxo.static_model('ok'))
	all_required.require_tool_scope = true
	required_all := candidate.assemble_candidate(all_required, candidate.candidate_controls(none,
		true, true)) or { panic(err) }
	code = ''
	required_all.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_SCOPE_REQUIRED'

	tool := praxo.func_tool('echo', 'Echo')
	mut denied := praxo.agent_options(praxo.callback_model(candidate_tool_model))
	denied.tools = [tool]
	denied.policy = deny_all_policy
	combined := candidate.assemble_candidate(denied, candidate.candidate_controls(none,
		true, true)) or { panic(err) }
	code = ''
	combined.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_DENIED'
	assert tool.calls == 0

	mut selected := praxo.agent_options(praxo.callback_model(candidate_tool_model))
	selected.tools = [tool]
	selected.policy = allow_all_policy
	selected.tool_selection = praxo.tool_selection([]string{})
	selected_candidate := candidate.assemble_candidate(selected, candidate.candidate_controls(none,
		true, true)) or { panic(err) }
	code = ''
	selected_candidate.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_TOOL_NOT_SELECTED'
	assert tool.calls == 0

	mut conflicted := false
	candidate.assemble_candidate(base, candidate.candidate_controls(['echo'], true,
		true)) or {
		conflicted = candidate_error_code(err) == 'AGENT_INVALID_OPTIONS'
		candidate.Candidate{}
	}
	assert conflicted

	mut invalid_name := false
	candidate.assemble_candidate(base, candidate.candidate_controls([''], true,
		false)) or {
		invalid_name = candidate_error_code(err) == 'AGENT_INVALID_OPTIONS'
		candidate.Candidate{}
	}
	assert invalid_name
}

fn test_candidate_errors() {
	policy := candidate.candidate_failure('run.validate.policy', none) or { panic(err) }
	assert policy.praxo_code == 'AGENT_POLICY_REQUIRED'
	assert policy.category == 'configuration'
	assert policy.operation == 'run.validate'

	mut unknown_boundary := false
	candidate.candidate_failure('no-such-boundary', none) or {
		unknown_boundary = true
		candidate.CandidateError{}
	}
	assert unknown_boundary

	first := candidate.candidate_classify(praxo.praxo_error('MODEL_ERROR', 'one'),
		'model.generate')
	second := candidate.candidate_classify(praxo.praxo_error('SOMETHING', 'two'),
		'model.generate')
	assert first.praxo_code == 'AGENT_MODEL_FAILED'
	assert second.praxo_code == 'AGENT_MODEL_FAILED'
	assert first.category == second.category
	assert first.operation == second.operation

	first_error := error('${first.praxo_code}|${first.operation}|${first.message}')
	preserved := candidate.candidate_failure('model.generate', first_error) or { panic(err) }
	assert preserved.praxo_code == first.praxo_code
	assert preserved.operation == first.operation

	legacy := candidate.candidate_failure('model.generate', praxo.praxo_error('AGENT_POLICY_DENIED',
		'credential=private')) or { panic(err) }
	assert legacy.praxo_code == 'AGENT_POLICY_DENIED'
	assert legacy.operation == 'policy.authorize'

	spoof := candidate.candidate_failure('model.generate', praxo.praxo_error('AGENT_CANCELLED',
		'fake timeout')) or { panic(err) }
	assert spoof.praxo_code == 'AGENT_MODEL_FAILED'

	assert first.projection().len == 3
	assert !praxo.encode_json(json2.Any(first.projection())).contains('MODEL_ERROR')
	internal := candidate.candidate_project(praxo.praxo_error('REMOTE_UNKNOWN', 'secret'))
	assert (internal['code'] or { json2.Any('') }).str() == 'EXECUTION_INTERNAL'

	unsupported := candidate.candidate_failure('model.unsupported', none) or { panic(err) }
	delivery := candidate.candidate_failure('stream.deliver', none) or { panic(err) }
	assert unsupported.praxo_code == 'MODEL_OPERATION_UNSUPPORTED'
	assert delivery.praxo_code == 'STREAM_DELIVERY_FAILED'
	assert unsupported.operation == 'model.stream'
	assert delivery.operation == 'stream.deliver'
}

fn candidate_allow_policy_result(_action praxo.Action) !praxo.Decision {
	return praxo.decision(true, '')
}

fn candidate_failing_policy_result(_action praxo.Action) !praxo.Decision {
	return error('policy backend unavailable')
}

fn candidate_edited_policy_result(action praxo.Action) !praxo.Decision {
	if action.kind == 'tool.invoke' {
		candidate_policy_result_calls++
		if candidate_policy_result_calls == 2 {
			return error('policy backend unavailable')
		}
	}
	return praxo.decision(true, '')
}

fn candidate_edit_arguments(call praxo.ToolCall) praxo.ToolCallOverride {
	mut arguments := call.arguments.clone()
	arguments['edited'] = json2.Any(true)
	return praxo.ToolCallOverride{
		call: praxo.tool_call(call.id, call.name, arguments)
	}
}

fn test_candidate_policy_result() {
	mut allow_opts := praxo.agent_options(praxo.static_model('ok'))
	allow_opts.policy_result = candidate_allow_policy_result
	allowed := candidate.assemble_candidate(allow_opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	allowed_result := allowed.run(praxo.session('s1', []praxo.Message{}), 'go') or { panic(err) }
	assert allowed_result.output == 'ok'

	mut failing_opts := praxo.agent_options(praxo.static_model('ok'))
	failing_opts.policy_result = candidate_failing_policy_result
	failing := candidate.assemble_candidate(failing_opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	mut code := ''
	failing.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		assert candidate_error_operation(err) == 'policy.authorize'
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_FAILED'

	tool := praxo.func_tool('echo', 'Echo')
	mut edited_opts := praxo.agent_options(praxo.callback_model(candidate_tool_model))
	edited_opts.tools = [tool]
	edited_opts.tool_middleware = [candidate_edit_arguments]
	candidate_policy_result_calls = 0
	edited_opts.policy_result = candidate_edited_policy_result
	edited := candidate.assemble_candidate(edited_opts, candidate.candidate_controls(['echo'],
		false, false)) or { panic(err) }
	code = ''
	edited.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		assert candidate_error_operation(err) == 'policy.authorize'
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_FAILED'
	assert candidate_policy_result_calls == 2
	assert tool.calls == 0
}

fn test_agent_policy_result_failure() {
	mut opts := praxo.agent_options(praxo.static_model('ok'))
	opts.policy_result = candidate_failing_policy_result
	mut code := ''
	praxo.run_agent(opts, praxo.session('s1', []praxo.Message{}), 'go') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'POLICY_ERROR'
}

fn test_candidate_model_boundary() {
	candidate_captured = []praxo.Event{}
	sink := &praxo.Sink{
		handler: candidate_capture_event
	}
	mut opts := praxo.agent_options(praxo.callback_model(candidate_secret_model))
	opts.policy = allow_all_policy
	opts.events = sink
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	mut code := ''
	assembled.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		value := candidate_classified(err)
		assert value.category == 'model'
		assert value.operation == 'model.generate'
		if cause := value.cause {
			assert cause.message.contains('secret')
		} else {
			assert false
		}
		praxo.RunResult{}
	}
	assert code == 'AGENT_MODEL_FAILED'
	assert candidate_captured.len == 2
	assert candidate_captured[1].kind == 'run.failed'
	data := candidate_captured[1].data
	assert (praxo.get_string(data, 'code') or { '' }) == 'AGENT_MODEL_FAILED'
	assert (praxo.get_string(data, 'category') or { '' }) == 'model'
	assert (praxo.get_string(data, 'operation') or { '' }) == 'model.generate'
	assert !praxo.encode_json(data).contains('secret')
}

fn test_candidate_stream_boundaries() {
	mut base := praxo.agent_options(praxo.static_model('ok'))
	base.policy = allow_all_policy
	base.streaming = true
	unsupported := candidate.assemble_candidate(base, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	mut code := ''
	unsupported.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		assert candidate_error_operation(err) == 'model.stream'
		praxo.RunResult{}
	}
	assert code == 'MODEL_OPERATION_UNSUPPORTED'

	stream_model := &praxo.Model{
		mode: 'callback'
		has_stream: true
		callback: candidate_secret_model
		stream_callback: candidate_secret_stream
	}
	mut streaming := praxo.agent_options(stream_model)
	streaming.policy = allow_all_policy
	streaming.streaming = true
	provider := candidate.assemble_candidate(streaming, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	code = ''
	provider.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		assert candidate_error_operation(err) == 'model.stream'
		praxo.RunResult{}
	}
	assert code == 'AGENT_MODEL_FAILED'
}

fn test_candidate_sink_delivery() {
	candidate_seen = []string{}
	sink := &praxo.Sink{
		handler: candidate_failing_event
	}
	mut opts := praxo.agent_options(praxo.static_model('ok'))
	opts.policy = allow_all_policy
	opts.events = sink
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	mut code := ''
	assembled.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		assert candidate_error_operation(err) == 'sink.emit'
		praxo.RunResult{}
	}
	assert code == 'SINK_DELIVERY_FAILED'
	assert candidate_seen == ['run.started', 'run.completed']
}

fn test_candidate_policy_projection() {
	tool := praxo.func_tool('echo', 'Echo')
	candidate_captured = []praxo.Event{}
	sink := &praxo.Sink{
		handler: candidate_capture_event
	}
	mut opts := praxo.agent_options(praxo.callback_model(candidate_tool_model))
	opts.tools = [tool]
	opts.policy = deny_all_policy
	opts.events = sink
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls(none,
		true, true)) or { panic(err) }
	mut code := ''
	assembled.run(praxo.session('s1', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_DENIED'
	assert tool.calls == 0
	assert candidate_captured.len == 2
	assert candidate_captured[1].kind == 'run.failed'
	assert (praxo.get_string(candidate_captured[1].data, 'code') or { '' }) == 'AGENT_POLICY_DENIED'
	assert (praxo.get_string(candidate_captured[1].data, 'category') or { '' }) == 'governance'
	assert (praxo.get_string(candidate_captured[1].data, 'operation') or { '' }) == 'policy.authorize'
}

fn exec01_replace(call praxo.ToolCall) praxo.ToolCallOverride {
	if call.id == 'c1' {
		return praxo.ToolCallOverride{
			call: praxo.tool_call('replacement-id', 'replacement', {
				'text': json2.Any('edited')
			})
		}
	}
	return praxo.ToolCallOverride{call: call}
}

fn exec01_effective_history() {
	execution_messages = []praxo.Message{}
	original := praxo.Message{
		role: praxo.role_assistant
		content: 'tool proposal'
		tool_calls: [
			praxo.tool_call('c1', 'echo', {'text': json2.Any('original')}),
			praxo.tool_call('c2', 'other', {'value': json2.Any('untouched')}),
		]
	}
	execution_proposal = original
	model := praxo.callback_model(fn [original] (request praxo.Request) !praxo.Response {
		if request.messages.len == 1 {
			return praxo.response(original, praxo.usage(0, 0))
		}
		execution_messages = request.messages.clone()
		return praxo.response(praxo.message_assistant('final', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	})
	original_tool := praxo.func_tool('echo', 'Echo')
	replacement_tool := praxo.func_tool('replacement', 'Replacement')
	other_tool := praxo.func_tool('other', 'Other')
	mut opts := praxo.agent_options(model)
	opts.tools = [original_tool, replacement_tool, other_tool]
	opts.policy = allow_all_policy
	opts = candidate.candidate_tool_middleware(opts, [exec01_replace])
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls([
		'echo', 'replacement', 'other'], false, false)) or { panic(err) }
	result := assembled.run(praxo.session('exec01', []praxo.Message{}), 'go') or { panic(err) }
	assert result.output == 'final'
	assert original_tool.calls == 0
	assert replacement_tool.calls == 1
	assert other_tool.calls == 1
	assert execution_messages.len == 4
	assistant := execution_messages[1]
	assert assistant.role == praxo.role_assistant
	assert assistant.tool_calls.len == 2
	assert assistant.tool_calls[0].id == 'replacement-id'
	assert assistant.tool_calls[0].name == 'replacement'
	assert (praxo.as_string(assistant.tool_calls[0].arguments['text'] or { json2.null }) or { '' }) == 'edited'
	assert assistant.tool_calls[1].id == 'c2'
	assert execution_messages[2].role == praxo.role_tool
	assert execution_messages[2].tool_id == 'replacement-id'
	assert execution_messages[3].tool_id == 'c2'
	assert execution_proposal.tool_calls[0].id == 'c1'
	assert execution_proposal.tool_calls[0].name == 'echo'
	assert (praxo.as_string(execution_proposal.tool_calls[0].arguments['text'] or { json2.null }) or { '' }) == 'original'
}

fn exec01_hitl_history() {
	execution_messages = []praxo.Message{}
	original := praxo.Message{
		role: praxo.role_assistant
		content: 'tool proposal'
		tool_calls: [
			praxo.tool_call('c1', 'echo', {'text': json2.Any('original')}),
		]
	}
	execution_proposal = original
	model := praxo.callback_model(fn [original] (request praxo.Request) !praxo.Response {
		if request.messages.len == 1 {
			return praxo.response(original, praxo.usage(0, 0))
		}
		execution_messages = request.messages.clone()
		return praxo.response(praxo.message_assistant('final', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	})
	tool := praxo.func_tool('echo', 'Echo')
	mut opts := praxo.agent_options(model)
	opts.tools = [tool]
	opts.policy = allow_all_policy
	opts.interrupt_on = ['echo']
	opts.on_interrupt_decision = fn (_interrupt praxo.Interrupt) praxo.InterruptDecision {
		return praxo.InterruptDecision{
			action: praxo.interrupt_edit
			arguments: {
				'text': json2.Any('approved')
			}
		}
	}
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls(['echo'], false,
		false)) or { panic(err) }
	result := assembled.run(praxo.session('exec01-hitl', []praxo.Message{}), 'go') or { panic(err) }
	assert result.output == 'final'
	assert tool.calls == 1
	assert execution_messages.len == 3
	assistant := execution_messages[1]
	assert assistant.tool_calls.len == 1
	assert assistant.tool_calls[0].id == 'c1'
	assert assistant.tool_calls[0].name == 'echo'
	assert (praxo.as_string(assistant.tool_calls[0].arguments['text'] or { json2.null }) or { '' }) == 'approved'
	assert execution_messages[2].tool_id == 'c1'
	assert (praxo.as_string(execution_proposal.tool_calls[0].arguments['text'] or { json2.null }) or { '' }) == 'original'
}

fn exec01_hitl_respond_history() {
	execution_messages = []praxo.Message{}
	original := praxo.Message{
		role: praxo.role_assistant
		content: 'tool proposal'
		tool_calls: [
			praxo.tool_call('c1', 'echo', {'text': json2.Any('original')}),
		]
	}
	execution_proposal = original
	model := praxo.callback_model(fn [original] (request praxo.Request) !praxo.Response {
		if request.messages.len == 1 {
			return praxo.response(original, praxo.usage(0, 0))
		}
		execution_messages = request.messages.clone()
		return praxo.response(praxo.message_assistant('final', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	})
	tool := praxo.func_tool('echo', 'Echo')
	mut opts := praxo.agent_options(model)
	opts.tools = [tool]
	opts.policy = allow_all_policy
	opts.interrupt_on = ['echo']
	opts.on_interrupt_decision = fn (_interrupt praxo.Interrupt) praxo.InterruptDecision {
		return praxo.InterruptDecision{
			action: praxo.interrupt_respond
			response: 'synthetic'
		}
	}
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls(['echo'], false,
		false)) or { panic(err) }
	result := assembled.run(praxo.session('exec01-respond', []praxo.Message{}), 'go') or {
		panic(err)
	}
	assert result.output == 'final'
	assert tool.calls == 0
	assert execution_messages.len == 3
	assistant := execution_messages[1]
	assert assistant.tool_calls.len == 1
	assert assistant.tool_calls[0].id == 'c1'
	assert assistant.tool_calls[0].name == 'echo'
	assert (praxo.as_string(assistant.tool_calls[0].arguments['text'] or { json2.null }) or { '' }) == 'original'
	assert execution_messages[2].tool_id == 'c1'
	assert execution_messages[2].content == '"synthetic"'
	assert (praxo.as_string(execution_proposal.tool_calls[0].arguments['text'] or { json2.null }) or { '' }) == 'original'
}

fn exec02_middleware(name string) praxo.ModelMiddleware {
	return fn [name] (next praxo.ModelHandler) praxo.ModelHandler {
		return fn [name, next] (kind string, request praxo.Request) !praxo.Response {
			execution_trace << '${name}:${kind}'
			return next(kind, request)
		}
	}
}

fn exec02_model_middleware_order() {
	model := &praxo.Model{
		mode: 'callback'
		has_stream: true
		callback: fn (_request praxo.Request) !praxo.Response {
			return praxo.response(praxo.message_assistant('non-stream', []praxo.ToolCall{}),
				praxo.usage(0, 0))
		}
		stream_callback: fn (_request praxo.Request, on_delta praxo.DeltaHandler) !praxo.Response {
			on_delta('delta')
			return praxo.response(praxo.message_assistant('streamed', []praxo.ToolCall{}),
				praxo.usage(0, 0))
		}
	}
	mut plain_opts := praxo.agent_options(model)
	plain_opts.policy = allow_all_policy
	plain_opts = candidate.candidate_model_middleware(plain_opts, [exec02_middleware('first'),
		exec02_middleware('second')])
	plain := candidate.assemble_candidate(plain_opts, candidate.candidate_controls([]string{}, false,
		false)) or { panic(err) }
	execution_trace = []
	plain_result := plain.run(praxo.session('exec02', []praxo.Message{}), 'go') or { panic(err) }
	assert plain_result.output == 'non-stream'
	assert execution_trace == ['first:generate', 'second:generate']

	mut stream_opts := praxo.agent_options(model)
	stream_opts.policy = allow_all_policy
	stream_opts.streaming = true
	stream_opts.on_delta = fn (_delta string) {}
	stream_opts = candidate.candidate_model_middleware(stream_opts, [exec02_middleware('first'),
		exec02_middleware('second')])
	streaming := candidate.assemble_candidate(stream_opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	execution_trace = []
	stream_result := streaming.run(praxo.session('exec02', []praxo.Message{}), 'go') or {
		panic(err)
	}
	assert stream_result.output == 'streamed'
	assert execution_trace == ['first:stream', 'second:stream']
}

fn exec03_fail(_arguments map[string]json2.Any) !json2.Any {
	return error('tool failed')
}

fn exec03_ok(_arguments map[string]json2.Any) !json2.Any {
	return json2.Any('ok-result')
}

fn exec03_observe(call praxo.ToolCall, value json2.Any, failure string) {
	execution_observed << '${call.name}|${value.str()}|${failure}'
}

fn exec03_batch_outcome_observation() {
	execution_observed = []
	mut fail_tool := praxo.func_tool('fail', 'Fail')
	fail_tool.invoke_result = exec03_fail
	mut ok_tool := praxo.func_tool('ok', 'Ok')
	ok_tool.invoke_result = exec03_ok
	model := praxo.callback_model(fn (_request praxo.Request) !praxo.Response {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('one', 'fail', {}),
			praxo.tool_call('two', 'ok', {}),
		]), praxo.usage(0, 0))
	})
	mut opts := praxo.agent_options(model)
	opts.tools = [fail_tool, ok_tool]
	opts.policy = allow_all_policy
	opts = candidate.candidate_on_tool_result(opts, exec03_observe)
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls(['fail', 'ok'],
		false, false)) or { panic(err) }
	mut code := ''
	assembled.run(praxo.session('exec03', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'TOOL_INVOCATION_FAILED'
	assert fail_tool.calls == 1
	assert ok_tool.calls == 1
	assert execution_observed.len == 2
	assert execution_observed[0].starts_with('fail|')
	assert execution_observed[0].contains('TOOL_INVOCATION_FAILED')
	assert execution_observed[1].starts_with('ok|')
	assert execution_observed[1].contains('ok-result')
}

fn exec04_capture(event praxo.Event) ! {
	execution_events << event.kind
	execution_projection_trace << 'event:${event.kind}'
}

fn exec04_commit_cancel(event praxo.Event) ! {
	execution_events << event.kind
	if event.kind == 'run.completed' {
		execution_cancelled = true
	}
}

fn exec04_stream(part praxo.StreamPart) ! {
	execution_streams << part
	status := praxo.get_string(part.data, 'status') or { '' }
	if part.kind == 'values' && status == 'cancelled' {
		execution_projection_trace << 'stream:cancelled'
		if execution_stream_fail {
			return error('stream delivery failed')
		}
		return
	}
	execution_projection_trace << 'stream:${part.kind}'
}

fn exec04_cancelled_projections() int {
	mut count := 0
	for part in execution_streams {
		if part.kind != 'values' || part.step != 0 {
			continue
		}
		if (praxo.get_string(part.data, 'status') or { '' }) != 'cancelled' {
			continue
		}
		count++
	}
	return count
}

fn exec04_cancellation_commit_ordering() {
	execution_events = []
	execution_cancelled = false
	execution_streams = []praxo.StreamPart{}
	execution_projection_trace = []string{}
	execution_stream_fail = false
	mut pre_opts := praxo.agent_options(praxo.static_model('done'))
	pre_opts.policy = allow_all_policy
	pre_opts.events = &praxo.Sink{
		handler: exec04_capture
	}
	pre_opts = candidate.candidate_on_stream(pre_opts, exec04_stream)
	pre_opts = candidate.candidate_cancellation(pre_opts, fn () bool {
		return execution_cancelled
	})
	pre_opts = candidate.candidate_after_run(pre_opts, fn (_result praxo.RunResult, _failure string) ! {
		execution_cancelled = true
	})
	pre := candidate.assemble_candidate(pre_opts, candidate.candidate_controls([]string{}, false,
		false)) or { panic(err) }
	mut code := ''
	pre.run(praxo.session('exec04-pre', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_CANCELLED'
	assert execution_events == ['run.started', 'run.failed']
	assert exec04_cancelled_projections() == 1
	mut projection_index := -1
	mut failed_index := -1
	for index, entry in execution_projection_trace {
		if entry == 'stream:cancelled' {
			projection_index = index
		}
		if entry == 'event:run.failed' {
			failed_index = index
		}
	}
	assert projection_index >= 0 && failed_index >= 0 && projection_index < failed_index
	for part in execution_streams {
		if part.kind != 'values' || part.step != 0 {
			continue
		}
		if (praxo.get_string(part.data, 'status') or { '' }) != 'cancelled' {
			continue
		}
		assert (praxo.get_string(part.data, 'status') or { '' }) == 'cancelled'
		assert (praxo.get_string(part.data, 'reason') or { '' }) == 'AGENT_CANCELLED'
		encoded := praxo.encode_json(part.data)
		assert encoded.contains('"status":"cancelled"')
		assert encoded.contains('"reason":"AGENT_CANCELLED"')
		assert !encoded.contains('prompt')
		assert part.run_id != '' && part.session_id == 'exec04-pre' && part.at != ''
	}

	execution_events = []
	execution_cancelled = false
	execution_streams = []praxo.StreamPart{}
	execution_projection_trace = []string{}
	execution_stream_fail = true
	mut failing_opts := praxo.agent_options(praxo.static_model('done'))
	failing_opts.policy = allow_all_policy
	failing_opts.events = &praxo.Sink{
		handler: exec04_capture
	}
	failing_opts = candidate.candidate_on_stream(failing_opts, exec04_stream)
	failing_opts = candidate.candidate_cancellation(failing_opts, fn () bool {
		return execution_cancelled
	})
	failing_opts = candidate.candidate_after_run(failing_opts, fn (_result praxo.RunResult, _failure string) ! {
		execution_cancelled = true
	})
	failing := candidate.assemble_candidate(failing_opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	code = ''
	failing.run(praxo.session('exec04-stream-fail', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_CANCELLED'
	assert execution_events == ['run.started', 'run.failed']
	assert exec04_cancelled_projections() == 1
	execution_stream_fail = false

	execution_events = []
	execution_cancelled = false
	execution_streams = []praxo.StreamPart{}
	execution_projection_trace = []string{}
	mut committed_opts := praxo.agent_options(praxo.static_model('done'))
	committed_opts.policy = allow_all_policy
	committed_opts.events = &praxo.Sink{
		handler: exec04_commit_cancel
	}
	committed_opts = candidate.candidate_cancellation(committed_opts, fn () bool {
		return execution_cancelled
	})
	committed := candidate.assemble_candidate(committed_opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	committed_result := committed.run(praxo.session('exec04-committed', []praxo.Message{}),
		'go') or { panic(err) }
	assert committed_result.output == 'done'
	assert execution_cancelled
	assert execution_events == ['run.started', 'run.completed']
}

fn exec05_boom(_arguments map[string]json2.Any) !json2.Any {
	return error('tool failed')
}

fn exec05_report(event praxo.Event) ! {
	execution_events << event.kind
	if event.kind == 'run.failed' {
		return error('report failed')
	}
}

fn exec05_cleanup(_result praxo.RunResult, _failure string) ! {
	execution_after_run++
	return error('cleanup failed')
}

fn exec05_primary_error_precedence() {
	execution_events = []
	execution_after_run = 0
	mut boom := praxo.func_tool('boom', 'Boom')
	boom.invoke_result = exec05_boom
	model := praxo.callback_model(fn (_request praxo.Request) !praxo.Response {
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('one', 'boom', {}),
		]), praxo.usage(0, 0))
	})
	mut opts := praxo.agent_options(model)
	opts.tools = [boom]
	opts.policy = allow_all_policy
	opts.events = &praxo.Sink{
		handler: exec05_report
	}
	opts = candidate.candidate_after_run(opts, exec05_cleanup)
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls(['boom'], false,
		false)) or { panic(err) }
	mut code := ''
	assembled.run(praxo.session('exec05', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'TOOL_INVOCATION_FAILED'
	assert execution_after_run == 1
	assert execution_events == ['run.started', 'tool.call', 'run.failed']

	execution_events = []
	execution_after_run = 0
	mut cleanup_opts := praxo.agent_options(praxo.static_model('ok'))
	cleanup_opts.policy = allow_all_policy
	cleanup_opts.events = &praxo.Sink{
		handler: exec05_report
	}
	cleanup_opts = candidate.candidate_after_run(cleanup_opts, exec05_cleanup)
	cleanup := candidate.assemble_candidate(cleanup_opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	mut cleanup_code := ''
	cleanup.run(praxo.session('exec05-cleanup', []praxo.Message{}), 'go') or {
		cleanup_code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert cleanup_code != ''
	assert execution_after_run == 1
	assert execution_events == ['run.started', 'run.failed']
}

fn exec06_report(event praxo.Event) ! {
	execution_events << event.kind
	if event.kind == 'run.completed' {
		return error('delivery failed')
	}
}

fn exec06_completion_delivery_failure() {
	execution_events = []
	mut opts := praxo.agent_options(praxo.static_model('done'))
	opts.policy = allow_all_policy
	opts.events = &praxo.Sink{
		handler: exec06_report
	}
	assembled := candidate.assemble_candidate(opts, candidate.candidate_controls([]string{}, false,
		false)) or { panic(err) }
	mut code := ''
	assembled.run(praxo.session('exec06', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'SINK_DELIVERY_FAILED'
	assert execution_events == ['run.started', 'run.completed']
}

fn err03_effect_certainty() {
	cancelled := candidate.candidate_outcome('failed', 'AGENT_CANCELLED',
		candidate.EffectEvidence{}) or { panic(err) }
	assert cancelled.execution_state == 'failed'
	assert cancelled.reason_code == 'AGENT_CANCELLED'
	assert cancelled.effect_certainty == 'unknown'
	assert !cancelled.retry_authorized

	deadline := candidate.candidate_outcome('failed', 'AGENT_DEADLINE_EXCEEDED',
		candidate.EffectEvidence{}) or { panic(err) }
	assert deadline.effect_certainty == 'unknown'
	assert !deadline.retry_authorized

	committed := candidate.candidate_effects(candidate.EffectEvidence{
		effect_verified: true
	}) or { panic(err) }
	assert committed.effect_certainty == 'committed'
	assert !committed.retry_authorized

	no_effect := candidate.candidate_effects(candidate.EffectEvidence{
		pre_effect_verified: true
	}) or { panic(err) }
	assert no_effect.effect_certainty == 'no-effect'

	mut contradiction := false
	candidate.candidate_effects(candidate.EffectEvidence{
		effect_verified: true
		pre_effect_verified: true
	}) or {
		contradiction = err.msg() == 'contradictory_effect_evidence'
		candidate.CandidateOutcome{}
	}
	assert contradiction

	retry := candidate.candidate_effects(candidate.EffectEvidence{
		effect_verified: true
		retry_safe: true
	}) or { panic(err) }
	assert retry.effect_certainty == 'committed'
	assert retry.retry_authorized

	unsafe_retry := candidate.candidate_effects(candidate.EffectEvidence{
		retry_safe: true
	}) or { panic(err) }
	assert unsafe_retry.effect_certainty == 'unknown'
	assert !unsafe_retry.retry_authorized

	completed := candidate.candidate_outcome('completed', 'TOOL_RESULT',
		candidate.EffectEvidence{
		effect_verified: true
		retry_safe: true
	}) or { panic(err) }
	assert completed.execution_state == 'completed'
	assert completed.reason_code == 'TOOL_RESULT'
	assert completed.effect_certainty == 'committed'
	assert completed.retry_authorized

	assert candidate.candidate_effect_certainties() == ['committed', 'no-effect', 'unknown']
	assert candidate.candidate_execution_states() == ['completed', 'cancelled', 'failed']

	mut invalid := false
	candidate.candidate_outcome('unknown', 'AGENT_CANCELLED', candidate.EffectEvidence{}) or {
		invalid = true
		candidate.CandidateOutcome{}
	}
	assert invalid

	mut missing_reason := false
	candidate.candidate_outcome('failed', '', candidate.EffectEvidence{}) or {
		missing_reason = true
		candidate.CandidateOutcome{}
	}
	assert missing_reason
}

fn obs01_metric_labels() {
	labels := candidate.candidate_metric_labels({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or { panic(err) }
	assert (labels['code'] or { '' }) == 'AGENT_MAX_STEPS'
	assert (labels['category'] or { '' }) == 'resource'
	assert (labels['operation'] or { '' }) == 'run.execute'
	assert labels.len == 3

	for key in ['run_id', 'session_id', 'message', 'tool_name', 'url', 'arguments', 'cause'] {
		mut input := {
			'code': 'AGENT_MAX_STEPS'
			'category': 'resource'
			'operation': 'run.execute'
		}
		input[key] = 'unbounded'
		mut rejected := false
		candidate.candidate_metric_labels(input) or {
			rejected = true
			map[string]string{}
		}
		assert rejected
	}

	mut missing := false
	candidate.candidate_metric_labels({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
	}) or {
		missing = true
		map[string]string{}
	}
	assert missing

	mut category_mismatch := false
	candidate.candidate_metric_labels({
		'code': 'AGENT_MAX_STEPS'
		'category': 'governance'
		'operation': 'run.execute'
	}) or {
		category_mismatch = true
		map[string]string{}
	}
	assert category_mismatch

	mut operation_mismatch := false
	candidate.candidate_metric_labels({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'tool.invoke'
	}) or {
		operation_mismatch = true
		map[string]string{}
	}
	assert operation_mismatch

	mut unknown := false
	candidate.candidate_metric_labels({
		'code': 'NOT_A_CODE'
		'category': 'resource'
		'operation': 'run.execute'
	}) or {
		unknown = true
		map[string]string{}
	}
	assert unknown

	first := candidate.candidate_metric_labels({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or { panic(err) }
	second := candidate.candidate_metric_labels({
		'code': 'AGENT_MAX_STEPS'
		'category': 'resource'
		'operation': 'run.execute'
	}) or { panic(err) }
	assert (first['code'] or { '' }) == (second['code'] or { '' })
	assert (first['category'] or { '' }) == (second['category'] or { '' })
	assert (first['operation'] or { '' }) == (second['operation'] or { '' })

	projection_a := candidate.candidate_project(praxo.praxo_error('AGENT_MODEL_FAILED', 'one'))
	projection_b := candidate.candidate_project(praxo.praxo_error('AGENT_MODEL_FAILED', 'two'))
	assert (projection_a['code'] or { json2.Any('') }).str() == (projection_b['code'] or { json2.Any('') }).str()
	assert (projection_a['category'] or { json2.Any('') }).str() == (projection_b['category'] or { json2.Any('') }).str()
	assert (projection_a['operation'] or { json2.Any('') }).str() == (projection_b['operation'] or { json2.Any('') }).str()
}

fn portable_accepts_demo(identifier string) bool {
	return identifier == 'acme.demo.v1'
}

fn expect_portable(text string, known ?experimental.ExtensionKnown, status experimental.PortableStatus, code string) {
	checked := experimental.validate(text, known)
	assert checked.status == status
	assert checked.report.code == code
}

fn test_portable_config() {
	valid := '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}'
	loaded := experimental.load(valid, none)
	assert loaded.status == experimental.PortableStatus.ok
	assert loaded.config.model_id == 'openai:gpt-5'
	assert loaded.config.log_level == 'info'
	assert loaded.config.profile_mode == 'react'
	assert experimental.allows_tool(loaded.config, 'catalog.lookup')
	assert !experimental.allows_tool(loaded.config, 'catalog.delete')

	extension_config := '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}'
	assert experimental.validate(extension_config, portable_accepts_demo).status == experimental.PortableStatus.ok
	expect_portable(extension_config, none, experimental.PortableStatus.invalid_semantics, 'INVALID_SEMANTICS')

	expect_portable('{"localId":"a"}x', none, experimental.PortableStatus.invalid_json, 'INVALID_JSON')
	expect_portable('{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}',
		none, experimental.PortableStatus.invalid_json, 'INVALID_JSON')
	expect_portable('{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}',
		none, experimental.PortableStatus.invalid_schema, 'INVALID_SCHEMA')
	expect_portable('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}',
		none, experimental.PortableStatus.invalid_schema, 'INVALID_SCHEMA')
	expect_portable('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}',
		none, experimental.PortableStatus.invalid_schema, 'INVALID_SCHEMA')
	expect_portable('{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}',
		none, experimental.PortableStatus.invalid_semantics, 'INVALID_SEMANTICS')
	expect_portable('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}',
		portable_accepts_demo, experimental.PortableStatus.invalid_schema, 'INVALID_SCHEMA')
}

fn shared_proposal_root() string {
	if os.exists('spec/portable-config') {
		return 'spec/portable-config'
	}
	return '../../spec/portable-config'
}

fn shared_read(path string) string {
	return os.read_file(path) or { panic(err) }
}

fn shared_check(value bool, message string) {
	if !value {
		panic(message)
	}
}

fn shared_allow(_action praxo.Action) praxo.Decision {
	return praxo.decision(true, '')
}

fn shared_deny(_action praxo.Action) praxo.Decision {
	return praxo.decision(false, 'denied')
}

fn shared_allow_factory(_binding string) praxo.PolicyActionHook {
	return shared_allow
}

fn shared_deny_factory(_binding string) praxo.PolicyActionHook {
	return shared_deny
}

fn shared_example_model() &praxo.Model {
	return praxo.scripted_model([
		praxo.Response{
			message: praxo.message_assistant('', [
				praxo.tool_call('call-1', 'catalog.lookup', {'id': json2.Any('x')})
			])
		},
		praxo.Response{
			message: praxo.message_assistant('done', [])
		},
	])
}

fn shared_counting_tool(name string) &praxo.Tool {
	mut tool := praxo.func_tool(name, 'lookup')
	tool.invoke = fn (_arguments map[string]json2.Any) json2.Any {
		shared_calls++
		return json2.Any({'ok': json2.Any(true)})
	}
	return tool
}

fn shared_bindings(model &praxo.Model, tool &praxo.Tool,
	policy portableshared.SharedPolicyFactory) portableshared.SharedBindings {
	return portableshared.SharedBindings{
		model: fn [model] (_adapter string, _name string) &praxo.Model { return model }
		tool: fn [tool] (_name string, _binding string) &praxo.Tool { return tool }
		policy: policy
		capabilities: ['final-tool-reauthorization']
	}
}

fn test_shared_fixture_manifest() {
	root := shared_proposal_root()
	for manifest_name in ['manifest.json', 'mcp-manifest.json'] {
		manifest := praxo.parse_json(shared_read(root + '/fixtures/' + manifest_name)) or {
			panic(err)
		}
		for entry in praxo.get_array(manifest, 'cases') {
			file := praxo.get_string(entry, 'file') or { '' }
			text := shared_read(root + '/' + file)
			allow_no_policy := praxo.get_bool(entry, 'hostAllowNoPolicy', false)
			diagnostics := portableshared.validate_text(text, allow_no_policy)
			if praxo.get_bool(entry, 'valid', false) {
				shared_check(diagnostics.len == 0, file + ' should be valid')
			} else {
				shared_check(diagnostics.len > 0, file + ' should be invalid')
				for expected in praxo.get_array(entry, 'expect') {
					stage := praxo.get_string(expected, 'stage') or { '' }
					code := praxo.get_string(expected, 'code') or { '' }
					mut found := false
					for diagnostic in diagnostics {
						if diagnostic.stage == stage && diagnostic.code == code {
							found = true
						}
					}
					shared_check(found, file + ' missing ' + stage + '/' + code)
				}
			}
		}
	}
}

fn test_shared_load_and_run() {
	shared_calls = 0
	text := shared_read(shared_proposal_root() + '/example.catalog-read.json')
	model := shared_example_model()
	tool := shared_counting_tool('catalog.lookup')
	bindings := shared_bindings(model, tool, shared_allow_factory)
	options := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or { panic(err) }
	assert options.max_steps == 8
	assert options.allowed_tools == ['catalog.lookup']
	result := praxo.run_agent(options, praxo.Session{ id: 's' }, 'go') or { panic(err) }
	assert result.output == 'done'
	assert shared_calls == 1
}

fn test_shared_policy_denial() {
	shared_calls = 0
	text := shared_read(shared_proposal_root() + '/example.catalog-read.json')
	model := shared_example_model()
	tool := shared_counting_tool('catalog.lookup')
	bindings := shared_bindings(model, tool, shared_deny_factory)
	options := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or { panic(err) }
	mut code := ''
	_ := praxo.run_agent(options, praxo.Session{ id: 's' }, 'go') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_POLICY_DENIED'
	assert shared_calls == 0
}

fn test_shared_invalid_does_not_bind() {
	shared_model_calls = 0
	text := shared_read(shared_proposal_root() + '/semantics/named-undeclared-tool.json')
	bindings := portableshared.SharedBindings{
		model: fn (_adapter string, _name string) &praxo.Model {
			shared_model_calls++
			return praxo.static_model('unused')
		}
	}
	mut code := ''
	_ := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or {
		code = praxo.error_code(err)
		praxo.agent_options(praxo.static_model('unused'))
	}
	assert code == 'CONFIG_SCOPE_UNKNOWN_TOOL'
	assert shared_model_calls == 0
}

fn test_shared_contract_and_ceiling() {
	text := shared_read(shared_proposal_root() + '/example.catalog-read.json')
	mut code := ''
	_ := portableshared.load(text.replace('0.3.0', '9.9.9'), portableshared.SharedBindings{},
		portableshared.SharedLoadOptions{}) or {
		code = praxo.error_code(err)
		praxo.agent_options(praxo.static_model('unused'))
	}
	assert code == 'CONFIG_CONTRACT_UNSUPPORTED'
	no_limits := shared_read(shared_proposal_root() + '/valid/all-registered.json')
	code = ''
	_ := portableshared.load(no_limits, portableshared.SharedBindings{},
		portableshared.SharedLoadOptions{
			max_steps_ceiling: 4
		}) or {
		code = praxo.error_code(err)
		praxo.agent_options(praxo.static_model('unused'))
	}
	assert code == 'CONFIG_MAX_STEPS_CEILING'
}

fn test_shared_input_bounds() {
	large := portableshared.validate_text(' '.repeat(portableshared.shared_max_input_bytes + 1), false)
	assert large.len == 1 && large[0].code == 'CONFIG_INPUT_TOO_LARGE'
	deep := portableshared.validate_text('['.repeat(portableshared.shared_max_depth + 1) +
		']'.repeat(portableshared.shared_max_depth + 1), false)
	assert deep.len == 1 && deep[0].code == 'CONFIG_INPUT_TOO_DEEP'
}

fn shared_extension_plan(id string, _config json2.Any) !portableshared.SharedExtensionPlan {
	shared_extension_events << 'plan:' + id
	return portableshared.SharedExtensionPlan{
		id: id
		version: '1.0.0'
		digest: 'sha256:test'
	}
}

fn shared_extension_install(plan portableshared.SharedExtensionPlan) ! {
	shared_extension_events << 'install:' + plan.id
}

fn shared_extension_activate(plan portableshared.SharedExtensionPlan) ! {
	shared_extension_events << 'activate:' + plan.id
}

fn shared_extension_install_failing(plan portableshared.SharedExtensionPlan) ! {
	shared_extension_events << 'install:' + plan.id
	if plan.id == 'memory.vector.v1' {
		return praxo.praxo_error('EXTENSION_INSTALL', 'install failed')
	}
}

fn shared_extension_cleanup(plan portableshared.SharedExtensionPlan) {
	shared_extension_events << 'cleanup:' + plan.id
}

fn test_shared_model_hints() {
	shared_model_calls = 0
	shared_hint_base_url = ''
	shared_hint_credential_env = ''
	shared_hint_timeout_ms = 0
	text := shared_read(shared_proposal_root() + '/example.catalog-read.json')
	model := shared_example_model()
	bindings := portableshared.SharedBindings{
		model: fn [model] (_adapter string, _name string) &praxo.Model {
			shared_model_calls++
			return model
		}
		model_with_hints: fn [model] (_adapter string, _name string, hints portableshared.SharedModelHints) &praxo.Model {
			shared_hint_base_url = hints.base_url
			shared_hint_credential_env = hints.credential_env
			shared_hint_timeout_ms = hints.timeout_ms
			return model
		}
		tool: fn (_name string, _binding string) &praxo.Tool {
			return shared_counting_tool('catalog.lookup')
		}
		policy: shared_allow_factory
		capabilities: ['final-tool-reauthorization']
	}
	_ := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or { panic(err) }
	assert shared_hint_base_url == 'https://models.example.com/v1'
	assert shared_hint_credential_env == 'PRAXO_API_KEY'
	assert shared_hint_timeout_ms == 30000
	assert shared_model_calls == 0
}

fn test_shared_extension_installer_order() {
	shared_extension_events = []
	text := shared_read(shared_proposal_root() + '/valid/with-extensions.json')
	bindings := portableshared.SharedBindings{
		model: fn (_adapter string, _name string) &praxo.Model {
			return praxo.static_model('unused')
		}
		policy: shared_allow_factory
		extension_plan: shared_extension_plan
		extension_install: shared_extension_install
		extension_activate: shared_extension_activate
	}
	_ := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or { panic(err) }
	assert shared_extension_events == [
		'plan:middleware.pii-redaction.v1',
		'plan:memory.vector.v1',
		'install:middleware.pii-redaction.v1',
		'activate:middleware.pii-redaction.v1',
		'install:memory.vector.v1',
		'activate:memory.vector.v1',
	]
}

fn test_shared_extension_failure_cleanup() {
	shared_extension_events = []
	text := shared_read(shared_proposal_root() + '/valid/with-extensions.json')
	bindings := portableshared.SharedBindings{
		model: fn (_adapter string, _name string) &praxo.Model {
			return praxo.static_model('unused')
		}
		policy: shared_allow_factory
		extension_plan: shared_extension_plan
		extension_install: shared_extension_install_failing
		extension_activate: shared_extension_activate
		extension_cleanup: shared_extension_cleanup
	}
	mut failed := false
	_ := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or {
		failed = true
		praxo.agent_options(praxo.static_model('unused'))
	}
	assert failed
	assert 'cleanup:middleware.pii-redaction.v1' in shared_extension_events
}

fn test_shared_extension_required_optional() {
	text := shared_read(shared_proposal_root() + '/valid/with-extensions.json')
	bindings := portableshared.SharedBindings{
		model: fn (_adapter string, _name string) &praxo.Model {
			return praxo.static_model('unused')
		}
		policy: shared_allow_factory
		extension_plan: fn (_id string, _config json2.Any) !portableshared.SharedExtensionPlan {
			return praxo.praxo_error('EXTENSION_PLAN_FAILED', 'plan failed')
		}
		extension_install: shared_extension_install
		extension_activate: shared_extension_activate
	}
	mut code := ''
	_ := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or {
		code = praxo.error_code(err)
		praxo.agent_options(praxo.static_model('unused'))
	}
	assert code == 'CONFIG_EXTENSION_UNSUPPORTED'
	optional_bindings := portableshared.SharedBindings{
		model: fn (_adapter string, _name string) &praxo.Model {
			return praxo.static_model('unused')
		}
		policy: shared_allow_factory
		extension_plan: fn (id string, _config json2.Any) !portableshared.SharedExtensionPlan {
			if id == 'memory.vector.v1' {
				return praxo.praxo_error('EXTENSION_PLAN_FAILED', 'plan failed')
			}
			return portableshared.SharedExtensionPlan{
				id: id
				version: '1.0.0'
				digest: 'sha256:test'
			}
		}
		extension_install: shared_extension_install
		extension_activate: shared_extension_activate
	}
	_ := portableshared.load(text, optional_bindings, portableshared.SharedLoadOptions{}) or {
		panic(err)
	}
}

fn test_shared_mcp_binding() {
	text := shared_read(shared_proposal_root() + '/valid/with-mcp-servers.json')
	model := shared_example_model()
	tool := shared_counting_tool('catalog.lookup')
	bindings := shared_bindings(model, tool, shared_allow_factory)
	mut code := ''
	_ := portableshared.load(text, bindings, portableshared.SharedLoadOptions{}) or {
		code = praxo.error_code(err)
		praxo.agent_options(praxo.static_model('unused'))
	}
	assert code == 'CONFIG_BINDING_UNRESOLVED'
	shared_mcp_matched = false
	resolved := portableshared.SharedBindings{
		model: fn [model] (_adapter string, _name string) &praxo.Model { return model }
		tool: fn [tool] (_name string, _binding string) &praxo.Tool { return tool }
		policy: shared_allow_factory
		capabilities: ['final-tool-reauthorization']
		mcp_server: fn (id string, binding string) &portableshared.SharedMCPServerBinding {
			if id == 'calendar.calendar-read.v1' && binding == 'calendar.remote.v1' {
				shared_mcp_matched = true
				return &portableshared.SharedMCPServerBinding{
					id: id
					binding: binding
					capabilities: ['tools.list', 'tools.call']
				}
			}
			return &portableshared.SharedMCPServerBinding(unsafe { nil })
		}
	}
	_ := portableshared.load(text, resolved, portableshared.SharedLoadOptions{}) or { panic(err) }
	assert shared_mcp_matched
	optional_text := text.replace('"required": true', '"required": false')
	optional_bindings := shared_bindings(model, tool, shared_allow_factory)
	_ := portableshared.load(optional_text, optional_bindings,
		portableshared.SharedLoadOptions{}) or { panic(err) }
}

fn test_portable_shared_config() {
	test_shared_fixture_manifest()
	test_shared_mcp_binding()
	test_shared_load_and_run()
	test_shared_policy_denial()
	test_shared_invalid_does_not_bind()
	test_shared_contract_and_ceiling()
	test_shared_input_bounds()
	test_shared_model_hints()
	test_shared_extension_installer_order()
	test_shared_extension_failure_cleanup()
	test_shared_extension_required_optional()
}

fn deadline_probe_model(_request praxo.Request) !praxo.Response {
	if remaining := praxo.remaining_time_ms() {
		deadline_test_remaining = remaining
	} else {
		deadline_test_remaining = -1
	}
	deadline_test_owned = praxo.deadline_owned()
	return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}),
		praxo.usage(0, 0))
}

fn deadline_sleep_model(_request praxo.Request) !praxo.Response {
	time.sleep(60 * time.millisecond)
	return praxo.response(praxo.message_assistant('late', []praxo.ToolCall{}),
		praxo.usage(0, 0))
}

fn deadline_failing_model(_request praxo.Request) !praxo.Response {
	return praxo.praxo_error('MODEL_ERROR', 'model down')
}

fn deadline_failing_ledger(_record praxo.OutcomeRecord) ! {
	return error('ledger down')
}

fn deadline_cleanup_failure(_result praxo.RunResult, _failure string) ! {
	return error('cleanup failed')
}

fn deadline_mark_cancel(_result praxo.RunResult, _failure string) ! {
	cancel_flag = true
}

fn test_execution_deadline_and_outcome() {
	mut probe_opts := praxo.agent_options(praxo.callback_model(deadline_probe_model))
	probe_opts.policy = allow_all_policy
	probe_opts.deadline_ms = i64(1000)
	mut probe_ledger := praxo.memory_outcome_ledger()
	probe_opts.outcome_ledger = probe_ledger.record_outcome
	deadline_test_remaining = -1
	deadline_test_owned = false
	probe := candidate.assemble_candidate(probe_opts, candidate.candidate_controls([]string{},
		false, false)) or { panic(err) }
	result := probe.run(praxo.session('deadline-success', []praxo.Message{}), 'go') or {
		panic(err)
	}
	assert result.output == 'done'
	assert deadline_test_remaining > 0
	assert deadline_test_owned
	assert !praxo.deadline_expired()
	assert !praxo.deadline_owned()
	records := probe_ledger.all_records()
	assert records.len == 1
	assert records[0].state == 'succeeded'
	assert records[0].reason == 'OK'
	assert records[0].effect_certainty == 'unknown'
	assert !records[0].retry_authorized

	mut expired_opts := praxo.agent_options(praxo.callback_model(deadline_sleep_model))
	expired_opts.policy = allow_all_policy
	expired_opts.deadline_ms = i64(15)
	mut expired_ledger := praxo.memory_outcome_ledger()
	expired_opts.outcome_ledger = expired_ledger.record_outcome
	expired := candidate.assemble_candidate(expired_opts, candidate.candidate_controls(
		[]string{}, false, false)) or { panic(err) }
	mut code := ''
	expired.run(praxo.session('deadline-expired', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_DEADLINE_EXCEEDED'
	assert !praxo.deadline_expired()
	expired_records := expired_ledger.all_records()
	assert expired_records.len == 1
	assert expired_records[0].state == 'failed'
	assert expired_records[0].reason == 'AGENT_DEADLINE_EXCEEDED'

	mut rejected_opts := praxo.agent_options(praxo.callback_model(deadline_probe_model))
	rejected_opts.policy = allow_all_policy
	rejected_opts.deadline_ms = i64(0)
	rejected := candidate.assemble_candidate(rejected_opts, candidate.candidate_controls(
		[]string{}, false, false)) or { panic(err) }
	code = ''
	rejected.run(praxo.session('deadline-rejected', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_DEADLINE_EXCEEDED'

	cancel_flag = false
	mut cancel_opts := praxo.agent_options(praxo.static_model('done'))
	cancel_opts.policy = allow_all_policy
	cancel_opts = candidate.candidate_cancellation(cancel_opts, fn () bool {
		return cancel_flag
	})
	cancel_opts = candidate.candidate_after_run(cancel_opts, deadline_mark_cancel)
	mut cancel_ledger := praxo.memory_outcome_ledger()
	cancel_opts.outcome_ledger = cancel_ledger.record_outcome
	cancel_assembled := candidate.assemble_candidate(cancel_opts,
		candidate.candidate_controls([]string{}, false, false)) or { panic(err) }
	code = ''
	cancel_assembled.run(praxo.session('deadline-cancel', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_CANCELLED'
	cancel_records := cancel_ledger.all_records()
	assert cancel_records.len == 1
	assert cancel_records[0].state == 'cancelled'
	assert cancel_records[0].reason == 'AGENT_CANCELLED'

	mut ledger_fail_opts := praxo.agent_options(praxo.callback_model(deadline_failing_model))
	ledger_fail_opts.policy = allow_all_policy
	ledger_fail_opts.outcome_ledger = deadline_failing_ledger
	ledger_fail := candidate.assemble_candidate(ledger_fail_opts,
		candidate.candidate_controls([]string{}, false, false)) or { panic(err) }
	mut secondaries := []string{}
	code = ''
	ledger_fail.run(praxo.session('ledger-failure', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		secondaries = candidate.candidate_secondary_errors(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_MODEL_FAILED'
	assert 'ledger down' in secondaries

	mut cleanup_opts := praxo.agent_options(praxo.callback_model(deadline_failing_model))
	cleanup_opts.policy = allow_all_policy
	cleanup_opts = candidate.candidate_after_run(cleanup_opts, deadline_cleanup_failure)
	cleanup := candidate.assemble_candidate(cleanup_opts,
		candidate.candidate_controls([]string{}, false, false)) or { panic(err) }
	secondaries = []
	code = ''
	cleanup.run(praxo.session('cleanup-secondary', []praxo.Message{}), 'go') or {
		code = candidate_error_code(err)
		secondaries = candidate.candidate_secondary_errors(err)
		praxo.RunResult{}
	}
	assert code == 'AGENT_MODEL_FAILED'
	assert 'cleanup failed' in secondaries

	mut validated := praxo.memory_outcome_ledger()
	valid := praxo.OutcomeRecord{
		run_id: 'run-1'
		session_id: 's1'
		state: 'succeeded'
		reason: 'OK'
		effect_certainty: 'unknown'
		retry_authorized: false
	}
	validated.record_outcome(valid) or { panic(err) }
	assert validated.load_outcome('run-1') or { panic('missing outcome') }.state == 'succeeded'
	committed := praxo.OutcomeRecord{
		run_id: 'run-1'
		session_id: 's1'
		state: 'failed'
		reason: 'AGENT_DEADLINE_EXCEEDED'
		effect_certainty: 'committed'
		retry_authorized: true
	}
	validated.record_outcome(committed) or { panic(err) }
	assert validated.all_records().len == 1
	assert validated.all_records()[0].effect_certainty == 'committed'
	assert validated.all_records()[0].retry_authorized
	no_effect := praxo.OutcomeRecord{
		run_id: 'run-2'
		session_id: 's1'
		state: 'cancelled'
		reason: 'AGENT_CANCELLED'
		effect_certainty: 'no-effect'
		retry_authorized: true
	}
	validated.record_outcome(no_effect) or { panic(err) }
	assert validated.all_records().len == 2

	mut invalid_rejected := false
	invalid := valid
	invalid_run := praxo.OutcomeRecord{
		run_id: ''
		session_id: invalid.session_id
		state: invalid.state
		reason: invalid.reason
		effect_certainty: invalid.effect_certainty
		retry_authorized: invalid.retry_authorized
	}
	validated.record_outcome(invalid_run) or {
		invalid_rejected = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	assert invalid_rejected
	invalid_rejected = false
	invalid_state := praxo.OutcomeRecord{
		run_id: 'run-3'
		session_id: 's1'
		state: 'completed'
		reason: 'OK'
		effect_certainty: 'unknown'
		retry_authorized: false
	}
	validated.record_outcome(invalid_state) or {
		invalid_rejected = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	assert invalid_rejected
	invalid_rejected = false
	invalid_retry := praxo.OutcomeRecord{
		run_id: 'run-4'
		session_id: 's1'
		state: 'failed'
		reason: 'OK'
		effect_certainty: 'unknown'
		retry_authorized: true
	}
	validated.record_outcome(invalid_retry) or {
		invalid_rejected = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	assert invalid_rejected
}

fn main() {
	test_json()
	test_toolcall()
	test_jsonschema()
	test_plugin()
	test_memory()
	test_checkpoint()
	test_path_normalization()
	test_context()
	test_tool_spec_provider()
	test_pii()
	test_agent()
	test_run_ids()
	test_agent_tool()
	test_agent_tool_selection()
	test_callback_model()
	test_execution_correlation()
	test_agent_middleware()
	test_agent_call_limits()
	test_agent_safe_defaults()
	test_agent_hitl_approve()
	test_agent_hitl_edit_reauth_denied()
	test_agent_hitl_reject()
	test_agent_hitl_respond()
	test_agent_hitl_unhandled()
	test_agent_hitl_invalid()
	test_candidate_governance()
	test_candidate_snapshot()
	test_candidate_tool_binding()
	test_candidate_entry_copy()
	test_candidate_opt_outs()
	test_candidate_errors()
	test_candidate_policy_result()
	test_agent_policy_result_failure()
	test_candidate_model_boundary()
	test_candidate_stream_boundaries()
	test_candidate_sink_delivery()
	test_candidate_policy_projection()
	exec01_effective_history()
	exec01_hitl_history()
	exec01_hitl_respond_history()
	exec02_model_middleware_order()
	exec03_batch_outcome_observation()
	exec04_cancellation_commit_ordering()
	exec05_primary_error_precedence()
	exec06_completion_delivery_failure()
	err03_effect_certainty()
	obs01_metric_labels()
	test_execution_deadline_and_outcome()
	test_portable_config()
	test_portable_shared_config()
	test_http_response_budget()
	test_http_default_transport_contract()
	test_openai_compatible()
	test_anthropic_compatible()
	test_gemini_compatible()
	test_harmovela()
	test_otel_sink()
	test_retriever()
	test_delegation()
	test_mcp()
	test_plugin_process()
	spec04suite.run_all04()
	println('v tests passed')
}

