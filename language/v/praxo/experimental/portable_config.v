module experimental

import x.json2

pub enum PortableStatus {
	ok
	invalid_json
	invalid_schema
	invalid_semantics
}

pub struct PortableReport {
pub mut:
	code string
	path string
}

pub struct PortableConfig {
pub mut:
	root            json2.Any
	local_id        string
	app_name        string
	app_description string
	model_id        string
	log_level       string
	profile_mode    string
	profile_effort  string
}

pub type ExtensionKnown = fn (identifier string) bool

pub struct ValidateResult {
pub:
	status PortableStatus
	report PortableReport
}

pub struct LoadResult {
pub:
	status PortableStatus
	config PortableConfig
	report PortableReport
}

struct Scanner {
mut:
	text    string
	pos     int
	objects [][]string
}

fn is_space(ch u8) bool {
	return ch == ` ` || ch == `\t` || ch == `\n` || ch == `\r`
}

fn is_alnum(ch u8) bool {
	return (ch >= `0` && ch <= `9`) || (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`)
}

fn is_digit(ch u8) bool {
	return ch >= `0` && ch <= `9`
}

fn is_hex_digit(ch u8) bool {
	return is_digit(ch) || (ch >= `a` && ch <= `f`) || (ch >= `A` && ch <= `F`)
}

fn skip_whitespace(mut scanner Scanner) {
	for scanner.pos < scanner.text.len {
		if !is_space(scanner.text[scanner.pos]) {
			break
		}
		scanner.pos++
	}
}

fn scan_string(mut scanner Scanner) ?string {
	if scanner.pos >= scanner.text.len || scanner.text[scanner.pos] != `"` {
		return none
	}
	scanner.pos++
	mut output := ''
	for scanner.pos < scanner.text.len {
		ch := scanner.text[scanner.pos]
		scanner.pos++
		if ch == `"` {
			return output
		}
		if ch != `\\` {
			output += ch.ascii_str()
			continue
		}
		if scanner.pos >= scanner.text.len {
			return none
		}
		escape := scanner.text[scanner.pos]
		scanner.pos++
		if escape == `u` {
			if scanner.pos + 4 > scanner.text.len {
				return none
			}
			for index in 0 .. 4 {
				if !is_hex_digit(scanner.text[scanner.pos + index]) {
					return none
				}
			}
			output += scanner.text[scanner.pos..scanner.pos + 4]
			scanner.pos += 4
		} else if escape == `"` || escape == `\\` || escape == `/` || escape == `b`
			|| escape == `f` || escape == `n` || escape == `r` || escape == `t` {
			output += escape.ascii_str()
		} else {
			return none
		}
	}
	return none
}

fn scan_object(mut scanner Scanner) bool {
	scanner.pos++
	scanner.objects << []string{}
	skip_whitespace(mut scanner)
	if scanner.pos < scanner.text.len && scanner.text[scanner.pos] == `}` {
		scanner.pos++
		scanner.objects.pop()
		return true
	}
	for {
		skip_whitespace(mut scanner)
		key := scan_string(mut scanner) or { return false }
		last := scanner.objects.len - 1
		for existing in scanner.objects[last] {
			if existing == key {
				return false
			}
		}
		scanner.objects[last] << key
		skip_whitespace(mut scanner)
		if scanner.pos >= scanner.text.len || scanner.text[scanner.pos] != `:` {
			return false
		}
		scanner.pos++
		if !scan_value(mut scanner) {
			return false
		}
		skip_whitespace(mut scanner)
		if scanner.pos >= scanner.text.len {
			return false
		}
		if scanner.text[scanner.pos] == `,` {
			scanner.pos++
			continue
		}
		if scanner.text[scanner.pos] == `}` {
			scanner.pos++
			scanner.objects.pop()
			return true
		}
		return false
	}
	return false
}

