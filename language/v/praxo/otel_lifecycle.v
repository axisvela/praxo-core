module praxo

import x.json2

pub const lifecycle_mode_v1 = 'lifecycle-v1'
pub const lifecycle_mode_legacy = 'legacy-event-projection'
pub const otel_lifecycle_mode_code = 'OTEL_LIFECYCLE_MODE'
pub const otel_default_traces_endpoint = 'http://127.0.0.1:4318/v1/traces'
pub const otel_default_metrics_endpoint = 'http://127.0.0.1:4318/v1/metrics'
pub const otel_lifecycle_metric_runs = 'praxo.execution.runs'
pub const otel_lifecycle_metric_duration = 'praxo.execution.run.duration'
pub const otel_lifecycle_metric_attempts = 'praxo.execution.attempts'

pub type OtelLifecycleLinks = fn (event LifecycleEvent) []OtelLifecycleLink

pub struct OtelLifecycleOptions {
pub mut:
	mode                    string             = lifecycle_mode_v1
	traces_endpoint         string             = otel_default_traces_endpoint
	metrics_endpoint        string             = otel_default_metrics_endpoint
	transport               OtelTransport      = otel_default_transport
	service_name            string             = 'praxo-core'
	clock                   OtelClock          = otel_default_clock
	include_correlation_ids bool
	timeout                 int                = 30
	links                   ?OtelLifecycleLinks
	span_links              []OtelLifecycleLink
	parent                  ?OtelSpanContext
	initial_parent          ?OtelSpanContext
	parent_traceparent      string
}

struct OtelActiveLifecycleSpan {
	trace_id       string
	span_id        string
	parent_span_id string
	started_at     i64
	attributes     []json2.Any
	links          []OtelLifecycleLink
}

@[heap]
pub struct OtelLifecycle {
pub mut:
	mode                    string        = lifecycle_mode_v1
	traces_endpoint         string
	metrics_endpoint        string
	service_name            string        = 'praxo-core'
	transport               OtelTransport = otel_default_transport
	clock                   OtelClock     = otel_default_clock
	include_correlation_ids bool
	timeout                 int = 30
	links                   ?OtelLifecycleLinks
	span_links              []OtelLifecycleLink
	last_error              string
	error_count             int
mut:
	active     map[string]OtelActiveLifecycleSpan
	sequence   u64
	parent     OtelSpanContext
	has_parent bool
}

pub fn new_otel_lifecycle(options OtelLifecycleOptions) !&OtelLifecycle {
	mode := if options.mode == '' { lifecycle_mode_v1 } else { options.mode }
	if mode != lifecycle_mode_v1 {
		return praxo_error(otel_lifecycle_mode_code, 'otel: lifecycle mode must be lifecycle-v1')
	}
	mut traces := options.traces_endpoint.trim_space()
	if traces == '' {
		traces = otel_default_traces_endpoint
	}
	mut metrics := options.metrics_endpoint.trim_space()
	if metrics == '' {
		metrics = otel_default_metrics_endpoint
	}
	mut parent := OtelSpanContext{}
	mut has_parent := false
	if configured := options.parent {
		if !ol_valid_span_context(configured) {
			return ol_invalid_traceparent()
		}
		parent = configured
		has_parent = true
	} else if configured := options.initial_parent {
		if !ol_valid_span_context(configured) {
			return ol_invalid_traceparent()
		}
		parent = configured
		has_parent = true
	} else if options.parent_traceparent.trim_space() != '' {
		parent = otel_w3c_parse_traceparent(options.parent_traceparent)!
		has_parent = true
	}
	service_name := if options.service_name != '' { options.service_name } else { 'praxo-core' }
	timeout := if options.timeout > 0 { options.timeout } else { 30 }
	return &OtelLifecycle{
		mode: mode
		traces_endpoint: traces
		metrics_endpoint: metrics
		service_name: service_name
		transport: options.transport
		clock: options.clock
		include_correlation_ids: options.include_correlation_ids
		timeout: timeout
		links: options.links
		span_links: options.span_links
		active: map[string]OtelActiveLifecycleSpan{}
		parent: parent
		has_parent: has_parent
	}
}

