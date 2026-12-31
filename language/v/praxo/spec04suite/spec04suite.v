module spec04suite

import os
import praxo
import praxo.experimental.portableshared
import sync
import time
import x.json2

struct GovRecorder04 {
mut:
	names           []json2.Any
	args            []json2.Any
	last_authorized string
}

struct IntBox04 {
mut:
	value int
}

struct LogBox04 {
mut:
	items []string
}

@[heap]
struct BlockingGate04 {
mut:
	mutex    &sync.Mutex = unsafe { nil }
	entered  bool
	released bool
	calls    int
}

fn check04(condition bool, message string) {
	if !condition {
		panic('SPEC04 check failed: ${message}')
	}
}

fn obj04(m map[string]json2.Any) json2.Any {
	return json2.Any(m)
}

fn spec_root04() string {
	configured := os.getenv('PRAXO_SPEC_ROOT')
	if configured != '' {
		if os.exists(configured + '/contract-0.4.0/governance.json') {
			return configured
		}
		if os.exists(configured + '/spec/contract-0.4.0/governance.json') {
			return configured + '/spec'
		}
		panic('configured PRAXO_SPEC_ROOT missing contract-0.4.0: ${configured}')
	}
	mut current := os.getwd()
	for _ in 0 .. 10 {
		if os.exists(current + '/spec/contract-0.4.0/governance.json') {
			return current + '/spec'
		}
		if os.exists(current + '/contract-0.4.0/governance.json') {
			return current
		}
		parent := os.dir(current)
		if parent == current {
			break
		}
		current = parent
	}
	panic('active spec fixtures not found from ${os.getwd()}')
}

fn read_text04(relative string) string {
	return os.read_file(spec_root04() + '/' + relative) or { panic(err) }
}

fn read_json04(relative string) json2.Any {
	return praxo.parse_json(read_text04(relative)) or { panic(err) }
}

fn field_obj04(value json2.Any, key string) map[string]json2.Any {
	return praxo.contract04_object(praxo.contract04_field(value, key))
}

fn str_list04(value json2.Any) []string {
	return praxo.contract04_string_array(value)
}

fn allow_policy04(_action praxo.Action) praxo.Decision {
	return praxo.decision(true, '')
}

fn static_model_binding04(_adapter string, _model string, _hints praxo.Contract04ModelHints) &praxo.Model {
	return praxo.static_model('done')
}

fn tool_binding04(name string, _binding string) &praxo.Tool {
	mut tool := praxo.func_tool(name, name)
	tool.invoke = fn (arguments map[string]json2.Any) json2.Any {
		return json2.Any(arguments)
	}
	return tool
}

fn allow_policy_factory04(_binding string) ?praxo.Contract04Policy {
	return ?praxo.Contract04Policy(allow_policy04)
}

fn default_bindings04() praxo.Contract04Bindings {
	mut bindings := praxo.contract04_bindings()
	bindings.model = static_model_binding04
	bindings.tool = tool_binding04
	bindings.policy = allow_policy_factory04
	bindings.mcp_planner = fn (id string, binding string) ?praxo.Contract04McpPlan {
		return ?praxo.Contract04McpPlan(praxo.contract04_mcp_plan(id, binding,
			['tools.list', 'tools.call', 'tools.read']))
	}
	mut installer := &praxo.Contract04ExtensionInstaller{
		plan: fn (id string, _config json2.Any) !praxo.Contract04ExtensionPlan {
			return praxo.Contract04ExtensionPlan{id: id, version: '1.0.0', digest: 'sha256:fixture'}
		}
		verify: fn (_plan praxo.Contract04ExtensionPlan) bool { return true }
		install: fn (_plan praxo.Contract04ExtensionPlan) !int { return 1 }
		activate: fn (_resource int) ! {}
		cleanup: fn (_resource int) ! {}
	}
	bindings.extension_installer = installer
	return bindings
}

fn diag_pair04(value praxo.Contract04Diagnostic) string {
	return '${value.stage}/${value.code}'
}

fn has_diag04(items []praxo.Contract04Diagnostic, stage string, code string) bool {
	for item in items {
		if item.stage == stage && item.code == code {
			return true
		}
	}
	return false
}

fn minimal04(tools []string) string {
	mut tool_defs := []json2.Any{}
	for name in tools {
		tool_defs << obj04({
			'name': json2.Any(name)
			'binding': json2.Any('tool.${name}.v1')
		})
	}
	doc := obj04({
		'apiVersion': json2.Any('praxo.config/v1')
		'contractVersion': json2.Any('0.4.0')
		'agent': obj04({
			'model': obj04({
				'adapter': json2.Any('fixture')
				'model': json2.Any('fixture')
			})
			'governance': obj04({
				'policy': obj04({
					'mode': json2.Any('required')
					'binding': json2.Any('policy.read.v1')
				})
				'toolScope': obj04({'mode': json2.Any('all-registered')})
			})
			'tools': json2.Any(tool_defs)
		})
	})
	return praxo.encode_json(doc)
}

