module spec05suite

import praxo
import x.json2

struct LifecycleCapture05 {
mut:
	events        []praxo.LifecycleEvent
	trace_bodies  []string
	metric_bodies []string
	trace_calls   int
	metric_calls  int
	failing       bool
	fail_status   int
}

fn lc05_transport(mut capture LifecycleCapture05) praxo.OtelTransport {
	return fn [mut capture] (endpoint string, body string, headers map[string]string) !praxo.OtelResponse {
		if (headers['content-type'] or { '' }) != 'application/json' {
			return error('missing content-type')
		}
		if endpoint.ends_with('/v1/traces') {
			capture.trace_bodies << body
			capture.trace_calls++
		} else if endpoint.ends_with('/v1/metrics') {
			capture.metric_bodies << body
			capture.metric_calls++
		} else {
			return error('unexpected endpoint')
		}
		if capture.failing {
			return praxo.OtelResponse{status: capture.fail_status, body: 'unavailable secret-body'}
		}
		return praxo.OtelResponse{status: 200}
	}
}

fn lc05_attr(span map[string]json2.Any, key string) string {
	for item in praxo.get_array(json2.Any(span), 'attributes') {
		attribute := praxo.as_object(item)
		if (praxo.get_string(attribute, 'key') or { '' }) == key {
			value := praxo.as_object(attribute['value'] or { json2.Any('') })
			return praxo.get_string(value, 'stringValue') or { '' }
		}
	}
	return ''
}

fn lc05_collect_spans(bodies []string) []map[string]json2.Any {
	mut out := []map[string]json2.Any{}
	for body in bodies {
		envelope := praxo.parse_json(body) or { panic(err) }
		for resource_span in praxo.get_array(envelope, 'resourceSpans') {
			resource := praxo.as_object(resource_span)
			for scope_span in praxo.get_array(resource, 'scopeSpans') {
				scope := praxo.as_object(scope_span)
				for span in praxo.get_array(scope, 'spans') {
					out << praxo.as_object(span)
				}
			}
		}
	}
	return out
}

fn lc05_named(spans []map[string]json2.Any, name string) []map[string]json2.Any {
	mut out := []map[string]json2.Any{}
	for span in spans {
		if (praxo.get_string(json2.Any(span), 'name') or { '' }) == name {
			out << span
		}
	}
	return out
}

fn lc05_status_code(span map[string]json2.Any) int {
	status := praxo.as_object(span['status'] or { json2.Any(map[string]json2.Any{}) })
	return praxo.get_int(status, 'code', -1)
}

fn lc05_span_id(span map[string]json2.Any) string {
	return praxo.get_string(json2.Any(span), 'spanId') or { '' }
}

fn lc05_parent_id(span map[string]json2.Any) string {
	return praxo.get_string(json2.Any(span), 'parentSpanId') or { '' }
}

fn lc05_hex_len(text string, length int) bool {
	if text.len != length {
		return false
	}
	for byte in text.bytes() {
		if !((byte >= `0` && byte <= `9`) || (byte >= `a` && byte <= `f`)) {
			return false
		}
	}
	return true
}

fn lc05_nonzero_hex(text string) bool {
	for byte in text.bytes() {
		if byte != `0` {
			return true
		}
	}
	return false
}

fn lc05_count_events(events []praxo.LifecycleEvent, kind string, phase string, outcome string) int {
	mut count := 0
	for event in events {
		if event.kind == kind && event.phase == phase && event.outcome == outcome {
			count++
		}
	}
	return count
}