fn scan_array(mut scanner Scanner) bool {
	scanner.pos++
	skip_whitespace(mut scanner)
	if scanner.pos < scanner.text.len && scanner.text[scanner.pos] == `]` {
		scanner.pos++
		return true
	}
	for {
		if !scan_value(mut scanner) {
			return false
		}
		skip_whitespace(mut scanner)
		if scanner.pos >= scanner.text.len {
			return false
		}
		if scanner.text[scanner.pos] == `,` {
			scanner.pos++
			continue
		}
		if scanner.text[scanner.pos] == `]` {
			scanner.pos++
			return true
		}
		return false
	}
	return false
}

fn scan_value(mut scanner Scanner) bool {
	skip_whitespace(mut scanner)
	if scanner.pos >= scanner.text.len {
		return false
	}
	ch := scanner.text[scanner.pos]
	if ch == `"` {
		scan_string(mut scanner) or { return false }
		return true
	}
	if ch == `{` {
		return scan_object(mut scanner)
	}
	if ch == `[` {
		return scan_array(mut scanner)
	}
	if ch == `t` {
		if scanner.pos + 4 > scanner.text.len || scanner.text[scanner.pos..scanner.pos + 4] != 'true' {
			return false
		}
		scanner.pos += 4
		return true
	}
	if ch == `f` {
		if scanner.pos + 5 > scanner.text.len || scanner.text[scanner.pos..scanner.pos + 5] != 'false' {
			return false
		}
		scanner.pos += 5
		return true
	}
	if ch == `n` {
		if scanner.pos + 4 > scanner.text.len || scanner.text[scanner.pos..scanner.pos + 4] != 'null' {
			return false
		}
		scanner.pos += 4
		return true
	}
	start := scanner.pos
	if ch == `-` {
		scanner.pos++
	}
	for scanner.pos < scanner.text.len && is_digit(scanner.text[scanner.pos]) {
		scanner.pos++
	}
	if scanner.pos < scanner.text.len && scanner.text[scanner.pos] == `.` {
		scanner.pos++
		for scanner.pos < scanner.text.len && is_digit(scanner.text[scanner.pos]) {
			scanner.pos++
		}
	}
	if scanner.pos < scanner.text.len && (scanner.text[scanner.pos] == `e` || scanner.text[scanner.pos] == `E`) {
		scanner.pos++
		if scanner.pos < scanner.text.len && (scanner.text[scanner.pos] == `+` || scanner.text[scanner.pos] == `-`) {
			scanner.pos++
		}
		for scanner.pos < scanner.text.len && is_digit(scanner.text[scanner.pos]) {
			scanner.pos++
		}
	}
	return scanner.pos > start
}