fn governance_suite04() {
	fixture := read_json04('contract-0.4.0/governance.json')
	mut common := 0
	mut skipped := 0
	for vector in praxo.get_array(fixture, 'vectors') {
		if (praxo.get_string(vector, 'scope') or { '' }) == 'seam' {
			seam := praxo.get_string(vector, 'requiresSeam') or { '' }
			check04(seam != '' && praxo.contract04_has(praxo.contract04_field(fixture, 'seams'), seam),
				'seam skip declared')
			skipped++
			continue
		}
		id := praxo.get_string(vector, 'id') or { '' }
		names := str_list04(praxo.contract04_field(vector, 'tools'))
		mut rec := &GovRecorder04{}
		mut tools := []&praxo.Tool{}
		for name in names {
			tool_name := name
			mut tool := praxo.func_tool(tool_name, tool_name)
			tool.invoke = fn [mut rec, tool_name] (arguments map[string]json2.Any) json2.Any {
				rec.names << json2.Any(tool_name)
				rec.args << json2.Any(arguments.clone())
				return json2.Any('recorded')
			}
			tools << tool
		}
		mut script := []praxo.Response{}
		for item in praxo.contract04_array(praxo.contract04_field(vector, 'script')) {
			mut calls := []praxo.ToolCall{}
			for raw_call in praxo.contract04_array(praxo.contract04_field(item, 'toolCalls')) {
				call_id := praxo.get_string(raw_call, 'id') or { '' }
				call_name := praxo.get_string(raw_call, 'name') or { '' }
				args := praxo.contract04_object(praxo.contract04_field(raw_call, 'arguments'))
				calls << praxo.tool_call(call_id, call_name, args)
			}
			content := praxo.get_string(item, 'content') or { '' }
			script << praxo.response(praxo.message_assistant(content, calls), praxo.usage(0, 0))
		}
		mut options := praxo.agent_options(praxo.scripted_model(script))
		options.tools = tools
		options.allowed_tools = names.clone()
		options.require_policy = true
		options.require_tool_scope = true
		max_steps := praxo.get_int(vector, 'maxSteps', 8)
		options.max_steps = max_steps
		sink := &praxo.Sink{}
		options.events = sink
		policy_def := field_obj04(vector, 'policy')
		policy_error_on_tool := praxo.get_string(vector, 'policyErrorOnTool') or { '' }
		policy_hook := fn [mut rec, policy_def, policy_error_on_tool] (action_value praxo.Action) !praxo.Decision {
			if action_value.kind != 'tool.invoke' {
				return praxo.decision(true, '')
			}
			tool_name := action_value.tool_name
			rec.last_authorized = tool_name
			if policy_error_on_tool != '' && tool_name == policy_error_on_tool {
				return praxo.praxo_error('AGENT_POLICY_FAILED', 'backend failed')
			}
			if tool_name in str_list04(praxo.contract04_field(policy_def, 'denyTools')) {
				return praxo.decision(false, 'denied')
			}
			mut path := praxo.contract04_string_field(policy_def, 'allowNestedPath', '')
			if path == '' {
				path = praxo.contract04_string_field(policy_def, 'allowArgument', '')
			}
			if path != '' {
				mut actual := json2.Any(action_value.arguments.clone())
				for part in path.split('.') {
					actual = praxo.contract04_field(actual, part)
				}
				mut allowed := false
				for expected_value in praxo.contract04_array(praxo.contract04_field(policy_def, 'allowValues')) {
					if praxo.json_equals(actual, expected_value) {
						allowed = true
					}
				}
				return praxo.decision(allowed, if allowed { '' } else { 'denied' })
			}
			return praxo.decision(true, '')
		}
		options.policy_result = policy_hook
		before_patch := praxo.contract04_field(vector, 'beforeToolPatch')
		before_deep := praxo.contract04_field(vector, 'beforeToolDeepPatch')
		rename := praxo.get_string(vector, 'beforeToolRename') or { '' }
		if !praxo.json_equals(before_patch, json2.null) || !praxo.json_equals(before_deep, json2.null) || rename != '' {
			options.tool_middleware << fn [before_patch, before_deep, rename] (call_value praxo.ToolCall) praxo.ToolCallOverride {
				patch := if !praxo.json_equals(before_deep, json2.null) { before_deep } else { before_patch }
				mut args := call_value.arguments.clone()
				if !praxo.json_equals(patch, json2.null) {
					merged := praxo.contract04_merge_json(json2.Any(args), patch)
					args = praxo.contract04_object(merged)
				}
				final_name := if rename != '' { rename } else { call_value.name }
				return praxo.ToolCallOverride{call: praxo.tool_call(call_value.id, final_name, args)}
			}
		}
		interrupt_tool := praxo.get_string(vector, 'interruptTool') or { '' }
		if interrupt_tool != '' {
			options.interrupt_on = [interrupt_tool]
			mode := praxo.get_string(vector, 'interrupt') or { '' }
			edit_args := praxo.contract04_object(praxo.contract04_field(vector, 'interruptArguments'))
			options.on_interrupt_decision = fn [mode, edit_args] (_interrupt praxo.Interrupt) praxo.InterruptDecision {
				if mode == 'edit' {
					return praxo.InterruptDecision{action: praxo.interrupt_edit, arguments: edit_args}
				}
				if mode == 'reject' {
					return praxo.InterruptDecision{action: praxo.interrupt_reject, reason: 'fixture rejected'}
				}
				return praxo.InterruptDecision{action: praxo.interrupt_approve}
			}
		}
		mut output := ''
		mut failure_code := ''
		mut failure_message := ''
		mut failed := false
		result := praxo.run_agent(options, praxo.session('gov04', []praxo.Message{}), 'go') or {
			failed = true
			failure_code = praxo.error_code(err)
			failure_message = err.msg()
			praxo.RunResult{}
		}
		if !failed {
			output = result.output
		}
		mut events := []json2.Any{}
		for kind in sink.kinds {
			events << json2.Any(kind)
		}
		expectation := field_obj04(vector, 'expect')
		mut accepted := []map[string]json2.Any{}
		if praxo.contract04_has(expectation, 'acceptedOutcomes') {
			for raw_expect in praxo.contract04_array(praxo.contract04_field(expectation, 'acceptedOutcomes')) {
				accepted << praxo.contract04_object(raw_expect)
			}
		} else {
			accepted << expectation
		}
		mut matched := false
		for expected in accepted {
			mut expect_error := false
			if 'error' in expected {
				if ev := expected['error'] {
					if ev is bool {
						expect_error = ev
					}
				}
			}
			if expect_error != failed {
				continue
			}
			if praxo.contract04_has(expected, 'errorCode') {
				if praxo.contract04_string_field(expected, 'errorCode', '') != failure_code {
					continue
				}
			}
			if praxo.contract04_has(expected, 'errorContains') {
				if !failure_message.contains(praxo.contract04_string_field(expected, 'errorContains', '')) {
					continue
				}
			}
			if praxo.contract04_has(expected, 'output') {
				if output != praxo.contract04_string_field(expected, 'output', '') {
					continue
				}
			}
			if praxo.contract04_has(expected, 'toolInvocations') {
				if rec.names.len != int(praxo.contract04_int_value(praxo.contract04_field(expected, 'toolInvocations'), -1)) {
					continue
				}
			}
			if praxo.contract04_has(expected, 'events') {
				if !praxo.json_equals(json2.Any(events), praxo.contract04_field(expected, 'events')) {
					continue
				}
			}
			if praxo.contract04_has(expected, 'invokedToolNames') {
				if !praxo.json_equals(json2.Any(rec.names), praxo.contract04_field(expected, 'invokedToolNames')) {
					continue
				}
			}
			if praxo.contract04_has(expected, 'invokedArguments') {
				if !praxo.json_equals(json2.Any(rec.args), praxo.contract04_field(expected, 'invokedArguments')) {
					continue
				}
			}
			if praxo.contract04_has(expected, 'lastAuthorizedToolName') {
				if rec.last_authorized != praxo.contract04_string_field(expected, 'lastAuthorizedToolName', '') {
					continue
				}
			}
			matched = true
		}
		check04(matched, 'governance ${id} failure=${failure_message} code=${failure_code} output=${output} events=${sink.kinds} names=${rec.names} args=${rec.args}')
		common++
	}
	check04(common == 11 && skipped == 1, 'governance inventory')
	println('SPEC04 governance common=11 passed; skipped=1 Go-only seam')
}

