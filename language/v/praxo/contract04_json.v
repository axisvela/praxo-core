module praxo

import math
import strconv
import x.json2

pub struct Contract04JsonResult {
pub:
	value   json2.Any
	has_value bool
	code    string
	message string
}

struct C04JsonParser {
mut:
	text string
	pos  int
}

fn c04_json_error(code string, message string) IError {
	return error('${code}|${message}')
}

fn c04_valid_utf8(text string) bool {
	mut index := 0
	for index < text.len {
		first := text[index]
		if first < 0x80 {
			index++
			continue
		}
		mut extra := 0
		mut code := u32(0)
		if (first & u8(0xE0)) == u8(0xC0) {
			extra = 1
			code = u32(first & u8(0x1F))
		} else if (first & u8(0xF0)) == u8(0xE0) {
			extra = 2
			code = u32(first & u8(0x0F))
		} else if (first & u8(0xF8)) == u8(0xF0) {
			extra = 3
			code = u32(first & u8(0x07))
		} else {
			return false
		}
		index++
		for _ in 0 .. extra {
			if index >= text.len || (text[index] & u8(0xC0)) != u8(0x80) {
				return false
			}
			code = (code << 6) | u32(text[index] & u8(0x3F))
			index++
		}
		if extra == 1 && code < 0x80 {
			return false
		}
		if extra == 2 && (code < 0x800 || (code >= 0xD800 && code <= 0xDFFF)) {
			return false
		}
		if extra == 3 && (code < 0x10000 || code > 0x10FFFF) {
			return false
		}
	}
	return true
}

fn (p &C04JsonParser) is_space(ch u8) bool {
	return ch == 32 || ch == 9 || ch == 10 || ch == 13
}

fn (p &C04JsonParser) is_digit(ch u8) bool {
	return ch >= 48 && ch <= 57
}

fn (mut p C04JsonParser) skip_space() {
	for p.pos < p.text.len && p.is_space(p.text[p.pos]) {
		p.pos++
	}
}

fn (mut p C04JsonParser) parse_literal(literal string, value json2.Any) !json2.Any {
	for ch in literal.bytes() {
		if p.pos >= p.text.len || p.text[p.pos] != ch {
			return c04_json_error('CONFIG_JSON_INVALID', 'invalid literal')
		}
		p.pos++
	}
	return value
}

fn c04_append_utf8(mut out_buf []u8, code u32) {
	if code <= 0x7F {
		out_buf << u8(code)
	} else if code <= 0x7FF {
		out_buf << u8(0xC0 | (code >> 6))
		out_buf << u8(0x80 | (code & 0x3F))
	} else if code <= 0xFFFF {
		out_buf << u8(0xE0 | (code >> 12))
		out_buf << u8(0x80 | ((code >> 6) & 0x3F))
		out_buf << u8(0x80 | (code & 0x3F))
	} else {
		out_buf << u8(0xF0 | (code >> 18))
		out_buf << u8(0x80 | ((code >> 12) & 0x3F))
		out_buf << u8(0x80 | ((code >> 6) & 0x3F))
		out_buf << u8(0x80 | (code & 0x3F))
	}
}

fn (mut p C04JsonParser) hex4() !u32 {
	if p.pos + 4 > p.text.len {
		return c04_json_error('CONFIG_JSON_INVALID', 'invalid unicode escape')
	}
	mut value := u32(0)
	for _ in 0 .. 4 {
		ch := p.text[p.pos]
		p.pos++
		mut digit := u32(0)
		if ch >= 48 && ch <= 57 {
			digit = u32(ch - 48)
		} else if ch >= 65 && ch <= 70 {
			digit = u32(ch - 65 + 10)
		} else if ch >= 97 && ch <= 102 {
			digit = u32(ch - 97 + 10)
		} else {
			return c04_json_error('CONFIG_JSON_INVALID', 'invalid unicode escape')
		}
		value = value * 16 + digit
	}
	return value
}

