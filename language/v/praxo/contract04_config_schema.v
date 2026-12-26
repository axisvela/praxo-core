module praxo

import x.json2

pub struct Contract04ParseResult {
pub:
	has_document bool
	document     json2.Any
	diagnostics  []Contract04Diagnostic
}

fn c04_path_child(base string, seg string) string {
	if base == '' {
		return seg
	}
	return '${base}.${seg}'
}

fn c04_path_index(base string, index int) string {
	if base == '' {
		return '${index}'
	}
	return '${base}.${index}'
}

fn c04_schema_diag(mut out_diags []Contract04Diagnostic, path string, message string) {
	out_diags << contract04_diag('schema', 'CONFIG_SCHEMA_INVALID', path, message)
}

fn c04_non_empty_string(value json2.Any) bool {
	if value is string {
		return value.len > 0
	}
	return false
}

fn c04_is_bool(value json2.Any) bool {
	return value is bool
}

fn c04_is_object(value json2.Any) bool {
	return value is map[string]json2.Any
}

fn c04_is_array(value json2.Any) bool {
	return value is []json2.Any
}

fn c04_is_int_range(value json2.Any, minimum i64) bool {
	return contract04_portable_int(value, minimum)
}

fn c04_is_digits(text string) bool {
	if text.len == 0 {
		return false
	}
	for ch in text.bytes() {
		if ch < `0` || ch > `9` {
			return false
		}
	}
	return true
}

fn c04_is_semver(text string) bool {
	parts := text.split('.')
	if parts.len != 3 {
		return false
	}
	for part in parts {
		if !c04_is_digits(part) {
			return false
		}
	}
	return true
}

fn c04_lower_alnum_dash(text string, first_letter bool, first_lower bool) bool {
	if text.len == 0 {
		return false
	}
	c0 := text[0]
	if first_letter {
		if c0 < `a` || c0 > `z` {
			return false
		}
	} else if first_lower {
		if !((c0 >= `a` && c0 <= `z`) || (c0 >= `0` && c0 <= `9`)) {
			return false
		}
	}
	for ch in text.bytes() {
		if !((ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`) || ch == `-`) {
			return false
		}
	}
	return true
}

fn c04_versioned_id(text string, extension_id bool) bool {
	parts := text.split('.')
	if extension_id {
		if parts.len < 3 {
			return false
		}
	} else if parts.len < 2 {
		return false
	}
	last := parts[parts.len - 1]
	if last.len < 2 || last[0] != `v` || !c04_is_digits(last[1..last.len]) {
		return false
	}
	if !c04_lower_alnum_dash(parts[0], true, false) {
		return false
	}
	for index in 1 .. parts.len - 1 {
		if !c04_lower_alnum_dash(parts[index], false, true) {
			return false
		}
	}
	return true
}

fn c04_env_name(text string) bool {
	if text.len == 0 {
		return false
	}
	c0 := text[0]
	if !((c0 >= `A` && c0 <= `Z`) || (c0 >= `a` && c0 <= `z`) || c0 == `_`) {
		return false
	}
	for ch in text.bytes() {
		if !((ch >= `A` && ch <= `Z`) || (ch >= `a` && ch <= `z`) ||
			(ch >= `0` && ch <= `9`) || ch == `_`) {
			return false
		}
	}
	return true
}

fn c04_requirement_id(text string) bool {
	if text.len == 0 {
		return false
	}
	c0 := text[0]
	if !((c0 >= `a` && c0 <= `z`) || (c0 >= `0` && c0 <= `9`)) {
		return false
	}
	for ch in text.bytes() {
		if !((ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`) || ch == `.` || ch == `-`) {
			return false
		}
	}
	return true
}

