module spec05suite

import time
import praxo
import x.json2

fn lc05_observer_test() {
	mut capture := &LifecycleCapture05{}
	remote_trace := '0102030405060708090a0b0c0d0e0f10'
	remote_span := '0102030405060708'
	remote_parent := '00-${remote_trace}-${remote_span}-01'
	link_a := praxo.OtelLifecycleLink{
		trace_id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
		span_id: 'bbbbbbbbbbbbbbbb'
	}
	link_b := praxo.OtelLifecycleLink{
		trace_id: 'cccccccccccccccccccccccccccccccc'
		span_id: 'dddddddddddddddd'
	}
	mut otel := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut capture)
		service_name: 'lifecycle-test'
		parent_traceparent: remote_parent
		span_links: [link_a]
		links: fn [link_b] (event praxo.LifecycleEvent) []praxo.OtelLifecycleLink {
			if event.kind == praxo.lifecycle_run {
				return [link_b]
			}
			return []praxo.OtelLifecycleLink{}
		}
	}) or { panic(err) }
	mut calls := 0
	model := praxo.callback_model(fn [mut calls] (_request praxo.Request) !praxo.Response {
		calls++
		time.sleep(2 * time.millisecond)
		if calls == 1 {
			return praxo.response(praxo.message_assistant('', [
				praxo.tool_call('call-1', 'echo', {
					'value': json2.Any('secret-arg-token')
				}),
			]), praxo.usage(0, 0))
		}
		return praxo.response(praxo.message_assistant('final-secret-answer', []praxo.ToolCall{}),
			praxo.usage(1, 1))
	})
	mut tool := praxo.func_tool('echo', 'Echo')
	tool.invoke = fn (_arguments map[string]json2.Any) json2.Any {
		time.sleep(2 * time.millisecond)
		return json2.Any('tool-result-secret')
	}
	observer := fn [mut capture, mut otel] (event praxo.LifecycleEvent) {
		capture.events << event
		otel.observe(event)
	}
	mut options := praxo.agent_options(model)
	options.tools = [tool]
	options.allowed_tools = ['echo']
	options.max_steps = 4
	options.lifecycle = observer
	options.policy_action = fn (action praxo.Action) praxo.Decision {
		return praxo.decision(true, 'allowed')
	}
	result := praxo.run_agent(options, praxo.session('session-lifecycle', []praxo.Message{}), 'prompt-secret')
		or { panic(err) }
	check05(result.output == 'final-secret-answer', 'lifecycle run output')

	check05(lc05_count_events(capture.events, praxo.lifecycle_run, praxo.lifecycle_start, '') == 1,
		'run start event')
	check05(lc05_count_events(capture.events, praxo.lifecycle_run, praxo.lifecycle_end,
		praxo.lifecycle_outcome_completed) == 1, 'run end event')
	check05(lc05_count_events(capture.events, praxo.lifecycle_model_action,
		praxo.lifecycle_start, '') >= 2, 'model action start events')
	check05(lc05_count_events(capture.events, praxo.lifecycle_model_attempt,
		praxo.lifecycle_end, praxo.lifecycle_outcome_completed) >= 2, 'model attempt end events')
	check05(lc05_count_events(capture.events, praxo.lifecycle_tool_action,
		praxo.lifecycle_start, '') == 1, 'tool action start event')
	check05(lc05_count_events(capture.events, praxo.lifecycle_tool_action,
		praxo.lifecycle_end, praxo.lifecycle_outcome_completed) == 1, 'tool action end event')
	check05(lc05_count_events(capture.events, praxo.lifecycle_tool_attempt,
		praxo.lifecycle_end, praxo.lifecycle_outcome_completed) == 1, 'tool attempt end event')
	check05(lc05_count_events(capture.events, praxo.lifecycle_policy,
		praxo.lifecycle_end, praxo.lifecycle_outcome_completed) >= 3, 'policy end events')
	mut model_actions := []string{}
	mut tool_actions := []string{}
	mut policy_actions := []string{}
	for event in capture.events {
		check05(event.run_id != '' && event.root_run_id == event.run_id, 'event run ids')
		check05(event.session_id == 'session-lifecycle', 'event session id')
		check05(event.at_ns > 0, 'event timestamp')
		if event.kind == praxo.lifecycle_model_action && event.phase == praxo.lifecycle_start {
			model_actions << event.action_id
		}
		if event.kind == praxo.lifecycle_tool_action && event.phase == praxo.lifecycle_start {
			tool_actions << event.action_id
		}
		if event.kind == praxo.lifecycle_policy && event.phase == praxo.lifecycle_start {
			policy_actions << event.action_id
			check05(event.attempt_id != '', 'policy attempt id')
		}
	}
	check05(model_actions.len == 2 && tool_actions.len == 1, 'action event ids')
	for action_id in policy_actions {
		check05(action_id in model_actions || action_id in tool_actions,
			'policy action id matches active action')
	}
	for event in capture.events {
		if event.kind == praxo.lifecycle_run && event.phase == praxo.lifecycle_end {
			check05(event.attempt_id == '', 'run attempt empty')
		}
		if event.kind == praxo.lifecycle_model_action && event.phase == praxo.lifecycle_start {
			check05(event.attempt_id == '', 'model action attempt empty')
		}
	}

	spans := lc05_collect_spans(capture.trace_bodies)
	check05(spans.len >= 9, 'lifecycle span count ${spans.len}')
	mut names := ['agent.run', 'policy.evaluate', 'model.generate', 'model.attempt',
		'tool.invoke', 'tool.attempt']
	for name in names {
		check05(lc05_named(spans, name).len > 0, 'missing span ${name}')
	}
	run_spans := lc05_named(spans, 'agent.run')
	check05(run_spans.len == 1, 'single run span')
	run_span := run_spans[0].clone()
	run_id := lc05_span_id(run_span)
	check05(lc05_hex_len(run_id, 16), 'run span id shape')
	check05(lc05_hex_len(praxo.get_string(json2.Any(run_span), 'traceId') or { '' }, 32),
		'run trace id shape')
	check05((praxo.get_string(json2.Any(run_span), 'traceId') or { '' }) == remote_trace,
		'run trace id inherits parent')
	check05(lc05_parent_id(run_span) == remote_span, 'run parent span id')
	check05(lc05_attr(run_span, 'praxo.outcome') == 'completed', 'run outcome attr')
	check05(lc05_attr(run_span, 'praxo.lifecycle.kind') == 'run', 'run kind attr')
	check05(lc05_attr(run_span, 'praxo.lifecycle.mode') == 'lifecycle-v1', 'run mode attr')
	check05(lc05_status_code(run_span) == 1, 'run status ok')
	run_links := praxo.get_array(json2.Any(run_span), 'links')
	check05(run_links.len == 2, 'run links count')
	mut link_ids := []string{}
	for link in run_links {
		item := praxo.as_object(link)
		link_ids << (praxo.get_string(item, 'spanId') or { '' })
		check05(lc05_hex_len(praxo.get_string(item, 'traceId') or { '' }, 32), 'link trace id')
	}
	check05(link_a.span_id in link_ids && link_b.span_id in link_ids, 'run link ids')

	mut span_ids := map[string]bool{}
	for span in spans {
		trace_id := praxo.get_string(json2.Any(span), 'traceId') or { '' }
		span_id := lc05_span_id(span)
		check05(lc05_hex_len(trace_id, 32) && lc05_nonzero_hex(trace_id), 'span trace id')
		check05(lc05_hex_len(span_id, 16) && lc05_nonzero_hex(span_id), 'span id')
		check05(trace_id == remote_trace, 'all spans share run trace')
		check05(span_id !in span_ids, 'duplicate span id')
		span_ids[span_id] = true
		start_ns := (praxo.get_string(json2.Any(span), 'startTimeUnixNano') or { '0' }).i64()
		end_ns := (praxo.get_string(json2.Any(span), 'endTimeUnixNano') or { '0' }).i64()
		check05(start_ns > 0 && end_ns >= start_ns, 'span timestamps')
		check05(lc05_attr(span, 'praxo.outcome') == 'completed', 'span outcome')
		check05(lc05_status_code(span) == 1, 'span status ok')
		for forbidden in ['praxo.session.id', 'praxo.run.id', 'praxo.root_run.id',
			'praxo.parent_run.id', 'praxo.action.id', 'praxo.attempt.id'] {
			check05(lc05_attr(span, forbidden) == '', 'default privacy ${forbidden}')
		}
	}
	for span in lc05_named(spans, 'model.generate') {
		check05(lc05_parent_id(span) == run_id, 'model action parent run')
	}
	mut model_action_ids := map[string]bool{}
	for span in lc05_named(spans, 'model.generate') {
		model_action_ids[lc05_span_id(span)] = true
	}
	for span in lc05_named(spans, 'model.attempt') {
		check05(lc05_parent_id(span) in model_action_ids, 'model attempt parent action')
	}
	tool_spans := lc05_named(spans, 'tool.invoke')
	check05(tool_spans.len == 1, 'tool action span count')
	check05(lc05_parent_id(tool_spans[0]) == run_id, 'tool action parent run')
	tool_attempts := lc05_named(spans, 'tool.attempt')
	check05(tool_attempts.len == 1, 'tool attempt span count')
	check05(lc05_parent_id(tool_attempts[0]) == lc05_span_id(tool_spans[0]),
		'tool attempt parent action')
	for span in lc05_named(spans, 'policy.evaluate') {
		parent_id := lc05_parent_id(span)
		check05(parent_id == run_id || parent_id in model_action_ids
			|| parent_id == lc05_span_id(tool_spans[0]), 'policy parent active action or run')
	}
	for body in capture.trace_bodies {
		check05(!body.contains('prompt-secret'), 'trace leaks prompt')
		check05(!body.contains('secret-arg-token'), 'trace leaks arguments')
		check05(!body.contains('tool-result-secret'), 'trace leaks result')
		check05(!body.contains('final-secret-answer'), 'trace leaks output')
	}
	for body in capture.metric_bodies {
		check05(!body.contains('session-lifecycle'), 'metric leaks session')
		check05(!body.contains('prompt-secret'), 'metric leaks prompt')
		check05(!body.contains('praxo.execution.failures'), 'no legacy failure metric')
	}

	mut metric_names := map[string]bool{}
	mut metric_labels := map[string]bool{}
	for body in capture.metric_bodies {
		payload := praxo.parse_json(body) or { panic(err) }
		for resource_metric in praxo.get_array(payload, 'resourceMetrics') {
			resource := praxo.as_object(resource_metric)
			for scope_metric in praxo.get_array(resource, 'scopeMetrics') {
				scope := praxo.as_object(scope_metric)
				for metric_value in praxo.get_array(scope, 'metrics') {
					metric := praxo.as_object(metric_value)
					name := praxo.get_string(metric, 'name') or { '' }
					metric_names[name] = true
					if name == praxo.otel_lifecycle_metric_duration {
						check05((praxo.get_string(metric, 'unit') or { '' }) == 's', 'duration unit s')
					}
					mut points := []json2.Any{}
					if sum := metric['sum'] {
						data_points := praxo.get_array(praxo.as_object(sum), 'dataPoints')
						for point in data_points {
							points << point
						}
					}
					if histogram := metric['histogram'] {
						data_points := praxo.get_array(praxo.as_object(histogram), 'dataPoints')
						for point in data_points {
							points << point
						}
					}
					for point in points {
						point_map := praxo.as_object(point)
						for attr in praxo.get_array(point_map, 'attributes') {
							key := praxo.get_string(praxo.as_object(attr), 'key') or { '' }
							check05(key in ['outcome', 'code', 'category', 'operation', 'kind'],
								'extra metric label ${key}')
							metric_labels[key] = true
						}
					}
				}
			}
		}
	}
	check05(praxo.otel_lifecycle_metric_runs in metric_names, 'runs metric')
	check05(praxo.otel_lifecycle_metric_duration in metric_names, 'duration metric')
	check05(praxo.otel_lifecycle_metric_attempts in metric_names, 'attempts metric')
	check05('outcome' in metric_labels && 'kind' in metric_labels, 'bounded metric labels')
}

