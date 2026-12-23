module portableshared

import praxo
import x.json2

pub struct SharedModelHints {
pub:
	base_url       string
	credential_env string
	timeout_ms     int
}

pub struct SharedExtensionPlan {
pub:
	id          string
	version     string
	digest      string
	permissions []string
}

pub struct SharedMCPServerBinding {
pub:
	id           string
	binding      string
	capabilities []string
}

pub type SharedMCPServerFactory = fn (id string, binding string) &SharedMCPServerBinding
pub type SharedModelFactory = fn (adapter string, model string) &praxo.Model
pub type SharedModelWithHintsFactory = fn (adapter string, model string, hints SharedModelHints) &praxo.Model
pub type SharedToolFactory = fn (name string, binding string) &praxo.Tool
pub type SharedPolicyFactory = fn (binding string) praxo.PolicyActionHook
pub type SharedExtensionSupported = fn (id string) bool
pub type SharedExtensionResolve = fn (id string, config json2.Any) bool
pub type SharedExtensionPlanFactory = fn (id string, config json2.Any) !SharedExtensionPlan
pub type SharedExtensionInstall = fn (plan SharedExtensionPlan) !
pub type SharedExtensionActivate = fn (plan SharedExtensionPlan) !
pub type SharedExtensionCleanup = fn (plan SharedExtensionPlan)

pub struct SharedBindings {
pub:
	model               ?SharedModelFactory
	model_with_hints    ?SharedModelWithHintsFactory
	tool                ?SharedToolFactory
	policy              ?SharedPolicyFactory
	capabilities        []string
	extension_supported ?SharedExtensionSupported
	extension_resolve   ?SharedExtensionResolve
	extension_plan      ?SharedExtensionPlanFactory
	extension_install   ?SharedExtensionInstall
	extension_activate  ?SharedExtensionActivate
	extension_cleanup   ?SharedExtensionCleanup
	mcp_server          ?SharedMCPServerFactory
}

pub struct SharedLoadOptions {
pub:
	max_steps_ceiling   int
	host_allow_no_policy bool
}

struct PendingSharedExtension {
	id       string
	config   json2.Any
	has_plan bool
	plan     SharedExtensionPlan
}

fn cleanup_extensions(plans []SharedExtensionPlan, bindings SharedBindings) {
	if cleanup := bindings.extension_cleanup {
		for index := plans.len - 1; index >= 0; index-- {
			cleanup(plans[index])
		}
	}
}

fn shared_error(diagnostics []Diagnostic) IError {
	code := if diagnostics.len > 0 { diagnostics[0].code } else { 'CONFIG_INVALID' }
	return praxo.praxo_error(code, 'portable config rejected')
}