pub fn (mut lifecycle OtelLifecycle) lifecycle_observer() LifecycleObserver {
	return fn [mut lifecycle] (event LifecycleEvent) {
		lifecycle.observe(event)
	}
}

pub fn (mut lifecycle OtelLifecycle) observe(event LifecycleEvent) {
	if lifecycle.mode != lifecycle_mode_v1 {
		lifecycle.set_error(praxo_error(otel_lifecycle_mode_code, 'otel: lifecycle mode must be lifecycle-v1'))
		return
	}
	if event.phase == lifecycle_start {
		lifecycle.start_span(event)
	} else if event.phase == lifecycle_end {
		lifecycle.end_span(event)
	}
}

fn ol_lifecycle_key(kind string, run_id string, action_id string, attempt_id string) string {
	mut action := action_id
	mut attempt := attempt_id
	if kind == lifecycle_run {
		action = ''
		attempt = ''
	}
	if kind == lifecycle_model_action || kind == lifecycle_tool_action {
		attempt = ''
	}
	return '${kind}\x1f${run_id}\x1f${action}\x1f${attempt}'
}

pub fn otel_lifecycle_span_name(kind string) string {
	match kind {
		lifecycle_run { return 'agent.run' }
		lifecycle_policy { return 'policy.evaluate' }
		lifecycle_model_action { return 'model.generate' }
		lifecycle_model_attempt { return 'model.attempt' }
		lifecycle_tool_action { return 'tool.invoke' }
		lifecycle_tool_attempt { return 'tool.attempt' }
		else { return 'execution.unknown' }
	}
}

fn ol_all_zero_id(text string) bool {
	if text.len == 0 {
		return true
	}
	for byte in text.bytes() {
		if byte != `0` {
			return false
		}
	}
	return true
}

fn (mut lifecycle OtelLifecycle) new_trace_id(seed string) string {
	mut id := otel_stable_id('lc-trace-a:${seed}') + otel_stable_id('lc-trace-b:${seed}')
	if ol_all_zero_id(id) {
		id = '00000000000000000000000000000001'
	}
	return id
}

fn (mut lifecycle OtelLifecycle) new_span_id(seed string) string {
	lifecycle.sequence++
	id := otel_stable_id('lc-span:${lifecycle.sequence}:${seed}')
	if ol_all_zero_id(id) {
		return '0000000000000001'
	}
	return id
}

fn (lifecycle &OtelLifecycle) active_span(kind string, run_id string, action_id string) ?OtelActiveLifecycleSpan {
	key := ol_lifecycle_key(kind, run_id, action_id, '')
	if active := lifecycle.active[key] {
		return active
	}
	return none
}

fn (lifecycle &OtelLifecycle) find_parent(kind string, run_id string, action_id string) (OtelActiveLifecycleSpan, bool) {
	if kind == lifecycle_model_attempt {
		if parent := lifecycle.active_span(lifecycle_model_action, run_id, action_id) {
			return parent, true
		}
		return OtelActiveLifecycleSpan{}, false
	}
	if kind == lifecycle_tool_attempt {
		if parent := lifecycle.active_span(lifecycle_tool_action, run_id, action_id) {
			return parent, true
		}
		return OtelActiveLifecycleSpan{}, false
	}
	if kind == lifecycle_policy {
		if parent := lifecycle.active_span(lifecycle_model_action, run_id, action_id) {
			return parent, true
		}
		if parent := lifecycle.active_span(lifecycle_tool_action, run_id, action_id) {
			return parent, true
		}
		if parent := lifecycle.active_span(lifecycle_run, run_id, '') {
			return parent, true
		}
		return OtelActiveLifecycleSpan{}, false
	}
	if kind == lifecycle_model_action || kind == lifecycle_tool_action {
		if parent := lifecycle.active_span(lifecycle_run, run_id, '') {
			return parent, true
		}
		return OtelActiveLifecycleSpan{}, false
	}
	return OtelActiveLifecycleSpan{}, false
}

