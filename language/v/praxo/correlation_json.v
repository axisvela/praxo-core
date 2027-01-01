module praxo

import math
import x.json2

pub const correlation_spec_version = '0.5.0'
pub const correlation_invalid_code = 'AGENT_CORRELATION_INVALID'
pub const correlation_conflict_code = 'AGENT_CORRELATION_CONFLICT'

const c05_max_snapshot_bytes = 4096
const c05_max_envelope_bytes = 4096
const c05_max_domain_refs = 32
const c05_max_causal_links = 16
const c05_max_ref_id_length = 256
const c05_max_ref_version_length = 64
const c05_max_id_length = 128
const c05_max_session_id_length = 128
const c05_max_tracestate_bytes = 512
const c05_max_tracestate_members = 32
const c05_max_propagation_causal_links = 8
const c05_max_worker_envelope_domain_refs = 8

const c05_propagation_version = '0.5.0'
const c05_propagation_kind = 'praxo/correlation'
const c05_mcp_meta_key = 'praxo.correlation/0.5.0'

const c05_ref_types = [
	'scope', 'correlation', 'session', 'process', 'checkpoint', 'run', 'event',
	'namespace', 'registryAgent', 'principal', 'instance', 'policyEvaluation',
	'policyDecision', 'approval', 'grant', 'humanDecision', 'effect', 'receipt',
	'operation', 'twin', 'assertion', 'snapshot', 'sandbox', 'external',
]

const c05_snapshot_fields = [
	'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', 'sessionId',
	'scopeRef', 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef',
	'domainRefs', 'causalLinks',
]

const c05_string_fields = ['runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', 'sessionId']

const c05_envelope_keys = [
	'kind', 'version', 'runId', 'rootRunId', 'sessionId', 'correlationRef',
	'sessionRef', 'processRef', 'checkpointRef', 'domainRefs', 'causalLinks',
]

const c05_world_state_kinds = ['observed', 'reported', 'derived', 'inferred', 'predicted', 'simulated']
const c05_world_basis_statuses = ['ready', 'stale', 'unknown', 'conflicted']
const c05_real_basis_allowed_kinds = ['observed', 'reported', 'derived']
const c05_effect_certainties = ['not-started', 'proven-no-effect', 'committed', 'unknown']

fn c05_invalid() IError {
	return error(correlation_invalid_code)
}

fn c05_conflict() IError {
	return error(correlation_conflict_code)
}

fn c05_is_null(value json2.Any) bool {
	return value is json2.Null
}

fn c05_has(m map[string]json2.Any, key string) bool {
	return key in m
}

fn c05_get(m map[string]json2.Any, key string) json2.Any {
	return m[key] or { json2.null }
}

fn c05_get_opt(m map[string]json2.Any, key string) json2.Any {
	if !c05_has(m, key) {
		return json2.null
	}
	return c05_get(m, key)
}

fn c05_optional_field(raw map[string]json2.Any, key string) json2.Any {
	if !c05_has(raw, key) {
		return json2.null
	}
	value := c05_get(raw, key)
	if c05_is_null(value) {
		return json2.null
	}
	return value
}

fn c05_string_of(value json2.Any) ?string {
	if value is string {
		return value as string
	}
	return none
}

fn c05_bool_of(value json2.Any) ?bool {
	if value is bool {
		return value as bool
	}
	return none
}

fn c05_obj_of(value json2.Any) ?map[string]json2.Any {
	if value is map[string]json2.Any {
		return value as map[string]json2.Any
	}
	return none
}

fn c05_arr_of(value json2.Any) ?[]json2.Any {
	if value is []json2.Any {
		return value as []json2.Any
	}
	return none
}

fn c05_require_obj(value json2.Any) !map[string]json2.Any {
	if value is map[string]json2.Any {
		return value as map[string]json2.Any
	}
	return error(correlation_invalid_code)
}

fn c05_require_arr(value json2.Any) ![]json2.Any {
	if value is []json2.Any {
		return value as []json2.Any
	}
	return error(correlation_invalid_code)
}

