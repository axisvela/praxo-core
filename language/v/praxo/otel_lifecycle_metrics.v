module praxo

import x.json2

pub fn otel_lifecycle_validate_metric_labels(metric_name string, labels map[string]string) !map[string]string {
	mut allowed := []string{}
	mut required := []string{}
	if metric_name == otel_lifecycle_metric_runs || metric_name == otel_lifecycle_metric_duration {
		allowed = ['outcome', 'code', 'category', 'operation']
		required = ['outcome']
	} else if metric_name == otel_lifecycle_metric_attempts {
		allowed = ['kind', 'outcome']
		required = ['kind', 'outcome']
	} else {
		return praxo_error('AGENT_INVALID_OPTIONS', 'execution: unknown lifecycle metric: ${metric_name}')
	}
	for key, value in labels {
		if key !in allowed {
			return praxo_error('AGENT_INVALID_OPTIONS', 'execution: unbounded metric label: ${key}')
		}
		if value == '' || value.len > 128 || ol_has_control(value) {
			return praxo_error('AGENT_INVALID_OPTIONS', 'execution: invalid metric label value: ${key}')
		}
	}
	for field in required {
		if field !in labels {
			return praxo_error('AGENT_INVALID_OPTIONS', 'execution: missing metric label: ${field}')
		}
	}
	if 'outcome' in labels {
		outcome := labels['outcome'] or { '' }
		if outcome !in [
			lifecycle_outcome_completed, lifecycle_outcome_policy_denied,
			lifecycle_outcome_failed, lifecycle_outcome_cancelled,
			lifecycle_outcome_timeout, lifecycle_outcome_unknown,
		] {
			return praxo_error('AGENT_INVALID_OPTIONS', 'execution: invalid metric outcome label')
		}
	}
	if metric_name == otel_lifecycle_metric_attempts {
		kind := labels['kind'] or { '' }
		if kind !in [lifecycle_model_attempt, lifecycle_tool_attempt] {
			return praxo_error('AGENT_INVALID_OPTIONS', 'execution: invalid metric attempt kind label')
		}
	}
	return labels.clone()
}

fn ol_metric_body(service_name string, metric_name string, labels map[string]string, value f64,
	start_stamp i64, stamp i64) string {
	mut attributes := []json2.Any{}
	for key in labels.keys() {
		attributes << otel_attribute(key, labels[key] or { '' })
	}
	mut point := map[string]json2.Any{}
	point['attributes'] = json2.Any(attributes)
	point['startTimeUnixNano'] = json2.Any(start_stamp.str())
	point['timeUnixNano'] = json2.Any(stamp.str())
	mut data_points := []json2.Any{}
	data_points << json2.Any(point)
	mut metric := map[string]json2.Any{}
	metric['name'] = json2.Any(metric_name)
	if metric_name == otel_lifecycle_metric_duration {
		point['count'] = json2.Any('1')
		point['sum'] = json2.Any(value)
		point['bucketCounts'] = json2.Any([json2.Any('1')])
		point['explicitBounds'] = json2.Any([]json2.Any{})
		mut histogram := map[string]json2.Any{}
		histogram['dataPoints'] = json2.Any(data_points)
		histogram['aggregationTemporality'] = json2.Any(f64(2))
		metric['description'] = json2.Any('Execution run duration')
		metric['unit'] = json2.Any('s')
		metric['histogram'] = json2.Any(histogram)
	} else {
		point['asInt'] = json2.Any('1')
		mut sum := map[string]json2.Any{}
		sum['dataPoints'] = json2.Any(data_points)
		sum['aggregationTemporality'] = json2.Any(f64(2))
		sum['isMonotonic'] = json2.Any(true)
		if metric_name == otel_lifecycle_metric_runs {
			metric['description'] = json2.Any('Execution runs with bounded outcome labels')
			metric['unit'] = json2.Any('{run}')
		} else {
			metric['description'] = json2.Any('Model and tool attempts with bounded labels')
			metric['unit'] = json2.Any('{attempt}')
		}
		metric['sum'] = json2.Any(sum)
	}
	mut metrics_list := []json2.Any{}
	metrics_list << json2.Any(metric)
	mut scope := map[string]json2.Any{}
	scope['name'] = json2.Any('praxo-core')
	mut scope_metrics := map[string]json2.Any{}
	scope_metrics['scope'] = json2.Any(scope)
	scope_metrics['metrics'] = json2.Any(metrics_list)
	mut scope_metrics_list := []json2.Any{}
	scope_metrics_list << json2.Any(scope_metrics)
	mut resource_attributes := []json2.Any{}
	resource_attributes << otel_attribute('service.name', service_name)
	mut resource := map[string]json2.Any{}
	resource['attributes'] = json2.Any(resource_attributes)
	mut resource_metric := map[string]json2.Any{}
	resource_metric['resource'] = json2.Any(resource)
	resource_metric['scopeMetrics'] = json2.Any(scope_metrics_list)
	mut resource_metrics := []json2.Any{}
	resource_metrics << json2.Any(resource_metric)
	mut envelope := map[string]json2.Any{}
	envelope['resourceMetrics'] = json2.Any(resource_metrics)
	return encode_json(json2.Any(envelope))
}