fn configuration_suite04() {
	manifest := read_json04('contract-0.4.0/config-manifest.json')
	mut count := 0
	for item in praxo.get_array(manifest, 'cases') {
		file := praxo.get_string(item, 'file') or { '' }
		raw := read_text04('portable-config/' + file)
		promoted := praxo.contract04_promote_contract(raw)
		valid := praxo.get_bool(item, 'valid', false)
		allow_no_policy := praxo.get_bool(item, 'hostAllowNoPolicy', false)
		outcome := praxo.contract04_assemble(promoted, default_bindings04(), allow_no_policy, '')
		has_handle := outcome.handle != none
		check04(has_handle == valid, 'manifest ${file} validity diags=${outcome.diagnostics}')
		for expected in praxo.contract04_array(praxo.contract04_field(item, 'expect')) {
			stage_name := praxo.contract04_string_field(expected, 'stage', '')
			code := praxo.contract04_string_field(expected, 'code', '')
			check04(has_diag04(outcome.diagnostics, stage_name, code), 'manifest ${file} missing ${stage_name}/${code}')
		}
		if handle := outcome.handle {
			mut mutable_handle := handle
			run_result := mutable_handle.run(praxo.session('manifest', []praxo.Message{}), 'go') or {
				panic('manifest run failed ${err.msg()}')
			}
			check04(run_result.output == 'done', 'manifest run output')
			mutable_handle.release()
		}
		count++
	}
	check04(count == 40, 'manifest count')

	shared_fixture := read_json04('contract-0.4.0/configuration.json')
	mut scenarios := 0
	for item in praxo.get_array(shared_fixture, 'cases') {
		mut document := praxo.contract04_copy_json(praxo.contract04_field(shared_fixture, 'document'))
		mut doc_map := praxo.contract04_object(document)
		mut server := map[string]json2.Any{}
		servers := praxo.contract04_array(doc_map['mcpServers'])
		if servers.len > 0 {
			server = praxo.contract04_object(servers[0])
		}
		if praxo.contract04_has(item, 'required') {
			server['required'] = praxo.contract04_field(item, 'required')
		}
		if praxo.contract04_has(item, 'inlineCommand') {
			server['command'] = praxo.contract04_field(item, 'inlineCommand')
		}
		doc_map['mcpServers'] = json2.Any([json2.Any(server)])
		if praxo.contract04_string_field(item, 'installedContract', '') == '0.3.0' {
			doc_map['contractVersion'] = json2.Any('0.3.0')
		}
		document = json2.Any(doc_map)
		mode := praxo.contract04_string_field(item, 'bindings', '')
		mut bindings := default_bindings04()
		if praxo.contract04_has(item, 'hostCapabilities') {
			bindings.capabilities = str_list04(praxo.contract04_field(item, 'hostCapabilities'))
		}
		bindings.mcp_planner = fn [mode] (_id string, binding string) ?praxo.Contract04McpPlan {
			if mode == 'absent' {
				return none
			}
			binding_value := if mode == 'mismatched' { 'mcp.other.v1' } else { binding }
			caps := if mode == 'missing-capability' { ['tools.list'] } else { ['tools.list', 'tools.call'] }
			return ?praxo.Contract04McpPlan(praxo.contract04_mcp_plan('catalog.v1', binding_value, caps))
		}
		outcome := praxo.contract04_assemble(praxo.encode_json(document), bindings, false, '')
		mut decision := 'accepted'
		mut skipped := []json2.Any{}
		if handle := outcome.handle {
			mut mutable_handle := handle
			report := mutable_handle.report
			if report != unsafe { nil } {
				for id in report.skipped_mcp_servers {
					skipped << json2.Any(id)
				}
			}
			mutable_handle.release()
		} else {
			code := if outcome.diagnostics.len > 0 { outcome.diagnostics[0].code } else { '' }
			if code == 'CONFIG_SCHEMA_INVALID' || code == 'CONFIG_JSON_INVALID' {
				decision = 'schema-denied'
			} else if code == 'CONFIG_CONTRACT_UNSUPPORTED' {
				decision = 'contract-denied'
			} else if code == 'CONFIG_CAPABILITY_UNSUPPORTED' {
				decision = 'capability-denied'
			} else {
				decision = 'binding-denied'
			}
		}
		observed := obj04({
			'decision': json2.Any(decision)
			'skipped': json2.Any(skipped)
		})
		check04(praxo.json_equals(observed, praxo.contract04_field(item, 'expect')),
			'scenario ${praxo.get_string(item, 'id') or { '' }} observed=${praxo.encode_json(observed)}')
		scenarios++
	}
	check04(scenarios == 8, 'scenario count')
	minimal040 := minimal04([])
	minimal030 := minimal040.replace('0.4.0', '0.3.0')
	legacy_bindings := portableshared.SharedBindings{
		model: fn (_adapter string, _model string) &praxo.Model { return praxo.static_model('done') }
		policy: fn (_binding string) praxo.PolicyActionHook { return allow_policy04 }
		capabilities: ['final-tool-reauthorization']
	}
	check04(portableshared.validate_text(minimal030, false).len == 0, 'legacy validates 0.3.0')
	_ := portableshared.load(minimal030, legacy_bindings, portableshared.SharedLoadOptions{}) or {
		panic('legacy load 0.3.0 failed: ${err.msg()}')
		praxo.AgentOptions{}
	}
	mut saw_legacy := false
	_ := portableshared.load(minimal040, legacy_bindings, portableshared.SharedLoadOptions{}) or {
		if praxo.error_code(err) == 'CONFIG_CONTRACT_UNSUPPORTED' {
			saw_legacy = true
		}
		praxo.AgentOptions{}
	}
	check04(saw_legacy, 'legacy rejects 0.4.0')
	new_diags := praxo.contract04_validate_text(minimal030, false)
	check04(has_diag04(new_diags, 'semantics', 'CONFIG_CONTRACT_UNSUPPORTED'), '0.4.0 rejects legacy')
	println('SPEC04 config manifest=40 scenarios=8 legacy-isolation=1 passed')
}

