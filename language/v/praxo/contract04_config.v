module praxo

import sync
import x.json2

pub type Contract04Policy = fn (action Action) Decision
pub type Contract04ToolFactory = fn (name string, binding string) &Tool
pub type Contract04PolicyFactory = fn (binding string) ?Contract04Policy
pub type Contract04ModelFactory = fn (adapter string, model string, hints Contract04ModelHints) &Model
pub type Contract04McpPlanner = fn (id string, binding string) ?Contract04McpPlan

pub struct Contract04ModelHints {
pub:
	base_url       string
	credential_env string
	timeout_ms     i64
}

pub struct Contract04McpServerBinding {
pub:
	id           string
	binding      string
	capabilities []string
	borrowed     bool
}

pub struct Contract04McpPlan {
pub:
	binding Contract04McpServerBinding
	open    ?Contract04OpenFn
	close   ?Contract04ResourceClose
}

pub fn contract04_mcp_plan(id string, binding string, capabilities []string) Contract04McpPlan {
	return Contract04McpPlan{
		binding: Contract04McpServerBinding{
			id: id
			binding: binding
			capabilities: capabilities.clone()
		}
	}
}

pub struct Contract04ExtensionPlan {
pub:
	id      string
	version string = '1.0.0'
	digest  string
}

pub struct Contract04ExtensionInstaller {
pub mut:
	plan     ?fn (id string, config json2.Any) !Contract04ExtensionPlan
	verify   ?fn (plan Contract04ExtensionPlan) bool
	install  ?fn (plan Contract04ExtensionPlan) !int
	activate ?fn (resource int) !
	cleanup  ?fn (resource int) !
}

pub fn (installer &Contract04ExtensionInstaller) is_complete() bool {
	return installer.plan != none && installer.verify != none && installer.install != none &&
		installer.activate != none && installer.cleanup != none
}

pub struct Contract04Bindings {
pub mut:
	model               ?Contract04ModelFactory
	tool                ?Contract04ToolFactory
	policy              ?Contract04PolicyFactory
	supports_capability ?fn (id string) bool
	capabilities        []string
	mcp_planner         ?Contract04McpPlanner
	mcp_servers         map[string]Contract04McpPlan
	supports_extension  ?fn (id string) bool
	extension_installer ?&Contract04ExtensionInstaller
}

pub fn contract04_bindings() Contract04Bindings {
	return Contract04Bindings{
		capabilities: ['final-tool-reauthorization']
	}
}

pub fn c04_config_failure(stage string, code string, path string, message string) IError {
	return error('${stage}|${code}|${path}|${message}')
}

fn c04_diag_from_error(input IError) Contract04Diagnostic {
	parts := input.msg().split('|')
	if parts.len >= 4 {
		mut path := parts[2]
		if path == '' {
			path = ''
		}
		return contract04_diag(parts[0], parts[1], path, parts[3..].join('|'))
	}
	return contract04_diag('binding', 'CONFIG_ASSEMBLY_FAILED', '', input.msg())
}

pub type Contract04ReleaseFn = fn () []Contract04Diagnostic

@[heap]
pub struct Contract04AssemblyReport {
pub:
	release_fn ?Contract04ReleaseFn
pub mut:
	extensions          []string
	skipped_extensions  []string
	mcp_servers         []string
	skipped_mcp_servers []string
	revision            string
mut:
	mutex         &sync.Mutex = unsafe { nil }
	released      bool
	release_cache []Contract04Diagnostic
}

pub fn contract04_assembly_report(release_fn Contract04ReleaseFn, revision string) &Contract04AssemblyReport {
	return &Contract04AssemblyReport{
		release_fn: release_fn
		revision: revision
		mutex: sync.new_mutex()
	}
}

pub fn (mut report Contract04AssemblyReport) release() []Contract04Diagnostic {
	report.mutex.lock()
	if report.released {
		cached := report.release_cache.clone()
		report.mutex.unlock()
		return cached
	}
	report.released = true
	report.mutex.unlock()
	mut result := []Contract04Diagnostic{}
	if release_fn := report.release_fn {
		result = release_fn()
	}
	report.mutex.lock()
	report.release_cache = result.clone()
	report.mutex.unlock()
	return result
}