fn c04_valid_http_base_url(text string) bool {
	mut rest := ''
	if text.starts_with('http://') {
		rest = text[7..text.len]
	} else if text.starts_with('https://') {
		rest = text[8..text.len]
	} else {
		return false
	}
	for ch in text.bytes() {
		if ch <= 0x20 || ch == 0x7F {
			return false
		}
	}
	mut end := rest.len
	for index, ch in rest.bytes() {
		if ch == `/` || ch == `?` || ch == `#` {
			end = index
			break
		}
	}
	return end > 0
}

fn c04_unique_non_empty_strings(value json2.Any) bool {
	if value !is []json2.Any {
		return false
	}
	items := value as []json2.Any
	if items.len == 0 {
		return false
	}
	mut seen := []string{}
	for item in items {
		if !c04_non_empty_string(item) {
			return false
		}
		text := item as string
		if text in seen {
			return false
		}
		seen << text
	}
	return true
}

fn c04_check_keys(obj json2.Any, allowed []string, required []string, path string,
	mut out_diags []Contract04Diagnostic) {
	if !(obj is map[string]json2.Any) {
		return
	}
	obj_map := obj as map[string]json2.Any
	for key in required {
		if key !in obj_map {
			c04_schema_diag(mut out_diags, c04_path_child(path, key), 'required field is missing')
		}
	}
	for key, _ in obj_map {
		if key !in allowed {
			c04_schema_diag(mut out_diags, c04_path_child(path, key), 'unknown field')
		}
	}
}

fn c04_check_model(model json2.Any, mut out_diags []Contract04Diagnostic) {
	path := 'agent.model'
	if !c04_is_object(model) {
		c04_schema_diag(mut out_diags, path, 'model must be an object')
		return
	}
	c04_check_keys(model, ['adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'],
		['adapter', 'model'], path, mut out_diags)
	for field in ['adapter', 'model'] {
		value := contract04_field(model, field)
		if !c04_non_empty_string(value) {
			c04_schema_diag(mut out_diags, c04_path_child(path, field), '${field} must be a non-empty string')
		}
	}
	if contract04_has(model, 'baseUrl') {
		base := contract04_field(model, 'baseUrl')
		if !(base is string) || !c04_valid_http_base_url(base as string) {
			c04_schema_diag(mut out_diags, c04_path_child(path, 'baseUrl'), 'baseUrl must be an HTTP(S) URI')
		}
	}
	if contract04_has(model, 'credentials') {
		cred_path := c04_path_child(path, 'credentials')
		cred := contract04_field(model, 'credentials')
		if !c04_is_object(cred) {
			c04_schema_diag(mut out_diags, cred_path, 'credentials must be an object')
		} else {
			c04_check_keys(cred, ['apiKeyEnv'], ['apiKeyEnv'], cred_path, mut out_diags)
			env_value := contract04_field(cred, 'apiKeyEnv')
			if !(env_value is string) || !c04_env_name(env_value as string) {
				c04_schema_diag(mut out_diags, c04_path_child(cred_path, 'apiKeyEnv'),
					'apiKeyEnv must be an environment variable name')
			}
		}
	}
	if contract04_has(model, 'timeoutMs') && !c04_is_int_range(contract04_field(model, 'timeoutMs'), 1) {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'timeoutMs'),
			'timeoutMs is outside the portable range')
	}
}

fn c04_check_policy(policy json2.Any, path string, mut out_diags []Contract04Diagnostic) {
	if !c04_is_object(policy) {
		c04_schema_diag(mut out_diags, path, 'policy must be an object')
		return
	}
	c04_check_keys(policy, ['mode', 'binding'], ['mode'], path, mut out_diags)
	mode_val := contract04_field(policy, 'mode')
	mode := if mode_val is string { mode_val as string } else { '' }
	is_required := mode == 'required'
	is_none := mode == 'none'
	if !is_required && !is_none {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'mode'), 'unsupported policy mode')
	}
	if contract04_has(policy, 'binding') && !c04_non_empty_string(contract04_field(policy, 'binding')) {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'binding'),
			'binding must be a non-empty string')
	}
	if is_required && !contract04_has(policy, 'binding') {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'binding'), 'required policy needs a binding')
	} else if !is_required && contract04_has(policy, 'binding') {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'binding'),
			'binding is not permitted for this policy mode')
	}
}

