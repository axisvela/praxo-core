require 'json'
require_relative '../lib/praxo'
require_relative 'contract04_support'

module Contract04DelegationTests
  C04 = Praxo::Contract04

  module_function

  def run
    traces_17
    strict_limits_and_launch_input
    named_reservations_and_cancel_semantics
    concurrent_admission_depth_and_forged_handles
    real_agent_shared_model_and_tool_budgets
    policy_inheritance_and_argument_isolation
    frozen_and_empty_scope_on_real_agent
    queued_cancellation_never_enters_runner
    inflight_cancellation_and_descendant_propagation
    failed_started_calls_not_refunded
    queue_capacity_and_bounded_close
    puts 'ruby contract04 delegation tests passed'
  end

  def limits(child: 64, model: 128, tool: 64, depth: 2)
    C04::CandidateLimits.new(child, model, tool, depth)
  end

  def allow_policy
    ->(_action) { Praxo::Models.decision(allowed: true) }
  end

  def complete_model(&block)
    block ||= ->(_request) { Contract04Support.text_response('done') }
    Object.new.tap { |obj| obj.define_singleton_method(:generate, &block) }
  end

  def traces_17
    fixture = Contract04Support.read_json(File.join(Contract04Support.spec04_root, 'delegation.json'))
    Contract04Support.check(fixture['cases'].length == 17, '17 delegation cases')
    fixture['cases'].each do |vector|
      result = C04::DelegationTraces.replay_case(fixture['root'], vector)
      expected_outcomes = vector['steps'].map { |step| step['expect'] }
      Contract04Support.check(result['outcomes'] == expected_outcomes,
                              "#{vector['id']} outcomes #{result['outcomes'].inspect} != #{expected_outcomes.inspect}")
      expected = vector['expect']['consumed']
      Contract04Support.check(result['consumed'] == expected, "#{vector['id']} consumed #{result['consumed']} != #{expected}")
      Contract04Support.check(result['effects'] == vector['expect']['effects'],
                              "#{vector['id']} effects #{result['effects']} != #{vector['expect']['effects']}")
    end
  end

  def strict_limits_and_launch_input
    valid = { 'childRuns' => 0, 'modelCalls' => 1, 'toolCalls' => 2, 'maxDepth' => 3 }
    Contract04Support.check(C04::DelegationInput.parse_limits(JSON.generate(valid)) == C04::DelegationInput.parse_limits(valid),
                            'parse_limits json and hash parity')
    %w[childRuns modelCalls toolCalls maxDepth].each do |key|
      [true, false, -1, 1.5, 1.0, 2_147_483_648, '1', nil, [], {}].each do |bad|
        doc = valid.merge(key => bad)
        Contract04Support.capture_error(C04::DelegationInputError) do
          C04::DelegationInput.parse_limits(doc)
        end
      end
      Contract04Support.capture_error(C04::DelegationInputError) do
        C04::DelegationInput.parse_limits(valid.reject { |k, _| k == key })
      end
    end
    ['{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
     '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3} {}',
     '{"childRuns":0,"modelCalls":1e0,"toolCalls":2,"maxDepth":3}',
     '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3,"extra":0}'].each do |raw|
      Contract04Support.capture_error(C04::DelegationInputError) { C04::DelegationInput.parse_limits(raw) }
    end

    root_ok = { 'limits' => { 'childRuns' => 2, 'modelCalls' => 3, 'toolCalls' => 4 }, 'maxDepth' => 1 }
    Contract04Support.check(C04::DelegationInput.limits_from_root(root_ok).max_depth == 1, 'limits_from_root valid')
    [nil, true, 1.0, -1, 2_147_483_648, '2'].each do |bad|
      bad_root = { 'limits' => { 'childRuns' => 2, 'modelCalls' => 3, 'toolCalls' => bad }, 'maxDepth' => 1 }
      Contract04Support.capture_error(C04::DelegationInputError) { C04::DelegationInput.limits_from_root(bad_root) }
    end
    bad_missing = { 'limits' => { 'childRuns' => 2, 'modelCalls' => 3 }, 'maxDepth' => 1 }
    Contract04Support.capture_error(C04::DelegationInputError) { C04::DelegationInput.limits_from_root(bad_missing) }
    bad_depth = { 'limits' => { 'childRuns' => 2, 'modelCalls' => 3, 'toolCalls' => 1 }, 'maxDepth' => 1.0 }
    Contract04Support.capture_error(C04::DelegationInputError) { C04::DelegationInput.limits_from_root(bad_depth) }

    %w[depth maxDepth limits ledger allowNoPolicy parent policy registry].each do |key|
      payload = JSON.generate('prompt' => 'x', 'tools' => [], key => 0)
      err = Contract04Support.capture_error(C04::DelegationResetError) { C04::DelegationInput.parse_launch(payload) }
      Contract04Support.check(err.reason == 'reset-denied', 'reset reason')
    end
    Contract04Support.check(C04::DelegationInput.parse_launch('{"prompt":"read","tools":[]}') == ['read', []], 'parse_launch ok')
    ['{"prompt":"x","tools":null}', '{"prompt":"x","tools":[],"extra":1}', '[1,2]'].each do |raw|
      Contract04Support.capture_error(C04::DelegationError) { C04::DelegationInput.parse_launch(raw) }
    end
  end

  def named_reservations_and_cancel_semantics
    effect_counter = []
    tool = Contract04Support::HostTool.new('read', effect_counter)
    root = C04::DelegationNode.new_root(complete_model, [tool], ['read'], ['read'], allow_policy, limits(child: 2, model: 2, tool: 2, depth: 2))
    ledger = root.ledger
    ledger.reserve_named(root, 'modelCalls', 'r1')
    err = Contract04Support.capture_error(C04::DelegationReservationError) { ledger.reserve_named(root, 'modelCalls', 'r1') }
    Contract04Support.check(err.reason == 'reservation-denied', 'duplicate reservation key denied')
    ledger.release_named('r1')
    err2 = Contract04Support.capture_error(C04::DelegationReservationError) { ledger.reserve_named(root, 'modelCalls', 'r1') }
    Contract04Support.check(err2.reason == 'reservation-denied', 'released reservation key never reused')
    Contract04Support.capture_error(C04::DelegationReservationError) { ledger.release_named('missing') }
    Contract04Support.capture_error(C04::DelegationReservationError) { ledger.dispatch_named('missing') }
    ledger.reserve_named(root, 'modelCalls', 'r2')
    ledger.dispatch_named('r2')
    Contract04Support.capture_error(C04::DelegationReservationError) { ledger.release_named('r2') }
    Contract04Support.capture_error(C04::DelegationReservationError) { ledger.dispatch_named('r2') }
    Contract04Support.check(root.usage == [0, 1, 0], "named reservation usage #{root.usage.inspect}")

    child = root.child(['read'])
    prepared = child.prepare_tool('read', {})
    child.cancel
    cancel_err = Contract04Support.capture_error(C04::DelegationError) { prepared.dispatch }
    Contract04Support.check(cancel_err.reason == 'cancelled' || cancel_err.reason == 'reservation-denied',
                            "cancelled between reserve and dispatch: #{cancel_err.reason}")
    Contract04Support.check(effect_counter.empty? && root.usage[2] == 0, 'cancelled reservation produced effect')

    tool_call = root.prepare_tool('read', {})
    tool_call.dispatch
    Contract04Support.check(effect_counter.length == 1 && root.usage[2] == 1, 'native tool call dispatch effect')
    Contract04Support.capture_error(C04::DelegationReservationError) { tool_call.reservation.release }
    root.cancel
  end

  def concurrent_admission_depth_and_forged_handles
    root = C04::DelegationNode.new_root(complete_model, [], [], [], allow_policy, limits(child: 32, model: 0, tool: 0, depth: 1))
    manager = C04::DelegationManager.new(root, workers: 8, capacity: 64)
    outcomes = Queue.new
    threads = Array.new(64) do
      Thread.new do
        begin
          outcomes << [:ok, manager.launch(manager.root, 'run', [])]
        rescue C04::DelegationError => e
          outcomes << [:err, e.reason]
        end
      end
    end
    threads.each { |t| Contract04Support.timeout_after(10) { t.join } }
    admitted = []
    denied = 0
    64.times do
      kind, value = outcomes.pop
      if kind == :ok
        admitted << value
      elsif value == 'budget-denied'
        denied += 1
      end
    end
    Contract04Support.check(admitted.length == 32 && denied == 32, "concurrent admissions #{admitted.length} denied #{denied}")
    admitted.each do |handle|
      Contract04Support.capture_error(C04::DelegationDepthError) { manager.launch(handle, 'nested', []) }
    end
    Contract04Support.check(root.usage == [32, 0, 0], "concurrent root usage #{root.usage.inspect}")
    manager.cancel(admitted.first)
    Contract04Support.capture_error(C04::DelegationBudgetError) { manager.launch(manager.root, 'after cancel', []) }
    Contract04Support.check(root.usage == [32, 0, 0], 'admission not refunded on cancel')

    [nil, 'root', Object.new, C04::DelegationHandle.new(manager, root, 'root')].each do |forged|
      Contract04Support.capture_error(C04::DelegationParentError) { manager.launch(forged, 'x', []) }
      Contract04Support.capture_error(C04::DelegationParentError) { manager.cancel(forged) }
    end
    ['{"prompt":"x","tools":[],"depth":0}', '{"prompt":"x","tools":[],"allowNoPolicy":true}',
     '{"prompt":"x","tools":[],"limits":{"toolCalls":99}}', '{"prompt":"x","tools":[],"parent":"root"}'].each do |raw|
      Contract04Support.capture_error(C04::DelegationResetError) { manager.launch_json(manager.root, raw) }
    end
    Contract04Support.check(manager.close(3.0), 'manager close after concurrency')

    [[0, 1], [1, 0], [-1, 1], [1025, 1], [1, 65537], [1.5, 1], [true, 1]].each do |w, c|
      r = C04::DelegationNode.new_root(complete_model, [], [], [], allow_policy, limits)
      Contract04Support.capture_error(C04::DelegationInputError) { C04::DelegationManager.new(r, workers: w, capacity: c).close(0.1) }
    end
    fresh_root = C04::DelegationNode.new_root(complete_model, [], [], [], allow_policy, limits)
    non_root = fresh_root.child([])
    Contract04Support.capture_error(C04::DelegationInputError) do
      C04::DelegationManager.new(non_root, workers: 1, capacity: 1).close(0.1)
    end
    fresh_root.cancel
  end

  def real_agent_shared_model_and_tool_budgets
    source = Contract04Support::HostModel.new { |_req| Contract04Support.text_response('done') }
    counter = []
    effect = Contract04Support::HostTool.new('read', counter)
    root = C04::DelegationNode.new_root(source, [effect], ['read'], ['read'], allow_policy, limits(child: 32, model: 1, tool: 1, depth: 2))
    manager = C04::DelegationManager.new(root, workers: 8, capacity: 32)
    handles = Array.new(32) { manager.launch(manager.root, 'read', ['read']) }
    tasks = handles.map { |h| manager.wait(h, 10) }
    completed = tasks.count { |t| t.status == C04::SubagentStatus::COMPLETED }
    failed = tasks.count { |t| t.status == C04::SubagentStatus::FAILED }
    Contract04Support.check(completed == 1 && failed == 31, "shared model budget completed=#{completed} failed=#{failed}")
    Contract04Support.check(source.calls == 1 && counter.empty?, "source calls=#{source.calls} effects=#{counter.length}")
    Contract04Support.check(root.usage == [32, 1, 0], "shared model usage #{root.usage.inspect}")
    Contract04Support.check(manager.close(3.0), 'model budget manager close')

    source2 = Contract04Support::HostModel.new do |req|
      has_tool = req.messages.any? { |m| m.role == 'tool' }
      has_tool ? Contract04Support.text_response('done') : Contract04Support.tool_response('read')
    end
    counter2 = []
    effect2 = Contract04Support::HostTool.new('read', counter2)
    root2 = C04::DelegationNode.new_root(source2, [effect2], ['read'], ['read'], allow_policy, limits(child: 64, model: 128, tool: 1, depth: 1))
    manager2 = C04::DelegationManager.new(root2, workers: 16, capacity: 64)
    handles2 = Array.new(64) { manager2.launch(manager2.root, 'read', ['read']) }
    tasks2 = handles2.map { |h| manager2.wait(h, 15) }
    completed2 = tasks2.count { |t| t.status == C04::SubagentStatus::COMPLETED }
    Contract04Support.check(completed2 == 1 && counter2.length == 1,
                            "concurrent tool budget effects=#{counter2.length} completed=#{completed2}")
    Contract04Support.check(root2.usage == [64, 65, 1], "concurrent tool usage #{root2.usage.inspect}")
    Contract04Support.check(manager2.close(3.0), 'tool budget manager close')
  end

  def policy_inheritance_and_argument_isolation
    %w[none root child error grandchild].each do |denied_at|
      model = Contract04Support::HostModel.new do |req|
        req.messages.any? { |m| m.role == 'tool' } ? Contract04Support.text_response('done') : Contract04Support.tool_response('read')
      end
      counter = []
      effect = Contract04Support::HostTool.new('read', counter)
      deny_hook = lambda do |_action|
        raise RuntimeError, 'policy unavailable' if denied_at == 'error'

        Praxo::Models.decision(allowed: false)
      end
      root_hook = %w[root error].include?(denied_at) ? deny_hook : allow_policy
      root = C04::DelegationNode.new_root(model, [effect], ['read'], ['read'], root_hook, limits(child: 2, model: 8, tool: 1, depth: 2))
      child_hook = denied_at == 'child' ? deny_hook : nil
      grand_hook = denied_at == 'grandchild' ? deny_hook : nil
      child = root.child(['read'], child_hook)
      grandchild = child.child(['read'], grand_hook)
      succeeded = true
      begin
        grandchild.run(Praxo::Models.session(id: 'gc'), 'read')
      rescue StandardError
        succeeded = false
      end
      expected = denied_at == 'none' ? 1 : 0
      Contract04Support.check(counter.length == expected && root.usage[2] == expected && succeeded == (denied_at == 'none'),
                              "policy inheritance #{denied_at} effects=#{counter.length} usage=#{root.usage.inspect}")
      root.cancel
    end

    exact = 9_007_199_254_740_993
    parent_hook = lambda do |action|
      action.arguments['nested']['value'] = 'mutated'
      action.arguments['number'] = 0
      Praxo::Models.decision(allowed: true)
    end
    inspecting = lambda do |action|
      Praxo::Models.decision(allowed: action.arguments['nested']['value'] == 'original' && action.arguments['number'] == exact)
    end
    tool = Contract04Support::HostTool.new('read', [])
    scope_root = C04::DelegationNode.new_root(complete_model, [tool], ['read'], ['read'], parent_hook, limits)
    scoped_child = scope_root.child(['read'], inspecting)
    custom = Praxo::Models.action(
      kind: 'tool.invoke', session_id: 's', tool_name: 'read',
      arguments: { 'nested' => { 'value' => 'original' }, 'number' => exact }
    )
    result = scoped_child.authorize(custom)
    Contract04Support.check(result.allowed == true, 'policy mutation leaked into sibling policy')
    Contract04Support.check(custom.arguments['nested']['value'] == 'original', 'caller action arguments mutated')
  end

  def frozen_and_empty_scope_on_real_agent
    counter = []
    effect = Contract04Support::HostTool.new('read', counter)
    model = Contract04Support::HostModel.new do |req|
      req.messages.any? { |m| m.role == 'tool' } ? Contract04Support.text_response('done') : Contract04Support.tool_response('read')
    end
    root = C04::DelegationNode.new_root(model, [effect], ['read'], ['read'], allow_policy, limits(child: 4, model: 8, tool: 4, depth: 2))
    manager = C04::DelegationManager.new(root, workers: 2, capacity: 8)
    Contract04Support.capture_error(C04::DelegationScopeError) { manager.launch(manager.root, 'write', ['write']) }
    names = ['read']
    handle = manager.launch(manager.root, 'read', names)
    names[0] = 'write'
    Contract04Support.check(handle.node.scope.keys == ['read'], 'scope keys not frozen')
    Contract04Support.check(handle.node.scope.frozen?, 'scope hash not frozen')
    task = manager.wait(handle, 5)
    Contract04Support.check(task.status == C04::SubagentStatus::COMPLETED && counter.length == 1, 'frozen scope run failed')
    manager.close(2)

    done_model = Contract04Support::HostModel.new { |_r| Contract04Support.text_response('done') }
    empty_root = C04::DelegationNode.new_root(done_model, [effect], ['read'], ['read'], allow_policy, limits(child: 2, model: 2, tool: 2))
    empty_child = empty_root.child([])
    result = empty_child.run(Praxo::Models.session(id: 'empty'), 'read')
    Contract04Support.check(result.output == 'done', 'empty scope model run')
    Contract04Support.check(empty_root.usage[2] == 0, 'empty scope tool budget used')
    before_calls = counter.length
    eager_model = Contract04Support::HostModel.new([Contract04Support.tool_response('read')])
    locked_root = C04::DelegationNode.new_root(eager_model, [effect], ['read'], ['read'], allow_policy, limits(child: 2, model: 2, tool: 2))
    empty_locked = locked_root.child([])
    Contract04Support.capture_error(Praxo::Error) { empty_locked.run(Praxo::Models.session(id: 'empty2'), 'read') }
    Contract04Support.check(counter.length == before_calls, 'empty scope executed tool call')
  end

  def queued_cancellation_never_enters_runner
    source = Contract04Support::HostModel.new { |_r| Contract04Support.text_response('done') }
    counter = []
    effect = Contract04Support::HostTool.new('read', counter)
    entered = []
    custom_runner = Object.new
    custom_runner.define_singleton_method(:run) do |request|
      entered << request.parent_session_id
      Praxo::Delegation::SubagentResult.new(task_id: 't', agent_id: 'a', output: 'ok')
    end
    root = C04::DelegationNode.new_root(source, [effect], ['read'], ['read'], allow_policy, limits(child: 1, model: 1, tool: 1, depth: 1))
    claimed = Queue.new
    gate = Queue.new
    before_claim = lambda do |_queued|
      claimed << true
      gate.pop
    end
    manager = C04::DelegationManager.new(root, workers: 1, capacity: 4, runner: custom_runner, before_claim: before_claim)
    handle = manager.launch(manager.root, 'run', [])
    Contract04Support.queue_take(claimed, 2.0)
    manager.cancel(handle)
    task = manager.wait(handle, 2.0)
    Contract04Support.check(task.status == C04::SubagentStatus::CANCELED, 'queued task status not canceled')
    Contract04Support.capture_error(C04::DelegationBudgetError) { manager.launch(manager.root, 'again', []) }
    gate << true
    Contract04Support.check(manager.close(2.0), 'manager close queued cancel')
    sleep 0.03
    Contract04Support.check(entered.empty? && source.calls.zero?, 'queued cancel entered runner')
    Contract04Support.check(root.usage == [1, 0, 0], 'queued cancel usage changed')
  end

  def inflight_cancellation_and_descendant_propagation
    entered = Queue.new
    source = Contract04Support::HostModel.new do |req|
      prompt = req.messages.select { |m| m.role == 'user' }.map(&:content).last
      if prompt == 'hold'
        entered << true
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3.0
        while !C04.delegation_cancelled_currently? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
          sleep 0.005
        end
        Contract04Support.text_response('late')
      else
        Contract04Support.text_response('done')
      end
    end
    counter = []
    effect = Contract04Support::HostTool.new('read', counter)
    root = C04::DelegationNode.new_root(source, [effect], ['read'], ['read'], allow_policy, limits(child: 3, model: 3, tool: 1, depth: 2))
    manager = C04::DelegationManager.new(root, workers: 2, capacity: 8)
    child = manager.launch(manager.root, 'hold', [])
    Contract04Support.queue_take(entered, 2.0)
    manager.cancel(child)
    task = manager.wait(child, 5)
    Contract04Support.check(task.status == C04::SubagentStatus::CANCELED && task.output == '', 'inflight canceled task')
    Contract04Support.check(source.calls == 1 && root.usage == [1, 1, 0], "inflight usage #{root.usage.inspect}")

    child2 = manager.launch(manager.root, 'again', [])
    task2 = manager.wait(child2, 5)
    Contract04Support.check(task2.status == C04::SubagentStatus::COMPLETED, 'new root-owned task after cancel failed')
    Contract04Support.check(root.usage == [2, 2, 0], 'second root task usage')
    manager.close(3.0)

    entered_child = Queue.new
    parent_model = Contract04Support::HostModel.new do |req|
      prompt = req.messages.select { |m| m.role == 'user' }.map(&:content).last
      if prompt == 'child-hold'
        entered_child << true
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3.0
        while !C04.delegation_cancelled_currently? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
          sleep 0.005
        end
        Contract04Support.text_response('late')
      else
        Contract04Support.text_response('parent done')
      end
    end
    root2 = C04::DelegationNode.new_root(parent_model, [], [], [], allow_policy, limits(child: 3, model: 3, tool: 1, depth: 2))
    m2 = C04::DelegationManager.new(root2, workers: 2, capacity: 8)
    parent_h = m2.launch(m2.root, 'parent-run', [])
    parent_task = m2.wait(parent_h, 5)
    Contract04Support.check(parent_task.status == C04::SubagentStatus::COMPLETED, 'parent task completed')
    child_h = m2.launch(parent_h, 'child-hold', [])
    Contract04Support.queue_take(entered_child, 2.0)
    m2.cancel(parent_h)
    ct = m2.wait(child_h, 5)
    Contract04Support.check(ct.status == C04::SubagentStatus::CANCELED && ct.output == '', 'descendant cancellation did not propagate')
    Contract04Support.check(root2.usage == [2, 2, 0], "descendant cancel usage #{root2.usage.inspect}")
    m2.close(3.0)
  end

  def failed_started_calls_not_refunded
    bad_model = Contract04Support::HostModel.new { |_r| raise RuntimeError, 'model unavailable' }
    counter = []
    effect = Contract04Support::HostTool.new('read', counter)
    root = C04::DelegationNode.new_root(bad_model, [effect], ['read'], ['read'], allow_policy, limits(child: 4, model: 1, tool: 1))
    manager = C04::DelegationManager.new(root, workers: 2, capacity: 4)
    h = manager.launch(manager.root, 'fail', [])
    task = manager.wait(h, 5)
    Contract04Support.check(task.status == C04::SubagentStatus::FAILED, 'bad model task not failed')
    Contract04Support.check(root.usage == [1, 1, 0], 'failed model refunded')
    manager.close(2)

    model2 = Contract04Support::HostModel.new do |req|
      req.messages.any? { |m| m.role == 'tool' } ? Contract04Support.text_response('done') : Contract04Support.tool_response('read')
    end
    counter2 = []
    bad_tool = Contract04Support::HostTool.new('read', counter2, fail_with: RuntimeError.new('effect unknown'))
    root2 = C04::DelegationNode.new_root(model2, [bad_tool], ['read'], ['read'], allow_policy, limits(child: 4, model: 4, tool: 1))
    manager2 = C04::DelegationManager.new(root2, workers: 2, capacity: 4)
    h2 = manager2.launch(manager2.root, 'fail', ['read'])
    t2 = manager2.wait(h2, 5)
    Contract04Support.check(t2.status == C04::SubagentStatus::FAILED, 'bad tool task not failed')
    Contract04Support.check(counter2.length == 1 && root2.usage[2] == 1, 'failed tool refunded or missing effect')
    manager2.close(2)
  end

  def queue_capacity_and_bounded_close
    root = C04::DelegationNode.new_root(complete_model, [], [], [], allow_policy, limits(child: 3, model: 3, tool: 3, depth: 1))
    claimed = Queue.new
    gate = Queue.new
    once = false
    before_claim = lambda do |_q|
      unless once
        once = true
        claimed << true
        gate.pop
      end
    end
    m = C04::DelegationManager.new(root, workers: 1, capacity: 1, before_claim: before_claim)
    m.launch(m.root, 'first', [])
    Contract04Support.queue_take(claimed, 2.0)
    m.launch(m.root, 'second', [])
    Contract04Support.capture_error(C04::DelegationQueueFullError) { m.launch(m.root, 'third', []) }
    Contract04Support.check(root.usage == [2, 0, 0], "queue rejection charged admission #{root.usage.inspect}")
    gate << true
    Contract04Support.check(m.close(3.0), 'queue capacity close')

    entered = Queue.new
    release_gate = Queue.new
    uncooperative_model = Contract04Support::HostModel.new do |_req|
      entered << true
      release_gate.pop
      Contract04Support.text_response('late')
    end
    root2 = C04::DelegationNode.new_root(uncooperative_model, [], [], [], allow_policy, limits(child: 2, model: 2, depth: 1))
    m2 = C04::DelegationManager.new(root2, workers: 1, capacity: 2)
    running = m2.launch(m2.root, 'running', [])
    Contract04Support.queue_take(entered, 2.0)
    queued = m2.launch(m2.root, 'queued', [])
    Contract04Support.check(m2.close(0.05) == false, 'close pretended uncooperative call stopped')
    Contract04Support.check(m2.wait(queued, 1).status == C04::SubagentStatus::CANCELED, 'queued task not canceled on close')
    Contract04Support.capture_error(C04::DelegationTimeoutError) { m2.wait(running, 0.05) }
    release_gate << true
    Contract04Support.check(m2.close(3.0), 'second close after cooperative finish failed')
    rt = m2.wait(running, 2.0)
    Contract04Support.check(rt.status == C04::SubagentStatus::CANCELED && rt.output == '', 'late completion leaked output')
    Contract04Support.check(root2.usage == [2, 1, 0], "uncooperative usage #{root2.usage.inspect}")

    started3 = Queue.new
    release3 = Queue.new
    calls3 = 0
    model3 = Contract04Support::HostModel.new do |_req|
      calls3 += 1
      if calls3 == 1
        started3 << true
        release3.pop
      end
      Contract04Support.text_response('done')
    end
    root3 = C04::DelegationNode.new_root(model3, [], [], [], allow_policy,
                                         limits(child: 4, model: 4, depth: 1))
    m3 = C04::DelegationManager.new(root3, workers: 1, capacity: 1)
    first3 = m3.launch(m3.root, 'first', [])
    Contract04Support.queue_take(started3, 2.0)
    second3 = m3.launch(m3.root, 'second', [])
    m3.cancel(second3)
    Contract04Support.check(m3.wait(second3, 2.0).status == C04::SubagentStatus::CANCELED,
                            'queued cancel status before capacity reuse')
    third3 = m3.launch(m3.root, 'third', [])
    release3 << true
    Contract04Support.check(m3.wait(first3, 3.0).status == C04::SubagentStatus::COMPLETED,
                            'capacity first completion')
    Contract04Support.check(m3.wait(third3, 3.0).status == C04::SubagentStatus::COMPLETED,
                            'capacity third completion')
    Contract04Support.check(root3.usage == [3, 2, 0], "queued cancel capacity usage #{root3.usage.inspect}")
    Contract04Support.check(m3.close(3.0), 'queued cancel capacity close')
  end
end
