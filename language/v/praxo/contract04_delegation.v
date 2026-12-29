module praxo

import sync
import time
import x.json2

pub struct Contract04Admission {
pub:
	outcome string
	parent  &Contract04Parent = unsafe { nil }
}

pub struct Contract04Reservation {
pub:
	node       &Contract04Parent = unsafe { nil }
	unit       string
	tool       string
	action     Action
	has_action bool
	identity   string
}

pub struct Contract04ReservationResult {
pub:
	outcome     string
	reservation &Contract04Reservation = unsafe { nil }
}

pub struct Contract04TaskResult {
pub:
	state         string
	result        RunResult
	error_code    string
	error_message string
}

@[heap]
pub struct Contract04Parent {
pub mut:
	parent        &Contract04Parent = unsafe { nil }
	depth_value   int
	tool_names    []string
	delegable     []string
	denied        []string
	policies      []Contract04Policy
	policy_error  bool
	cancelled     bool
}

pub fn (node &Contract04Parent) depth() int {
	return node.depth_value
}

pub fn (node &Contract04Parent) tools() []string {
	return node.tool_names.clone()
}

@[heap]
pub struct Contract04Task {
pub mut:
	node          &Contract04Parent = unsafe { nil }
	state         string = 'queued'
	done          bool
	result        RunResult
	error_code    string
	error_message string
	runner        ?fn () !RunResult
	on_complete   ?fn ()
	mutex         &sync.Mutex = unsafe { nil }
}

pub fn (mut task Contract04Task) parent() &Contract04Parent {
	return task.node
}

pub fn (task &Contract04Task) state_name() string {
	return task.state
}

pub fn (task &Contract04Task) is_done() bool {
	return task.done
}

pub fn (mut task Contract04Task) wait_timeout(timeout_ms int) Contract04TaskResult {
	deadline := time.now().unix_nano() + i64(timeout_ms) * 1_000_000
	for {
		task.mutex.lock()
		if task.done {
			value := Contract04TaskResult{
				state: task.state
				result: task.result
				error_code: task.error_code
				error_message: task.error_message
			}
			task.mutex.unlock()
			return value
		}
		task.mutex.unlock()
		if time.now().unix_nano() >= deadline {
			return Contract04TaskResult{state: 'timeout'}
		}
		time.sleep(1 * time.millisecond)
	}
	return Contract04TaskResult{state: 'timeout'}
}

pub fn (mut task Contract04Task) wait() Contract04TaskResult {
	return task.wait_timeout(10000)
}

fn c04_unique_sorted_names(values []string) []string {
	mut copy_list := []string{}
	for value in values {
		if !(value in copy_list) {
			copy_list << value
		}
	}
	copy_list.sort()
	return copy_list
}

fn c04_intersect_names(left []string, right []string) []string {
	mut result := []string{}
	for value in left {
		if (value in right) && !(value in result) {
			result << value
		}
	}
	result.sort()
	return result
}

fn c04_delegation_reject_message(outcome string, unit string) string {
	mut code := 'AGENT_INVALID_OPTIONS'
	match outcome {
		'scope-denied' {
			code = if unit == 'childRuns' { 'AGENT_INVALID_OPTIONS' } else { 'AGENT_TOOL_NOT_ALLOWED' }
		}
		'policy-denied' { code = 'AGENT_POLICY_DENIED' }
		'policy-error' { code = 'POLICY_ERROR' }
		'cancelled' { code = 'AGENT_CANCELLED' }
		'budget-denied' {
			if unit == 'modelCalls' {
				code = 'AGENT_MODEL_CALL_LIMIT'
			} else if unit == 'toolCalls' {
				code = 'AGENT_TOOL_CALL_LIMIT'
			} else {
				code = 'AGENT_INVALID_OPTIONS'
			}
		}
		else { code = 'AGENT_INVALID_OPTIONS' }
	}
	return '${code}|governed delegation ${outcome}'
}