fn lifecycle_suite04() {
	mut tests := 0
	mut log := &LogBox04{}
	// owned a plan with open/close callbacks
	mut a_plan := praxo.Contract04McpPlan{
		binding: praxo.Contract04McpServerBinding{
			id: 'a.v1'
			binding: 'mcp.a.v1'
			capabilities: ['tools.list', 'tools.call']
			borrowed: false
		}
		open: fn [mut log] () praxo.Contract04OpenResult {
			log.items << 'open:a'
			return praxo.Contract04OpenResult{resource: 1, has_resource: true}
		}
		close: fn [mut log] (_resource int) ! {
			log.items << 'close:a'
		}
	}
	mut b_plan := praxo.contract04_mcp_plan('b.v1', 'mcp.b.v1', ['tools.list', 'tools.call'])
	b_plan = praxo.Contract04McpPlan{
		binding: praxo.Contract04McpServerBinding{
			id: 'b.v1'
			binding: 'mcp.b.v1'
			capabilities: ['tools.list', 'tools.call']
			borrowed: false
		}
		open: fn () praxo.Contract04OpenResult {
			return praxo.Contract04OpenResult{error_message: 'open failed'}
		}
		close: fn (_resource int) ! {}
	}
	mut doc := minimal04([])
	mut doc_map := praxo.contract04_object(praxo.parse_json(doc) or { panic(err) })
	mut agent_map := praxo.contract04_object(doc_map['agent'])
	servers := json2.Any([obj04({
		'id': json2.Any('a.v1')
		'binding': json2.Any('mcp.a.v1')
		'transport': json2.Any('host-bound')
		'capabilities': json2.Any(['tools.list', 'tools.call'])
	}), obj04({
		'id': json2.Any('b.v1')
		'binding': json2.Any('mcp.b.v1')
		'transport': json2.Any('host-bound')
		'capabilities': json2.Any(['tools.list', 'tools.call'])
	})])
	doc_map['mcpServers'] = servers
	doc = praxo.encode_json(json2.Any(doc_map))
	_ = agent_map
	mut bindings := default_bindings04()
	bindings.mcp_planner = none
	bindings.mcp_servers = {
		'mcp.a.v1': a_plan
		'mcp.b.v1': b_plan
	}
	outcome := praxo.contract04_assemble(doc, bindings, false, '')
	check04(outcome.handle == none, 'partial open failure rejects')
	check04(log.items == ['open:a', 'close:a'], 'partial open rollback order ${log.items}')
	tests++

	// borrowed resources untouched, revision pinned, released handle rejects
	log.items = []
	mut borrowed_plan := praxo.contract04_mcp_plan('a.v1', 'mcp.a.v1', ['tools.list', 'tools.call'])
	borrowed_plan = praxo.Contract04McpPlan{
		binding: praxo.Contract04McpServerBinding{
			id: 'a.v1'
			binding: 'mcp.a.v1'
			capabilities: ['tools.list', 'tools.call']
			borrowed: true
		}
		close: fn [mut log] (_resource int) ! {
			log.items << 'close:a'
		}
	}
	doc_map['mcpServers'] = json2.Any([obj04({
		'id': json2.Any('a.v1')
		'binding': json2.Any('mcp.a.v1')
		'transport': json2.Any('host-bound')
		'capabilities': json2.Any(['tools.list', 'tools.call'])
	})])
	doc = praxo.encode_json(json2.Any(doc_map))
	bindings.mcp_servers = {'mcp.a.v1': borrowed_plan}
	ok_outcome := praxo.contract04_assemble(doc, bindings, false, '')
	check04(ok_outcome.handle != none, 'borrowed assembly succeeds')
	if handle := ok_outcome.handle {
		mut mutable_handle := handle
		check04(mutable_handle.revision.len == 64 && mutable_handle.definition_digest.len == 64,
			'revision pinned')
		run_result := mutable_handle.run(praxo.session('rev', []praxo.Message{}), 'go') or {
			panic('assembly run failed ${err.msg()}')
		}
		check04(run_result.output == 'done', 'assembly runs')
		mutable_handle.release()
		mutable_handle.release()
		check04(log.items.len == 0, 'borrowed never closed')
		mut closed_rejected := false
		_ := mutable_handle.run(praxo.session('closed', []praxo.Message{}), 'go') or {
			closed_rejected = err.msg().contains('AGENT_INVALID_OPTIONS')
			praxo.RunResult{}
		}
		check04(closed_rejected, 'released handle cannot run')
	}
	tests++

	// strict numeric validation
	for field_name in ['maxSteps', 'timeoutMs'] {
		for token in ['true', '0', '-1', '1.5', '2147483648'] {
			base := minimal04([])
			raw := if field_name == 'maxSteps' {
				base.replace('"governance":', '"limits":{"maxSteps":${token}},"governance":')
			} else {
				base.replace('"adapter":', '"timeoutMs":${token},"adapter":')
			}
			diags := praxo.contract04_validate_text(raw, false)
			check04(has_diag04(diags, 'schema', 'CONFIG_SCHEMA_INVALID'),
				'strict numeric ${field_name}/${token}')
		}
	}
	for token in ['NaN', 'Infinity', '-Infinity', '1e999', '999999999999999999999999'] {
		base := minimal04([])
		injected := '"extensions":[{"id":"middleware.test.v1","config":{"nested":[${token}]}}],"agent":'
		raw := base.replace('"agent":', injected)
		diags := praxo.contract04_validate_text(raw, false)
		check04(has_diag04(diags, 'parse', 'CONFIG_JSON_INVALID'), 'nested invalid ${token}')
	}
	tests++

	// extension activation failure cleanup and preflight unsupported
	mut ext_doc_map := praxo.contract04_object(praxo.parse_json(doc) or { panic(err) })
	ext_doc_map['extensions'] = json2.Any([obj04({
		'id': json2.Any('middleware.test.v1')
	})])
	ext_doc := praxo.encode_json(json2.Any(ext_doc_map))
	log.items = []
	mut ext_bindings := default_bindings04()
	ext_bindings.mcp_planner = none
	ext_bindings.mcp_servers = {'mcp.a.v1': borrowed_plan}
	mut failing_installer := &praxo.Contract04ExtensionInstaller{
		plan: fn (id string, _config json2.Any) !praxo.Contract04ExtensionPlan {
			return praxo.Contract04ExtensionPlan{id: id, version: '1.0.0', digest: 'sha256:fixture'}
		}
		verify: fn (_plan praxo.Contract04ExtensionPlan) bool { return true }
		install: fn [mut log] (plan praxo.Contract04ExtensionPlan) !int {
			log.items << 'install:${plan.id}'
			return 2
		}
		activate: fn [mut log] (resource int) ! {
			log.items << 'activate:${resource}'
			return error('activation failed')
		}
		cleanup: fn [mut log] (resource int) ! {
			log.items << 'cleanup:${resource}'
		}
	}
	ext_bindings.extension_installer = failing_installer
	ext_outcome := praxo.contract04_assemble(ext_doc, ext_bindings, false, '')
	check04(ext_outcome.handle == none && log.items == ['install:middleware.test.v1', 'activate:2', 'cleanup:2'],
		'extension activation cleanup ${log.items}')
	tests++
	mut unsupported_bindings := default_bindings04()
	unsupported_bindings.mcp_planner = none
	unsupported_bindings.mcp_servers = {'mcp.a.v1': borrowed_plan}
	unsupported_bindings.extension_installer = none
	unsupported_bindings.supports_extension = fn (_id string) bool { return false }
	unsupported_outcome := praxo.contract04_assemble(ext_doc, unsupported_bindings, false, '')
	check04(unsupported_outcome.handle == none &&
		has_diag04(unsupported_outcome.diagnostics, 'semantics', 'CONFIG_EXTENSION_UNSUPPORTED'),
		'extension preflight unsupported')
	tests++
	println('SPEC04 config lifecycle/strictness tests=${tests} passed')
}