fn valid_utf8(text string) bool {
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

fn is_object(value json2.Any) bool {
	return value is map[string]json2.Any
}

fn is_array(value json2.Any) bool {
	return value is []json2.Any
}

fn is_null(value json2.Any) bool {
	return value is json2.Null
}

fn as_object(value json2.Any) map[string]json2.Any {
	if value is map[string]json2.Any {
		return value
	}
	return map[string]json2.Any{}
}

fn as_array(value json2.Any) []json2.Any {
	if value is []json2.Any {
		return value
	}
	return []json2.Any{}
}

fn has_field(value json2.Any, key string) bool {
	if value is map[string]json2.Any {
		return key in value
	}
	return false
}

fn get_field(value json2.Any, key string) json2.Any {
	if value is map[string]json2.Any {
		return value[key] or { json2.Any(json2.Null{}) }
	}
	return json2.Any(json2.Null{})
}

fn text_at(value json2.Any, key string) string {
	item := get_field(value, key)
	if item is string {
		return item
	}
	return ''
}

fn only_keys(value json2.Any, allowed []string) bool {
	if value is map[string]json2.Any {
		for key, _ in value {
			if key !in allowed {
				return false
			}
		}
		return true
	}
	return false
}

fn token_text(text string) bool {
	if text.len == 0 {
		return false
	}
	return !is_space(text[0]) && !is_space(text[text.len - 1])
}

fn ident_segment(text string, start int, length int) bool {
	if length <= 0 {
		return false
	}
	for index in 0 .. length {
		ch := text[start + index]
		if !is_alnum(ch) && ch != `_` {
			return false
		}
	}
	return true
}

fn id_text(text string) bool {
	if text.len < 3 {
		return false
	}
	mut version_index := -1
	for index in 0 .. text.len - 2 {
		if text[index] == `.` && text[index + 1] == `v` && is_digit(text[index + 2]) {
			version_index = index
		}
	}
	if version_index <= 0 {
		return false
	}
	dot := text.index('.') or { -1 }
	if dot < 0 || dot >= version_index {
		return false
	}
	for index in version_index + 2 .. text.len {
		if !is_digit(text[index]) {
			return false
		}
	}
	mut start := 0
	for index in 0 .. version_index + 1 {
		if index == version_index || text[index] == `.` {
			if !ident_segment(text, start, index - start) {
				return false
			}
			start = index + 1
		}
	}
	return true
}

fn model_text(text string) bool {
	if text.len == 0 || !is_alnum(text[0]) {
		return false
	}
	for index in 1 .. text.len {
		ch := text[index]
		if !is_alnum(ch) && ch != `.` && ch != `_` && ch != `:` && ch != `/` && ch != `-` {
			return false
		}
	}
	return true
}

fn tool_text(text string) bool {
	if text.len == 0 {
		return false
	}
	for ch in text.bytes() {
		if !is_alnum(ch) && ch != `_` && ch != `.` && ch != `:` && ch != `-` {
			return false
		}
	}
	return true
}

fn enum_value(value json2.Any, values []string) bool {
	if value is string {
		return value in values
	}
	return false
}

fn schema_fail(mut report PortableReport, path string) bool {
	report.code = 'INVALID_SCHEMA'
	report.path = path
	return false
}

fn semantics_fail(mut report PortableReport, path string) bool {
	report.code = 'INVALID_SEMANTICS'
	report.path = path
	return false
}

fn schema_app(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'app') {
		return schema_fail(mut report, 'app')
	}
	app := get_field(root, 'app')
	if !only_keys(app, ['name', 'description']) {
		return schema_fail(mut report, 'app')
	}
	if !token_text(text_at(app, 'name')) {
		return schema_fail(mut report, 'app.name')
	}
	if has_field(app, 'description') && !(get_field(app, 'description') is string) {
		return schema_fail(mut report, 'app.description')
	}
	return true
}

fn schema_model(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'model') {
		return schema_fail(mut report, 'model')
	}
	model := get_field(root, 'model')
	if !only_keys(model, ['id', 'params']) {
		return schema_fail(mut report, 'model')
	}
	if !model_text(text_at(model, 'id')) {
		return schema_fail(mut report, 'model.id')
	}
	if has_field(model, 'params') {
		params := get_field(model, 'params')
		if !is_object(params) {
			return schema_fail(mut report, 'model.params')
		}
		for _, value in as_object(params) {
			if is_object(value) || is_array(value) || is_null(value) {
				return schema_fail(mut report, 'model.params')
			}
		}
	}
	return true
}

fn schema_tools(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'tools') {
		return true
	}
	tools := get_field(root, 'tools')
	if !is_array(tools) {
		return schema_fail(mut report, 'tools')
	}
	for tool in as_array(tools) {
		if !only_keys(tool, ['name', 'description', 'inputSchema', 'approval']) {
			return schema_fail(mut report, 'tools')
		}
		if !tool_text(text_at(tool, 'name')) {
			return schema_fail(mut report, 'tools[].name')
		}
		if has_field(tool, 'description') && !(get_field(tool, 'description') is string) {
			return schema_fail(mut report, 'tools[].description')
		}
		if has_field(tool, 'inputSchema') {
			schema := get_field(tool, 'inputSchema')
			if !is_object(schema) && !is_array(schema) && !(schema is bool) {
				return schema_fail(mut report, 'tools[].inputSchema')
			}
		}
		if has_field(tool, 'approval') && !is_object(get_field(tool, 'approval')) {
			return schema_fail(mut report, 'tools[].approval')
		}
	}
	return true
}