fn c04_delegation_error(outcome string, unit string) IError {
	return error(c04_delegation_reject_message(outcome, unit))
}

@[heap]
pub struct Contract04Delegation {
pub mut:
	mutex                   &sync.Mutex = unsafe { nil }
	max_depth_value         int
	limits_value            map[string]i64
	root_value              &Contract04Parent = unsafe { nil }
	frozen_tools            map[string]&Tool
	nodes                   []&Contract04Parent
	identities              map[string]bool
	reservations            map[string]&Contract04Reservation
	used_reservations       map[string]bool
	consumed_value          map[string]i64
	effects_value           i64
	sequence                i64
	workers                 int
	queue_capacity          int
	queue                   []&Contract04Task
	tasks                   []&Contract04Task
	active                  int
	paused                  bool
	policy_error_callback   ?fn (Action) bool
}

fn c04_parse_delegation_int(value json2.Any, label string) !i64 {
	if !contract04_portable_int(value, 0) {
		return praxo_error('AGENT_INVALID_OPTIONS', 'invalid portable integer: ${label}')
	}
	return contract04_int_value(value, -1)
}

pub fn contract04_new_delegation(max_depth json2.Any, limits json2.Any, tools []string,
	delegable []string, ceiling []string, available_tools []&Tool, policies []Contract04Policy,
	denied_tools []string, policy_error bool, workers int, queue_capacity int) !&Contract04Delegation {
	max_depth_value := c04_parse_delegation_int(max_depth, 'maxDepth')!
	if max_depth_value > i64(contract04_max_portable_int) {
		return praxo_error('AGENT_INVALID_OPTIONS', 'invalid depth')
	}
	if !(limits is map[string]json2.Any) {
		return praxo_error('AGENT_INVALID_OPTIONS', 'three explicit budgets required')
	}
	limit_map := limits as map[string]json2.Any
	if limit_map.len != 3 {
		return praxo_error('AGENT_INVALID_OPTIONS', 'three explicit budgets required')
	}
	mut limits_value := map[string]i64{}
	mut consumed_value := map[string]i64{}
	for unit in ['childRuns', 'modelCalls', 'toolCalls'] {
		if !(unit in limit_map) {
			return praxo_error('AGENT_INVALID_OPTIONS', 'three explicit budgets required')
		}
		limits_value[unit] = c04_parse_delegation_int(limit_map[unit], unit)!
		consumed_value[unit] = 0
	}
	if workers < 1 || workers > 1024 || queue_capacity < 1 || queue_capacity > contract04_max_portable_int {
		return praxo_error('AGENT_INVALID_OPTIONS', 'invalid worker bound')
	}
	mut frozen_tools := map[string]&Tool{}
	frozen := c04_intersect_names(tools, ceiling)
	for name in frozen {
		for tool in available_tools {
			if tool.name == name {
				frozen_tools[name] = tool
				break
			}
		}
	}
	mut manager := &Contract04Delegation{
		mutex: sync.new_mutex()
		max_depth_value: int(max_depth_value)
		limits_value: limits_value
		consumed_value: consumed_value
		frozen_tools: frozen_tools
		identities: map[string]bool{}
		reservations: map[string]&Contract04Reservation{}
		used_reservations: map[string]bool{}
		workers: workers
		queue_capacity: queue_capacity
	}
	root_tools := c04_intersect_names(tools, ceiling)
	root := &Contract04Parent{
		depth_value: 0
		tool_names: root_tools
		delegable: c04_unique_sorted_names(delegable)
		denied: c04_unique_sorted_names(denied_tools)
		policies: policies.clone()
		policy_error: policy_error
	}
	manager.root_value = root
	manager.nodes << root
	manager.identities['root'] = true
	return manager
}