fn c04_check_tool_scope(scope json2.Any, path string, mut out_diags []Contract04Diagnostic) {
	if !c04_is_object(scope) {
		c04_schema_diag(mut out_diags, path, 'toolScope must be an object')
		return
	}
	c04_check_keys(scope, ['mode', 'names'], ['mode'], path, mut out_diags)
	mode_val := contract04_field(scope, 'mode')
	mode := if mode_val is string { mode_val as string } else { '' }
	mut known_mode := false
	if mode_val is string {
		known_mode = mode == 'none' || mode == 'named' || mode == 'all-registered'
	}
	if !known_mode {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'mode'), 'unsupported tool scope mode')
	}
	if contract04_has(scope, 'names') && !c04_unique_non_empty_strings(contract04_field(scope, 'names')) {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'names'),
			'names must be a non-empty unique string array')
	}
	if mode == 'named' && !contract04_has(scope, 'names') {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'names'), 'named scope requires names')
	} else if mode != 'named' && contract04_has(scope, 'names') {
		c04_schema_diag(mut out_diags, c04_path_child(path, 'names'),
			'names are not permitted for this scope mode')
	}
}

fn c04_check_tools(tools json2.Any, mut out_diags []Contract04Diagnostic) {
	path := 'agent.tools'
	if !c04_is_array(tools) {
		c04_schema_diag(mut out_diags, path, 'tools must be an array')
		return
	}
	items := tools as []json2.Any
	for index, tool in items {
		entry_path := c04_path_index(path, index)
		if !c04_is_object(tool) {
			c04_schema_diag(mut out_diags, entry_path, 'tool entry must be an object')
			continue
		}
		c04_check_keys(tool, ['name', 'binding'], ['name', 'binding'], entry_path, mut out_diags)
		for field in ['name', 'binding'] {
			if !c04_non_empty_string(contract04_field(tool, field)) {
				c04_schema_diag(mut out_diags, c04_path_child(entry_path, field),
					'${field} must be a non-empty string')
			}
		}
	}
}

fn c04_check_governance(governance json2.Any, mut out_diags []Contract04Diagnostic) {
	path := 'agent.governance'
	if !c04_is_object(governance) {
		c04_schema_diag(mut out_diags, path, 'governance must be an object')
		return
	}
	c04_check_keys(governance, ['policy', 'toolScope'], ['toolScope'], path, mut out_diags)
	if contract04_has(governance, 'policy') {
		c04_check_policy(contract04_field(governance, 'policy'), c04_path_child(path, 'policy'),
			mut out_diags)
	}
	if contract04_has(governance, 'toolScope') {
		c04_check_tool_scope(contract04_field(governance, 'toolScope'),
			c04_path_child(path, 'toolScope'), mut out_diags)
	}
}

