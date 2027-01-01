module praxo

import x.json2

fn c05_hex_value(byte u8) int {
	if byte >= `0` && byte <= `9` {
		return int(byte - `0`)
	}
	return int(byte - `a`) + 10
}

fn c05_validate_traceparent_any(value json2.Any) !map[string]json2.Any {
	text := c05_string_of(value) or { return error(correlation_invalid_code) }
	if c05_char_len(text) > 55 {
		return error(correlation_invalid_code)
	}
	if text.len != 55 {
		return error(correlation_invalid_code)
	}
	if text[0] != `0` || text[1] != `0` || text[2] != `-` || text[35] != `-` || text[52] != `-` {
		return error(correlation_invalid_code)
	}
	trace_id := text[3..35]
	if !c05_lower_hex_len(trace_id, 32) {
		return error(correlation_invalid_code)
	}
	span_id := text[36..52]
	if !c05_lower_hex_len(span_id, 16) {
		return error(correlation_invalid_code)
	}
	flags := text[53..55]
	if !c05_lower_hex_len(flags, 2) {
		return error(correlation_invalid_code)
	}
	if c05_all_zero_hex(trace_id) || c05_all_zero_hex(span_id) {
		return error(correlation_invalid_code)
	}
	flag_value := c05_hex_value(flags[0]) * 16 + c05_hex_value(flags[1])
	sampled := (flag_value & 1) == 1
	mut result := map[string]json2.Any{}
	result['version'] = json2.Any('00')
	result['traceId'] = json2.Any(trace_id)
	result['spanId'] = json2.Any(span_id)
	result['flags'] = json2.Any(flags)
	result['sampled'] = json2.Any(sampled)
	return result
}

pub fn correlation_validate_traceparent(value json2.Any) !json2.Any {
	return json2.Any(c05_validate_traceparent_any(value)!)
}

fn c05_format_traceparent_any(trace_value json2.Any, span_value json2.Any, flags_value json2.Any) !string {
	trace_id := c05_string_of(trace_value) or { return error(correlation_invalid_code) }
	if !c05_lower_hex_len(trace_id, 32) || c05_all_zero_hex(trace_id) {
		return error(correlation_invalid_code)
	}
	span_id := c05_string_of(span_value) or { return error(correlation_invalid_code) }
	if !c05_lower_hex_len(span_id, 16) || c05_all_zero_hex(span_id) {
		return error(correlation_invalid_code)
	}
	flags := c05_string_of(flags_value) or { return error(correlation_invalid_code) }
	if !c05_lower_hex_len(flags, 2) {
		return error(correlation_invalid_code)
	}
	value := '${c05_propagation_traceparent_version}-${trace_id}-${span_id}-${flags}'
	_ := c05_validate_traceparent_any(json2.Any(value))!
	return value
}

const c05_propagation_traceparent_version = '00'

pub fn correlation_format_traceparent(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	trace_id := c05_optional_field(data, 'trace_id')
	span_id := c05_optional_field(data, 'span_id')
	mut flags := json2.Any('01')
	if c05_has(data, 'flags') {
		flags = c05_get(data, 'flags')
	}
	return json2.Any(c05_format_traceparent_any(trace_id, span_id, flags)!)
}

fn c05_tracestate_key_valid(key string) bool {
	if key.len == 0 {
		return false
	}
	at_index := key.index('@') or {
		if key.len > 256 {
			return false
		}
		first := key[0]
		if !(first >= `a` && first <= `z`) {
			return false
		}
		for index in 1 .. key.len {
			byte := key[index]
			if !(c05_ascii_lower_alnum(byte) || byte == `_` || byte == `*` || byte == `/`
				|| byte == `:` || byte == `-`) {
				return false
			}
		}
		return true
	}
	tenant := key[..at_index]
	system := key[at_index + 1 ..]
	if tenant.len == 0 || system.len == 0 || system.len > 256 {
		return false
	}
	if !c05_ascii_lower_alnum(tenant[0]) {
		return false
	}
	for index in 1 .. tenant.len {
		byte := tenant[index]
		if !(c05_ascii_lower_alnum(byte) || byte == `_` || byte == `-`) {
			return false
		}
	}
	if !(system[0] >= `a` && system[0] <= `z`) {
		return false
	}
	for index in 1 .. system.len {
		byte := system[index]
		if !(c05_ascii_lower_alnum(byte) || byte == `_` || byte == `*` || byte == `-`) {
			return false
		}
	}
	return true
}

fn c05_tracestate_value_valid(text string) bool {
	if text.len == 0 {
		return false
	}
	for byte in text.bytes() {
		if byte < 0x20 || byte > 0x7e || byte == `,` || byte == `=` {
			return false
		}
	}
	return true
}