pub fn contract04_new_delegation_config(root_config json2.Any, available_tools []&Tool,
	policies []Contract04Policy, workers int, queue_capacity int) !&Contract04Delegation {
	return contract04_new_delegation(
		contract04_field(root_config, 'maxDepth'),
		contract04_field(root_config, 'limits'),
		contract04_string_array(contract04_field(root_config, 'tools')),
		contract04_string_array(contract04_field(root_config, 'delegable')),
		contract04_string_array(contract04_field(root_config, 'ceiling')),
		available_tools, policies,
		contract04_string_array(contract04_field(root_config, 'deniedTools')),
		contract04_bool_field(root_config, 'policyError', false),
		workers, queue_capacity)!
}

pub fn (manager &Contract04Delegation) max_depth() int {
	return manager.max_depth_value
}

pub fn (manager &Contract04Delegation) root() &Contract04Parent {
	return manager.root_value
}

pub fn (manager &Contract04Delegation) limits() map[string]i64 {
	mut result := map[string]i64{}
	manager.mutex.lock()
	for unit in ['childRuns', 'modelCalls', 'toolCalls'] {
		result[unit] = manager.limits_value[unit]
	}
	manager.mutex.unlock()
	return result
}

pub fn (manager &Contract04Delegation) consumed() map[string]i64 {
	mut result := map[string]i64{}
	manager.mutex.lock()
	for unit in ['childRuns', 'modelCalls', 'toolCalls'] {
		result[unit] = manager.consumed_value[unit]
	}
	manager.mutex.unlock()
	return result
}

pub fn (manager &Contract04Delegation) effects() i64 {
	manager.mutex.lock()
	value := manager.effects_value
	manager.mutex.unlock()
	return value
}

fn c04_has_node_locked(manager &Contract04Delegation, node &Contract04Parent) bool {
	if node == unsafe { nil } {
		return false
	}
	for item in manager.nodes {
		if item == node {
			return true
		}
	}
	return false
}

fn c04_available_locked(manager &Contract04Delegation, unit string) bool {
	mut held := i64(0)
	for _, item in manager.reservations {
		if item.unit == unit {
			held++
		}
	}
	return manager.consumed_value[unit] + held < manager.limits_value[unit]
}

fn c04_admit_locked(mut manager Contract04Delegation, parent &Contract04Parent,
	tools []string, identity string, denied_tools []string, policy ?Contract04Policy,
	request json2.Any) Contract04Admission {
	if request is map[string]json2.Any {
		for forbidden in ['depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'policy'] {
			if forbidden in request {
				return Contract04Admission{outcome: 'reset-denied'}
			}
		}
	}
	if parent == unsafe { nil } || !c04_has_node_locked(manager, parent) {
		return Contract04Admission{outcome: 'parent-denied'}
	}
	if parent.cancelled {
		return Contract04Admission{outcome: 'cancelled'}
	}
	mut id := identity
	if id == '' {
		manager.sequence++
		id = 'child-${manager.sequence}'
	}
	if id in manager.identities {
		return Contract04Admission{outcome: 'identity-denied'}
	}
	if parent.depth_value + 1 > manager.max_depth_value {
		return Contract04Admission{outcome: 'depth-denied'}
	}
	names := c04_unique_sorted_names(tools)
	allowed_scope := c04_intersect_names(parent.tool_names, parent.delegable)
	for name in names {
		if !(name in allowed_scope) {
			return Contract04Admission{outcome: 'scope-denied'}
		}
	}
	if !c04_available_locked(manager, 'childRuns') {
		return Contract04Admission{outcome: 'budget-denied'}
	}
	manager.consumed_value['childRuns'] += 1
	mut child_policies := parent.policies.clone()
	if child_policy := policy {
		child_policies << child_policy
	}
	mut child_denied := parent.denied.clone()
	if denied_tools.len > 0 {
		child_denied << denied_tools
	}
	node := &Contract04Parent{
		parent: parent
		depth_value: parent.depth_value + 1
		tool_names: names
		delegable: c04_intersect_names(names, parent.delegable)
		denied: c04_unique_sorted_names(child_denied)
		policies: child_policies
		policy_error: parent.policy_error
	}
	manager.nodes << node
	manager.identities[id] = true
	return Contract04Admission{outcome: 'admitted', parent: node}
}