fn c04_check_agent(agent json2.Any, mut out_diags []Contract04Diagnostic) {
	path := 'agent'
	if !c04_is_object(agent) {
		c04_schema_diag(mut out_diags, path, 'agent must be an object')
		return
	}
	c04_check_keys(agent, ['model', 'governance', 'tools', 'limits', 'requirements'],
		['model', 'governance'], path, mut out_diags)
	if contract04_has(agent, 'model') {
		c04_check_model(contract04_field(agent, 'model'), mut out_diags)
	}
	if contract04_has(agent, 'governance') {
		c04_check_governance(contract04_field(agent, 'governance'), mut out_diags)
	}
	if contract04_has(agent, 'tools') {
		c04_check_tools(contract04_field(agent, 'tools'), mut out_diags)
	}
	if contract04_has(agent, 'limits') {
		limits := contract04_field(agent, 'limits')
		limit_path := c04_path_child(path, 'limits')
		if !c04_is_object(limits) {
			c04_schema_diag(mut out_diags, limit_path, 'limits must be an object')
		} else {
			c04_check_keys(limits, ['maxSteps'], []string{}, limit_path, mut out_diags)
			if contract04_has(limits, 'maxSteps') &&
				!c04_is_int_range(contract04_field(limits, 'maxSteps'), 1) {
				c04_schema_diag(mut out_diags, c04_path_child(limit_path, 'maxSteps'),
					'maxSteps is outside the portable range')
			}
		}
	}
	if contract04_has(agent, 'requirements') {
		reqs := contract04_field(agent, 'requirements')
		req_path := c04_path_child(path, 'requirements')
		if !c04_is_array(reqs) {
			c04_schema_diag(mut out_diags, req_path, 'requirements must be an array')
		} else {
			req_items := reqs as []json2.Any
			mut seen := []string{}
			for index, item in req_items {
				mut duplicate := false
				if item is string {
					if item in seen {
						duplicate = true
					}
					seen << item
				}
				if !(item is string) || !c04_requirement_id(item as string) || duplicate {
					c04_schema_diag(mut out_diags, c04_path_index(req_path, index),
						'invalid capability identifier')
				}
			}
		}
	}
}

fn c04_check_extensions(extensions json2.Any, mut out_diags []Contract04Diagnostic) {
	path := 'extensions'
	if !c04_is_array(extensions) {
		c04_schema_diag(mut out_diags, path, 'extensions must be an array')
		return
	}
	items := extensions as []json2.Any
	for index, item in items {
		entry_path := c04_path_index(path, index)
		if !c04_is_object(item) {
			c04_schema_diag(mut out_diags, entry_path, 'extension entry must be an object')
			continue
		}
		c04_check_keys(item, ['id', 'required', 'config'], ['id'], entry_path, mut out_diags)
		id_val := contract04_field(item, 'id')
		if !(id_val is string) || !c04_versioned_id(id_val as string, true) {
			c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'id'),
				'extension id must be a versioned stable identifier')
		}
		if contract04_has(item, 'required') && !c04_is_bool(contract04_field(item, 'required')) {
			c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'required'),
				'required must be a boolean')
		}
		if contract04_has(item, 'config') && !c04_is_object(contract04_field(item, 'config')) {
			c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'config'),
				'extension config must be a JSON object')
		}
	}
}

fn c04_check_mcp_servers(servers json2.Any, mut out_diags []Contract04Diagnostic) {
	path := 'mcpServers'
	if !c04_is_array(servers) {
		c04_schema_diag(mut out_diags, path, 'mcpServers must be an array')
		return
	}
	items := servers as []json2.Any
	for index, item in items {
		entry_path := c04_path_index(path, index)
		if !c04_is_object(item) {
			c04_schema_diag(mut out_diags, entry_path, 'MCP server entry must be an object')
			continue
		}
		c04_check_keys(item, ['id', 'transport', 'required', 'capabilities', 'binding'],
			['id', 'transport', 'binding'], entry_path, mut out_diags)
		id_val := contract04_field(item, 'id')
		if !(id_val is string) || !c04_versioned_id(id_val as string, false) {
			c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'id'), 'invalid MCP server id')
		}
		transport := contract04_field(item, 'transport')
		if !(transport is string) || (transport as string) != 'host-bound' {
			c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'transport'),
				'transport must be host-bound')
		}
		if contract04_has(item, 'required') && !c04_is_bool(contract04_field(item, 'required')) {
			c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'required'),
				'required must be a boolean')
		}
		if !c04_non_empty_string(contract04_field(item, 'binding')) {
			c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'binding'),
				'binding must be a non-empty string')
		}
		if contract04_has(item, 'capabilities') {
			caps := contract04_field(item, 'capabilities')
			mut valid := caps is []json2.Any
			mut seen := []string{}
			if valid {
				for cap in caps as []json2.Any {
					if !(cap is string) {
						valid = false
						break
					}
					text := cap as string
					if text !in ['tools.list', 'tools.call', 'tools.read'] || text in seen {
						valid = false
						break
					}
					seen << text
				}
			}
			if !valid {
				c04_schema_diag(mut out_diags, c04_path_child(entry_path, 'capabilities'),
					'unsupported or duplicate MCP capability')
			}
		}
	}
}

