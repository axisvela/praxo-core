module praxo

import crypto.sha256
import encoding.hex
import x.json2

pub const spec_version = '0.5.0'
pub const contract04_spec_version = '0.4.0'
pub const contract04_sdk_version = '0.23.0'
pub const contract04_legacy_spec_version = '0.3.0'
pub const contract04_api_version = 'praxo.config/v1'
pub const contract04_max_input_bytes = 1_048_576
pub const contract04_max_portable_int = 2_147_483_647
pub const contract04_max_json_depth = 128
pub const contract04_cleanup_failed = 'CONFIG_CLEANUP_FAILED'
pub const contract04_cleanup_incomplete = 'CONFIG_CLEANUP_INCOMPLETE'

pub struct Contract04Diagnostic {
pub:
	stage   string
	code    string
	path    string
	message string
}

pub fn contract04_diag(stage string, code string, path string, message string) Contract04Diagnostic {
	return Contract04Diagnostic{stage: stage, code: code, path: path, message: message}
}

pub fn contract04_diagnostic_pair(value Contract04Diagnostic) string {
	return '${value.stage}/${value.code}'
}

fn c04_stage_rank(stage string) int {
	match stage {
		'parse' { return 0 }
		'schema' { return 1 }
		'semantics' { return 2 }
		'binding' { return 3 }
		'run' { return 4 }
		else { return 9 }
	}
}

fn c04_diag_less(left Contract04Diagnostic, right Contract04Diagnostic) bool {
	left_rank := c04_stage_rank(left.stage)
	right_rank := c04_stage_rank(right.stage)
	if left_rank != right_rank {
		return left_rank < right_rank
	}
	if left.path != right.path {
		return left.path < right.path
	}
	return left.code < right.code
}

pub fn contract04_sort_diagnostics(items []Contract04Diagnostic) []Contract04Diagnostic {
	mut result := items.clone()
	for index := 1; index < result.len; index++ {
		current := result[index]
		mut position := index
		for position > 0 && c04_diag_less(current, result[position - 1]) {
			result[position] = result[position - 1]
			position--
		}
		result[position] = current
	}
	return result
}

pub fn contract04_sha256_hex(bytes []u8) string {
	return hex.encode(sha256.sum(bytes))
}

pub fn contract04_sha256_text(text string) string {
	return contract04_sha256_hex(text.bytes())
}

pub fn contract04_copy_json(value json2.Any) json2.Any {
	if value is map[string]json2.Any {
		mut result := map[string]json2.Any{}
		for key, item in value {
			result[key] = contract04_copy_json(item)
		}
		return json2.Any(result)
	}
	if value is []json2.Any {
		mut result := []json2.Any{cap: value.len}
		for item in value {
			result << contract04_copy_json(item)
		}
		return json2.Any(result)
	}
	return value
}

pub fn contract04_merge_json(target json2.Any, patch json2.Any) json2.Any {
	if target is map[string]json2.Any && patch is map[string]json2.Any {
		mut result := contract04_copy_json(target) as map[string]json2.Any
		for key, value in patch {
			if value is map[string]json2.Any {
				if existing := result[key] {
					if existing is map[string]json2.Any {
						result[key] = contract04_merge_json(existing, value)
						continue
					}
				}
			}
			result[key] = contract04_copy_json(value)
		}
		return json2.Any(result)
	}
	return contract04_copy_json(patch)
}

pub fn contract04_promote_contract(text string) string {
	return text.replace('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
}

pub fn contract04_replace_bytes(data []u8, needle []u8, replacement []u8) []u8 {
	if needle.len == 0 {
		return data.clone()
	}
	mut result := []u8{}
	mut index := 0
	for index < data.len {
		if index + needle.len <= data.len {
			mut matched := true
			for offset in 0 .. needle.len {
				if data[index + offset] != needle[offset] {
					matched = false
					break
				}
			}
			if matched {
				result << replacement
				index += needle.len
				continue
			}
		}
		result << data[index]
		index++
	}
	return result
}

pub fn contract04_object(value json2.Any) map[string]json2.Any {
	if value is map[string]json2.Any {
		return value
	}
	return map[string]json2.Any{}
}

pub fn contract04_array(value json2.Any) []json2.Any {
	if value is []json2.Any {
		return value
	}
	return []json2.Any{}
}

pub fn contract04_field(value json2.Any, key string) json2.Any {
	if value is map[string]json2.Any {
		return value[key] or { json2.null }
	}
	return json2.null
}

pub fn contract04_has(value json2.Any, key string) bool {
	if value is map[string]json2.Any {
		return key in value
	}
	return false
}

pub fn contract04_string_field(value json2.Any, key string, fallback string) string {
	item := contract04_field(value, key)
	if item is string {
		return item
	}
	return fallback
}

pub fn contract04_bool_field(value json2.Any, key string, fallback bool) bool {
	item := contract04_field(value, key)
	if item is bool {
		return item
	}
	return fallback
}

pub fn contract04_string_array(value json2.Any) []string {
	mut result := []string{}
	if value is []json2.Any {
		for item in value {
			if item is string {
				result << item
			}
		}
	}
	return result
}

pub fn contract04_portable_int(value json2.Any, minimum i64) bool {
	if value is i64 {
		return value >= minimum && value <= i64(contract04_max_portable_int)
	}
	if value is int {
		return i64(value) >= minimum && i64(value) <= i64(contract04_max_portable_int)
	}
	if value is i32 {
		return i64(value) >= minimum && i64(value) <= i64(contract04_max_portable_int)
	}
	if value is i16 {
		return i64(value) >= minimum && i64(value) <= i64(contract04_max_portable_int)
	}
	if value is i8 {
		return i64(value) >= minimum && i64(value) <= i64(contract04_max_portable_int)
	}
	if value is u64 {
		return minimum <= 0 && value <= u64(contract04_max_portable_int)
	}
	if value is u32 {
		return i64(value) >= minimum && i64(value) <= i64(contract04_max_portable_int)
	}
	if value is u16 {
		return i64(value) >= minimum && i64(value) <= i64(contract04_max_portable_int)
	}
	if value is u8 {
		return i64(value) >= minimum && i64(value) <= i64(contract04_max_portable_int)
	}
	if value is f64 {
		truncated := i64(value)
		if f64(truncated) != value {
			return false
		}
		return truncated >= minimum && truncated <= i64(contract04_max_portable_int)
	}
	return false
}

pub fn contract04_int_value(value json2.Any, fallback i64) i64 {
	if value is i64 {
		return value
	}
	if value is int {
		return i64(value)
	}
	if value is i32 {
		return i64(value)
	}
	if value is i16 {
		return i64(value)
	}
	if value is i8 {
		return i64(value)
	}
	if value is u64 {
		return i64(value)
	}
	if value is u32 {
		return i64(value)
	}
	if value is u16 {
		return i64(value)
	}
	if value is u8 {
		return i64(value)
	}
	if value is f64 {
		return i64(value)
	}
	return fallback
}