fn (lifecycle &OtelLifecycle) collect_links(event LifecycleEvent) []OtelLifecycleLink {
	mut links := []OtelLifecycleLink{}
	for link in lifecycle.span_links {
		if ol_valid_link(link) {
			links << link
		}
	}
	if callback := lifecycle.links {
		for link in callback(event) {
			if ol_valid_link(link) {
				links << link
			}
		}
	}
	return links
}

fn (mut lifecycle OtelLifecycle) start_span(event LifecycleEvent) {
	at := if event.at_ns > 0 { event.at_ns } else { lifecycle.clock() }
	key := ol_lifecycle_key(event.kind, event.run_id, event.action_id, event.attempt_id)
	mut parent := OtelSpanContext{}
	mut has_parent := false
	if event.kind == lifecycle_run {
		if lifecycle.has_parent {
			parent = lifecycle.parent
			has_parent = true
		}
	} else {
		found, ok := lifecycle.find_parent(event.kind, event.run_id, event.action_id)
		if ok {
			parent = OtelSpanContext{
				trace_id: found.trace_id
				span_id: found.span_id
				trace_flags: '01'
			}
			has_parent = true
		}
	}
	trace_id := if has_parent { parent.trace_id } else { lifecycle.new_trace_id(key) }
	span_id := lifecycle.new_span_id(key)
	parent_span_id := if has_parent { parent.span_id } else { '' }
	mut attributes := []json2.Any{}
	attributes << otel_attribute('praxo.lifecycle.kind', event.kind)
	attributes << otel_attribute('praxo.lifecycle.mode', lifecycle_mode_v1)
	if lifecycle.include_correlation_ids {
		if event.session_id != '' {
			attributes << otel_attribute('praxo.session.id', event.session_id)
		}
		if event.run_id != '' {
			attributes << otel_attribute('praxo.run.id', event.run_id)
		}
		if event.root_run_id != '' {
			attributes << otel_attribute('praxo.root_run.id', event.root_run_id)
		}
		if event.parent_run_id != '' {
			attributes << otel_attribute('praxo.parent_run.id', event.parent_run_id)
		}
		if event.action_id != '' {
			attributes << otel_attribute('praxo.action.id', event.action_id)
		}
		if event.attempt_id != '' {
			attributes << otel_attribute('praxo.attempt.id', event.attempt_id)
		}
	}
	links := lifecycle.collect_links(event)
	lifecycle.active[key] = OtelActiveLifecycleSpan{
		trace_id: trace_id
		span_id: span_id
		parent_span_id: parent_span_id
		started_at: at
		attributes: attributes
		links: links
	}
}

fn (mut lifecycle OtelLifecycle) end_span(event LifecycleEvent) {
	mut at := if event.at_ns > 0 { event.at_ns } else { lifecycle.clock() }
	key := ol_lifecycle_key(event.kind, event.run_id, event.action_id, event.attempt_id)
	active := lifecycle.active[key] or { return }
	lifecycle.active.delete(key)
	start_at := active.started_at
	if at < start_at {
		at = start_at
	}
	mut attributes := active.attributes.clone()
	attributes << otel_attribute('praxo.outcome', event.outcome)
	if failure := event.error {
		attributes << otel_attribute('praxo.error.code', failure.code)
		attributes << otel_attribute('praxo.error.category', failure.category)
		attributes << otel_attribute('praxo.error.operation', failure.operation)
	}
	mut span := map[string]json2.Any{}
	span['traceId'] = json2.Any(active.trace_id)
	span['spanId'] = json2.Any(active.span_id)
	if active.parent_span_id != '' {
		span['parentSpanId'] = json2.Any(active.parent_span_id)
	}
	span['name'] = json2.Any(otel_lifecycle_span_name(event.kind))
	span['kind'] = json2.Any(f64(1))
	span['startTimeUnixNano'] = json2.Any(start_at.str())
	span['endTimeUnixNano'] = json2.Any(at.str())
	span['attributes'] = json2.Any(attributes)
	span['status'] = json2.Any(ol_lifecycle_status(event))
	if active.links.len > 0 {
		mut links := []json2.Any{cap: active.links.len}
		for link in active.links {
			mut item := map[string]json2.Any{}
			item['traceId'] = json2.Any(link.trace_id)
			item['spanId'] = json2.Any(link.span_id)
			links << json2.Any(item)
		}
		span['links'] = json2.Any(links)
	}
	body := ol_span_body(lifecycle.service_name, span)
	lifecycle.emit(lifecycle.traces_endpoint, body)
	lifecycle.record_event_metrics(event, at - start_at, start_at, at)
}