pub fn (mut manager Contract04Delegation) admit(parent &Contract04Parent, tools []string,
	identity string, denied_tools []string, policy ?Contract04Policy,
	request json2.Any) Contract04Admission {
	manager.mutex.lock()
	result := c04_admit_locked(mut manager, parent, tools, identity, denied_tools, policy, request)
	manager.mutex.unlock()
	return result
}

fn c04_authorize_locked(manager &Contract04Delegation, node &Contract04Parent, unit string,
	tool string, action Action, has_action bool) string {
	if node == unsafe { nil } || !c04_has_node_locked(manager, node) {
		return 'parent-denied'
	}
	if node.cancelled {
		return 'cancelled'
	}
	if unit != 'modelCalls' && unit != 'toolCalls' {
		return 'unit-denied'
	}
	if unit == 'toolCalls' && !(tool in node.tool_names) {
		return 'scope-denied'
	}
	if node.policy_error {
		return 'policy-error'
	}
	if unit == 'toolCalls' && (tool in node.denied) {
		return 'policy-denied'
	}
	if callback := manager.policy_error_callback {
		if callback(Action{kind: if has_action && action.kind != '' { action.kind } else { if unit == 'modelCalls' { 'model.generate' } else { 'tool.invoke' } }, session_id: action.session_id, tool_name: if tool != '' { tool } else { action.tool_name }, arguments: if has_action { contract04_copy_json(json2.Any(action.arguments)) as map[string]json2.Any } else { map[string]json2.Any{} }}) {
			return 'policy-error'
		}
	}
	for policy_fn in node.policies {
		pa := Action{
			kind: if has_action && action.kind != '' { action.kind } else { if unit == 'modelCalls' { 'model.generate' } else { 'tool.invoke' } }
			session_id: action.session_id
			tool_name: if tool != '' { tool } else { action.tool_name }
			arguments: if has_action { contract04_copy_json(json2.Any(action.arguments)) as map[string]json2.Any } else { map[string]json2.Any{} }
		}
		decision := policy_fn(pa)
		if !decision.allowed {
			return 'policy-denied'
		}
	}
	return 'allowed'
}

pub fn (manager &Contract04Delegation) authorize_code(node &Contract04Parent, unit string,
	tool string, action Action, has_action bool) string {
	manager.mutex.lock()
	result := c04_authorize_locked(manager, node, unit, tool, action, has_action)
	manager.mutex.unlock()
	return result
}

fn c04_reserve_locked(mut manager Contract04Delegation, node &Contract04Parent, unit string,
	identity string, tool string, action Action, has_action bool) Contract04ReservationResult {
	auth := c04_authorize_locked(manager, node, unit, tool, action, has_action)
	if auth != 'allowed' {
		return Contract04ReservationResult{outcome: auth}
	}
	if identity in manager.used_reservations {
		return Contract04ReservationResult{outcome: 'reservation-denied'}
	}
	if !c04_available_locked(manager, unit) {
		return Contract04ReservationResult{outcome: 'budget-denied'}
	}
	mut saved_action := Action{
		kind: action.kind
		session_id: action.session_id
		tool_name: action.tool_name
		arguments: if has_action {
			contract04_copy_json(json2.Any(action.arguments)) as map[string]json2.Any
		} else {
			map[string]json2.Any{}
		}
	}
	reservation := &Contract04Reservation{
		node: node
		unit: unit
		tool: tool
		action: saved_action
		has_action: has_action
		identity: identity
	}
	manager.used_reservations[identity] = true
	manager.reservations[identity] = reservation
	return Contract04ReservationResult{outcome: 'reserved', reservation: reservation}
}