fn trace_outcome04(mut manager praxo.Contract04Delegation,
	mut nodes map[string]&praxo.Contract04Parent,
	mut reservations map[string]&praxo.Contract04Reservation, step json2.Any) string {
	op := praxo.contract04_string_field(step, 'op', '')
	id := praxo.contract04_string_field(step, 'id', '')
	if op == 'launch' {
		for forbidden in ['depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'policy', 'registry'] {
			if praxo.contract04_has(step, forbidden) {
				return 'reset-denied'
			}
		}
		parent_id := praxo.contract04_string_field(step, 'parent', '')
		mut parent := manager.root()
		if parent_id != 'root' {
			parent = nodes[parent_id] or { &praxo.Contract04Parent{} }
		}
		admission := manager.admit(parent, str_list04(praxo.contract04_field(step, 'tools')), id,
			str_list04(praxo.contract04_field(step, 'deniedTools')), none, step)
		if admission.parent != unsafe { nil } {
			nodes[id] = admission.parent
		}
		return admission.outcome
	}
	if op == 'cancel' {
		node := nodes[id] or { return 'parent-denied' }
		return manager.cancel(node)
	}
	if op == 'reserve' || op == 'call' {
		mut node := manager.root()
		if id != 'root' {
			node = nodes[id] or { return 'parent-denied' }
		}
		unit := praxo.contract04_string_field(step, 'unit', '')
		tool_name := praxo.contract04_string_field(step, 'tool', '')
		key := praxo.contract04_string_field(step, 'reservation', '')
		if op == 'reserve' {
			result := manager.reserve(node, unit, key, tool_name, praxo.Action{}, false)
			if result.outcome == 'reserved' && result.reservation != unsafe { nil } {
				reservations[key] = result.reservation
			}
			return result.outcome
		}
		return manager.call(node, unit, tool_name)
	}
	if op == 'dispatch' || op == 'release' {
		key := praxo.contract04_string_field(step, 'reservation', '')
		reservation := reservations[key] or { return 'reservation-denied' }
		if op == 'dispatch' {
			return manager.dispatch(reservation)
		}
		return manager.release(reservation)
	}
	return 'unknown'
}

