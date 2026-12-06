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
    check(Praxo::SPEC_VERSION == '0.2.0', 'release binding unchanged')
    puts "ruby candidate tests passed (#{@assertions} assertions)"
  end
end

CandidateTests.tests