fn ol_bounded_error_code(event LifecycleEvent) string {
	if failure := event.error {
		if failure.code != '' {
			return failure.code
		}
	}
	if event.outcome == lifecycle_outcome_timeout {
		return 'AGENT_DEADLINE_EXCEEDED'
	}
	return 'EXECUTION_FAILED'
}

fn ol_lifecycle_status(event LifecycleEvent) map[string]json2.Any {
	mut status := map[string]json2.Any{}
	if event.outcome == lifecycle_outcome_completed {
		status['code'] = json2.Any(f64(1))
		return status
	}
	if event.outcome == lifecycle_outcome_failed || event.outcome == lifecycle_outcome_timeout {
		status['code'] = json2.Any(f64(2))
		status['message'] = json2.Any(ol_bounded_error_code(event))
		return status
	}
	if event.outcome == lifecycle_outcome_cancelled {
		status['code'] = json2.Any(f64(2))
		status['message'] = json2.Any('AGENT_CANCELLED')
		return status
	}
	status['code'] = json2.Any(f64(0))
	return status
}

fn ol_span_body(service_name string, span map[string]json2.Any) string {
	mut spans := []json2.Any{}
	spans << json2.Any(span)
	mut scope := map[string]json2.Any{}
	scope['name'] = json2.Any('praxo-core')
	scope['spans'] = json2.Any(spans)
	mut scope_spans := []json2.Any{}
	scope_spans << json2.Any(scope)
	mut resource_attributes := []json2.Any{}
	resource_attributes << otel_attribute('service.name', service_name)
	mut resource := map[string]json2.Any{}
	resource['attributes'] = json2.Any(resource_attributes)
	mut resource_span := map[string]json2.Any{}
	resource_span['resource'] = json2.Any(resource)
	resource_span['scopeSpans'] = json2.Any(scope_spans)
	mut resource_spans := []json2.Any{}
	resource_spans << json2.Any(resource_span)
	mut envelope := map[string]json2.Any{}
	envelope['resourceSpans'] = json2.Any(resource_spans)
	return encode_json(json2.Any(envelope))
}

fn (lifecycle &OtelLifecycle) transport_for_timeout() OtelTransport {
	if lifecycle.transport == OtelTransport(otel_default_transport) {
		return otel_transport_for_timeout(lifecycle.timeout)
	}
	return lifecycle.transport
}

fn (mut lifecycle OtelLifecycle) set_error(value IError) {
	text := value.msg()
	lifecycle.last_error = if text.len > 512 { text[..512] } else { text }
	lifecycle.error_count++
}

fn (mut lifecycle OtelLifecycle) emit(endpoint string, body string) {
	if endpoint == '' {
		lifecycle.set_error(praxo_error('OTEL_URL', 'otel: endpoint is required'))
		return
	}
	mut headers := map[string]string{}
	headers['content-type'] = 'application/json'
	transport := lifecycle.transport_for_timeout()
	response := transport(endpoint, body, headers) or {
		lifecycle.set_error(praxo_error('OTEL_HTTP', 'otel request failed: ${err.msg()}'))
		return
	}
	if response.status >= 200 && response.status < 300 {
		return
	}
	detail := if response.body.len > 512 { response.body[..512] } else { response.body }
	lifecycle.set_error(praxo_error('OTEL_HTTP', 'otel: HTTP ${response.status}: ${detail}'))
}