pub fn (mut manager Contract04Delegation) reserve(node &Contract04Parent, unit string,
	identity string, tool string, action Action, has_action bool) Contract04ReservationResult {
	manager.mutex.lock()
	result := c04_reserve_locked(mut manager, node, unit, identity, tool, action, has_action)
	manager.mutex.unlock()
	return result
}

fn c04_find_reservation_locked(manager &Contract04Delegation,
	target &Contract04Reservation) string {
	if target == unsafe { nil } {
		return ''
	}
	for key, item in manager.reservations {
		if item == target {
			return key
		}
	}
	return ''
}

fn c04_dispatch_locked(mut manager Contract04Delegation,
	target &Contract04Reservation) string {
	key := c04_find_reservation_locked(manager, target)
	if key == '' {
		return 'reservation-denied'
	}
	saved := manager.reservations[key]
	manager.reservations.delete(key)
	auth := c04_authorize_locked(manager, saved.node, saved.unit, saved.tool, saved.action,
		saved.has_action)
	if auth != 'allowed' {
		return auth
	}
	manager.consumed_value[saved.unit] += 1
	if saved.unit == 'toolCalls' {
		manager.effects_value += 1
	}
	return 'dispatched'
}

pub fn (mut manager Contract04Delegation) dispatch(target &Contract04Reservation) string {
	manager.mutex.lock()
	result := c04_dispatch_locked(mut manager, target)
	manager.mutex.unlock()
	return result
}

pub fn (mut manager Contract04Delegation) release(target &Contract04Reservation) string {
	manager.mutex.lock()
	key := c04_find_reservation_locked(manager, target)
	if key == '' {
		manager.mutex.unlock()
		return 'reservation-denied'
	}
	manager.reservations.delete(key)
	manager.mutex.unlock()
	return 'released'
}

pub fn (mut manager Contract04Delegation) call(node &Contract04Parent, unit string, tool string) string {
	manager.mutex.lock()
	manager.sequence++
	key := 'call-${manager.sequence}'
	reserved := c04_reserve_locked(mut manager, node, unit, key, tool, Action{}, false)
	if reserved.outcome != 'reserved' {
		manager.mutex.unlock()
		return reserved.outcome
	}
	result := c04_dispatch_locked(mut manager, reserved.reservation)
	manager.mutex.unlock()
	return result
}

pub fn (mut manager Contract04Delegation) call_action(node &Contract04Parent, unit string,
	tool string, action_value Action, has_action bool) string {
	manager.mutex.lock()
	manager.sequence++
	key := 'call-${manager.sequence}'
	reserved := c04_reserve_locked(mut manager, node, unit, key, tool, action_value, has_action)
	if reserved.outcome != 'reserved' {
		manager.mutex.unlock()
		return reserved.outcome
	}
	result := c04_dispatch_locked(mut manager, reserved.reservation)
	manager.mutex.unlock()
	return result
}

pub fn (manager &Contract04Delegation) is_node_cancelled(node &Contract04Parent) bool {
	manager.mutex.lock()
	result := node == unsafe { nil } || node.cancelled
	manager.mutex.unlock()
	return result
}

pub fn (mut manager Contract04Delegation) cancel(node &Contract04Parent) string {
	manager.mutex.lock()
	if node == unsafe { nil } || !c04_has_node_locked(manager, node) {
		manager.mutex.unlock()
		return 'parent-denied'
	}
	for index in 0 .. manager.nodes.len {
		mut item := manager.nodes[index]
		mut current := item
		for current != unsafe { nil } {
			if current == node {
				item.cancelled = true
				break
			}
			current = current.parent
		}
	}
	mut to_remove := []string{}
	for key, item in manager.reservations {
		if item.node.cancelled {
			to_remove << key
		}
	}
	for key in to_remove {
		manager.reservations.delete(key)
	}
	for index in 0 .. manager.tasks.len {
		mut task_item := manager.tasks[index]
		if task_item.node.cancelled && task_item.state == 'queued' {
			task_item.state = 'cancelled'
			task_item.done = true
		}
	}
	mut kept := []&Contract04Task{}
	for item in manager.queue {
		if item.node.cancelled && item.state == 'cancelled' {
			continue
		}
		kept << item
	}
	manager.queue = kept
	manager.mutex.unlock()
	return 'cancelled'
}