pub fn contract04_schema_diagnostics(document json2.Any) []Contract04Diagnostic {
	mut out_diags := []Contract04Diagnostic{}
	if !c04_is_object(document) {
		out_diags << contract04_diag('schema', 'CONFIG_SCHEMA_INVALID', '', 'configuration must be an object')
		return out_diags
	}
	c04_check_keys(document, ['apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers'],
		['apiVersion', 'contractVersion', 'agent'], '', mut out_diags)
	api := contract04_field(document, 'apiVersion')
	if !(api is string) || (api as string) != contract04_api_version {
		c04_schema_diag(mut out_diags, 'apiVersion', 'unsupported apiVersion')
	}
	contract := contract04_field(document, 'contractVersion')
	if !(contract is string) || !c04_is_semver(contract as string) {
		c04_schema_diag(mut out_diags, 'contractVersion', 'contractVersion must be a semantic version string')
	}
	if contract04_has(document, 'agent') {
		c04_check_agent(contract04_field(document, 'agent'), mut out_diags)
	}
	if contract04_has(document, 'extensions') {
		c04_check_extensions(contract04_field(document, 'extensions'), mut out_diags)
	}
	if contract04_has(document, 'mcpServers') {
		c04_check_mcp_servers(contract04_field(document, 'mcpServers'), mut out_diags)
	}
	return out_diags
}

fn c04_binding_safe(value string) bool {
	if value.len == 0 || value[0] == `.` {
		return false
	}
	return !value.contains('://') && !value.contains('/') && !value.contains('\\') &&
		!value.contains(' ') && !value.contains('\t') && !value.contains('\n')
}

