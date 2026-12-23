module portableshared

import x.json2

pub const shared_api_version = 'praxo.config/v1'
pub const shared_contract_version = '0.3.0'
pub const shared_default_max_steps = 8
pub const shared_max_input_bytes = 1_048_576
pub const shared_max_depth = 64

pub struct Diagnostic {
pub:
	stage string
	code  string
	path  string
}

pub struct ParsedDocument {
pub:
	root        json2.Any
	diagnostics []Diagnostic
}

fn diag(stage string, code string, path string) Diagnostic {
	return Diagnostic{
		stage: stage
		code: code
		path: path
	}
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

fn has_at(text string, prefix string, index int) bool {
	if index < 0 || index + prefix.len > text.len {
		return false
	}
	for offset in 0 .. prefix.len {
		if text[index + offset] != prefix[offset] {
			return false
		}
	}
	return true
}

fn scan_string_end(text string, start int) int {
	mut index := start + 1
	for index < text.len {
		if text[index] == `\\` {
			if index + 1 >= text.len {
				return -1
			}
			index += 2
		} else if text[index] == `"` {
			return index + 1
		} else {
			index++
		}
	}
	return -1
}

fn json_end(text string, start int) int {
	mut index := start
	for index < text.len && text[index] in [` `, `\t`, `\n`, `\r`] {
		index++
	}
	if index >= text.len {
		return -1
	}
	if text[index] == `"` {
		return scan_string_end(text, index)
	}
	if text[index] == `{` || text[index] == `[` {
		mut depth := 0
		for index < text.len {
			ch := text[index]
			if ch == `"` {
				next := scan_string_end(text, index)
				if next < 0 {
					return -1
				}
				index = next
				continue
			}
			if ch == `{` || ch == `[` {
				depth++
			}
			if ch == `}` || ch == `]` {
				depth--
				if depth == 0 {
					return index + 1
				}
			}
			index++
		}
		return -1
	}
	for index < text.len && text[index] !in [` `, `\t`, `\n`, `\r`, `,`, `]`, `}`] {
		index++
	}
	return index
}

fn pre_scan(text string) Diagnostic {
	if text.len > shared_max_input_bytes {
		return diag('parse', 'CONFIG_INPUT_TOO_LARGE', 'config')
	}
	if !valid_utf8(text) {
		return diag('parse', 'CONFIG_JSON_INVALID_UTF8', 'config')
	}
	end_index := json_end(text, 0)
	if end_index < 0 {
		return diag('parse', 'CONFIG_JSON_INVALID', 'config')
	}
	mut rest := end_index
	for rest < text.len && text[rest] in [` `, `\t`, `\n`, `\r`] {
		rest++
	}
	if rest < text.len {
		return diag('parse', 'CONFIG_JSON_TRAILING', 'config')
	}
	mut objects := [][]string{}
	mut depth := 0
	mut index := 0
	for index < text.len {
		ch := text[index]
		if ch == `"` {
			next := scan_string_end(text, index)
			if next < 0 {
				return diag('parse', 'CONFIG_JSON_INVALID', 'config')
			}
			if objects.len > 0 {
				mut after := next
				for after < text.len && text[after] in [` `, `\t`, `\n`, `\r`] {
					after++
				}
				if after < text.len && text[after] == `:` {
					mut key := ''
					mut key_index := index + 1
					for key_index < next - 1 {
						key += text[key_index].ascii_str()
						key_index++
					}
					if key in objects[objects.len - 1] {
						return diag('parse', 'CONFIG_JSON_DUPLICATE_KEY', 'config')
					}
					objects[objects.len - 1] << key
				}
			}
			index = next
			continue
		}
		match ch {
			`{` {
				depth++
				objects << []string{}
				if depth > shared_max_depth {
					return diag('parse', 'CONFIG_INPUT_TOO_DEEP', 'config')
				}
			}
			`[` {
				depth++
				if depth > shared_max_depth {
					return diag('parse', 'CONFIG_INPUT_TOO_DEEP', 'config')
				}
			}
			`}`, `]` {
				if depth > 0 {
					depth--
				}
				if ch == `}` && objects.len > 0 {
					objects.pop()
				}
			}
			`N`, `I` {
				if has_at(text, 'NaN', index) || has_at(text, 'Infinity', index) {
					return diag('parse', 'CONFIG_JSON_INVALID', 'config')
				}
			}
			`-` {
				if has_at(text, '-Infinity', index) {
					return diag('parse', 'CONFIG_JSON_INVALID', 'config')
				}
			}
			else {}
		}
		index++
	}
	return Diagnostic{}
}

pub fn parse_text(text string) ParsedDocument {
	pre := pre_scan(text)
	if pre.code != '' {
		return ParsedDocument{
			diagnostics: [pre]
		}
	}
	root := json2.decode[json2.Any](text) or {
		return ParsedDocument{
			diagnostics: [diag('parse', 'CONFIG_JSON_INVALID', 'config')]
		}
	}
	if root !is map[string]json2.Any {
		return ParsedDocument{
			diagnostics: [diag('parse', 'CONFIG_JSON_NOT_OBJECT', 'config')]
		}
	}
	return ParsedDocument{
		root: root
	}
}

fn is_object(value json2.Any) bool {
	return value is map[string]json2.Any
}

fn is_array(value json2.Any) bool {
	return value is []json2.Any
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

fn int_at(value json2.Any, key string) i64 {
	item := get_field(value, key)
	if item is int {
		return i64(item)
	}
	if item is i64 {
		return i64(item)
	}
	if item is f64 {
		converted := i64(item)
		if f64(converted) == item {
			return converted
		}
		return -1
	}
	if item is f32 {
		converted := i64(item)
		if f32(converted) == item {
			return converted
		}
		return -1
	}
	if item is u64 {
		unsigned := item as u64
		if unsigned <= u64(9_223_372_036_854_775_807) {
			return i64(unsigned)
		}
		return -1
	}
	if item is u32 {
		return i64(item as u32)
	}
	if item is u16 {
		return i64(item as u16)
	}
	if item is u8 {
		return i64(item as u8)
	}
	return -1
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

fn is_semver(text string) bool {
	parts := text.split('.')
	if parts.len != 3 {
		return false
	}
	for part in parts {
		if part.len == 0 {
			return false
		}
		for ch in part {
			if ch < `0` || ch > `9` {
				return false
			}
		}
	}
	return true
}

fn valid_env_name(text string) bool {
	if text.len == 0 {
		return false
	}
	if !((text[0] >= `A` && text[0] <= `Z`) || (text[0] >= `a` && text[0] <= `z`) ||
		text[0] == `_`) {
		return false
	}
	for ch in text {
		if !((ch >= `A` && ch <= `Z`) || (ch >= `a` && ch <= `z`) ||
			(ch >= `0` && ch <= `9`) || ch == `_`) {
			return false
		}
	}
	return true
}

fn valid_requirement(text string) bool {
	if text.len == 0 || !((text[0] >= `a` && text[0] <= `z`) ||
		(text[0] >= `0` && text[0] <= `9`)) {
		return false
	}
	for ch in text {
		if !((ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`) ||
			ch == `.` || ch == `-`) {
			return false
		}
	}
	return true
}

fn is_binding_text(text string) bool {
	if text.len == 0 {
		return false
	}
	if text.contains('://') || text.starts_with('/') || text.starts_with('.') {
		return false
	}
	return true
}

fn extension_id(text string) bool {
	parts := text.split('.')
	if parts.len < 2 {
		return false
	}
	last := parts[parts.len - 1]
	if last.len < 2 || last[0] != `v` {
		return false
	}
	for index in 1 .. last.len {
		if last[index] < `0` || last[index] > `9` {
			return false
		}
	}
	for index in 0 .. parts.len - 1 {
		part := parts[index]
		if part.len == 0 {
			return false
		}
		if index == 0 && (part[0] < `a` || part[0] > `z`) {
			return false
		}
		for ch in part {
			if !((ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`) || ch == `-`) {
				return false
			}
		}
	}
	return true
}

fn schema_invalid(mut diagnostics []Diagnostic, path string) {
	diagnostics << diag('schema', 'CONFIG_SCHEMA_INVALID', path)
}

fn check_model(model json2.Any, mut diagnostics []Diagnostic) {
	if !only_keys(model, ['adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs']) {
		schema_invalid(mut diagnostics, 'agent.model')
		return
	}
	if text_at(model, 'adapter') == '' || text_at(model, 'model') == '' {
		schema_invalid(mut diagnostics, 'agent.model')
	}
	if has_field(model, 'baseUrl') {
		url := text_at(model, 'baseUrl')
		if !url.starts_with('http://') && !url.starts_with('https://') {
			schema_invalid(mut diagnostics, 'agent.model.baseUrl')
		}
	}
	if has_field(model, 'credentials') {
		credentials := get_field(model, 'credentials')
		if !is_object(credentials) || !only_keys(credentials, ['apiKeyEnv']) {
			schema_invalid(mut diagnostics, 'agent.model.credentials')
		} else if !valid_env_name(text_at(credentials, 'apiKeyEnv')) {
			schema_invalid(mut diagnostics, 'agent.model.credentials.apiKeyEnv')
		}
	}
	if has_field(model, 'timeoutMs') {
		timeout := int_at(model, 'timeoutMs')
		if timeout < 1 || timeout > 2_147_483_647 {
			schema_invalid(mut diagnostics, 'agent.model.timeoutMs')
		}
	}
}

fn check_policy(policy json2.Any, mut diagnostics []Diagnostic) {
	if !only_keys(policy, ['mode', 'binding']) {
		schema_invalid(mut diagnostics, 'agent.governance.policy')
		return
	}
	mode := text_at(policy, 'mode')
	if mode !in ['required', 'none'] {
		schema_invalid(mut diagnostics, 'agent.governance.policy.mode')
	} else if mode == 'required' && text_at(policy, 'binding') == '' {
		schema_invalid(mut diagnostics, 'agent.governance.policy.binding')
	} else if mode == 'none' && has_field(policy, 'binding') {
		schema_invalid(mut diagnostics, 'agent.governance.policy.binding')
	}
}

fn check_tool_scope(scope json2.Any, mut diagnostics []Diagnostic) {
	if !only_keys(scope, ['mode', 'names']) {
		schema_invalid(mut diagnostics, 'agent.governance.toolScope')
		return
	}
	mode := text_at(scope, 'mode')
	if mode !in ['none', 'named', 'all-registered'] {
		schema_invalid(mut diagnostics, 'agent.governance.toolScope.mode')
		return
	}
	if mode == 'named' {
		names_node := get_field(scope, 'names')
		if !has_field(scope, 'names') || !is_array(names_node) || as_array(names_node).len == 0 {
			schema_invalid(mut diagnostics, 'agent.governance.toolScope.names')
			return
		}
		mut names := []string{}
		for name in as_array(names_node) {
			if name is string {
				if name == '' || name in names {
					schema_invalid(mut diagnostics, 'agent.governance.toolScope.names')
					return
				}
				names << name
			} else {
				schema_invalid(mut diagnostics, 'agent.governance.toolScope.names')
				return
			}
		}
	} else if has_field(scope, 'names') {
		schema_invalid(mut diagnostics, 'agent.governance.toolScope.names')
	}
}

fn check_tools(tools json2.Any, mut diagnostics []Diagnostic) {
	if !is_array(tools) {
		schema_invalid(mut diagnostics, 'agent.tools')
		return
	}
	for tool in as_array(tools) {
		if !is_object(tool) || !only_keys(tool, ['name', 'binding']) {
			schema_invalid(mut diagnostics, 'agent.tools')
			return
		}
		if text_at(tool, 'name') == '' || text_at(tool, 'binding') == '' {
			schema_invalid(mut diagnostics, 'agent.tools')
			return
		}
	}
}

fn check_limits(limits json2.Any, mut diagnostics []Diagnostic) {
	if !only_keys(limits, ['maxSteps']) {
		schema_invalid(mut diagnostics, 'agent.limits')
		return
	}
	if has_field(limits, 'maxSteps') {
		steps := int_at(limits, 'maxSteps')
		if steps < 1 || steps > 2_147_483_647 {
			schema_invalid(mut diagnostics, 'agent.limits.maxSteps')
		}
	}
}

fn check_extensions(extensions json2.Any, mut diagnostics []Diagnostic) {
	if !is_array(extensions) {
		schema_invalid(mut diagnostics, 'extensions')
		return
	}
	for extension in as_array(extensions) {
		if !is_object(extension) || !only_keys(extension, ['id', 'required', 'config']) {
			schema_invalid(mut diagnostics, 'extensions')
			return
		}
		if !extension_id(text_at(extension, 'id')) {
			schema_invalid(mut diagnostics, 'extensions[].id')
			return
		}
		if has_field(extension, 'required') && !(get_field(extension, 'required') is bool) {
			schema_invalid(mut diagnostics, 'extensions[].required')
		}
		if has_field(extension, 'config') && !is_object(get_field(extension, 'config')) {
			schema_invalid(mut diagnostics, 'extensions[].config')
		}
	}
}

fn check_mcp_servers(servers json2.Any, mut diagnostics []Diagnostic) {
	if !is_array(servers) {
		schema_invalid(mut diagnostics, 'mcpServers')
		return
	}
	for server in as_array(servers) {
		if !is_object(server) ||
			!only_keys(server, ['id', 'transport', 'required', 'capabilities', 'binding']) {
			schema_invalid(mut diagnostics, 'mcpServers')
			return
		}
		if !extension_id(text_at(server, 'id')) {
			schema_invalid(mut diagnostics, 'mcpServers[].id')
			return
		}
		if text_at(server, 'transport') != 'host-bound' {
			schema_invalid(mut diagnostics, 'mcpServers[].transport')
		}
		if has_field(server, 'required') && !(get_field(server, 'required') is bool) {
			schema_invalid(mut diagnostics, 'mcpServers[].required')
		}
		if text_at(server, 'binding') == '' {
			schema_invalid(mut diagnostics, 'mcpServers[].binding')
		}
		if has_field(server, 'capabilities') {
			capabilities := get_field(server, 'capabilities')
			if !is_array(capabilities) {
				schema_invalid(mut diagnostics, 'mcpServers[].capabilities')
			} else {
				mut seen := []string{}
				for capability in as_array(capabilities) {
					if capability is string {
						if (capability != 'tools.list' &&
							capability != 'tools.call' &&
							capability != 'tools.read') || capability in seen {
							schema_invalid(mut diagnostics, 'mcpServers[].capabilities')
						} else {
							seen << capability
						}
					} else {
						schema_invalid(mut diagnostics, 'mcpServers[].capabilities')
					}
				}
			}
		}
	}
}

fn schema_document(root json2.Any, mut diagnostics []Diagnostic) {
	if !only_keys(root, ['apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers']) {
		schema_invalid(mut diagnostics, 'config')
		return
	}
	if text_at(root, 'apiVersion') != shared_api_version {
		schema_invalid(mut diagnostics, 'apiVersion')
	}
	if !is_semver(text_at(root, 'contractVersion')) {
		schema_invalid(mut diagnostics, 'contractVersion')
	}
	if !has_field(root, 'agent') || !is_object(get_field(root, 'agent')) {
		schema_invalid(mut diagnostics, 'agent')
		return
	}
	agent := get_field(root, 'agent')
	if !only_keys(agent, ['model', 'governance', 'tools', 'limits', 'requirements']) {
		schema_invalid(mut diagnostics, 'agent')
		return
	}
	if !has_field(agent, 'model') || !is_object(get_field(agent, 'model')) {
		schema_invalid(mut diagnostics, 'agent.model')
	} else {
		check_model(get_field(agent, 'model'), mut diagnostics)
	}
	if !has_field(agent, 'governance') || !is_object(get_field(agent, 'governance')) {
		schema_invalid(mut diagnostics, 'agent.governance')
	} else {
		governance := get_field(agent, 'governance')
		if !only_keys(governance, ['policy', 'toolScope']) {
			schema_invalid(mut diagnostics, 'agent.governance')
		} else {
			if has_field(governance, 'policy') {
				if !is_object(get_field(governance, 'policy')) {
					schema_invalid(mut diagnostics, 'agent.governance.policy')
				} else {
					check_policy(get_field(governance, 'policy'), mut diagnostics)
				}
			}
			if !has_field(governance, 'toolScope') ||
				!is_object(get_field(governance, 'toolScope')) {
				schema_invalid(mut diagnostics, 'agent.governance.toolScope')
			} else {
				check_tool_scope(get_field(governance, 'toolScope'), mut diagnostics)
			}
		}
	}
	if has_field(agent, 'tools') {
		check_tools(get_field(agent, 'tools'), mut diagnostics)
	}
	if has_field(agent, 'limits') {
		if !is_object(get_field(agent, 'limits')) {
			schema_invalid(mut diagnostics, 'agent.limits')
		} else {
			check_limits(get_field(agent, 'limits'), mut diagnostics)
		}
	}
	if has_field(agent, 'requirements') {
		requirements := get_field(agent, 'requirements')
		if !is_array(requirements) {
			schema_invalid(mut diagnostics, 'agent.requirements')
		} else {
			mut seen := []string{}
			for requirement in as_array(requirements) {
				if requirement is string {
					if !valid_requirement(requirement) || requirement in seen {
						schema_invalid(mut diagnostics, 'agent.requirements')
					} else {
						seen << requirement
					}
				} else {
					schema_invalid(mut diagnostics, 'agent.requirements')
				}
			}
		}
	}
	if has_field(root, 'extensions') {
		check_extensions(get_field(root, 'extensions'), mut diagnostics)
	}
	if has_field(root, 'mcpServers') {
		check_mcp_servers(get_field(root, 'mcpServers'), mut diagnostics)
	}
}

fn semantics_document(root json2.Any, host_allow_no_policy bool, mut diagnostics []Diagnostic) {
	if !is_object(root) || !has_field(root, 'agent') || !is_object(get_field(root, 'agent')) {
		return
	}
	agent := get_field(root, 'agent')
	if !has_field(agent, 'governance') || !is_object(get_field(agent, 'governance')) {
		return
	}
	governance := get_field(agent, 'governance')
	if !has_field(governance, 'policy') {
		diagnostics << diag('semantics', 'CONFIG_POLICY_REQUIRED', 'agent.governance.policy')
	} else if text_at(get_field(governance, 'policy'), 'mode') == 'none' && !host_allow_no_policy {
		diagnostics << diag('semantics', 'CONFIG_POLICY_NOT_PERMITTED',
			'agent.governance.policy')
	}
	mut names := []string{}
	if has_field(agent, 'tools') && is_array(get_field(agent, 'tools')) {
		for tool in as_array(get_field(agent, 'tools')) {
			name := text_at(tool, 'name')
			if name in names {
				diagnostics << diag('semantics', 'CONFIG_DUPLICATE_TOOL', 'agent.tools')
			}
			names << name
		}
	}
	if has_field(governance, 'toolScope') &&
		text_at(get_field(governance, 'toolScope'), 'mode') == 'named' {
		for name in as_array(get_field(get_field(governance, 'toolScope'), 'names')) {
			if name is string {
				if name !in names {
					diagnostics << diag('semantics', 'CONFIG_SCOPE_UNKNOWN_TOOL',
						'agent.governance.toolScope.names')
				}
			} else {
				diagnostics << diag('semantics', 'CONFIG_SCOPE_UNKNOWN_TOOL',
					'agent.governance.toolScope.names')
			}
		}
	}
	mut bindings := []string{}
	if has_field(governance, 'policy') {
		bindings << text_at(get_field(governance, 'policy'), 'binding')
	}
	if has_field(agent, 'tools') && is_array(get_field(agent, 'tools')) {
		for tool in as_array(get_field(agent, 'tools')) {
			bindings << text_at(tool, 'binding')
		}
	}
	for binding in bindings {
		if binding != '' && !is_binding_text(binding) {
			diagnostics << diag('semantics', 'CONFIG_BINDING_INVALID', 'binding')
		}
	}
	if has_field(root, 'extensions') && is_array(get_field(root, 'extensions')) {
		mut identifiers := []string{}
		for extension in as_array(get_field(root, 'extensions')) {
			identifier := text_at(extension, 'id')
			if identifier in identifiers {
				diagnostics << diag('semantics', 'CONFIG_DUPLICATE_EXTENSION', 'extensions')
			}
			identifiers << identifier
		}
	}
	if has_field(root, 'mcpServers') && is_array(get_field(root, 'mcpServers')) {
		mut identifiers := []string{}
		mut duplicate := false
		for server in as_array(get_field(root, 'mcpServers')) {
			identifier := text_at(server, 'id')
			if identifier in identifiers {
				duplicate = true
			} else {
				identifiers << identifier
			}
			binding := text_at(server, 'binding')
			if binding != '' && !is_binding_text(binding) {
				diagnostics << diag('semantics', 'CONFIG_BINDING_INVALID', 'mcpServers')
			}
		}
		if duplicate {
			diagnostics << diag('semantics', 'CONFIG_DUPLICATE_MCP_SERVER', 'mcpServers')
		}
	}
}

pub fn validate_document(root json2.Any, host_allow_no_policy bool) []Diagnostic {
	mut diagnostics := []Diagnostic{}
	schema_document(root, mut diagnostics)
	if diagnostics.len == 0 {
		semantics_document(root, host_allow_no_policy, mut diagnostics)
	}
	return diagnostics
}

pub fn validate_text(text string, host_allow_no_policy bool) []Diagnostic {
	parsed := parse_text(text)
	if parsed.diagnostics.len > 0 {
		return parsed.diagnostics
	}
	return validate_document(parsed.root, host_allow_no_policy)
}