fn schema_mcp(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'mcp_servers') {
		return true
	}
	servers := get_field(root, 'mcp_servers')
	if !is_object(servers) {
		return schema_fail(mut report, 'mcp_servers')
	}
	for _, entry in as_object(servers) {
		if !only_keys(entry, ['ref', 'transport']) {
			return schema_fail(mut report, 'mcp_servers')
		}
		if !token_text(text_at(entry, 'ref')) {
			return schema_fail(mut report, 'mcp_servers[].ref')
		}
		if has_field(entry, 'transport') {
			transport := get_field(entry, 'transport')
			if !enum_value(transport, ['stdio', 'http', 'sse']) {
				return schema_fail(mut report, 'mcp_servers[].transport')
			}
		}
	}
	return true
}

fn schema_policy(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'policy') {
		return true
	}
	policy := get_field(root, 'policy')
	if !only_keys(policy, ['file']) {
		return schema_fail(mut report, 'policy')
	}
	if has_field(policy, 'file') && !(get_field(policy, 'file') is string) {
		return schema_fail(mut report, 'policy.file')
	}
	return true
}

fn schema_observability(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'observability') {
		return true
	}
	observability := get_field(root, 'observability')
	if !only_keys(observability, ['log_level']) {
		return schema_fail(mut report, 'observability')
	}
	if has_field(observability, 'log_level') {
		level := get_field(observability, 'log_level')
		if !enum_value(level, ['debug', 'info', 'warn', 'error']) {
			return schema_fail(mut report, 'observability.log_level')
		}
	}
	return true
}

fn schema_profile(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'profile') {
		return true
	}
	profile := get_field(root, 'profile')
	if !only_keys(profile, ['mode', 'effort']) {
		return schema_fail(mut report, 'profile')
	}
	if has_field(profile, 'mode') {
		mode := get_field(profile, 'mode')
		if !enum_value(mode, ['neutral', 'react', 'reflexion']) {
			return schema_fail(mut report, 'profile.mode')
		}
	}
	if has_field(profile, 'effort') {
		effort := get_field(profile, 'effort')
		if !enum_value(effort, ['low', 'medium', 'high']) {
			return schema_fail(mut report, 'profile.effort')
		}
	}
	return true
}

fn schema_extensions(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'extensions') {
		return true
	}
	extensions := get_field(root, 'extensions')
	if !is_array(extensions) {
		return schema_fail(mut report, 'extensions')
	}
	for extension in as_array(extensions) {
		if !only_keys(extension, ['id', 'required', 'config']) {
			return schema_fail(mut report, 'extensions')
		}
		if !id_text(text_at(extension, 'id')) {
			return schema_fail(mut report, 'extensions[].id')
		}
		if has_field(extension, 'required') && !(get_field(extension, 'required') is bool) {
			return schema_fail(mut report, 'extensions[].required')
		}
	}
	return true
}

fn schema_root(root json2.Any, mut report PortableReport) bool {
	if !only_keys(root, ['localId', 'core_config_version', 'app', 'model',
		'tools', 'policy', 'mcp_servers', 'observability', 'extensions', 'profile']) {
		return schema_fail(mut report, 'config')
	}
	if !token_text(text_at(root, 'localId')) {
		return schema_fail(mut report, 'localId')
	}
	if text_at(root, 'core_config_version') != '1.0' {
		return schema_fail(mut report, 'core_config_version')
	}
	if !schema_app(root, mut report) {
		return false
	}
	if !schema_model(root, mut report) {
		return false
	}
	if !schema_tools(root, mut report) {
		return false
	}
	if !schema_mcp(root, mut report) {
		return false
	}
	if !schema_policy(root, mut report) {
		return false
	}
	if !schema_observability(root, mut report) {
		return false
	}
	if !schema_profile(root, mut report) {
		return false
	}
	return schema_extensions(root, mut report)
}

fn semantics_tools(root json2.Any, mut report PortableReport) bool {
	if !has_field(root, 'tools') {
		return true
	}
	mut names := []string{}
	for tool in as_array(get_field(root, 'tools')) {
		name := text_at(tool, 'name')
		if name in names {
			return schema_fail(mut report, 'tools[].name')
		}
		names << name
	}
	return true
}