pub fn (mut report Contract04AssemblyReport) close() []Contract04Diagnostic {
	return report.release()
}

@[heap]
pub struct Contract04AssemblyHandle {
	options          AgentOptions
pub:
	revision         string
	definition_digest string
pub mut:
	report           &Contract04AssemblyReport = unsafe { nil }
	mutex      &sync.Mutex = unsafe { nil }
	closed     bool
	mcp_resources map[string]int
}

pub fn (mut handle Contract04AssemblyHandle) is_closed() bool {
	handle.mutex.lock()
	closed := handle.closed
	handle.mutex.unlock()
	return closed
}

pub fn (mut handle Contract04AssemblyHandle) run(session_value Session, prompt string) !RunResult {
	handle.mutex.lock()
	closed := handle.closed
	handle.mutex.unlock()
	if closed {
		return praxo_error('AGENT_INVALID_OPTIONS', 'contract04 assembly handle is closed')
	}
	return run_agent(handle.options, session_value, prompt)
}

pub fn (mut handle Contract04AssemblyHandle) close() []Contract04Diagnostic {
	handle.mutex.lock()
	handle.closed = true
	handle.mutex.unlock()
	return handle.report.release()
}

pub fn (mut handle Contract04AssemblyHandle) release() []Contract04Diagnostic {
	return handle.close()
}

pub fn (mut handle Contract04AssemblyHandle) dispose() []Contract04Diagnostic {
	return handle.close()
}

pub struct Contract04AssemblyOutcome {
pub:
	handle              ?&Contract04AssemblyHandle
	report              ?&Contract04AssemblyReport
	diagnostics         []Contract04Diagnostic
	cleanup_diagnostics []Contract04Diagnostic
}

fn c04_refusal(code string, path string, stage string) []Contract04Diagnostic {
	return [contract04_diag(stage, code, path,
		'candidate preparation rejected the definition or host binding')]
}

struct C04McpEntry {
	id     string
	path   string
	plan   Contract04McpPlan
}

struct C04ExtensionItem {
	plan Contract04ExtensionPlan
}

struct C04Plan {
mut:
	model          &Model = unsafe { nil }
	tools          []&Tool
	specs          []ToolSpec
	policy         ?Contract04Policy
	scope_names    []string
	max_steps      int
	mcp_entries    []C04McpEntry
	installer      ?&Contract04ExtensionInstaller = none
	extensions     []C04ExtensionItem
}

fn c04_map_or_empty(value json2.Any) json2.Any {
	if value is map[string]json2.Any {
		return value
	}
	return json2.Any(map[string]json2.Any{})
}

fn c04_preflight_mcp(document json2.Any, bindings Contract04Bindings,
	mut report Contract04AssemblyReport) ([]C04McpEntry, []Contract04Diagnostic) {
	mut entries := []C04McpEntry{}
	servers := contract04_field(document, 'mcpServers')
	if !(servers is []json2.Any) {
		return entries, []Contract04Diagnostic{}
	}
	for index, raw_server in servers as []json2.Any {
		server := c04_map_or_empty(raw_server)
		id := contract04_string_field(server, 'id', '')
		binding_id := contract04_string_field(server, 'binding', '')
		required := contract04_bool_field(server, 'required', true)
		path := 'mcpServers.${index}'
		mut plan := Contract04McpPlan{}
		mut absent := false
		if planner := bindings.mcp_planner {
			maybe_plan := planner(id, binding_id)
			if maybe_plan == none {
				absent = true
			} else {
				plan = maybe_plan
			}
		} else {
			mut found := false
			if binding_id in bindings.mcp_servers {
				plan = bindings.mcp_servers[binding_id]
				found = true
			} else if id in bindings.mcp_servers {
				plan = bindings.mcp_servers[id]
				found = true
			}
			if !found {
				absent = true
			}
		}
		if absent {
			if required {
				return entries, c04_refusal('CONFIG_BINDING_UNRESOLVED', path, 'binding')
			}
			report.skipped_mcp_servers << id
			continue
		}
		if plan.binding.id != id || plan.binding.binding != binding_id {
			return entries, c04_refusal('CONFIG_BINDING_UNRESOLVED', path, 'binding')
		}
		caps := contract04_field(server, 'capabilities')
		if caps is []json2.Any {
			for cap in caps as []json2.Any {
				if cap is string && !((cap as string) in plan.binding.capabilities) {
					return entries, c04_refusal('CONFIG_BINDING_UNRESOLVED', '${path}.capabilities',
						'binding')
				}
			}
		}
		entries << C04McpEntry{id: id, path: path, plan: plan}
		report.mcp_servers << id
	}
	return entries, []Contract04Diagnostic{}
}

