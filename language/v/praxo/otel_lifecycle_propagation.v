module praxo

import x.json2

pub const otel_invalid_traceparent_code = 'OTEL_INVALID_TRACEPARENT'

pub struct OtelSpanContext {
pub:
	trace_id    string
	span_id     string
	trace_flags string = '01'
	trace_state string
}

pub struct OtelLifecycleLink {
pub:
	trace_id string
	span_id  string
}

pub struct OtelW3CPropagator {}

pub fn new_otel_w3c_propagator() OtelW3CPropagator {
	return OtelW3CPropagator{}
}

fn ol_invalid_traceparent() IError {
	return praxo_error(otel_invalid_traceparent_code, 'otel: invalid traceparent')
}

fn ol_has_control(text string) bool {
	for byte in text.bytes() {
		if byte < 32 || byte == 127 {
			return true
		}
	}
	return false
}

fn ol_lower_hex_len(text string, length int) bool {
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

fn ol_all_zero_hex(text string) bool {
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

fn ol_valid_trace_id(text string) bool {
	return ol_lower_hex_len(text, 32) && !ol_all_zero_hex(text)
}

fn ol_valid_span_id(text string) bool {
	return ol_lower_hex_len(text, 16) && !ol_all_zero_hex(text)
}

fn ol_valid_trace_state(text string) bool {
	if text == '' || text.trim_space() == '' {
		return false
	}
	if ol_has_control(text) {
		return false
	}
	_ := c05_validate_tracestate_any(json2.Any(text)) or { return false }
	return true
}

fn ol_valid_span_context(context OtelSpanContext) bool {
	if !ol_valid_trace_id(context.trace_id) || !ol_valid_span_id(context.span_id) {
		return false
	}
	flags := if context.trace_flags == '' { '01' } else { context.trace_flags }
	if !ol_lower_hex_len(flags, 2) {
		return false
	}
	return ol_valid_trace_state(context.trace_state)
}

fn ol_valid_link(link OtelLifecycleLink) bool {
	return ol_valid_trace_id(link.trace_id) && ol_valid_span_id(link.span_id)
}

fn ol_parse_traceparent(text string) !OtelSpanContext {
	if ol_has_control(text) || text.len != 55 {
		return ol_invalid_traceparent()
	}
	if text[0] != `0` || text[1] != `0` || text[2] != `-` || text[35] != `-` || text[52] != `-` {
		return ol_invalid_traceparent()
	}
	trace_id := text[3..35]
	span_id := text[36..52]
	flags := text[53..55]
	if !ol_valid_trace_id(trace_id) || !ol_valid_span_id(span_id) || !ol_lower_hex_len(flags, 2) {
		return ol_invalid_traceparent()
	}
	return OtelSpanContext{
		trace_id: trace_id
		span_id: span_id
		trace_flags: flags
	}
}

fn ol_format_traceparent(context OtelSpanContext) !string {
	if !ol_valid_span_context(context) {
		return ol_invalid_traceparent()
	}
	flags := if context.trace_flags == '' { '01' } else { context.trace_flags }
	return '00-${context.trace_id}-${context.span_id}-${flags}'
}

pub fn otel_w3c_traceparent(context OtelSpanContext) !string {
	return ol_format_traceparent(context)
}

pub fn otel_w3c_parse_traceparent(value string) !OtelSpanContext {
	return ol_parse_traceparent(value)
}

pub fn otel_w3c_inject(context OtelSpanContext) !map[string]string {
	mut headers := map[string]string{}
	if context.trace_id == '' && context.span_id == '' {
		return headers
	}
	if !ol_valid_span_context(context) {
		return ol_invalid_traceparent()
	}
	headers['traceparent'] = ol_format_traceparent(context)!
	if context.trace_state != '' {
		headers['tracestate'] = context.trace_state
	}
	return headers
}

pub fn otel_w3c_extract(headers map[string]string) !OtelSpanContext {
	mut traceparent := ''
	mut tracestate := ''
	mut has_trace_state := false
	for key, value in headers {
		if ol_has_control(value) || ol_has_control(key) {
			return ol_invalid_traceparent()
		}
		lowered := key.to_lower()
		if lowered == 'traceparent' {
			traceparent = value
		} else if lowered == 'tracestate' {
			tracestate = value
			has_trace_state = true
		}
	}
	if tracestate != '' || has_trace_state {
		if !ol_valid_trace_state(tracestate) {
			return ol_invalid_traceparent()
		}
	}
	if traceparent == '' {
		return OtelSpanContext{}
	}
	mut context := ol_parse_traceparent(traceparent)!
	if has_trace_state {
		context = OtelSpanContext{
			trace_id: context.trace_id
			span_id: context.span_id
			trace_flags: context.trace_flags
			trace_state: tracestate
		}
	}
	return context
}

pub fn (propagator OtelW3CPropagator) inject(context OtelSpanContext) map[string]string {
	_ = propagator
	return otel_w3c_inject(context) or { map[string]string{} }
}

pub fn (propagator OtelW3CPropagator) extract(headers map[string]string) !OtelSpanContext {
	_ = propagator
	return otel_w3c_extract(headers)
}