pub fn load(text string, bindings SharedBindings, options SharedLoadOptions) !praxo.AgentOptions {
	parsed := parse_text(text)
	if parsed.diagnostics.len > 0 {
		return shared_error(parsed.diagnostics)
	}
	root := parsed.root
	validation := validate_document(root, options.host_allow_no_policy)
	if validation.len > 0 {
		return shared_error(validation)
	}
	if text_at(root, 'contractVersion') != shared_contract_version {
		return praxo.praxo_error('CONFIG_CONTRACT_UNSUPPORTED', 'portable config rejected')
	}
	agent := get_field(root, 'agent')
	mut steps := shared_default_max_steps
	if has_field(agent, 'limits') && has_field(get_field(agent, 'limits'), 'maxSteps') {
		steps = int(int_at(get_field(agent, 'limits'), 'maxSteps'))
	}
	if options.max_steps_ceiling > 0 && steps > options.max_steps_ceiling {
		return praxo.praxo_error('CONFIG_MAX_STEPS_CEILING', 'portable config rejected')
	}
	if has_field(agent, 'requirements') {
		for requirement in as_array(get_field(agent, 'requirements')) {
			if requirement is string {
				if requirement !in bindings.capabilities {
					return praxo.praxo_error('CONFIG_CAPABILITY_UNSUPPORTED',
						'portable config rejected')
				}
			}
		}
	}
	if has_field(root, 'mcpServers') {
		for server in as_array(get_field(root, 'mcpServers')) {
			identifier := text_at(server, 'id')
			server_binding := text_at(server, 'binding')
			mut required := true
			if has_field(server, 'required') {
				required_value := get_field(server, 'required')
				if required_value is bool {
					required = required_value
				}
			}
			mut instance := &SharedMCPServerBinding(unsafe { nil })
			if factory := bindings.mcp_server {
				instance = factory(identifier, server_binding)
			}
			if instance == unsafe { nil } || instance.id != identifier ||
				instance.binding != server_binding {
				if required {
					return praxo.praxo_error('CONFIG_BINDING_UNRESOLVED',
						'portable config rejected')
				}
				continue
			}
			mut missing := false
			if has_field(server, 'capabilities') {
				for capability in as_array(get_field(server, 'capabilities')) {
					if capability is string {
						if capability !in instance.capabilities {
							missing = true
							break
						}
					} else {
						missing = true
						break
					}
				}
			}
			if missing {
				if required {
					return praxo.praxo_error('CONFIG_BINDING_UNRESOLVED',
						'portable config rejected')
				}
				continue
			}
		}
	}
	mut pending_extensions := []PendingSharedExtension{}
	if has_field(root, 'extensions') {
		for extension in as_array(get_field(root, 'extensions')) {
			id := text_at(extension, 'id')
			mut required := true
			if has_field(extension, 'required') {
				required_value := get_field(extension, 'required')
				if required_value is bool {
					required = required_value
				}
			}
			extension_config := get_field(extension, 'config')
			if plan_factory := bindings.extension_plan {
				mut planned := true
				plan := plan_factory(id, extension_config) or {
					if required {
						return praxo.praxo_error('CONFIG_EXTENSION_UNSUPPORTED',
							'portable config rejected')
					}
					planned = false
					SharedExtensionPlan{}
				}
				if !planned {
					continue
				}
				if plan.id != id {
					return praxo.praxo_error('CONFIG_EXTENSION_UNRESOLVED', 'portable config rejected')
				}
				pending_extensions << PendingSharedExtension{
					id: id
					config: extension_config
					has_plan: true
					plan: plan
				}
				continue
			}
			mut supported := false
			if factory := bindings.extension_supported {
				supported = factory(id)
			}
			if !supported {
				if required {
					return praxo.praxo_error('CONFIG_EXTENSION_UNSUPPORTED',
						'portable config rejected')
				}
				continue
			}
			pending_extensions << PendingSharedExtension{
				id: id
				config: extension_config
			}
		}
	}
	model_node := get_field(agent, 'model')
	mut timeout_ms := 0
	if has_field(model_node, 'timeoutMs') {
		timeout_ms = int(int_at(model_node, 'timeoutMs'))
	}
	hints := SharedModelHints{
		base_url: text_at(model_node, 'baseUrl')
		credential_env: text_at(get_field(model_node, 'credentials'), 'apiKeyEnv')
		timeout_ms: timeout_ms
	}
	mut model := &praxo.Model(unsafe { nil })
	if factory := bindings.model_with_hints {
		model = factory(text_at(model_node, 'adapter'), text_at(model_node, 'model'), hints)
	} else if factory := bindings.model {
		model = factory(text_at(model_node, 'adapter'), text_at(model_node, 'model'))
	}
	if model == unsafe { nil } {
		return praxo.praxo_error('CONFIG_BINDING_UNRESOLVED', 'portable config rejected')
	}
	mut binding_by_name := map[string]string{}
	mut declared_names := []string{}
	if has_field(agent, 'tools') {
		for tool in as_array(get_field(agent, 'tools')) {
			name := text_at(tool, 'name')
			declared_names << name
			binding_by_name[name] = text_at(tool, 'binding')
		}
	}
	scope := get_field(get_field(agent, 'governance'), 'toolScope')
	scope_mode := text_at(scope, 'mode')
	mut allowed := []string{}
	if scope_mode == 'named' {
		for name in as_array(get_field(scope, 'names')) {
			if name is string {
				allowed << name
			}
		}
	} else if scope_mode == 'all-registered' {
		allowed = declared_names.clone()
	} else if scope_mode != 'none' {
		return praxo.praxo_error('CONFIG_SCHEMA_INVALID', 'portable config rejected')
	}
	mut tools := []&praxo.Tool{}
	for name in allowed {
		binding := binding_by_name[name] or { '' }
		mut tool := &praxo.Tool(unsafe { nil })
		if factory := bindings.tool {
			tool = factory(name, binding)
		}
		if tool == unsafe { nil } || tool.name != name {
			return praxo.praxo_error('CONFIG_BINDING_UNRESOLVED', 'portable config rejected')
		}
		tools << tool
	}
	policy_node := get_field(get_field(agent, 'governance'), 'policy')
	policy_mode := text_at(policy_node, 'mode')
	mut policy_hook := ?praxo.PolicyActionHook(none)
	if policy_mode == 'required' {
		if factory := bindings.policy {
			policy_hook = factory(text_at(policy_node, 'binding'))
		}
		if policy_hook == none {
			return praxo.praxo_error('CONFIG_BINDING_UNRESOLVED', 'portable config rejected')
		}
	} else if policy_mode == 'none' && !options.host_allow_no_policy {
		return praxo.praxo_error('CONFIG_POLICY_NOT_PERMITTED', 'portable config rejected')
	}
	mut activated := []SharedExtensionPlan{}
	for pending in pending_extensions {
		if pending.has_plan {
			install := bindings.extension_install or {
				return praxo.praxo_error('CONFIG_EXTENSION_UNRESOLVED', 'portable config rejected')
			}
			install(pending.plan) or {
				cleanup_extensions(activated, bindings)
				return praxo.praxo_error('CONFIG_EXTENSION_UNRESOLVED', 'portable config rejected')
			}
			activate := bindings.extension_activate or {
				return praxo.praxo_error('CONFIG_EXTENSION_UNRESOLVED', 'portable config rejected')
			}
			activate(pending.plan) or {
				activated << pending.plan
				cleanup_extensions(activated, bindings)
				return praxo.praxo_error('CONFIG_EXTENSION_UNRESOLVED', 'portable config rejected')
			}
			activated << pending.plan
		} else if resolver := bindings.extension_resolve {
			if !resolver(pending.id, pending.config) {
				return praxo.praxo_error('CONFIG_EXTENSION_UNRESOLVED', 'portable config rejected')
			}
		}
	}
	mut result := praxo.agent_options(model)
	result.tools = tools
	result.max_steps = steps
	result.allowed_tools = allowed
	if hook := policy_hook {
		result.policy_action = hook
	}
	result.require_policy = policy_mode == 'required'
	result.require_tool_scope = allowed.len > 0
	return result
}