fn (mut p C04JsonParser) parse_string() !string {
	if p.pos >= p.text.len || p.text[p.pos] != `"` {
		return c04_json_error('CONFIG_JSON_INVALID', 'expected string')
	}
	p.pos++
	mut out_buf := []u8{}
	for p.pos < p.text.len {
		ch := p.text[p.pos]
		p.pos++
		if ch == `"` {
			return out_buf.bytestr()
		}
		if ch == `\\` {
			if p.pos >= p.text.len {
				return c04_json_error('CONFIG_JSON_INVALID', 'unterminated escape')
			}
			esc := p.text[p.pos]
			p.pos++
			match esc {
				`"` { out_buf << `"` }
				`\\` { out_buf << `\\` }
				`/` { out_buf << `/` }
				`b` { out_buf << u8(8) }
				`f` { out_buf << u8(12) }
				`n` { out_buf << `\n` }
				`r` { out_buf << `\r` }
				`t` { out_buf << `\t` }
				`u` {
					mut code := p.hex4()!
					if code >= 0xD800 && code <= 0xDBFF {
						if p.pos + 2 > p.text.len || p.text[p.pos] != `\\` ||
							p.text[p.pos + 1] != `u` {
							return c04_json_error('CONFIG_JSON_INVALID', 'unpaired surrogate')
						}
						p.pos += 2
						low := p.hex4()!
						if low < 0xDC00 || low > 0xDFFF {
							return c04_json_error('CONFIG_JSON_INVALID', 'unpaired surrogate')
						}
						code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
					} else if code >= 0xDC00 && code <= 0xDFFF {
						return c04_json_error('CONFIG_JSON_INVALID', 'unpaired surrogate')
					}
					c04_append_utf8(mut out_buf, code)
				}
				else {
					return c04_json_error('CONFIG_JSON_INVALID', 'invalid escape sequence')
				}
			}
			continue
		}
		if ch < 0x20 {
			return c04_json_error('CONFIG_JSON_INVALID', 'unescaped control character')
		}
		out_buf << ch
	}
	return c04_json_error('CONFIG_JSON_INVALID', 'unterminated string')
}

fn c04_parse_i64(token string) !i64 {
	if token.len == 0 {
		return c04_json_error('CONFIG_JSON_INVALID', 'invalid number')
	}
	mut negative := false
	mut index := 0
	if token[0] == `-` {
		negative = true
		index = 1
	}
	if index >= token.len {
		return c04_json_error('CONFIG_JSON_INVALID', 'invalid number')
	}
	mut value := i64(0)
	for index < token.len {
		ch := token[index]
		if ch < `0` || ch > `9` {
			return c04_json_error('CONFIG_JSON_INVALID', 'invalid number')
		}
		digit := i64(ch - `0`)
		if value > 9_007_199_254_740_991 / 10 {
			return c04_json_error('CONFIG_JSON_INVALID', 'integer exceeds exact JSON range')
		}
		value = value * 10 + digit
		if value > 9_007_199_254_740_991 {
			return c04_json_error('CONFIG_JSON_INVALID', 'integer exceeds exact JSON range')
		}
		index++
	}
	return if negative { -value } else { value }
}

fn (mut p C04JsonParser) parse_number() !json2.Any {
	start := p.pos
	if p.pos < p.text.len && p.text[p.pos] == `-` {
		p.pos++
	}
	if p.pos >= p.text.len {
		return c04_json_error('CONFIG_JSON_INVALID', 'invalid number')
	}
	if p.text[p.pos] == `0` {
		p.pos++
	} else if p.text[p.pos] >= `1` && p.text[p.pos] <= `9` {
		p.pos++
		for p.pos < p.text.len && p.is_digit(p.text[p.pos]) {
			p.pos++
		}
	} else {
		return c04_json_error('CONFIG_JSON_INVALID', 'invalid number')
	}
	mut is_float := false
	if p.pos < p.text.len && p.text[p.pos] == `.` {
		is_float = true
		p.pos++
		if p.pos >= p.text.len || !p.is_digit(p.text[p.pos]) {
			return c04_json_error('CONFIG_JSON_INVALID', 'invalid fraction')
		}
		for p.pos < p.text.len && p.is_digit(p.text[p.pos]) {
			p.pos++
		}
	}
	if p.pos < p.text.len && (p.text[p.pos] == `e` || p.text[p.pos] == `E`) {
		is_float = true
		p.pos++
		if p.pos < p.text.len && (p.text[p.pos] == `+` || p.text[p.pos] == `-`) {
			p.pos++
		}
		if p.pos >= p.text.len || !p.is_digit(p.text[p.pos]) {
			return c04_json_error('CONFIG_JSON_INVALID', 'invalid exponent')
		}
		for p.pos < p.text.len && p.is_digit(p.text[p.pos]) {
			p.pos++
		}
	}
	token := p.text[start..p.pos]
	if !is_float {
		return json2.Any(c04_parse_i64(token)!)
	}
	number := strconv.atof64(token) or {
		return c04_json_error('CONFIG_JSON_INVALID', 'invalid floating number')
	}
	if !math.is_finite(number) {
		return c04_json_error('CONFIG_JSON_INVALID', 'non-finite number is not allowed')
	}
	return json2.Any(number)
}