fn semantics_identity(root json2.Any, mut report PortableReport) bool {
	if has_field(root, 'app') && text_at(get_field(root, 'app'), 'name') == text_at(root, 'localId') {
		return semantics_fail(mut report, 'app.name')
	}
	return true
}

fn semantics_extensions(root json2.Any, known ?ExtensionKnown, mut report PortableReport) bool {
	if !has_field(root, 'extensions') {
		return true
	}
	mut identifiers := []string{}
	for extension in as_array(get_field(root, 'extensions')) {
		identifier := text_at(extension, 'id')
		if identifier in identifiers {
			return semantics_fail(mut report, 'extensions[].id')
		}
		identifiers << identifier
		required := !has_field(extension, 'required') || get_field(extension, 'required') == json2.Any(true)
		if required {
			mut accepted := false
			if handler := known {
				accepted = handler(identifier)
			}
			if !accepted {
				return semantics_fail(mut report, 'extensions[].id')
			}
		}
	}
	return true
}

pub fn validate(text string, known ?ExtensionKnown) ValidateResult {
	if !valid_utf8(text) {
		return ValidateResult{
			status: PortableStatus.invalid_json
			report: PortableReport{
				code: 'INVALID_JSON'
				path: 'config'
			}
		}
	}
	mut scanner := Scanner{
		text: text
	}
	if !scan_value(mut scanner) {
		return ValidateResult{
			status: PortableStatus.invalid_json
			report: PortableReport{
				code: 'INVALID_JSON'
				path: 'config'
			}
		}
	}
	skip_whitespace(mut scanner)
	if scanner.pos != text.len {
		return ValidateResult{
			status: PortableStatus.invalid_json
			report: PortableReport{
				code: 'INVALID_JSON'
				path: 'config'
			}
		}
	}
	root := json2.decode[json2.Any](text) or {
		return ValidateResult{
			status: PortableStatus.invalid_json
			report: PortableReport{
				code: 'INVALID_JSON'
				path: 'config'
			}
		}
	}
	mut report := PortableReport{}
	if !schema_root(root, mut report) {
		return ValidateResult{
			status: PortableStatus.invalid_schema
			report: report
		}
	}
	if !semantics_tools(root, mut report) {
		return ValidateResult{
			status: PortableStatus.invalid_schema
			report: report
		}
	}
	if !semantics_identity(root, mut report) {
		return ValidateResult{
			status: PortableStatus.invalid_semantics
			report: report
		}
	}
	if !semantics_extensions(root, known, mut report) {
		return ValidateResult{
			status: PortableStatus.invalid_semantics
			report: report
		}
	}
	return ValidateResult{
		status: PortableStatus.ok
		report: report
	}
}

pub fn load(text string, known ?ExtensionKnown) LoadResult {
	checked := validate(text, known)
	if checked.status != PortableStatus.ok {
		return LoadResult{
			status: checked.status
			report: checked.report
		}
	}
	root := json2.decode[json2.Any](text) or {
		return LoadResult{
			status: PortableStatus.invalid_json
			report: checked.report
		}
	}
	app := get_field(root, 'app')
	model := get_field(root, 'model')
	observability := get_field(root, 'observability')
	profile := get_field(root, 'profile')
	return LoadResult{
		status: PortableStatus.ok
		report: checked.report
		config: PortableConfig{
			root: root
			local_id: text_at(root, 'localId')
			app_name: text_at(app, 'name')
			app_description: text_at(app, 'description')
			model_id: text_at(model, 'id')
			log_level: text_at(observability, 'log_level')
			profile_mode: text_at(profile, 'mode')
			profile_effort: text_at(profile, 'effort')
		}
	}
}

pub fn allows_tool(config PortableConfig, name string) bool {
	if !has_field(config.root, 'tools') {
		return false
	}
	for tool in as_array(get_field(config.root, 'tools')) {
		if text_at(tool, 'name') == name {
			return true
		}
	}
	return false
}