pub fn (mut manager Contract04Delegation) pause() {
	manager.mutex.lock()
	manager.paused = true
	manager.mutex.unlock()
}

pub fn (mut manager Contract04Delegation) resume() {
	manager.mutex.lock()
	manager.paused = false
	c04_pump_locked(mut manager)
	manager.mutex.unlock()
}

fn c04_task_worker(mut manager Contract04Delegation, mut task Contract04Task) {
	mut result := RunResult{}
	mut error_code := ''
	mut error_message := ''
	if runner := task.runner {
		result = runner() or {
			error_code = error_code_of(err)
			error_message = err.msg()
			RunResult{}
		}
	}
	task.mutex.lock()
	complete := task.on_complete
	if !task.done {
		if task.node.cancelled {
			task.result = RunResult{}
			task.error_code = ''
			task.error_message = ''
			task.state = 'cancelled'
		} else {
			task.result = result
			task.error_code = error_code
			task.error_message = error_message
			task.state = if error_code != '' || error_message != '' {
				'failed'
			} else {
				'completed'
			}
		}
		task.done = true
	}
	task.mutex.unlock()
	if callback := complete {
		callback()
	}
}

fn error_code_of(value IError) string {
	mut message := value.msg()
	parts := message.split('|')
	if parts.len > 0 {
		return parts[0]
	}
	return message
}

fn c04_pump_locked(mut manager Contract04Delegation) {
	for !manager.paused && manager.active < manager.workers {
		mut next_task := &Contract04Task(unsafe { nil })
		for manager.queue.len > 0 {
			mut candidate := manager.queue[0]
			manager.queue.delete(0)
			if candidate.state != 'queued' {
				continue
			}
			if candidate.node.cancelled {
				candidate.mutex.lock()
				candidate.state = 'cancelled'
				candidate.done = true
				candidate.mutex.unlock()
				continue
			}
			next_task = candidate
			break
		}
		if next_task == unsafe { nil } {
			return
		}
		next_task.mutex.lock()
		next_task.state = 'running'
		next_task.mutex.unlock()
		manager.active++
		mut task_ref := next_task
		spawn c04_task_worker(mut manager, mut task_ref)
	}
}

fn c04_on_task_complete(mut manager Contract04Delegation) {
	manager.mutex.lock()
	if manager.active > 0 {
		manager.active--
	}
	c04_pump_locked(mut manager)
	manager.mutex.unlock()
}

pub fn (mut manager Contract04Delegation) launch_agent(parent &Contract04Parent,
	tools []string, model &Model, session_value Session, prompt string,
	policy ?Contract04Policy, request json2.Any,
	on_interrupt ?InterruptDecisionHandler, interrupt_on []string) !&Contract04Task {
	manager.mutex.lock()
	mut queued := 0
	for item in manager.queue {
		if item.state == 'queued' {
			queued++
		}
	}
	if queued + manager.active >= manager.queue_capacity + manager.workers {
		manager.mutex.unlock()
		return c04_delegation_error('queue-denied', 'childRuns')
	}
	admission := c04_admit_locked(mut manager, parent, tools, '', []string{}, policy, request)
	if admission.parent == unsafe { nil } {
		manager.mutex.unlock()
		return c04_delegation_error(admission.outcome, 'childRuns')
	}
	bound_node := admission.parent
	mut task := &Contract04Task{
		node: bound_node
		mutex: sync.new_mutex()
	}
	runner_fn := fn [mut manager, bound_node, model, session_value, prompt, on_interrupt, interrupt_on] () !RunResult {
		return contract04_run_delegated_agent(mut manager, bound_node, model, session_value,
			prompt, on_interrupt, interrupt_on)
	}
	task.runner = runner_fn
	complete_fn := fn [mut manager] () {
		c04_on_task_complete(mut manager)
	}
	task.on_complete = complete_fn
	manager.tasks << task
	manager.queue << task
	c04_pump_locked(mut manager)
	manager.mutex.unlock()
	return task
}

