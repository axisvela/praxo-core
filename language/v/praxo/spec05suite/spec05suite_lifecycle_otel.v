module spec05suite

import praxo

fn lc05_policy_denied_and_correlation() {
	mut capture := &LifecycleCapture05{}
	mut otel := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut capture)
		include_correlation_ids: true
	}) or { panic(err) }
	observer := fn [mut capture, mut otel] (event praxo.LifecycleEvent) {
		capture.events << event
		otel.observe(event)
	}
	mut options := praxo.agent_options(praxo.static_model('never'))
	options.lifecycle = observer
	options.policy = fn (_kind string) bool { return false }
	mut code := ''
	praxo.run_agent(options, praxo.session('session-denied', []praxo.Message{}), 'go') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	check05(code == 'AGENT_POLICY_DENIED', 'policy denied code')
	check05(lc05_count_events(capture.events, praxo.lifecycle_run, praxo.lifecycle_end,
		praxo.lifecycle_outcome_policy_denied) == 1, 'run denied outcome')
	check05(lc05_count_events(capture.events, praxo.lifecycle_policy, praxo.lifecycle_end,
		praxo.lifecycle_outcome_policy_denied) >= 1, 'policy denied outcome')
	check05(lc05_count_events(capture.events, praxo.lifecycle_model_action,
		praxo.lifecycle_end, praxo.lifecycle_outcome_policy_denied) == 1,
		'model action denied outcome')
	mut policy_error_code := ''
	for event in capture.events {
		if event.outcome == praxo.lifecycle_outcome_policy_denied {
			if failure := event.error {
				check05(failure.code == 'AGENT_POLICY_DENIED', 'denied error code')
				check05(failure.category == 'governance', 'denied error category')
				check05(failure.operation == 'policy.authorize', 'denied error operation')
				policy_error_code = failure.code
			}
		}
	}
	check05(policy_error_code != '', 'denied error class present')
	spans := lc05_collect_spans(capture.trace_bodies)
	run_spans := lc05_named(spans, 'agent.run')
	check05(run_spans.len == 1, 'denied run span')
	run_span := run_spans[0].clone()
	check05(lc05_attr(run_span, 'praxo.outcome') == 'policy-denied', 'denied run attr')
	check05(lc05_status_code(run_span) == 0, 'denied run unset status')
	check05(lc05_attr(run_span, 'praxo.session.id') == 'session-denied', 'correlation opt-in session')
	check05(lc05_attr(run_span, 'praxo.run.id') != '', 'correlation opt-in run id')
	check05(lc05_attr(run_span, 'praxo.action.id') == '', 'run action id omitted')
	policy_spans := lc05_named(spans, 'policy.evaluate')
	check05(policy_spans.len == 1, 'denied policy span')
	check05(lc05_attr(policy_spans[0], 'praxo.error.code') == 'AGENT_POLICY_DENIED',
		'denied policy error attr')
	check05(lc05_attr(policy_spans[0], 'praxo.error.category') == 'governance',
		'denied policy category attr')
	check05(lc05_attr(policy_spans[0], 'praxo.error.operation') == 'policy.authorize',
		'denied policy operation attr')
	check05(lc05_status_code(policy_spans[0]) == 0, 'denied policy unset status')

	mut capture_fail := &LifecycleCapture05{}
	mut otel_fail := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut capture_fail)
	}) or { panic(err) }
	observer_fail := fn [mut capture_fail, mut otel_fail] (event praxo.LifecycleEvent) {
		capture_fail.events << event
		otel_fail.observe(event)
	}
	mut fail_options := praxo.agent_options(praxo.callback_model(fn (_request praxo.Request) !praxo.Response {
		return praxo.praxo_error('MODEL_ERROR', 'raw secret provider failure')
	}))
	fail_options.lifecycle = observer_fail
	fail_options.policy = fn (_kind string) bool { return true }
	code = ''
	praxo.run_agent(fail_options, praxo.session('session-fail', []praxo.Message{}), 'go') or {
		code = praxo.error_code(err)
		praxo.RunResult{}
	}
	check05(code == 'MODEL_ERROR', 'model failure code')
	check05(lc05_count_events(capture_fail.events, praxo.lifecycle_run,
		praxo.lifecycle_end, praxo.lifecycle_outcome_failed) == 1, 'run failed outcome')
	check05(lc05_count_events(capture_fail.events, praxo.lifecycle_model_action,
		praxo.lifecycle_end, praxo.lifecycle_outcome_failed) == 1, 'model action failed outcome')
	check05(lc05_count_events(capture_fail.events, praxo.lifecycle_model_attempt,
		praxo.lifecycle_end, praxo.lifecycle_outcome_failed) == 1, 'model attempt failed outcome')
	fail_spans := lc05_collect_spans(capture_fail.trace_bodies)
	fail_model_spans := lc05_named(fail_spans, 'model.generate')
	check05(fail_model_spans.len == 1, 'failed model span')
	check05(lc05_attr(fail_model_spans[0], 'praxo.error.code') == 'AGENT_MODEL_FAILED',
		'model failure bounded code')
	check05(lc05_attr(fail_model_spans[0], 'praxo.error.category') == 'model',
		'model failure category')
	check05(lc05_attr(fail_model_spans[0], 'praxo.error.operation') == 'model.generate',
		'model failure operation')
	check05(lc05_status_code(fail_model_spans[0]) == 2, 'model failure error status')
	fail_run := lc05_named(fail_spans, 'agent.run')[0].clone()
	check05(lc05_status_code(fail_run) == 2, 'run failure error status')
	check05(lc05_attr(fail_run, 'praxo.error.code') == 'EXECUTION_INTERNAL',
		'run failure bounded code')
	for body in capture_fail.trace_bodies {
		check05(!body.contains('raw secret provider failure'), 'failure trace leaks raw message')
	}
	for body in capture_fail.metric_bodies {
		check05(!body.contains('raw secret provider failure'), 'failure metric leaks raw message')
	}
}