fn c04_preflight_extensions(document json2.Any, bindings Contract04Bindings,
	mut report Contract04AssemblyReport) ([]C04ExtensionItem, []Contract04Diagnostic) {
	mut items := []C04ExtensionItem{}
	extensions := contract04_field(document, 'extensions')
	if !(extensions is []json2.Any) {
		return items, []Contract04Diagnostic{}
	}
	ext_items := extensions as []json2.Any
	if ext_items.len == 0 {
		return items, []Contract04Diagnostic{}
	}
	installer := bindings.extension_installer
	for raw_ext in ext_items {
		ext := c04_map_or_empty(raw_ext)
		id := contract04_string_field(ext, 'id', '')
		required := contract04_bool_field(ext, 'required', true)
		mut supported := installer != none
		if handler := bindings.supports_extension {
			supported = handler(id)
		}
		if !supported {
			if required {
				return items, c04_refusal('CONFIG_EXTENSION_UNSUPPORTED', 'extensions', 'semantics')
			}
			report.skipped_extensions << id
			continue
		}
		inst := installer or {
			return items, c04_refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions', 'binding')
		}
		if !inst.is_complete() {
			return items, c04_refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions', 'binding')
		}
		config_node := contract04_field(ext, 'config')
		config_copy := if config_node is map[string]json2.Any {
			contract04_copy_json(config_node)
		} else {
			json2.Any(map[string]json2.Any{})
		}
		plan_fn := inst.plan or {
			return items, c04_refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions', 'binding')
		}
		plan := plan_fn(id, config_copy) or { Contract04ExtensionPlan{id: ''} }
		if plan.id == '' {
			if required {
				return items, c04_refusal('CONFIG_EXTENSION_UNSUPPORTED', 'extensions', 'semantics')
			}
			report.skipped_extensions << id
			continue
		}
		if plan.id != id {
			return items, c04_refusal('CONFIG_EXTENSION_UNRESOLVED', 'extensions', 'binding')
		}
		verify_fn := inst.verify or { return items, c04_refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions', 'binding') }
		if !verify_fn(plan) {
			return items, c04_refusal('CONFIG_EXTENSION_UNRESOLVED', 'extensions', 'binding')
		}
		items << C04ExtensionItem{plan: plan}
	}
	return items, []Contract04Diagnostic{}
}

fn c04_preflight(document json2.Any, bindings Contract04Bindings,
	mut report Contract04AssemblyReport, max_steps_ceiling i64,
	host_allow_no_policy bool) (C04Plan, []Contract04Diagnostic) {
	mut plan := C04Plan{}
	agent_spec := c04_map_or_empty(contract04_field(document, 'agent'))
	limits := c04_map_or_empty(contract04_field(agent_spec, 'limits'))
	plan.max_steps = if contract04_portable_int(contract04_field(limits, 'maxSteps'), 1) {
		int(contract04_int_value(contract04_field(limits, 'maxSteps'), 8))
	} else {
		8
	}
	if max_steps_ceiling != 0 {
		if max_steps_ceiling < 1 || max_steps_ceiling > i64(contract04_max_portable_int) {
			return plan, c04_refusal('CONFIG_HOST_LIMIT_INVALID', 'agent.limits.maxSteps', 'semantics')
		}
		if i64(plan.max_steps) > max_steps_ceiling {
			return plan, c04_refusal('CONFIG_LIMIT_EXCEEDS_CEILING', 'agent.limits.maxSteps', 'semantics')
		}
	}
	mcp_entries, mcp_diags := c04_preflight_mcp(document, bindings, mut report)
	plan.mcp_entries = mcp_entries
	if mcp_diags.len > 0 {
		return plan, mcp_diags
	}
	requirements := contract04_field(agent_spec, 'requirements')
	if requirements is []json2.Any {
		for req in requirements as []json2.Any {
			if !(req is string) {
				continue
			}
			req_id := req as string
			mut supported := req_id in bindings.capabilities
			if handler := bindings.supports_capability {
				supported = handler(req_id)
			}
			if !supported {
				return plan, c04_refusal('CONFIG_CAPABILITY_UNSUPPORTED', 'agent.requirements', 'semantics')
			}
		}
	}
	plan.installer = bindings.extension_installer
	extensions, ext_diags := c04_preflight_extensions(document, bindings, mut report)
	plan.extensions = extensions
	if ext_diags.len > 0 {
		return plan, ext_diags
	}
	mut tools_by_name := map[string]&Tool{}
	mut declared_names := []string{}
	tools_node := contract04_field(agent_spec, 'tools')
	if tools_node is []json2.Any {
		for raw_tool in tools_node as []json2.Any {
			entry := c04_map_or_empty(raw_tool)
			name := contract04_string_field(entry, 'name', '')
			binding_id := contract04_string_field(entry, 'binding', '')
			mut tool := &Tool(unsafe { nil })
			if factory := bindings.tool {
				tool = factory(name, binding_id)
			}
			if tool == unsafe { nil } || tool.name != name {
				return plan, c04_refusal('CONFIG_BINDING_UNRESOLVED', 'agent.tools', 'binding')
			}
			tools_by_name[name] = tool
			declared_names << name
		}
	}
	mut tool_names := declared_names.clone()
	tool_names.sort()
	for name in tool_names {
		tool := tools_by_name[name]
		plan.tools << tool
		original_spec := tool_spec_for(tool)
		spec := ToolSpec{
			name: original_spec.name
			description: original_spec.description
			parameters: contract04_copy_json(json2.Any(original_spec.parameters)) as map[string]json2.Any
			risk: original_spec.risk
		}
		plan.specs << spec
	}
	governance := c04_map_or_empty(contract04_field(agent_spec, 'governance'))
	policy_spec := c04_map_or_empty(contract04_field(governance, 'policy'))
	mode := contract04_string_field(policy_spec, 'mode', '')
	if mode == 'required' {
		mut resolved_ok := false
		if factory := bindings.policy {
			if resolved := factory(contract04_string_field(policy_spec, 'binding', '')) {
				plan.policy = resolved
				resolved_ok = true
			}
		}
		if !resolved_ok {
			return plan, c04_refusal('CONFIG_BINDING_UNRESOLVED', 'agent.governance.policy', 'binding')
		}
	} else if !host_allow_no_policy {
		return plan, c04_refusal('CONFIG_POLICY_NOT_PERMITTED', 'agent.governance.policy.mode', 'semantics')
	}
	model_spec := c04_map_or_empty(contract04_field(agent_spec, 'model'))
	credentials := c04_map_or_empty(contract04_field(model_spec, 'credentials'))
	hints := Contract04ModelHints{
		base_url: contract04_string_field(model_spec, 'baseUrl', '')
		credential_env: contract04_string_field(credentials, 'apiKeyEnv', '')
		timeout_ms: if contract04_portable_int(contract04_field(model_spec, 'timeoutMs'), 1) {
			contract04_int_value(contract04_field(model_spec, 'timeoutMs'), 0)
		} else {
			0
		}
	}
	mut model := &Model(unsafe { nil })
	if factory := bindings.model {
		model = factory(contract04_string_field(model_spec, 'adapter', ''),
			contract04_string_field(model_spec, 'model', ''), hints)
	}
	if model == unsafe { nil } {
		return plan, c04_refusal('CONFIG_BINDING_UNRESOLVED', 'agent.model', 'binding')
	}
	plan.model = model
	scope_spec := c04_map_or_empty(contract04_field(governance, 'toolScope'))
	scope_mode := contract04_string_field(scope_spec, 'mode', '')
	if scope_mode == 'named' {
		names := contract04_field(scope_spec, 'names')
		if names is []json2.Any {
			for item in names as []json2.Any {
				if item is string {
					plan.scope_names << item as string
				}
			}
		}
	} else if scope_mode == 'all-registered' {
		plan.scope_names = declared_names.clone()
	} else {
		plan.scope_names = []string{}
	}
	return plan, []Contract04Diagnostic{}
}

pub fn contract04_assemble_bytes(bytes []u8, bindings Contract04Bindings,
	host_allow_no_policy bool, installed_contract string, max_steps_ceiling i64,
	open_timeout_ms i64, cleanup_timeout_ms i64, cancel_fn ?fn () bool) Contract04AssemblyOutcome {
	if open_timeout_ms <= 0 || cleanup_timeout_ms <= 0 {
		return Contract04AssemblyOutcome{
			diagnostics: [contract04_diag('binding', 'CONFIG_BINDING_UNRESOLVED', '',
				'candidate preparation bounds are unavailable')]
		}
	}
	if bytes.len > contract04_max_input_bytes {
		return Contract04AssemblyOutcome{
			diagnostics: [contract04_diag('parse', 'CONFIG_JSON_TOO_LARGE', '', 'input limit exceeded')]
		}
	}
	text := bytes.bytestr()
	revision := contract04_sha256_hex(bytes)
	mut lifetime := contract04_resource_lifetime(cleanup_timeout_ms)
	mut report := contract04_assembly_report(fn [mut lifetime] () []Contract04Diagnostic {
		return lifetime.release()
	}, revision)
	parsed := contract04_parse_strict_document(text)
	if parsed.code != '' {
		return Contract04AssemblyOutcome{
			report: report
			diagnostics: [contract04_diag('parse', parsed.code, '', parsed.message)]
			cleanup_diagnostics: lifetime.release()
		}
	}
	document := parsed.value
	diagnostics := contract04_validate_document(document, host_allow_no_policy)
	if diagnostics.len > 0 {
		return Contract04AssemblyOutcome{
			report: report
			diagnostics: diagnostics
			cleanup_diagnostics: lifetime.release()
		}
	}
	expected_contract := if installed_contract != '' { installed_contract } else { contract04_spec_version }
	if expected_contract != contract04_spec_version ||
		contract04_string_field(document, 'contractVersion', '') != expected_contract {
		return Contract04AssemblyOutcome{
			report: report
			diagnostics: [contract04_diag('semantics', 'CONFIG_CONTRACT_UNSUPPORTED', 'contractVersion',
				'execution contract is not supported by this implementation')]
			cleanup_diagnostics: lifetime.release()
		}
	}
	if cancelled := cancel_fn {
		if cancelled() {
			return Contract04AssemblyOutcome{
				report: report
				diagnostics: c04_refusal('CONFIG_BINDING_UNRESOLVED', '', 'binding')
				cleanup_diagnostics: lifetime.release()
			}
		}
	}
	plan, plan_diags := c04_preflight(document, bindings, mut report, max_steps_ceiling,
		host_allow_no_policy)
	if plan_diags.len > 0 {
		cleanup := lifetime.release()
		mut combined := plan_diags.clone()
		combined << cleanup
		return Contract04AssemblyOutcome{
			report: report
			diagnostics: combined
			cleanup_diagnostics: cleanup
		}
	}
	mut mcp_resources := map[string]int{}
	mut primary_diags := []Contract04Diagnostic{}
	for entry in plan.mcp_entries {
		opener := entry.plan.open or { continue }
		if cancelled := cancel_fn {
			if cancelled() {
				primary_diags << c04_refusal('CONFIG_BINDING_UNRESOLVED', entry.path, 'binding')[0]
				break
			}
		}
		mut open_timeout := open_timeout_ms
		if open_timeout <= 0 {
			open_timeout = 5000
		}
		resource := c04_lifetime_open_owned(mut lifetime, entry.path, open_timeout, opener,
			entry.plan.close, 'binding', 'CONFIG_BINDING_UNRESOLVED') or {
			primary_diags << c04_diag_from_error(err)
			break
		}
		mcp_resources[entry.id] = resource
	}
	if primary_diags.len == 0 {
		if installer := plan.installer {
			for item in plan.extensions {
				if cancelled := cancel_fn {
					if cancelled() {
						primary_diags << c04_refusal('CONFIG_BINDING_UNRESOLVED', 'extensions', 'binding')[0]
						break
					}
				}
				ext_plan := item.plan
				install_fn := installer.install or {
					primary_diags << c04_refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions', 'binding')[0]
					break
				}
				activate_fn := installer.activate or {
					primary_diags << c04_refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions', 'binding')[0]
					break
				}
				cleanup_fn := installer.cleanup or {
					primary_diags << c04_refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions', 'binding')[0]
					break
				}
				opener := fn [ext_plan, install_fn, activate_fn] () Contract04OpenResult {
					resource := install_fn(ext_plan) or {
						return Contract04OpenResult{error_message: err.msg()}
					}
					if resource == 0 {
						return Contract04OpenResult{error_message: 'extension install returned no owned resource'}
					}
					activate_fn(resource) or {
						return Contract04OpenResult{
							resource: resource
							has_resource: true
							error_message: err.msg()
						}
					}
					return Contract04OpenResult{resource: resource, has_resource: true}
				}
				resource := c04_lifetime_open_owned(mut lifetime, 'extensions', open_timeout_ms,
					opener, cleanup_fn, 'binding', 'CONFIG_EXTENSION_UNRESOLVED') or {
					primary_diags << c04_diag_from_error(err)
					break
				}
				_ = resource
				report.extensions << ext_plan.id
			}
		}
	}
	if primary_diags.len == 0 {
		if cancelled := cancel_fn {
			if cancelled() {
				primary_diags << c04_refusal('CONFIG_BINDING_UNRESOLVED', '', 'binding')[0]
			}
		}
	}
	if primary_diags.len > 0 {
		cleanup := lifetime.release()
		mut combined := primary_diags.clone()
		combined << cleanup
		return Contract04AssemblyOutcome{
			report: report
			diagnostics: combined
			cleanup_diagnostics: cleanup
		}
	}
	mut options := agent_options(plan.model)
	options.tools = plan.tools.clone()
	options.max_steps = plan.max_steps
	if plan.policy != none {
		hook := plan.policy or { return Contract04AssemblyOutcome{} }
		options.policy_action = hook
		options.require_policy = true
	} else {
		options.require_policy = false
	}
	if plan.scope_names.len == 0 {
		options.allowed_tools = ['__praxo_candidate_no_tools__']
	} else {
		options.allowed_tools = plan.scope_names.clone()
	}
	options.require_tool_scope = true
	digest := contract04_sha256_text(encode_json(document))
	handle := &Contract04AssemblyHandle{
		options: options
		report: report
		revision: revision
		definition_digest: digest
		mutex: sync.new_mutex()
		mcp_resources: mcp_resources
	}
	return Contract04AssemblyOutcome{
		handle: handle
		report: report
	}
}

pub fn contract04_assemble(text string, bindings Contract04Bindings,
	host_allow_no_policy bool, installed_contract string) Contract04AssemblyOutcome {
	return contract04_assemble_bytes(text.bytes(), bindings, host_allow_no_policy,
		installed_contract, 0, 5000, 1000, none)
}