fn c04_parse_mode(value json2.Any) bool {
	return value is string && (value as string) in ['tools']
}

pub fn contract04_run_delegated_agent(mut manager Contract04Delegation,
	node &Contract04Parent, model &Model, session_value Session, prompt string,
	on_interrupt ?InterruptDecisionHandler, interrupt_on []string) !RunResult {
	manager.mutex.lock()
	known := c04_has_node_locked(manager, node)
	manager.mutex.unlock()
	if !known {
		return c04_delegation_error('parent-denied', 'childRuns')
	}
	if model == unsafe { nil } {
		return praxo_error('AGENT_MODEL_REQUIRED', 'model required')
	}
	mut wrapped_tools := []&Tool{}
	for name in node.tool_names {
		manager.mutex.lock()
		inner := manager.frozen_tools[name] or { &Tool(unsafe { nil }) }
		manager.mutex.unlock()
		if inner == unsafe { nil } {
			continue
		}
		mut inner_ref := inner
		node_ref := node
		outer_name := name
		session_id := session_value.id
		mut manager_ref := manager
		mut wrapped := &Tool{
			name: inner.name
			description: inner.description
			parameters: inner.parameters.clone()
			risk: inner.risk
		}
		wrapped.invoke_result = fn [mut manager_ref, node_ref, mut inner_ref, outer_name, session_id] (arguments map[string]json2.Any) !json2.Any {
			snapshot := contract04_copy_json(json2.Any(arguments)) as map[string]json2.Any
			tool_action := action('tool.invoke', session_id, outer_name, snapshot.clone())
			outcome := manager_ref.call_action(node_ref, 'toolCalls', outer_name, tool_action, true)
			if outcome != 'dispatched' {
				return c04_delegation_error(outcome, 'toolCalls')
			}
			return inner_ref.call_result(snapshot)
		}
		wrapped_tools << wrapped
	}
	mut inner_model := model
	mut model_manager_ref := manager
	model_wrapper := &Model{
		mode: 'callback'
		callback: fn [mut model_manager_ref, node, mut inner_model] (request_value Request) !Response {
			outcome := model_manager_ref.call_action(node, 'modelCalls', '', Action{}, false)
			if outcome != 'dispatched' {
				return c04_delegation_error(outcome, 'modelCalls')
			}
			return inner_model.generate(request_value)
		}
	}
	mut options := agent_options(model_wrapper)
	options.tools = wrapped_tools
	if node.tool_names.len == 0 {
		options.allowed_tools = ['__praxo_candidate_no_tools__']
	} else {
		options.allowed_tools = node.tool_names.clone()
	}
	options.require_policy = true
	policy_manager_ref := manager
	options.policy_result = fn [policy_manager_ref, node] (action_value Action) !Decision {
		unit := if action_value.kind == 'tool.invoke' { 'toolCalls' } else { 'modelCalls' }
		result := policy_manager_ref.authorize_code(node, unit, action_value.tool_name, action_value, true)
		if result == 'allowed' || result == 'cancelled' {
			return decision(true, '')
		}
		return c04_delegation_error(result, unit)
	}
	cancel_manager_ref := manager
	options.cancel_check = fn [cancel_manager_ref, node] () bool {
		return cancel_manager_ref.is_node_cancelled(node)
	}
	options.interrupt_on = interrupt_on.clone()
	if handler := on_interrupt {
		options.on_interrupt_decision = handler
	}
	options.max_steps = 8
	return run_agent(options, session_value, prompt)
}