pub fn (mut lifecycle OtelLifecycle) record_metric(metric_name string, labels map[string]string,
	value f64) ! {
	bounded := otel_lifecycle_validate_metric_labels(metric_name, labels)!
	stamp := lifecycle.clock()
	body := ol_metric_body(lifecycle.service_name, metric_name, bounded, value, stamp, stamp)
	lifecycle.post_metric(body)!
}

fn (mut lifecycle OtelLifecycle) record_metric_at(metric_name string, labels map[string]string,
	value f64, start_stamp i64, stamp i64) {
	bounded := otel_lifecycle_validate_metric_labels(metric_name, labels) or {
		lifecycle.set_error(err)
		return
	}
	body := ol_metric_body(lifecycle.service_name, metric_name, bounded, value, start_stamp, stamp)
	lifecycle.post_metric(body) or { lifecycle.set_error(err) }
}

fn (mut lifecycle OtelLifecycle) post_metric(body string) ! {
	if lifecycle.metrics_endpoint == '' {
		return praxo_error('OTEL_URL', 'otel: endpoint is required')
	}
	mut headers := map[string]string{}
	headers['content-type'] = 'application/json'
	transport := lifecycle.transport_for_timeout()
	response := transport(lifecycle.metrics_endpoint, body, headers) or {
		return praxo_error('OTEL_HTTP', 'otel request failed: ${err.msg()}')
	}
	if response.status >= 200 && response.status < 300 {
		return
	}
	detail := if response.body.len > 512 { response.body[..512] } else { response.body }
	return praxo_error('OTEL_HTTP', 'otel: HTTP ${response.status}: ${detail}')
}

fn (mut lifecycle OtelLifecycle) record_event_metrics(event LifecycleEvent, duration_ns i64,
	start_stamp i64, stamp i64) {
	if event.kind == lifecycle_run {
		mut labels := {'outcome': event.outcome}
		if failure := event.error {
			labels['code'] = failure.code
			labels['category'] = failure.category
			labels['operation'] = failure.operation
		}
		lifecycle.record_metric_at(otel_lifecycle_metric_runs, labels, 1.0, start_stamp, stamp)
		mut seconds := f64(duration_ns) / 1_000_000_000.0
		if seconds < 0 {
			seconds = 0
		}
		lifecycle.record_metric_at(otel_lifecycle_metric_duration, labels, seconds, start_stamp, stamp)
		return
	}
	if event.kind == lifecycle_model_attempt || event.kind == lifecycle_tool_attempt {
		labels := {
			'kind':    event.kind
			'outcome': event.outcome
		}
		lifecycle.record_metric_at(otel_lifecycle_metric_attempts, labels, 1.0, stamp, stamp)
	}
}