fn c05_validate_tracestate_any(value json2.Any) ![]json2.Any {
	if c05_is_null(value) {
		return []json2.Any{}
	}
	text := c05_string_of(value) or { return error(correlation_invalid_code) }
	if c05_has_control(text) {
		return error(correlation_invalid_code)
	}
	if text.len > c05_max_tracestate_bytes {
		return error(correlation_invalid_code)
	}
	if text.trim_space() == '' {
		return error(correlation_invalid_code)
	}
	members := text.split(',')
	if members.len > c05_max_tracestate_members {
		return error(correlation_invalid_code)
	}
	mut seen := map[string]bool{}
	mut parsed := []json2.Any{}
	for member in members {
		trimmed := member.trim_space()
		eq_index := trimmed.index('=') or { return error(correlation_invalid_code) }
		key := trimmed[..eq_index]
		val := trimmed[eq_index + 1 ..]
		if !c05_tracestate_key_valid(key) {
			return error(correlation_invalid_code)
		}
		if key in seen {
			return error(correlation_invalid_code)
		}
		if !c05_tracestate_value_valid(val) {
			return error(correlation_invalid_code)
		}
		if val.starts_with(' ') || val.ends_with(' ') {
			return error(correlation_invalid_code)
		}
		seen[key] = true
		mut item := map[string]json2.Any{}
		item['key'] = json2.Any(key)
		item['value'] = json2.Any(val)
		parsed << json2.Any(item)
	}
	return parsed
}

pub fn correlation_validate_tracestate(value json2.Any) !json2.Any {
	return json2.Any(c05_validate_tracestate_any(value)!)
}

fn c05_format_tracestate(members []json2.Any) string {
	mut parts := []string{cap: members.len}
	for member in members {
		item := c05_require_obj(member) or { continue }
		key := c05_string_of(c05_get_opt(item, 'key')) or { '' }
		value := c05_string_of(c05_get_opt(item, 'value')) or { '' }
		parts << '${key}=${value}'
	}
	return parts.join(',')
}

pub fn correlation_encode_observation(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	mut trace_id := c05_optional_field(data, 'trace_id')
	mut span_id := c05_optional_field(data, 'span_id')
	mut flags := json2.Any('01')
	if c05_has(data, 'flags') {
		flags = c05_get(data, 'flags')
	}
	tracestate := c05_optional_field(data, 'tracestate')
	traceparent := c05_optional_field(data, 'traceparent')
	if !c05_is_null(traceparent) {
		parsed := c05_validate_traceparent_any(traceparent)!
		if !c05_is_null(trace_id) || !c05_is_null(span_id) {
			return error(correlation_invalid_code)
		}
		trace_id = c05_clone_json(c05_get(parsed, 'traceId'))
		span_id = c05_clone_json(c05_get(parsed, 'spanId'))
		flags = c05_clone_json(c05_get(parsed, 'flags'))
	}
	traceparent_out := c05_format_traceparent_any(trace_id, span_id, flags)!
	mut headers := map[string]json2.Any{}
	headers['traceparent'] = json2.Any(traceparent_out)
	if !c05_is_null(tracestate) {
		parsed_state := c05_validate_tracestate_any(tracestate)!
		if parsed_state.len > 0 {
			headers['tracestate'] = json2.Any(c05_format_tracestate(parsed_state))
		}
	}
	return json2.Any(headers)
}

pub fn correlation_decode_observation(input json2.Any) !json2.Any {
	headers := c05_require_obj(input)!
	mut lowered := map[string]string{}
	for key, value in headers {
		text := c05_string_of(value) or { return error(correlation_invalid_code) }
		if c05_has_control(text) {
			return error(correlation_invalid_code)
		}
		lowered[key.to_lower()] = text
	}
	if 'traceparent' !in lowered {
		return error(correlation_invalid_code)
	}
	parsed := c05_validate_traceparent_any(json2.Any(lowered['traceparent']))!
	mut tracestate_result := json2.Any(json2.null)
	if 'tracestate' in lowered {
		parsed_state := c05_validate_tracestate_any(json2.Any(lowered['tracestate']))!
		if parsed_state.len > 0 {
			tracestate_result = json2.Any(c05_format_tracestate(parsed_state))
		}
	}
	mut result := map[string]json2.Any{}
	result['traceId'] = c05_clone_json(c05_get(parsed, 'traceId'))
	result['spanId'] = c05_clone_json(c05_get(parsed, 'spanId'))
	result['flags'] = c05_clone_json(c05_get(parsed, 'flags'))
	result['sampled'] = c05_clone_json(c05_get(parsed, 'sampled'))
	result['tracestate'] = tracestate_result
	return json2.Any(result)
}
