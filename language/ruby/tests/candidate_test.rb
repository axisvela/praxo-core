require 'timeout'
require_relative '../lib/praxo/candidate'

module CandidateTests
  A = Praxo::Agent
  C = Praxo::Candidate
  M = Praxo::Models
  @assertions = 0

  def self.check(value, label)
    @assertions += 1
    raise label unless value
  end

  def self.failure(code, operation = nil)
    yield
    raise "expected #{code}"
  rescue C::Error => error
    check(error.code == code, "expected #{code}, got #{error.code}")
    check(error.operation == operation, "operation #{error.operation}") if operation
    error
  end

  def self.options(model = A::StaticModel.new('done'))
    result = C::Options.new(model)
    result.policy = ->(_action) { M::Decision.new(allowed: true) }
    result.allowed_tools = []
    result
  end

  def self.run(options)
    C::Runner.new(options).run(M.session(id: 'candidate'), 'go')
  end

  def self.model(&block)
    Object.new.tap { |object| object.define_singleton_method(:generate, &block) }
  end

  def self.hook(method, &block)
    Object.new.tap { |object| object.define_singleton_method(method, &block) }
  end

  def self.requesting(name = 'echo')
    model { |_request| M.response(message: M.message_assistant('', [M.tool_call(id: 'c1', name: name)])) }
  end

  def self.tests
    require_relative 'candidate_metadata_test'
    metadata_tests
    accessed = 0
    guarded = model { |_request| accessed += 1; M.response(message: M.message_assistant('done')) }
    raw = C::Options.new(guarded)
    raw.events = hook(:emit) { |_event| raise 'validation must precede event delivery' }
    raw.middleware = [hook(:before_run) { |_state| raise 'validation must precede callbacks' }]
    failure('AGENT_POLICY_REQUIRED', 'run.validate') { run(raw) }
    raw.allow_no_policy = true
    failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate') { run(raw) }
    raw.allow_no_policy = false
    raw.allow_all_tools = true
    failure('AGENT_POLICY_REQUIRED') { run(raw) }
    check(accessed.zero?, 'missing controls cannot access model')
    raw.events = nil
    raw.middleware = []
    raw.allow_no_policy = true
    check(run(raw).output == 'done', 'independent explicit opt-outs')
    raw.model = nil
    failure('AGENT_MODEL_REQUIRED') { run(raw) }
    raw.model = guarded
    raw.allow_no_policy = 'yes'
    failure('AGENT_INVALID_OPTIONS') { run(raw) }
    raw.allow_no_policy = true
    raw.allowed_tools = []
    failure('AGENT_INVALID_OPTIONS') { run(raw) }

    count = 0
    registry = A::ToolRegistry.new
    registry.register(A::FuncTool.new('echo', 'echo', ->(_args) { count += 1 }))
    empty = options(requesting)
    empty.tools = registry
    failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize') { run(empty) }
    check(count.zero?, 'explicit empty scope invokes no tools')
    seen = nil
    empty.model = model { |request| seen = request.tools; M.response(message: M.message_assistant('done')) }
    run(empty)
    check(seen.empty?, 'empty scope advertises zero tools')

    denied = options(guarded)
    denied.allowed_tools = nil
    denied.allow_all_tools = true
    denied.policy = ->(_action) { M::Decision.new(allowed: false) }
    failure('AGENT_POLICY_DENIED', 'policy.authorize') { run(denied) }
    denied.allow_all_tools = false
    denied.allow_no_policy = true
    failure('AGENT_TOOL_SCOPE_REQUIRED') { run(denied) }
    denied.allowed_tools = []
    failure('AGENT_POLICY_DENIED') { run(denied) }
    denied.policy = nil
    denied.require_policy = true
    failure('AGENT_POLICY_REQUIRED') { run(denied) }
    denied.require_policy = false
    denied.allowed_tools = nil
    denied.allow_all_tools = true
    denied.require_tool_scope = true
    failure('AGENT_TOOL_SCOPE_REQUIRED') { run(denied) }

    assembled = options(requesting('later'))
    assembled.tools = registry
    assembled.all_registered_tools!
    registry.register(A::FuncTool.new('later', 'later', ->(_args) { count += 1 }))
    failure('AGENT_TOOL_NOT_ALLOWED') { run(assembled) }
    check(assembled.allowed_tools == ['echo'], 'assembly snapshots registered names')
    check(count.zero?, 'late registration not permitted')

    [true, false].each do |all_at_assembly|
      scoped = options(guarded)
      scoped.tools = A::ToolRegistry.new
      scoped.tools.register(A::FuncTool.new('echo', '', ->(_args) { raise 'scope widened' }))
      scoped.policy = nil
      scoped.allow_no_policy = true
      scoped.allowed_tools = nil if all_at_assembly
      scoped.allow_all_tools = all_at_assembly
      scope_runner = C::Runner.new(scoped)
      scoped.allowed_tools = nil
      scoped.allow_all_tools = true
      scoped.tools.register(A::FuncTool.new('before', '', ->(_args) { raise 'late tool invoked' }))
      scoped.model = requesting(all_at_assembly ? 'before' : 'echo')
      failure('AGENT_TOOL_NOT_ALLOWED') { scope_runner.run(M.session(id: 'scope'), 'go') }
      scoped.model = guarded
      check(scope_runner.run(M.session(id: 'scope'), 'go').output == 'done', 'runner reusable')
      scoped.tools.register(A::FuncTool.new('between', '', ->(_args) { raise 'late tool invoked' }))
      scoped.model = requesting('between')
      failure('AGENT_TOOL_NOT_ALLOWED') { scope_runner.run(M.session(id: 'scope'), 'go') }
      scoped.allow_all_tools = false
      scoped.allowed_tools = []
      scoped.model = requesting('echo')
      failure('AGENT_TOOL_NOT_ALLOWED') { scope_runner.run(M.session(id: 'scope'), 'go') }
    end

    direct = options(guarded)
    runner = C::Runner.new(direct)
    direct.policy = nil
    failure('AGENT_POLICY_REQUIRED') { runner.run(M.session(id: 'direct'), 'go') }
    direct.policy = ->(_action) { M::Decision.new(allowed: true) }
    direct.allowed_tools = nil
    failure('AGENT_TOOL_SCOPE_REQUIRED') { runner.run(M.session(id: 'direct'), 'go') }
    failure('AGENT_INVALID_OPTIONS') { run(A::AgentOptions.new(guarded)) }

    names = ['echo']
    captured = nil
    step = 0
    frozen = options(model do |request|
      captured = request
      step += 1
      M.response(message: step == 1 ? M.message_assistant('', [M.tool_call(id: 'c1', name: 'echo')]) : M.message_assistant('done'))
    end)
    frozen.tools = registry
    frozen.allowed_tools = names
    frozen.system_prompt = 'original'
    frozen.tool_choice = { 'nested' => ['original'] }
    frozen.middleware = [hook(:before_run) do |_state|
      frozen.policy = ->(_action) { raise 'replacement policy' }
      frozen.model = CandidateTests.model { |_request| raise 'replacement model' }
      frozen.system_prompt.replace('changed')
      frozen.tool_choice['nested'].clear
      names.first.replace('later')
      names.clear
      registry.register(A::FuncTool.new('echo', 'replacement', ->(_args) { raise 'replacement tool' }))
      frozen.middleware.clear
    end]
    check(run(frozen).output == 'done', 'effective configuration pinned before callbacks')
    check(count == 1, 'tool binding pinned for run')
    check(captured.tools.map(&:name) == ['echo'], 'advertised names pinned')
    check(captured.messages.first.content == 'original', 'system string copied')
    check(captured.tool_choice == { 'nested' => ['original'] }, 'nested configuration copied')
    check(captured.tool_choice.frozen? && captured.tools.first.frozen?, 'configuration frozen')

    all = options(guarded)
    all.allowed_tools = nil
    all.allow_all_tools = true
    all.tools = A::ToolRegistry.new
    all.middleware = [hook(:before_run) do |_state|
      all.tools.register(A::FuncTool.new('late', '', ->(_args) { raise 'late executed' }))
    end]
    all.model = requesting('late')
    failure('AGENT_TOOL_NOT_ALLOWED') { run(all) }

    %w[first second].each do |message|
      native = RuntimeError.new("credential-#{message}")
      cases = [
        ['AGENT_POLICY_FAILED', 'policy.authorize', ->(o) { o.policy = ->(_a) { raise native } }],
        ['AGENT_MODEL_FAILED', 'model.generate', ->(o) { o.model = model { |_r| raise native } }],
        ['MIDDLEWARE_FAILED', 'middleware.invoke', ->(o) { o.middleware = [hook(:before_run) { |_s| raise native }] }],
        ['SINK_DELIVERY_FAILED', 'sink.emit', ->(o) { o.events = hook(:emit) { |_e| raise native } }],
        ['STREAM_DELIVERY_FAILED', 'stream.deliver', ->(o) { o.on_stream = ->(_p) { raise native } }]
      ]
      cases.each do |code, operation, configure|
        configured = options
        configure.call(configured)
        error = failure(code, operation) { run(configured) }
        check(error.cause.equal?(native), 'native cause retained')
        check(error.projection == { 'code' => code, 'category' => error.category, 'operation' => operation }, 'projection allowlist')
        check(!Praxo::Json.stringify(error.projection).include?('credential'), 'projection excludes credentials')
      end
    end

    events = []
    native = Timeout::Error.new('provider credential')
    failing = options(model { |_request| raise native })
    failing.events = hook(:emit) { |event| events << event }
    failing.middleware = [hook(:after_run) { |_result, _error| raise 'cleanup credential' }]
    primary = failure('AGENT_MODEL_FAILED') { run(failing) }
    check(primary.cause.equal?(native), 'timeout not reclassified as execution deadline')
    check(events.last.type == 'run.failed', 'failed event delivered')
    check(events.last.data == primary.projection, 'failed event excludes raw message and cause')
    failing.events = hook(:emit) { |event| raise 'report credential' if event.type == 'run.failed' }
    check(failure('AGENT_MODEL_FAILED') { run(failing) }.cause.equal?(native), 'report failure cannot replace primary')

    tool_options = options(requesting)
    tool_options.tools = A::ToolRegistry.new
    tool_options.allowed_tools = ['echo']
    tool_options.tools.register(A::FuncTool.new('echo', '', ->(_args) { raise native }))
    check(failure('TOOL_INVOCATION_FAILED', 'tool.invoke') { run(tool_options) }.cause.equal?(native), 'tool native cause')
    bad_value = Object.new
    bad_value.define_singleton_method(:to_json) { |*_args| raise native }
    tool_options.tools.register(A::FuncTool.new('echo', '', ->(_args) { bad_value }))
    failure('TOOL_RESULT', 'tool.result') { run(tool_options) }

    stream = options
    stream.on_delta = ->(_delta) {}
    failure('MODEL_OPERATION_UNSUPPORTED', 'model.stream') { run(stream) }
    stream.model = Object.new
    stream.model.define_singleton_method(:generate_stream) { |_request, callback| callback.call('delta') }
    stream.on_delta = ->(_delta) { raise native }
    check(failure('STREAM_DELIVERY_FAILED', 'stream.deliver') { run(stream) }.cause.equal?(native), 'delta native cause')
    deltas = []
    stream.model.define_singleton_method(:generate_stream) do |_request, callback|
      callback.call('delta')
      M.response(message: M.message_assistant('streamed'))
    end
    stream.on_delta = ->(delta) { deltas << delta }
    check(run(stream).output == 'streamed' && deltas == ['delta'], 'stream callback remains bound')

    trusted = C::Error.new('MODEL_HTTP', 'transport', 'model.stream')
    wrapped = options(model { |_request| raise trusted })
    check(failure('MODEL_HTTP', 'model.stream') { run(wrapped) }.equal?(trusted), 'trusted ownership retained')
    spoof = RuntimeError.new('untrusted')
    spoof.define_singleton_method(:code) { 'AGENT_CANCELLED' }
    wrapped.model = model { |_request| raise spoof }
    failure('AGENT_MODEL_FAILED') { run(wrapped) }
    wrapped.model = model { |_request| nil }
    failure('MODEL_RESPONSE', 'model.generate') { run(wrapped) }
    cancelled = options(guarded)
    cancelled.cancellation = -> { true }
    failure('AGENT_CANCELLED', 'run.execute') { run(cancelled) }

    cancellation = Struct.new(:accepted) do
      def cancelled?
        accepted
      end
    end.new(false)
    independent = C::Options.new(guarded)
    independent.allow_no_policy = true
    independent.allow_all_tools = true
    independent.cancellation = cancellation
    independent.middleware = [hook(:before_run) { |_state| cancellation.accepted = true }]
    failure('AGENT_CANCELLED', 'run.execute') { run(independent) }

    approved = options(requesting)
    approved.tools = A::ToolRegistry.new
    approved.tools.register(A::FuncTool.new('echo', '', ->(_args) { raise 'must not invoke' }))
    approved.allowed_tools = nil
    approved.allow_all_tools = true
    approved.allow_no_policy = true
    approved.interrupt_on = ['echo']
    failure('AGENT_INTERRUPT_UNHANDLED', 'approval.decide') { run(approved) }
    approved.on_interrupt = ->(_interrupt) { false }
    failure('AGENT_APPROVAL_DENIED', 'approval.decide') { run(approved) }
    approved.on_interrupt = ->(_interrupt) { raise native }
    check(failure('HOOK_FAILED', 'hook.invoke') { run(approved) }.cause.equal?(native), 'approval native cause')
    approved.on_interrupt = nil
    approved.on_interrupt_decision = ->(_interrupt) { M.interrupt_decision(action: 'invalid') }
    failure('AGENT_INTERRUPT_DECISION_INVALID', 'approval.decide') { run(approved) }
    approved.on_interrupt = ->(_interrupt) { raise 'legacy handler must not override decision handler' }
    approved.on_interrupt_decision = ->(_interrupt) { M.interrupt_decision(action: 'reject') }
    failure('AGENT_APPROVAL_DENIED', 'approval.decide') { run(approved) }

    cleanup = options
    cleanup.middleware = [hook(:after_run) { |_result, _error| raise native }]
    failure('MIDDLEWARE_FAILED', 'middleware.invoke') { run(cleanup) }
    selected = options(requesting)
    selected.allowed_tools = ['echo']
    selected.tools = approved.tools
    selected.middleware = [hook(:before_tool) { |_call| Praxo.error('AGENT_TOOL_NOT_SELECTED', 'message irrelevant') }]
    failure('AGENT_TOOL_NOT_SELECTED', 'tool.authorize') { run(selected) }
    selected.middleware = [hook(:before_tool) { |_call| raise native }]
    failure('MIDDLEWARE_FAILED', 'middleware.invoke') { run(selected) }

    steps = options(requesting)
    steps.tools = A::ToolRegistry.new
    steps.tools.register(A::FuncTool.new('echo', '', ->(_args) { 'value' }))
    steps.allowed_tools = ['echo']
    steps.max_steps = 1
    failure('AGENT_MAX_STEPS', 'run.execute') { run(steps) }

    legacy = A::AgentOptions.new(A::StaticModel.new('legacy'))
    check(A::Runner.new(legacy).run(M.session(id: 'legacy'), 'go').output == 'legacy', 'legacy permissive path unchanged')
    check(Praxo::SPEC_VERSION == '0.4.0', 'release binding')
    check(Praxo::Candidate::TARGET_SPEC_VERSION == '0.3.0', 'legacy candidate target stays 0.3.0')
    puts "ruby candidate tests passed (#{@assertions} assertions)"
  end

  def self.execution_tests
    @assertions ||= 0
    exec_01_effective_call_history
    exec_02_model_middleware_ordering
    exec_03_batch_outcomes
    exec_04_terminal_linearization
    exec_05_primary_error_precedence
    exec_06_completion_delivery_failure
    err_03_outcome_effects
    obs_01_metric_labels
    puts "ruby execution contract tests passed (#{@assertions} assertions)"
  end

  def self.exec_01_effective_call_history
    [1, 2].each do |parallel|
      %w[middleware-replace middleware-in-place hitl-edit hitl-respond].each do |mode|
        label = "EXEC-01 #{mode}/parallel-#{parallel}"
        proposal = M.message_assistant('tool proposal', [
          M.tool_call(id: 'original-id', name: 'echo',
                      arguments: { 'value' => { 'text' => 'original' } }),
          M.tool_call(id: 'untouched-id', name: 'untouched',
                      arguments: { 'value' => 'untouched' })
        ])
        requests = []
        model = model do |request|
          requests << request
          if requests.length == 1
            M.response(message: proposal)
          else
            M.response(message: M.message_assistant('final'))
          end
        end
        invoked = []
        registry = A::ToolRegistry.new
        registry.register(A::FuncTool.new('echo', 'echo', ->(args) { invoked << ['echo', args]; args }))
        registry.register(A::FuncTool.new('replacement', 'replacement', ->(args) { invoked << ['replacement', args]; args }))
        registry.register(A::FuncTool.new('untouched', 'untouched', ->(args) { invoked << ['untouched', args]; args }))
        opts = C::Options.new(model)
        opts.policy = ->(_action) { M::Decision.new(allowed: true) }
        opts.tools = registry
        opts.allowed_tools = %w[echo replacement untouched]
        opts.max_parallel_tools = parallel
        case mode
        when 'middleware-replace'
          opts.middleware = [hook(:before_tool) do |call|
            if call.id == 'original-id'
              call.id = 'replacement-id'
              call.name = 'replacement'
              call.arguments = { 'value' => { 'text' => 'edited' } }
            end
            call
          end]
        when 'middleware-in-place'
          opts.middleware = [hook(:before_tool) do |call|
            call.arguments['value']['text'] = 'edited' if call.id == 'original-id'
            call
          end]
        else
          opts.interrupt_on = ['echo']
          opts.on_interrupt_decision = lambda do |_interrupt|
            if mode == 'hitl-respond'
              M.interrupt_decision(action: 'respond', response: 'synthetic')
            else
              M.interrupt_decision(action: 'edit', arguments: { 'value' => { 'text' => 'edited' } })
            end
          end
        end
        result = run(opts)
        check(result.output == 'final' && requests.length == 2, "#{label} loop")
        assistant = requests[1].messages.find do |message|
          message.role == M::ASSISTANT && !message.tool_calls.empty?
        end
        check(!assistant.nil?, "#{label} assistant message")
        expected_first = case mode
                         when 'middleware-replace'
                           M.tool_call(id: 'replacement-id', name: 'replacement',
                                       arguments: { 'value' => { 'text' => 'edited' } })
                         when 'middleware-in-place', 'hitl-edit'
                           M.tool_call(id: 'original-id', name: 'echo',
                                       arguments: { 'value' => { 'text' => 'edited' } })
                         else
                           M.tool_call(id: 'original-id', name: 'echo',
                                       arguments: { 'value' => { 'text' => 'original' } })
                         end
        check(assistant.tool_calls.length == 2, "#{label} call count")
        first = assistant.tool_calls[0]
        check(first.id == expected_first.id, "#{label} effective id")
        check(first.name == expected_first.name, "#{label} effective name")
        check(Praxo::Json.stringify(first.arguments) == Praxo::Json.stringify(expected_first.arguments),
              "#{label} effective arguments")
        check(assistant.tool_calls[1].id == 'untouched-id', "#{label} untouched preserved")
        if mode == 'middleware-replace'
          check(assistant.tool_calls.none? { |call| call.id == 'original-id' }, "#{label} no stale call")
        end
        tool_messages = requests[1].messages.select { |message| message.role == M::TOOL }
        check(tool_messages.map(&:tool_id) == assistant.tool_calls.map(&:id),
              "#{label} results pair by effective id")
        check(proposal.tool_calls[0].id == 'original-id' &&
              proposal.tool_calls[0].arguments['value']['text'] == 'original',
              "#{label} proposal not mutated")
        case mode
        when 'hitl-respond'
          check(invoked.none? { |name, _args| name == 'echo' }, "#{label} responded tool skipped")
          check(tool_messages[0].content == '"synthetic"', "#{label} synthetic result")
        when 'middleware-replace'
          check(invoked.any? { |name, args| name == 'replacement' && args['value']['text'] == 'edited' },
                "#{label} replacement executed")
          check(invoked.none? { |name, _args| name == 'echo' }, "#{label} original not executed")
        else
          check(invoked.any? { |name, args| name == 'echo' && args['value']['text'] == 'edited' },
                "#{label} edited call executed")
        end
      end
    end
  end

  def self.exec_02_model_middleware_ordering
    order = []
    factory = ->(label) do
      lambda do |next_handler|
        lambda do |request|
          order << label
          next_handler.call(request)
        end
      end
    end
    [false, true].each do |stream|
      order.clear
      model = Object.new
      if stream
        model.define_singleton_method(:generate_stream) do |_request, callback|
          callback.call('delta')
          M.response(message: M.message_assistant('streamed'))
        end
      else
        model.define_singleton_method(:generate) do |_request|
          M.response(message: M.message_assistant('plain'))
        end
      end
      opts = options
      opts.model = model
      opts.model_middleware = [factory.call('outer'), factory.call('inner')]
      opts.on_delta = stream ? ->(_delta) {} : nil
      result = run(opts)
      check(result.output == (stream ? 'streamed' : 'plain'), "EXEC-02 output stream=#{stream}")
      check(order == %w[outer inner], "EXEC-02 ordering stream=#{stream}: #{order.inspect}")
    end
  end

  def self.exec_03_batch_outcomes
    observed = []
    fail_calls = 0
    ok_value = nil
    model = model do |_request|
      M.response(message: M.message_assistant('', [
        M.tool_call(id: 'one', name: 'fail'),
        M.tool_call(id: 'two', name: 'ok')
      ]))
    end
    registry = A::ToolRegistry.new
    registry.register(A::FuncTool.new('fail', 'fail', ->(_args) { fail_calls += 1; raise 'tool failed' }))
    registry.register(A::FuncTool.new('ok', 'ok', ->(_args) { ok_value = 'ok-result'; 'ok-result' }))
    opts = C::Options.new(model)
    opts.policy = ->(_action) { M::Decision.new(allowed: true) }
    opts.tools = registry
    opts.allowed_tools = %w[fail ok]
    opts.max_parallel_tools = 2
    opts.on_tool_result = lambda do |call, value, error|
      observed << [call.name, value, error&.code]
    end
    primary = nil
    begin
      run(opts)
      raise 'EXEC-03 expected a tool failure'
    rescue Praxo::Error => caught
      primary = caught
    end
    check(primary.code == 'TOOL_INVOCATION_FAILED', "EXEC-03 primary #{primary.code}")
    check(fail_calls == 1 && ok_value == 'ok-result', 'EXEC-03 both tools executed once')
    names = observed.map(&:first)
    check(names == %w[fail ok], "EXEC-03 observed #{names.inspect}")
    check(observed[0][2] == 'TOOL_INVOCATION_FAILED', 'EXEC-03 failure observed')
    check(observed[1][1] == 'ok-result' && observed[1][2].nil?, 'EXEC-03 later success observed')
    check(observed.length == 2, 'EXEC-03 no duplicate observation')
  end

  def self.exec_04_terminal_linearization
    cancel = { value: false }
    events = []
    opts = options
    opts.cancellation = -> { cancel[:value] }
    opts.events = hook(:emit) { |event| events << event.type }
    opts.middleware = [hook(:after_run) { |_result, _error| cancel[:value] = true }]
    error = nil
    begin
      run(opts)
    rescue Praxo::Error => caught
      error = caught
    end
    check(error&.code == 'AGENT_CANCELLED', 'EXEC-04 pre-commit cancellation code')
    check(events == %w[run.started run.failed], "EXEC-04 pre-commit events #{events.inspect}")
    check(events.count { |type| %w[run.completed run.failed].include?(type) } == 1,
          'EXEC-04 pre-commit single terminal')

    cancel = { value: false }
    events = []
    opts = options
    opts.cancellation = -> { cancel[:value] }
    opts.events = hook(:emit) do |event|
      events << event.type
      cancel[:value] = true if event.type == 'run.completed'
    end
    result = run(opts)
    check(result.output == 'done', 'EXEC-04 committed completion result')
    check(events == %w[run.started run.completed], "EXEC-04 committed events #{events.inspect}")
    check(events.count { |type| %w[run.completed run.failed].include?(type) } == 1,
          'EXEC-04 committed single terminal')
  end

  def self.exec_05_primary_error_precedence
    native = RuntimeError.new('primary failure')
    opts = options
    opts.model = model { |_request| raise native }
    opts.middleware = [hook(:after_run) { |_result, _error| raise 'cleanup secondary' }]
    opts.events = hook(:emit) do |event|
      raise 'reporting secondary' if event.type == 'run.failed'
    end
    error = nil
    begin
      run(opts)
    rescue Praxo::Error => caught
      error = caught
    end
    check(error&.code == 'AGENT_MODEL_FAILED', "EXEC-05 primary code #{error&.code}")
    check(error&.cause.equal?(native), 'EXEC-05 primary cause retained')
    outcome = error.outcome
    check(outcome.state == 'failed' && outcome.reason == 'AGENT_MODEL_FAILED', 'EXEC-05 outcome')
    check(outcome.effect_certainty == 'unknown' && outcome.retry_authorized == false,
          'EXEC-05 no inferred effects')
  end

  def self.exec_06_completion_delivery_failure
    events = []
    opts = options
    opts.events = hook(:emit) do |event|
      events << event.type
      raise 'completion sink down' if event.type == 'run.completed'
    end
    error = nil
    begin
      run(opts)
    rescue Praxo::Error => caught
      error = caught
    end
    check(error&.code == 'SINK_DELIVERY_FAILED', "EXEC-06 delivery code #{error&.code}")
    check(error&.operation == 'sink.emit', 'EXEC-06 delivery operation')
    check(events == %w[run.started run.completed], "EXEC-06 events #{events.inspect}")
    check(!events.include?('run.failed'), 'EXEC-06 no opposite terminal event')
    check(error&.outcome&.state == 'failed', 'EXEC-06 outcome failed')
  end

  def self.err_03_outcome_effects
    error = C::Error.new('AGENT_CANCELLED', 'lifecycle', 'run.execute')
    base = error.outcome
    check(base.state == 'failed' && base.reason == 'AGENT_CANCELLED', 'ERR-03 state and reason')
    check(base.effect_certainty == 'unknown', 'ERR-03 certainty defaults unknown')
    check(base.retry_authorized == false, 'ERR-03 code alone does not authorize retry')
    %w[TOOL_INVOCATION_FAILED AGENT_DEADLINE_EXCEEDED MODEL_HTTP].each do |code|
      current = C::Error.new(code, 'internal', 'run.execute').outcome
      check(current.effect_certainty == 'unknown' && current.retry_authorized == false,
            "ERR-03 no inference for #{code}")
    end
    trusted = error.outcome(effect_certainty: 'no-effect', effect_verified: true, retry_safe: true)
    check(trusted.retry_authorized == true, 'ERR-03 verified safe retry authorized')
    unverified = error.outcome(effect_certainty: 'no-effect', effect_verified: false, retry_safe: true)
    check(unverified.retry_authorized == false, 'ERR-03 unverified effect blocks retry')
    unsafe = error.outcome(effect_certainty: 'committed', effect_verified: true, retry_safe: false)
    check(unsafe.retry_authorized == false, 'ERR-03 explicit retry safety required')
    unknown = error.outcome(effect_certainty: 'unknown', effect_verified: true, retry_safe: true)
    check(unknown.retry_authorized == false, 'ERR-03 unknown effect blocks retry')
    raised = false
    begin
      error.outcome(effect_certainty: 'guaranteed')
    rescue ArgumentError
      raised = true
    end
    check(raised, 'ERR-03 invalid effect certainty rejected')
  end

  def self.obs_01_metric_labels
    error = C::Error.new('AGENT_MODEL_FAILED', 'model', 'model.generate')
    labels = error.metric_labels
    check(labels == { 'code' => 'AGENT_MODEL_FAILED', 'category' => 'model',
                      'operation' => 'model.generate' }, 'OBS-01 metric label allowlist')
    %w[run_id session_id message tool_name url arguments cause].each do |key|
      raised = false
      begin
        error.metric_labels(key => 'value')
      rescue ArgumentError
        raised = true
      end
      check(raised, "OBS-01 rejects #{key}")
    end
    check(error.projection == labels, 'OBS-01 projection matches bounded labels')
  end
end

CandidateTests.tests
CandidateTests.execution_tests
