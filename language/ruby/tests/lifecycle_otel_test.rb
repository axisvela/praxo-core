require_relative '../lib/praxo/candidate'
require 'socket'
require 'timeout'

module LifecycleOtelTests
  M = Praxo::Models
  A = Praxo::Adapters
  L = Praxo::Lifecycle

  class Capture
    attr_accessor :status, :error

    def initialize
      @mutex, @requests, @status = Mutex.new, [], 200
    end

    def call(url, body, headers)
      @mutex.synchronize { @requests << [url, JSON.parse(body), headers] }
      raise @error if @error

      [@status, 'x' * 2048]
    end

    def requests
      @mutex.synchronize { @requests.dup }
    end

    def spans
      requests.flat_map { |_, payload, _| (payload['resourceSpans'] || []).flat_map { |r| r['scopeSpans'].flat_map { |s| s['spans'] } } }
    end

    def metrics
      requests.flat_map { |_, payload, _| (payload['resourceMetrics'] || []).flat_map { |r| r['scopeMetrics'].flat_map { |s| s['metrics'] } } }
    end
  end

  class Model
    attr_reader :calls

    def initialize(tools: 1, error: nil, fail_once: false)
      @tools, @error, @fail_once, @calls = tools, error, fail_once, 0
    end

    def generate(_request)
      @calls += 1
      raise @error if @error
      raise 'provider-private' if @fail_once && @calls == 1

      sleep 0.001
      first = @calls == (@fail_once ? 2 : 1)
      calls = first ? @tools.times.map { |i| M.tool_call(id: "call-private-#{i}", name: 'echo', arguments: { 'text' => 'argument-private' }) } : []
      M.response(message: M.message_assistant('result-private', calls))
    end
  end

  module_function

  def check(condition, message)
    @checks = @checks.to_i + 1
    raise "Ruby lifecycle: #{message}" unless condition
  end

  def attrs(span)
    span['attributes'].to_h { |entry| [entry['key'], entry['value']['stringValue']] }
  end

  def options(observer, model: Model.new, policy: nil)
    result = Praxo::Candidate::Options.new(model)
    result.tools = Praxo::Agent::ToolRegistry.new
    result.tools.register(Praxo::Agent::FuncTool.new('echo', 'Echo', ->(args) { sleep 0.001; args['text'] }))
    result.allowed_tools = ['echo']
    result.policy = policy || ->(_action) { M.decision(allowed: true) }
    result.lifecycle = observer
    result
  end

  def execute(options, governed = true)
    runner = governed ? Praxo::Candidate::Runner.new(options) : Praxo::Agent::Runner.new(options)
    runner.run(M.session(id: 'session-private'), 'prompt-private')
  end

  def expect_error(code = nil)
    error = begin
      yield
      nil
    rescue StandardError => caught
      caught
    end
    check(!error.nil?, 'expected error')
    check(Praxo.error_code(error) == code, "error code #{code}") if code
    error
  end

  def topology_and_privacy
    [false, true].each do |governed|
      capture = Capture.new
      adapter = A::OtelLifecycle.new(transport: capture.method(:call))
      events = []
      observer = lambda do |event|
        events << event
        adapter.observe_lifecycle(event)
      end
      result = execute(options(observer), governed)
      check(result.output == 'result-private', 'unchanged output')
      check(capture.requests.empty? && adapter.pending.positive?, 'no IO during execution')
      check(adapter.active_count.zero?, 'no dangling spans')
      starts = events.select { |event| event.phase == 'start' }
      ends = events.select { |event| event.phase == 'end' }
      check(starts.length == ends.length, 'balanced starts/ends')
      check(events.all? { |event| event.frozen? && event.run_id == result.run_id }, 'immutable events and identity')
      check(events.all? { |event| event.root_run_id == result.run_id }, 'root run identity')
      adapter.flush
      spans = capture.spans
      check(spans.length == starts.length, 'one span per lifecycle pair')
      groups = spans.group_by { |span| span['name'] }
      { 'agent.run' => 1, 'policy.evaluate' => 3, 'model.generate' => 2,
        'model.attempt' => 2, 'tool.invoke' => 1, 'tool.attempt' => 1 }.each do |name, count|
        check(groups.fetch(name).length == count, "span count #{name}")
      end
      root = groups['agent.run'][0]
      check(!root.key?('parentSpanId'), 'local root has no parent')
      by_id = spans.to_h { |span| [span['spanId'], span] }
      check(by_id.length == spans.length, 'unique span ids')
      spans.each do |span|
        check(/\A[0-9a-f]{32}\z/.match?(span['traceId']), 'trace shape')
        check(/\A[0-9a-f]{16}\z/.match?(span['spanId']), 'span shape')
        check(span['traceId'] == root['traceId'], 'shared trace')
        check(span['status']['code'] == 1, 'success status')
        check(span['endTimeUnixNano'].to_i >= span['startTimeUnixNano'].to_i, 'nonnegative duration')
        next if span['name'] == 'agent.run'

        parent = by_id.fetch(span['parentSpanId'])
        expected = case span['name']
                   when 'model.attempt' then ['model.generate']
                   when 'tool.attempt' then ['tool.invoke']
                   when 'policy.evaluate' then %w[model.generate tool.invoke]
                   else ['agent.run']
                   end
        check(expected.include?(parent['name']), "parent topology #{span['name']}")
      end
      names = capture.metrics.map { |metric| metric['name'] }
      check(names.count('praxo.execution.runs') == 1, 'run metric')
      check(names.count('praxo.execution.run.duration') == 1, 'duration metric')
      check(names.count('praxo.execution.attempts') == 3, 'attempt metric')
      check(!names.include?('praxo.execution.failures'), 'no legacy failure double count')
      capture.metrics.each do |metric|
        point = (metric['sum'] || metric['histogram'])['dataPoints'][0]
        check((attrs(point).keys - %w[outcome kind code category operation]).empty?, 'bounded labels')
      end
      text = JSON.generate(capture.requests)
      check(!text.include?('private') && !text.include?(result.run_id), 'privacy defaults')
      check(adapter.flush.zero?, 'empty flush')
    end
  end

  def retries_parallel_and_denials
    capture = Capture.new
    adapter = A::OtelLifecycle.new(transport: capture.method(:call), include_correlation_ids: true)
    config = options(adapter, model: Model.new(tools: 2, fail_once: true))
    config.max_parallel_tools = 2
    config.model_middleware = [lambda do |terminal|
      lambda do |request|
        begin
          terminal.call(request)
        rescue StandardError
          terminal.call(request)
        end
      end
    end]
    execute(config)
    adapter.flush
    attempts = capture.spans.select { |s| s['name'] == 'model.attempt' }
    check(attempts.length == 3, 'model retries have distinct attempts')
    check(attempts.map { |s| attrs(s)['praxo.attempt.id'] }.uniq.length == 3, 'unique retry identities')
    first_action = attempts.first['parentSpanId']
    check(attempts.count { |s| s['parentSpanId'] == first_action } == 2, 'retry keeps logical action')
    check(attempts.map { |s| attrs(s)['praxo.outcome'] }.sort == %w[completed completed failed], 'retry outcomes')
    tools = capture.spans.select { |s| s['name'] == 'tool.attempt' }
    check(tools.length == 2 && tools.map { |s| s['parentSpanId'] }.uniq.length == 2, 'parallel tool parents')
    check(adapter.active_count.zero? && L.current.nil?, 'worker contexts restored')

    [false, true].each do |governed|
      capture = Capture.new
      adapter = A::OtelLifecycle.new(transport: capture.method(:call))
      tool_policies = 0
      policy = lambda do |action|
        tool_policies += 1 if action.kind == 'tool.invoke'
        M.decision(allowed: action.kind != 'tool.invoke' || tool_policies < 2)
      end
      config = options(adapter, model: Model.new(tools: 2), policy: policy)
      config.max_parallel_tools = 2
      effects = 0
      config.tools.register(Praxo::Agent::FuncTool.new('echo', 'Echo', ->(_args) { effects += 1 }))
      expect_error('AGENT_POLICY_DENIED') { execute(config, governed) }
      adapter.flush
      check(effects.zero?, 'batch preparation denial has no effects')
      tool_spans = capture.spans.select { |s| s['name'] == 'tool.invoke' }
      check(tool_spans.length == 2, 'denied prepared actions closed')
      check(tool_spans.all? { |s| attrs(s)['praxo.outcome'] == 'policy-denied' }, 'denial outcomes')
      check(capture.spans.none? { |s| s['name'] == 'tool.attempt' }, 'no invented denied attempts')
      check(adapter.active_count.zero?, 'denial leaves no active spans')
    end
  end

  def failure_isolation_and_bounds
    throwing = ->(_event) { raise 'observer unavailable' }
    check(execute(options(throwing)).output == 'result-private', 'observer isolation')
    capture = Capture.new
    capture.status = 503
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    check(execute(options(adapter)).output == 'result-private', 'export independence')
    count = adapter.pending
    error = expect_error('OTEL_HTTP') { adapter.flush }
    check(!error.message.include?('x' * 513), 'bounded HTTP failure')
    check(adapter.pending == count, 'failed request retained')
    capture.status = 200
    check(adapter.flush == count && adapter.pending.zero?, 'retry explicit flush')
    check(capture.requests[0][1] == capture.requests[1][1], 'same failed payload retried')

    adapter = A::OtelLifecycle.new(transport: capture.method(:call), max_pending: 1)
    execute(options(adapter))
    check(adapter.pending == 1 && adapter.dropped.positive?, 'bounded export queue')
    adapter.flush
    expect_error { A::OtelLifecycle.new(mode: 'legacy-event-projection') }
    expect_error { A::OtelLifecycle.new(max_pending: 0) }
    startup = Object.new
    def startup.before_run(_state); raise 'startup failure'; end
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    config = options(adapter)
    config.middleware = [startup]
    expect_error { execute(config) }
    check(adapter.pending.zero? && adapter.active_count.zero?, 'startup rejection emits no lifecycle')
  end

  def execution_failures_and_skip
    [
      ['AGENT_MODEL_FAILED', 'failed'],
      ['AGENT_CANCELLED', 'cancelled'],
      ['AGENT_DEADLINE_EXCEEDED', 'timeout']
    ].each do |code, outcome|
      capture = Capture.new
      adapter = A::OtelLifecycle.new(transport: capture.method(:call))
      error = Praxo::Error.new(code, 'provider-private')
      expect_error(code) { execute(options(adapter, model: Model.new(error: error))) }
      adapter.flush
      run = capture.spans.find { |s| s['name'] == 'agent.run' }
      check(attrs(run)['praxo.outcome'] == outcome && attrs(run)['praxo.error.code'] == code, 'execution error projection')
      check(run['status']['code'] == 2 && adapter.active_count.zero?, 'failed run closes spans')
      check(!JSON.generate(capture.requests).include?('private'), 'provider body excluded')
    end
    capture = Capture.new
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    model = Model.new(tools: 0)
    config = options(adapter, model: model)
    config.cancellation = -> { model.calls.positive? }
    expect_error('AGENT_CANCELLED') { execute(config) }
    adapter.flush
    run = capture.spans.find { |s| s['name'] == 'agent.run' }
    check(attrs(run)['praxo.outcome'] == 'cancelled', 'cancellation callback outcome')

    capture = Capture.new
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    slow = Object.new
    slow.define_singleton_method(:generate) do |_request|
      sleep 0.05
      M.response(message: M.message_assistant('done'))
    end
    config = options(adapter, model: slow)
    config.deadline = 0.02
    expect_error('AGENT_DEADLINE_EXCEEDED') { execute(config) }
    adapter.flush
    run = capture.spans.find { |s| s['name'] == 'agent.run' }
    check(attrs(run)['praxo.outcome'] == 'timeout', 'expired deadline outcome')

    capture = Capture.new
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    config = options(adapter)
    config.interrupt_on = ['echo']
    config.on_interrupt_decision = ->(_interrupt) { M.interrupt_decision(action: 'respond', response: 'approved response') }
    execute(config)
    adapter.flush
    check(capture.spans.count { |s| s['name'] == 'tool.invoke' } == 1, 'HITL respond has logical action')
    check(capture.spans.none? { |s| s['name'] == 'tool.attempt' }, 'HITL respond has no physical attempt')
  end

  def streaming_and_nested_contexts
    capture = Capture.new
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    streaming = Object.new
    streaming.define_singleton_method(:generate_stream) do |_request, on_delta|
      on_delta.call('delta-private')
      M.response(message: M.message_assistant('stream-private'))
    end
    config = options(adapter, model: streaming)
    deltas = []
    config.on_delta = ->(delta) { deltas << delta }
    check(execute(config).output == 'stream-private' && deltas == ['delta-private'], 'stream behavior preserved')
    adapter.flush
    check(capture.spans.count { |s| s['name'] == 'model.attempt' } == 1, 'stream model attempt')
    check(!JSON.generate(capture.requests).include?('private'), 'stream content excluded')

    capture = Capture.new
    adapter = A::OtelLifecycle.new(transport: capture.method(:call), include_correlation_ids: true)
    config = options(adapter)
    restored = false
    config.tools.register(Praxo::Agent::FuncTool.new('echo', 'Echo', lambda do |_args|
      previous = L.current
      previous_action = L.action_id
      execute(options(adapter, model: Model.new(tools: 0)))
      restored = L.current.equal?(previous) && L.action_id == previous_action
      'nested complete'
    end))
    result = execute(config)
    check(restored && L.current.nil? && L.action_id.empty?, 'nested lifecycle scope restored')
    adapter.flush
    runs = capture.spans.select { |s| s['name'] == 'agent.run' }
    check(runs.length == 2, 'parent and child runs observed')
    child = runs.find { |s| attrs(s)['praxo.run.id'] != result.run_id }
    check(attrs(child)['praxo.parent_run.id'] == result.run_id &&
          attrs(child)['praxo.root_run.id'] == result.run_id, 'nested execution correlation')
    check(adapter.active_count.zero?, 'nested run spans closed')

    capture = Capture.new
    capture.error = IOError.new('collector unavailable')
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    execute(options(adapter))
    pending = adapter.pending
    check(expect_error { adapter.flush }.equal?(capture.error), 'transport error preserved')
    check(adapter.pending == pending, 'throwing transport preserves pending requests')
  end

  def run
    @checks = 0
    topology_and_privacy
    retries_parallel_and_denials
    failure_isolation_and_bounds
    execution_failures_and_skip
    streaming_and_nested_contexts
    require_relative 'lifecycle_propagation_test'
    propagation_and_outcomes
    puts "ruby lifecycle OTLP tests passed (#{@checks})"
  end
end

LifecycleOtelTests.run if $PROGRAM_NAME == __FILE__