pub fn contract04_semantic_diagnostics(document json2.Any, host_allow_no_policy bool) []Contract04Diagnostic {
	mut out_diags := []Contract04Diagnostic{}
	version_val := contract04_field(document, 'contractVersion')
	if version_val is string && c04_is_semver(version_val as string) &&
		(version_val as string) != contract04_spec_version {
		out_diags << contract04_diag('semantics', 'CONFIG_CONTRACT_UNSUPPORTED', 'contractVersion',
			'execution contract must match the installed release')
	}
	agent := contract04_object(contract04_field(document, 'agent'))
	governance := contract04_object(contract04_field(agent, 'governance'))
	if !contract04_has(governance, 'policy') || contract04_field(governance, 'policy') is json2.Null {
		out_diags << contract04_diag('semantics', 'CONFIG_POLICY_REQUIRED', 'agent.governance.policy',
			'policy must be explicitly configured or explicitly opted out')
	}
	policy := contract04_object(contract04_field(governance, 'policy'))
	mode_val := contract04_field(policy, 'mode')
	if mode_val is string && (mode_val as string) == 'none' && !host_allow_no_policy {
		out_diags << contract04_diag('semantics', 'CONFIG_POLICY_NOT_PERMITTED',
			'agent.governance.policy.mode', 'no-policy mode requires a trusted host opt-in')
	}
	policy_binding := contract04_field(policy, 'binding')
	if policy_binding is string && !c04_binding_safe(policy_binding as string) {
		out_diags << contract04_diag('semantics', 'CONFIG_BINDING_INVALID',
			'agent.governance.policy.binding', 'binding must be a stable identifier, not a URL or path')
	}
	mut declared_tools := []string{}
	mut duplicate_tools := []string{}
	tools := contract04_field(agent, 'tools')
	if tools is []json2.Any {
		for index, item in tools as []json2.Any {
			entry := contract04_object(item)
			name_val := contract04_field(entry, 'name')
			if name_val is string {
				name := name_val as string
				if name in declared_tools {
					if name !in duplicate_tools {
						duplicate_tools << name
					}
				} else {
					declared_tools << name
				}
			}
			binding := contract04_field(entry, 'binding')
			if binding is string && !c04_binding_safe(binding as string) {
				out_diags << contract04_diag('semantics', 'CONFIG_BINDING_INVALID',
					'agent.tools.${index}.binding', 'binding must be a stable identifier, not a URL or path')
			}
		}
	}
	for _ in duplicate_tools {
		out_diags << contract04_diag('semantics', 'CONFIG_DUPLICATE_TOOL', 'agent.tools', 'duplicate tool name')
	}
	scope_node := contract04_object(contract04_field(governance, 'toolScope'))
	scope_mode := contract04_field(scope_node, 'mode')
	if scope_mode is string && (scope_mode as string) == 'named' {
		names := contract04_field(scope_node, 'names')
		if names is []json2.Any {
			for index, name_val in names as []json2.Any {
				if name_val is string && !((name_val as string) in declared_tools) {
					out_diags << contract04_diag('semantics', 'CONFIG_SCOPE_UNKNOWN_TOOL',
						'agent.governance.toolScope.names.${index}', 'named scope references undeclared tool')
				}
			}
		}
	}
	mut duplicate_extension := false
	mut declared_extensions := []string{}
	extensions := contract04_field(document, 'extensions')
	if extensions is []json2.Any {
		for item in extensions as []json2.Any {
			id_val := contract04_field(contract04_object(item), 'id')
			if id_val is string {
				identifier := id_val as string
				if identifier in declared_extensions {
					duplicate_extension = true
				} else {
					declared_extensions << identifier
				}
			}
		}
	}
	if duplicate_extension {
		out_diags << contract04_diag('semantics', 'CONFIG_DUPLICATE_EXTENSION', 'extensions',
			'duplicate extension id')
	}
	mut duplicate_server := false
	mut declared_servers := []string{}
	servers := contract04_field(document, 'mcpServers')
	if servers is []json2.Any {
		for index, item in servers as []json2.Any {
			server := contract04_object(item)
			id_val := contract04_field(server, 'id')
			if id_val is string {
				identifier := id_val as string
				if identifier in declared_servers {
					duplicate_server = true
				} else {
					declared_servers << identifier
				}
			}
			binding := contract04_field(server, 'binding')
			if binding is string && (binding as string).len > 0 && !c04_binding_safe(binding as string) {
				out_diags << contract04_diag('semantics', 'CONFIG_BINDING_INVALID',
					'mcpServers.${index}.binding', 'binding must be a stable identifier, not a URL or path')
			}
		}
	}
	if duplicate_server {
		out_diags << contract04_diag('semantics', 'CONFIG_DUPLICATE_MCP_SERVER', 'mcpServers',
			'duplicate MCP server id')
	}
	return out_diags
}

pub fn contract04_validate_document(document json2.Any, host_allow_no_policy bool) []Contract04Diagnostic {
	mut combined := contract04_schema_diagnostics(document)
	combined << contract04_semantic_diagnostics(document, host_allow_no_policy)
	return contract04_sort_diagnostics(combined)
}

pub fn contract04_parse_contract04(text string, host_allow_no_policy bool) Contract04ParseResult {
	parsed := contract04_parse_strict_document(text)
	if parsed.code != '' {
		return Contract04ParseResult{
			diagnostics: [contract04_diag('parse', parsed.code, '', parsed.message)]
		}
	}
	diagnostics := contract04_validate_document(parsed.value, host_allow_no_policy)
	return Contract04ParseResult{
		has_document: true
		document: parsed.value
		diagnostics: diagnostics
	}
}

pub fn contract04_validate_text(text string, host_allow_no_policy bool) []Contract04Diagnostic {
	return contract04_parse_contract04(text, host_allow_no_policy).diagnostics
}