fn c05_truthy(value json2.Any) bool {
	if value is json2.Null {
		return false
	}
	if value is bool {
		return value as bool
	}
	if value is string {
		return (value as string).len > 0
	}
	if value is []json2.Any {
		return (value as []json2.Any).len > 0
	}
	if value is map[string]json2.Any {
		return (value as map[string]json2.Any).len > 0
	}
	if number := praxo.as_f64(value) {
		return number != 0.0
	}
	return true
}

fn c05_has_control(text string) bool {
	for byte in text.bytes() {
		if byte < 32 || byte == 127 {
			return true
		}
	}
	return false
}

fn c05_char_len(text string) int {
	mut count := 0
	for byte in text.bytes() {
		if (byte & 0xc0) != 0x80 {
			count++
		}
	}
	return count
}

fn c05_ascii_lower_alnum(byte u8) bool {
	return (byte >= `a` && byte <= `z`) || (byte >= `0` && byte <= `9`)
}

fn c05_ascii_upper_lower_alnum(byte u8) bool {
	return (byte >= `a` && byte <= `z`) || (byte >= `A` && byte <= `Z`) || (byte >= `0` && byte <= `9`)
}

fn c05_ref_source_valid(text string) bool {
	if text.len == 0 || text.len > 64 {
		return false
	}
	first := text[0]
	if !c05_ascii_lower_alnum(first) {
		return false
	}
	for index in 1 .. text.len {
		byte := text[index]
		if !(c05_ascii_lower_alnum(byte) || byte == `.` || byte == `_` || byte == `-`) {
			return false
		}
	}
	return true
}

fn c05_ref_type_valid(text string) bool {
	if text.len == 0 || text.len > 64 {
		return false
	}
	first := text[0]
	if !(first >= `a` && first <= `z`) {
		return false
	}
	for index in 1 .. text.len {
		if !c05_ascii_upper_lower_alnum(text[index]) {
			return false
		}
	}
	return true
}

fn c05_id_valid(text string) bool {
	if text.len == 0 || text.len > c05_max_id_length {
		return false
	}
	for byte in text.bytes() {
		if !(c05_ascii_upper_lower_alnum(byte) || byte == `.` || byte == `_` || byte == `:` || byte == `-`) {
			return false
		}
	}
	return true
}