fn delegation_suite04() {
	fixture := read_json04('contract-0.4.0/delegation.json')
	mut traces := 0
	mut steps := 0
	for item in praxo.get_array(fixture, 'cases') {
		mut root := praxo.contract04_copy_json(praxo.contract04_field(fixture, 'root'))
		if praxo.contract04_has(item, 'root') {
			root = praxo.contract04_merge_json(root, praxo.contract04_field(item, 'root'))
		}
		mut manager := praxo.contract04_new_delegation_config(root, []&praxo.Tool{}, []praxo.Contract04Policy{}, 1, 32) or {
			panic('delegation init failed ${err.msg()}')
		}
		mut nodes := map[string]&praxo.Contract04Parent{}
		nodes['root'] = manager.root()
		mut reservations := map[string]&praxo.Contract04Reservation{}
		case_id := praxo.get_string(item, 'id') or { '' }
		for step in praxo.contract04_array(praxo.contract04_field(item, 'steps')) {
			outcome := trace_outcome04(mut manager, mut nodes, mut reservations, step)
			expected := praxo.contract04_string_field(step, 'expect', '')
			check04(outcome == expected, '${case_id} step ${steps} op=${praxo.contract04_string_field(step, 'op', '')} got=${outcome} want=${expected}')
			steps++
		}
		mut consumed_json := map[string]json2.Any{}
		for key, value in manager.consumed() {
			consumed_json[key] = json2.Any(value)
		}
		actual := obj04({
			'effects': json2.Any(manager.effects())
			'consumed': json2.Any(consumed_json)
		})
		check04(praxo.json_equals(actual, praxo.contract04_field(item, 'expect')),
			'${case_id} totals actual=${praxo.encode_json(actual)}')
		traces++
	}
	check04(traces == 17, '17 traces')
	println('SPEC04 delegation traces=${traces} steps=${steps} passed')

	mut effects := &IntBox04{}
	mut read_tool := praxo.func_tool('read', 'read')
	read_tool.invoke = fn [mut effects] (_arguments map[string]json2.Any) json2.Any {
		effects.value++
		return json2.Any('read')
	}
	model := praxo.callback_model(fn (request_value praxo.Request) !praxo.Response {
		if request_value.messages.len > 0 &&
			request_value.messages[request_value.messages.len - 1].role == 'tool' {
			return praxo.response(praxo.message_assistant('done', []praxo.ToolCall{}), praxo.usage(0, 0))
		}
		return praxo.response(praxo.message_assistant('', [praxo.tool_call('c1', 'read', {
			'text': json2.Any('hello')
		})]), praxo.usage(0, 0))
	})
	root := obj04({
		'tools': json2.Any(['read', 'write'])
		'delegable': json2.Any(['read'])
		'ceiling': json2.Any(['read', 'write'])
		'limits': obj04({
			'childRuns': json2.Any(2)
			'modelCalls': json2.Any(4)
			'toolCalls': json2.Any(2)
		})
		'maxDepth': json2.Any(2)
	})
	mut manager := praxo.contract04_new_delegation_config(root, [read_tool],
		[]praxo.Contract04Policy{}, 1, 8) or { panic('manager init failed') }
	check04(manager.root().depth() == 0, 'root depth')
	mut task := manager.launch_agent(manager.root(), ['read'], model,
		praxo.session('child', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('launch failed ${err.msg()}')
	}
	task_result := task.wait()
	check04(task_result.state == 'completed' && effects.value == 1,
		'real agent child ${task_result.state} ${task_result.error_code}')
	check04(manager.consumed()['childRuns'] == 1 && manager.consumed()['modelCalls'] == 2 &&
		manager.consumed()['toolCalls'] == 1, 'real agent budgets charged')
	mut descendant := manager.launch_agent(task.parent(), ['read'], model,
		praxo.session('desc', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('descendant launch failed')
	}
	check04(descendant.wait().state == 'completed' && effects.value == 2, 'descendant shares budget')
	mut overflow_denied := false
	overflow_task := manager.launch_agent(manager.root(), ['read'], model,
		praxo.session('overflow', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		overflow_denied = err.msg().contains('AGENT_INVALID_OPTIONS')
		&praxo.Contract04Task{}
	}
	check04(overflow_denied && overflow_task.node == unsafe { nil } && effects.value == 2,
		'exhausted admission no effects')

	deny_policy04 := praxo.Contract04Policy(fn (_action praxo.Action) praxo.Decision {
		return praxo.decision(false, 'denied')
	})
	mut deny_manager := praxo.contract04_new_delegation_config(root, [read_tool],
		[deny_policy04], 1, 8) or { panic('policy deny manager init failed') }
	mut deny_task := deny_manager.launch_agent(deny_manager.root(), ['read'], model,
		praxo.session('policy-deny', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('policy deny launch failed')
	}
	deny_result := deny_task.wait()
	check04(deny_result.state == 'failed' && deny_result.error_code == 'AGENT_POLICY_DENIED' &&
		effects.value == 2, 'delegation policy denial code ${deny_result.error_code}')

	error_root := obj04({
		'tools': json2.Any(['read'])
		'delegable': json2.Any(['read'])
		'ceiling': json2.Any(['read'])
		'limits': obj04({
			'childRuns': json2.Any(1)
			'modelCalls': json2.Any(2)
			'toolCalls': json2.Any(1)
		})
		'maxDepth': json2.Any(1)
		'policyError': json2.Any(true)
	})
	mut error_manager := praxo.contract04_new_delegation_config(error_root, [read_tool],
		[]praxo.Contract04Policy{}, 1, 8) or { panic('policy error manager init failed') }
	mut error_task := error_manager.launch_agent(error_manager.root(), ['read'], model,
		praxo.session('policy-error', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('policy error launch failed')
	}
	error_result := error_task.wait()
	check04(error_result.state == 'failed' && error_result.error_code == 'POLICY_ERROR' &&
		effects.value == 2, 'delegation policy backend error code ${error_result.error_code}')
	println('SPEC04 delegation root/reservation edges=8 passed')

	// queued cancellation releases capacity without refunding admission
	queued_root := obj04({
		'tools': json2.Any(['read'])
		'delegable': json2.Any(['read'])
		'ceiling': json2.Any(['read'])
		'limits': obj04({
			'childRuns': json2.Any(4)
			'modelCalls': json2.Any(4)
			'toolCalls': json2.Any(0)
		})
		'maxDepth': json2.Any(1)
	})
	mut queued_manager := praxo.contract04_new_delegation_config(queued_root, []&praxo.Tool{},
		[]praxo.Contract04Policy{}, 1, 1) or { panic('queued manager init failed') }
	queued_manager.pause()
	mut queued_calls := &IntBox04{}
	queued_model := praxo.callback_model(fn [mut queued_calls] (_request praxo.Request) !praxo.Response {
		queued_calls.value++
		return praxo.response(praxo.message_assistant('unexpected', []praxo.ToolCall{}), praxo.usage(0, 0))
	})
	mut queued_first := queued_manager.launch_agent(queued_manager.root(), []string{},
		queued_model, praxo.session('queued-1', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('queued first failed')
	}
	mut queued_second := queued_manager.launch_agent(queued_manager.root(), []string{},
		queued_model, praxo.session('queued-2', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('queued second failed')
	}
	mut queued_rejected := false
	_ := queued_manager.launch_agent(queued_manager.root(), []string{}, queued_model,
		praxo.session('queued-3', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		queued_rejected = err.msg().contains('AGENT_INVALID_OPTIONS')
		&praxo.Contract04Task{}
	}
	check04(queued_rejected, 'queue capacity full before cancel')
	check04(queued_manager.cancel(queued_first.parent()) == 'cancelled', 'cancel queued task')
	check04(queued_first.wait().state == 'cancelled', 'queued canceled terminal immediate')
	check04(queued_manager.consumed()['childRuns'] == 2, 'queued cancel keeps admission debit')
	mut queued_replacement := queued_manager.launch_agent(queued_manager.root(), []string{},
		queued_model, praxo.session('queued-4', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('queued replacement failed')
	}
	check04(queued_manager.consumed()['childRuns'] == 3, 'queue capacity reused after cancel')
	_ = queued_manager.cancel(queued_manager.root())
	queued_manager.resume()
	check04(queued_second.wait().state == 'cancelled' &&
		queued_replacement.wait().state == 'cancelled' && queued_calls.value == 0 &&
		queued_manager.consumed()['modelCalls'] == 0, 'queue reuse has zero runner entries')

	// running cancellation waits for exit and suppresses late output/error
	running_root := obj04({
		'tools': json2.Any(['read'])
		'delegable': json2.Any(['read'])
		'ceiling': json2.Any(['read'])
		'limits': obj04({
			'childRuns': json2.Any(2)
			'modelCalls': json2.Any(2)
			'toolCalls': json2.Any(0)
		})
		'maxDepth': json2.Any(1)
	})
	mut running_manager := praxo.contract04_new_delegation_config(running_root, []&praxo.Tool{},
		[]praxo.Contract04Policy{}, 1, 4) or { panic('running manager init failed') }
	mut gate := &BlockingGate04{mutex: sync.new_mutex()}
	blocking_model := praxo.callback_model(fn [mut gate] (_request praxo.Request) !praxo.Response {
		gate.mutex.lock()
		gate.calls++
		gate.entered = true
		gate.mutex.unlock()
		for {
			gate.mutex.lock()
			done := gate.released
			gate.mutex.unlock()
			if done {
				break
			}
			time.sleep(1 * time.millisecond)
		}
		return praxo.response(praxo.message_assistant('late output', []praxo.ToolCall{}), praxo.usage(0, 0))
	})
	mut running_task := running_manager.launch_agent(running_manager.root(), []string{},
		blocking_model, praxo.session('running', []praxo.Message{}), 'go', none, json2.null, none, []) or {
		panic('running launch failed')
	}
	for {
		gate.mutex.lock()
		entered := gate.entered
		gate.mutex.unlock()
		if entered {
			break
		}
		time.sleep(1 * time.millisecond)
	}
	_ = running_manager.cancel(running_manager.root())
	check04(running_task.state_name() == 'running', 'running cancel keeps running state')
	check04(running_task.wait_timeout(30).state == 'timeout',
		'running cancel not terminal before runner exits')
	gate.mutex.lock()
	gate.released = true
	gate.mutex.unlock()
	running_result := running_task.wait()
	check04(running_result.state == 'cancelled' && running_result.result.output == '' &&
		running_result.error_code == '' && running_result.error_message == '' &&
		gate.calls == 1 && running_manager.consumed()['modelCalls'] == 1 &&
		running_manager.consumed()['childRuns'] == 1,
		'running cancellation suppresses late output/error')
	check04(running_task.wait().state == 'cancelled' && running_task.wait().result.output == '',
		'single terminal result')

	// terminal snapshots are not overwritten by later cancellation
	terminal_root := obj04({
		'tools': json2.Any(['read'])
		'delegable': json2.Any(['read'])
		'ceiling': json2.Any(['read'])
		'limits': obj04({
			'childRuns': json2.Any(2)
			'modelCalls': json2.Any(1)
			'toolCalls': json2.Any(0)
		})
		'maxDepth': json2.Any(1)
	})
	mut terminal_manager := praxo.contract04_new_delegation_config(terminal_root, []&praxo.Tool{},
		[]praxo.Contract04Policy{}, 1, 4) or { panic('terminal manager init failed') }
	mut terminal_task := terminal_manager.launch_agent(terminal_manager.root(), []string{},
		praxo.static_model('done'), praxo.session('terminal', []praxo.Message{}), 'go', none,
		json2.null, none, []) or { panic('terminal launch failed') }
	completed_result := terminal_task.wait()
	check04(completed_result.state == 'completed' && completed_result.result.output == 'done',
		'completed baseline')
	_ = terminal_manager.cancel(terminal_task.parent())
	preserved_completed := terminal_task.wait()
	check04(preserved_completed.state == 'completed' &&
		preserved_completed.result.output == completed_result.result.output &&
		preserved_completed.error_code == '', 'completed terminal snapshot preserved')

	mut failed_manager := praxo.contract04_new_delegation_config(terminal_root, []&praxo.Tool{},
		[]praxo.Contract04Policy{}, 1, 4) or { panic('failed manager init failed') }
	failed_model := praxo.callback_model(fn (_request praxo.Request) !praxo.Response {
		return error('AGENT_MODEL_FAILED|model.generate|failed terminal')
	})
	mut failed_task := failed_manager.launch_agent(failed_manager.root(), []string{},
		failed_model, praxo.session('failed-terminal', []praxo.Message{}), 'go', none,
		json2.null, none, []) or { panic('failed launch failed') }
	failed_result := failed_task.wait()
	check04(failed_result.state == 'failed', 'failed baseline')
	_ = failed_manager.cancel(failed_task.parent())
	preserved_failed := failed_task.wait()
	check04(preserved_failed.state == 'failed' &&
		preserved_failed.error_code == failed_result.error_code,
		'failed terminal snapshot preserved')

	// concurrency admission exact capacity
	concurrent_root := obj04({
		'tools': json2.Any(['read'])
		'delegable': json2.Any(['read'])
		'ceiling': json2.Any(['read'])
		'limits': obj04({
			'childRuns': json2.Any(4)
			'modelCalls': json2.Any(4)
			'toolCalls': json2.Any(0)
		})
		'maxDepth': json2.Any(1)
	})
	mut concurrent := praxo.contract04_new_delegation_config(concurrent_root, []&praxo.Tool{},
		[]praxo.Contract04Policy{}, 4, 16) or { panic('concurrent init failed') }
	mut entered := &IntBox04{}
	concurrent_model := praxo.callback_model(fn [mut entered] (_request praxo.Request) !praxo.Response {
		entered.value++
		return praxo.response(praxo.message_assistant('ok', []praxo.ToolCall{}), praxo.usage(0, 0))
	})
	mut accepted := []&praxo.Contract04Task{}
	mut refused := 0
	for index in 0 .. 24 {
		launched := concurrent.launch_agent(concurrent.root(), []string{}, concurrent_model,
			praxo.session('par-${index}', []praxo.Message{}), 'go', none, json2.null, none, []) or {
			refused++
			&praxo.Contract04Task{}
		}
		if launched.node != unsafe { nil } {
			accepted << launched
		}
	}
	for task_item in accepted {
		mut mutable_task := task_item
		check04(mutable_task.wait().state == 'completed', 'concurrent task completed')
	}
	check04(accepted.len == 4 && refused == 20 && entered.value == 4 &&
		concurrent.consumed()['childRuns'] == 4, 'atomic concurrent admission')
	println('SPEC04 real Agent tests=11 concurrency=1 admitted=4 denied=20 passed')
}

pub fn run_all04() {
	println('SPEC04 V module=spec04suite/spec04suite.v specRoot=${spec_root04()}')
	check04(praxo.contract04_spec_version == '0.4.0', 'spec version')
	check04(praxo.spec_version == '0.5.0', 'root spec version')
	check04(praxo.contract04_sdk_version == '0.23.0', 'sdk version')
	governance_suite04()
	configuration_suite04()
	lifecycle_suite04()
	delegation_suite04()
	println('SPEC04-V-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 lifecycle=5 token=spec04-v-all-suites-passed')
}
