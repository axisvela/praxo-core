module portableshared

import praxo

pub type SharedModelFactory = fn (adapter string, model string) &praxo.Model
pub type SharedToolFactory = fn (name string, binding string) &praxo.Tool
pub type SharedPolicyFactory = fn (binding string) praxo.PolicyActionHook

pub struct SharedBindings {
pub:
	model        ?SharedModelFactory
	tool         ?SharedToolFactory
	policy       ?SharedPolicyFactory
	capabilities []string
}

pub struct SharedLoadOptions {
pub:
	max_steps_ceiling   int
	host_allow_no_policy bool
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
	model_node := get_field(agent, 'model')
	mut model := &praxo.Model(unsafe { nil })
	if factory := bindings.model {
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