fn c05_lower_hex_len(text string, length int) bool {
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

fn c05_all_zero_hex(text string) bool {
	for byte in text.bytes() {
		if byte != `0` {
			return false
		}
	}
	return true
}

fn c05_valid_id_str(text string) !string {
	if text.len == 0 || text != text.trim_space() {
		return error(correlation_invalid_code)
	}
	if c05_char_len(text) > c05_max_id_length || c05_has_control(text) {
		return error(correlation_invalid_code)
	}
	if !c05_id_valid(text) {
		return error(correlation_invalid_code)
	}
	return text
}

fn c05_valid_id(value json2.Any) !string {
	text := c05_string_of(value) or { return error(correlation_invalid_code) }
	return c05_valid_id_str(text)!
}

fn c05_clone_json(value json2.Any) json2.Any {
	if value is map[string]json2.Any {
		raw := value as map[string]json2.Any
		mut out := map[string]json2.Any{}
		for key, item in raw {
			out[key] = c05_clone_json(item)
		}
		return json2.Any(out)
	}
	if value is []json2.Any {
		raw := value as []json2.Any
		mut out := []json2.Any{cap: raw.len}
		for item in raw {
			out << c05_clone_json(item)
		}
		return json2.Any(out)
	}
	return value
}

fn c05_escape_string(text string) string {
	mut out := []u8{}
	out << `"`
	for byte in text.bytes() {
		if byte == `"` {
			out << `\\`
			out << `"`
		} else if byte == `\\` {
			out << `\\`
			out << `\\`
		} else if byte == 8 {
			out << `\\`
			out << `b`
		} else if byte == 12 {
			out << `\\`
			out << `f`
		} else if byte == 10 {
			out << `\\`
			out << `n`
		} else if byte == 13 {
			out << `\\`
			out << `r`
		} else if byte == 9 {
			out << `\\`
			out << `t`
		} else if byte < 32 {
			out << `\\`
			out << `u`
			out << `0`
			out << `0`
			out << c05_hex_lower(byte >> 4)
			out << c05_hex_lower(byte & 0x0f)
		} else {
			out << byte
		}
	}
	out << `"`
	return out.bytestr()
}

fn c05_hex_lower(nibble u8) u8 {
	if nibble < 10 {
		return `0` + nibble
	}
	return `a` + (nibble - 10)
}

fn c05_format_number(number f64) string {
	if math.is_finite(number) && math.abs(number) < 9007199254740992.0 {
		truncated := i64(number)
		if f64(truncated) == number {
			return truncated.str()
		}
	}
	return number.str()
}

fn c05_number_json(value json2.Any) string {
	if value is f64 {
		return c05_format_number(value as f64)
	}
	if value is f32 {
		return c05_format_number(f64(value as f32))
	}
	if value is i64 {
		return (value as i64).str()
	}
	if value is int {
		return (value as int).str()
	}
	if value is i32 {
		return (value as i32).str()
	}
	if value is i16 {
		return (value as i16).str()
	}
	if value is i8 {
		return (value as i8).str()
	}
	if value is u64 {
		return (value as u64).str()
	}
	if value is u32 {
		return (value as u32).str()
	}
	if value is u16 {
		return (value as u16).str()
	}
	if value is u8 {
		return (value as u8).str()
	}
	return 'null'
}

fn c05_canonical_json(value json2.Any) string {
	if value is json2.Null {
		return 'null'
	}
	if value is bool {
		if value as bool {
			return 'true'
		}
		return 'false'
	}
	if value is string {
		return c05_escape_string(value as string)
	}
	if value is []json2.Any {
		raw := value as []json2.Any
		mut parts := []string{cap: raw.len}
		for item in raw {
			parts << c05_canonical_json(item)
		}
		return '[' + parts.join(',') + ']'
	}
	if value is map[string]json2.Any {
		raw := value as map[string]json2.Any
		mut keys := raw.keys()
		keys.sort()
		mut parts := []string{cap: keys.len}
		for key in keys {
			item := raw[key] or { json2.null }
			parts << c05_escape_string(key) + ':' + c05_canonical_json(item)
		}
		return '{' + parts.join(',') + '}'
	}
	return c05_number_json(value)
}

fn c05_byte_len(value json2.Any) int {
	return c05_canonical_json(value).len
}

fn c05_as_int_strict(value json2.Any) ?i64 {
	if value is bool || value is string || value is json2.Null {
		return none
	}
	number := praxo.as_f64(value) or { return none }
	if !math.is_finite(number) {
		return none
	}
	if number > 9007199254740992.0 || number < -9007199254740992.0 {
		return none
	}
	truncated := i64(number)
	if f64(truncated) != number {
		return none
	}
	return truncated
}

fn c05_ref_key(ref map[string]json2.Any) string {
	source := c05_string_of(c05_get_opt(ref, 'source')) or { '' }
	rtype := c05_string_of(c05_get_opt(ref, 'type')) or { '' }
	id := c05_string_of(c05_get_opt(ref, 'id')) or { '' }
	version := c05_string_of(c05_get_opt(ref, 'version')) or { '' }
	return '${source.len}:${source}|${rtype.len}:${rtype}|${id.len}:${id}|${version.len}:${version}'
}

fn c05_link_key(link map[string]json2.Any) string {
	ltype := c05_string_of(c05_get_opt(link, 'type')) or { '' }
	target := c05_obj_of(c05_get_opt(link, 'target')) or { map[string]json2.Any{} }
	return '${ltype.len}:${ltype}|' + c05_ref_key(target)
}

fn c05_json_equals(left json2.Any, right json2.Any) bool {
	return praxo.json_equals(left, right)
}