fn (mut p C04JsonParser) parse_value(depth int) !json2.Any {
	if depth > contract04_max_json_depth {
		return c04_json_error('CONFIG_JSON_INVALID', 'maximum nesting depth exceeded')
	}
	p.skip_space()
	if p.pos >= p.text.len {
		return c04_json_error('CONFIG_JSON_INVALID', 'unexpected end of input')
	}
	ch := p.text[p.pos]
	if ch == `{` {
		return p.parse_object(depth + 1)
	}
	if ch == `[` {
		return p.parse_array(depth + 1)
	}
	if ch == `"` {
		return json2.Any(p.parse_string()!)
	}
	if ch == `t` {
		return p.parse_literal('true', json2.Any(true))
	}
	if ch == `f` {
		return p.parse_literal('false', json2.Any(false))
	}
	if ch == `n` {
		return p.parse_literal('null', json2.null)
	}
	if ch == `-` || p.is_digit(ch) {
		return p.parse_number()
	}
	return c04_json_error('CONFIG_JSON_INVALID', 'unexpected character in JSON input')
}

fn (mut p C04JsonParser) parse_object(depth int) !json2.Any {
	p.pos++
	mut out_obj := map[string]json2.Any{}
	mut seen := map[string]bool{}
	p.skip_space()
	if p.pos < p.text.len && p.text[p.pos] == `}` {
		p.pos++
		return json2.Any(out_obj)
	}
	for {
		p.skip_space()
		if p.pos >= p.text.len || p.text[p.pos] != `"` {
			return c04_json_error('CONFIG_JSON_INVALID', 'object key must be a string')
		}
		key := p.parse_string()!
		if key in seen {
			return c04_json_error('CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key')
		}
		seen[key] = true
		p.skip_space()
		if p.pos >= p.text.len || p.text[p.pos] != `:` {
			return c04_json_error('CONFIG_JSON_INVALID', 'expected colon after object key')
		}
		p.pos++
		out_obj[key] = p.parse_value(depth)!
		p.skip_space()
		if p.pos >= p.text.len {
			return c04_json_error('CONFIG_JSON_INVALID', 'unterminated object')
		}
		sep := p.text[p.pos]
		p.pos++
		if sep == `}` {
			return json2.Any(out_obj)
		}
		if sep != `,` {
			return c04_json_error('CONFIG_JSON_INVALID', 'expected comma or object end')
		}
	}
	return json2.Any(out_obj)
}

fn (mut p C04JsonParser) parse_array(depth int) !json2.Any {
	p.pos++
	mut out_arr := []json2.Any{}
	p.skip_space()
	if p.pos < p.text.len && p.text[p.pos] == `]` {
		p.pos++
		return json2.Any(out_arr)
	}
	for {
		out_arr << p.parse_value(depth)!
		p.skip_space()
		if p.pos >= p.text.len {
			return c04_json_error('CONFIG_JSON_INVALID', 'unterminated array')
		}
		sep := p.text[p.pos]
		p.pos++
		if sep == `]` {
			return json2.Any(out_arr)
		}
		if sep != `,` {
			return c04_json_error('CONFIG_JSON_INVALID', 'expected comma or array end')
		}
	}
	return json2.Any(out_arr)
}

pub fn contract04_parse_strict_any(text string) Contract04JsonResult {
	if text.len > contract04_max_input_bytes {
		return Contract04JsonResult{code: 'CONFIG_JSON_TOO_LARGE', message: 'configuration exceeds the input limit'}
	}
	if !c04_valid_utf8(text) {
		return Contract04JsonResult{code: 'CONFIG_JSON_INVALID_UTF8', message: 'input is not valid UTF-8'}
	}
	mut parser := C04JsonParser{text: text}
	parser.skip_space()
	value := parser.parse_value(0) or {
		parts := err.msg().split('|')
		code := if parts.len > 0 { parts[0] } else { 'CONFIG_JSON_INVALID' }
		message := if parts.len > 1 { parts[1..].join('|') } else { err.msg() }
		return Contract04JsonResult{code: code, message: message}
	}
	parser.skip_space()
	if parser.pos != text.len {
		return Contract04JsonResult{code: 'CONFIG_JSON_TRAILING', message: 'trailing data after JSON value'}
	}
	return Contract04JsonResult{value: value, has_value: true}
}

pub fn contract04_parse_strict_document(text string) Contract04JsonResult {
	parsed := contract04_parse_strict_any(text)
	if parsed.code != '' {
		return parsed
	}
	if !(parsed.value is map[string]json2.Any) {
		return Contract04JsonResult{code: 'CONFIG_JSON_NOT_OBJECT', message: 'configuration must be a JSON object'}
	}
	return parsed
}