fn lc05_propagation_and_errors() {
	context := praxo.OtelSpanContext{
		trace_id: '0102030405060708090a0b0c0d0e0f10'
		span_id: '0102030405060708'
		trace_flags: '01'
		trace_state: 'vendor=value'
	}
	headers := praxo.otel_w3c_inject(context) or { panic(err) }
	check05((headers['traceparent'] or { '' }) ==
		'00-0102030405060708090a0b0c0d0e0f10-0102030405060708-01', 'inject traceparent')
	check05((headers['tracestate'] or { '' }) == 'vendor=value', 'inject tracestate')
	check05('baggage' !in headers, 'inject excludes baggage')
	extracted := praxo.otel_w3c_extract({
		'traceparent': headers['traceparent'] or { '' }
		'tracestate': headers['tracestate'] or { '' }
		'baggage': 'tenant=secret'
	}) or { panic(err) }
	check05(extracted.trace_id == context.trace_id && extracted.span_id == context.span_id,
		'extract ids')
	check05(extracted.trace_flags == '01' && extracted.trace_state == 'vendor=value',
		'extract state')
	propagator := praxo.new_otel_w3c_propagator()
	check05((propagator.inject(context)['traceparent'] or { '' }) != '', 'propagator inject')
	prop_extracted := propagator.extract({'Traceparent': headers['traceparent'] or { '' }})
		or { panic(err) }
	check05(prop_extracted.trace_id == context.trace_id, 'propagator extract')
	mut invalid := false
	_ := praxo.otel_w3c_extract({'traceparent':
		'00-0102030405060708090A0B0C0D0E0F10-0102030405060708-01'}) or {
		invalid = praxo.error_code(err) == praxo.otel_invalid_traceparent_code
		praxo.OtelSpanContext{}
	}
	check05(invalid, 'uppercase rejected')
	invalid = false
	_ := praxo.otel_w3c_extract({'traceparent':
		'00-00000000000000000000000000000000-0102030405060708-01'}) or {
		invalid = praxo.error_code(err) == praxo.otel_invalid_traceparent_code
		praxo.OtelSpanContext{}
	}
	check05(invalid, 'zero trace rejected')
	invalid = false
	_ := praxo.otel_w3c_extract({'traceparent':
		'01-0102030405060708090a0b0c0d0e0f10-0102030405060708-01'}) or {
		invalid = praxo.error_code(err) == praxo.otel_invalid_traceparent_code
		praxo.OtelSpanContext{}
	}
	check05(invalid, 'non-00 version rejected')
	invalid = false
	_ := praxo.otel_w3c_extract({'traceparent':
		'00-0102030405060708090a0b0c0d0e0f10-0102030405060708-01\r\nX: y'}) or {
		invalid = praxo.error_code(err) == praxo.otel_invalid_traceparent_code
		praxo.OtelSpanContext{}
	}
	check05(invalid, 'control rejected')
	invalid = false
	_ := praxo.otel_w3c_extract({'traceparent':
		'00-0102030405060708090a0b0c0d0e0f10-0102030405060708-01'
		'tracestate': 'bad state'}) or {
		invalid = praxo.error_code(err) == praxo.otel_invalid_traceparent_code
		praxo.OtelSpanContext{}
	}
	check05(invalid, 'invalid tracestate rejected')

	mut mode_code := ''
	_ := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{mode: 'legacy'}) or {
		mode_code = praxo.error_code(err)
		&praxo.OtelLifecycle(unsafe { nil })
	}
	check05(mode_code == praxo.otel_lifecycle_mode_code, 'mode rejection code')
	defaults := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{}) or { panic(err) }
	check05(defaults.traces_endpoint == 'http://127.0.0.1:4318/v1/traces',
		'default traces endpoint')
	check05(defaults.metrics_endpoint == 'http://127.0.0.1:4318/v1/metrics',
		'default metrics endpoint')

	mut capture := &LifecycleCapture05{}
	mut otel := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut capture)
	}) or { panic(err) }
	mut rejected := false
	before := capture.metric_calls
	otel.record_metric(praxo.otel_lifecycle_metric_runs, {
		'outcome': 'completed'
		'run_id': 'run-1'
	}, 1.0) or {
		rejected = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	check05(rejected, 'extra metric label rejected')
	check05(capture.metric_calls == before, 'rejected metric no transport')
	mut legacy_rejected := false
	otel.record_metric('praxo.execution.failures', {
		'outcome': 'failed'
	}, 1.0) or {
		legacy_rejected = praxo.error_code(err) == 'AGENT_INVALID_OPTIONS'
	}
	check05(legacy_rejected, 'legacy failure metric rejected in lifecycle mode')

	mut method_capture := &LifecycleCapture05{}
	mut method_otel := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut method_capture)
	}) or { panic(err) }
	observer_method := method_otel.lifecycle_observer()
	observer_method(praxo.LifecycleEvent{
		kind: praxo.lifecycle_run
		phase: praxo.lifecycle_start
		run_id: 'run-method'
		at_ns: i64(1000)
	})
	observer_method(praxo.LifecycleEvent{
		kind: praxo.lifecycle_run
		phase: praxo.lifecycle_end
		run_id: 'run-method'
		outcome: praxo.lifecycle_outcome_completed
		at_ns: i64(2000)
	})
	check05(method_capture.trace_bodies.len == 1 && method_capture.trace_bodies[0].contains('agent.run'),
		'observer method captures span')
	check05(method_otel.error_count == 0, 'observer method no error')

	// non-blocking export failure: agent still succeeds, observer records bounded error
	mut failing_capture := &LifecycleCapture05{failing: true, fail_status: 503}
	mut failing_otel := praxo.new_otel_lifecycle(praxo.OtelLifecycleOptions{
		transport: lc05_transport(mut failing_capture)
	}) or { panic(err) }
	observer := fn [mut failing_capture, mut failing_otel] (event praxo.LifecycleEvent) {
		failing_capture.events << event
		failing_otel.observe(event)
	}
	mut failing_options := praxo.agent_options(praxo.static_model('ok'))
	failing_options.lifecycle = observer
	failing_result := praxo.run_agent(failing_options,
		praxo.session('session-export-fail', []praxo.Message{}), 'go') or { panic(err) }
	check05(failing_result.output == 'ok', 'non-blocking export failure')
	check05(failing_otel.error_count > 0, 'recorded export error count')
	check05(failing_otel.last_error.contains('OTEL_HTTP'), 'recorded bounded HTTP error')
	check05(failing_otel.last_error.contains('503'), 'recorded status')
	check05(failing_otel.last_error.len < 600, 'bounded export error')
	check05(lc05_count_events(failing_capture.events, praxo.lifecycle_run,
		praxo.lifecycle_end, praxo.lifecycle_outcome_completed) == 1, 'run end with export failure')
	for body in failing_capture.trace_bodies {
		check05(!body.contains('praxo.event.type'), 'no legacy event span projection')
	}
}