fn lc05_cancelled_and_timeout_outcomes() {
	mut cancel_capture := &LifecycleCapture05{}
	mut cancel_otel := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut cancel_capture)
	}) or { panic(err) }
	cancel_observer := fn [mut cancel_capture, mut cancel_otel] (event praxo.LifecycleEvent) {
		cancel_capture.events << event
		cancel_otel.observe(event)
	}
	mut cancel_options := praxo.agent_options(praxo.static_model('never'))
	cancel_options.lifecycle = cancel_observer
	cancel_options.cancel_check = fn () bool { return true }
	mut code := ''
	praxo.run_agent(cancel_options, praxo.session('session-cancel', []praxo.Message{}), 'go') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	check05(code == 'AGENT_CANCELLED', 'cancel code')
	check05(lc05_count_events(cancel_capture.events, praxo.lifecycle_run, praxo.lifecycle_end,
		praxo.lifecycle_outcome_cancelled) == 1, 'run cancelled outcome')
	cancel_spans := lc05_collect_spans(cancel_capture.trace_bodies)
	cancel_run := lc05_named(cancel_spans, 'agent.run')[0].clone()
	check05(lc05_attr(cancel_run, 'praxo.outcome') == 'cancelled', 'cancelled run attr')
	check05(lc05_status_code(cancel_run) == 2, 'cancelled run error status')
	cancel_status := praxo.as_object(cancel_run['status'] or { json2.Any(map[string]json2.Any{}) })
	check05((praxo.get_string(cancel_status, 'message') or { '' }) == 'AGENT_CANCELLED',
		'cancelled status message')
	check05(lc05_attr(cancel_run, 'praxo.error.code') == 'AGENT_CANCELLED', 'cancelled error code')
	check05(lc05_attr(cancel_run, 'praxo.error.category') == 'lifecycle', 'cancelled error category')

	mut timeout_capture := &LifecycleCapture05{}
	mut timeout_otel := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut timeout_capture)
	}) or { panic(err) }
	timeout_observer := fn [mut timeout_capture, mut timeout_otel] (event praxo.LifecycleEvent) {
		timeout_capture.events << event
		timeout_otel.observe(event)
	}
	slow_model := praxo.callback_model(fn (_request praxo.Request) !praxo.Response {
		time.sleep(12 * time.millisecond)
		return praxo.response(praxo.message_assistant('late', []praxo.ToolCall{}),
			praxo.usage(0, 0))
	})
	mut timeout_options := praxo.agent_options(slow_model)
	timeout_options.lifecycle = timeout_observer
	timeout_options.deadline_ms = i64(2)
	code = ''
	praxo.run_agent(timeout_options, praxo.session('session-timeout', []praxo.Message{}), 'go') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	check05(code == 'AGENT_DEADLINE_EXCEEDED', 'timeout code')
	check05(lc05_count_events(timeout_capture.events, praxo.lifecycle_run, praxo.lifecycle_end,
		praxo.lifecycle_outcome_timeout) == 1, 'run timeout outcome')
	check05(lc05_count_events(timeout_capture.events, praxo.lifecycle_model_action,
		praxo.lifecycle_end, praxo.lifecycle_outcome_timeout) == 1, 'model timeout outcome')
	timeout_spans := lc05_collect_spans(timeout_capture.trace_bodies)
	timeout_run := lc05_named(timeout_spans, 'agent.run')[0].clone()
	check05(lc05_attr(timeout_run, 'praxo.outcome') == 'timeout', 'timeout run attr')
	check05(lc05_status_code(timeout_run) == 2, 'timeout run error status')
	timeout_status := praxo.as_object(timeout_run['status'] or { json2.Any(map[string]json2.Any{}) })
	check05((praxo.get_string(timeout_status, 'message') or { '' }) == 'AGENT_DEADLINE_EXCEEDED',
		'timeout status message')
	timeout_model := lc05_named(timeout_spans, 'model.generate')[0].clone()
	check05(lc05_status_code(timeout_model) == 2, 'timeout model error status')
	check05(lc05_attr(timeout_model, 'praxo.error.code') == 'AGENT_DEADLINE_EXCEEDED',
		'timeout model error code')
	check05(lc05_attr(timeout_model, 'praxo.error.operation') == 'model.generate',
		'timeout model error operation')
}

pub fn run_lifecycle05() {
	lc05_observer_test()
	lc05_policy_denied_and_correlation()
	lc05_propagation_and_errors()
	lc05_cancelled_and_timeout_outcomes()
	println('SPEC05 V lifecycle-v1 spans=6 propagation=1 privacy=default metrics=bounded passed')
}
