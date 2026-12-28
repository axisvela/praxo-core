require_relative '../lib/praxo'

module CorrelationTests
  A = Praxo::Agent
  M = Praxo::Models
  C = Praxo::ExecutionCorrelation

  module_function

  def check(condition, message)
    raise message unless condition
  end

  def model(&block)
    Object.new.tap { |object| object.define_singleton_method(:generate, &block) }
  end

  def hook(method, &block)
    Object.new.tap { |object| object.define_singleton_method(method, &block) }
  end

  def run
    visibility_and_nested_test
    parallel_tools_test
    error_restore_test
    concurrent_test
    puts 'ruby correlation tests passed'
  end

  def visibility_and_nested_test
    check(C.current.nil?, 'ruby correlation starts nil')
    parent_model_seen = []
    policy_seen = []
    middleware_seen = []
    tool_seen = []
    step = 0
    tool_model = model do |_request|
      parent_model_seen << C.current
      step += 1
      if step == 1
        M.response(message: M.message_assistant('', [
          M.tool_call(id: 'c1', name: 'echo', arguments: { 'text' => 'hi' })
        ]))
      else
        M.response(message: M.message_assistant('done'))
      end
    end
    registry = A::ToolRegistry.new
    registry.register(A::FuncTool.new('echo', 'Echo', lambda do |arguments|
      tool_seen << C.current
      arguments
    end))
    options = A::AgentOptions.new(tool_model)
    options.tools = registry
    options.allowed_tools = ['echo']
    options.policy = lambda do |_action|
      policy_seen << C.current
      M.decision(allowed: true)
    end
    options.middleware = [hook(:before_run) { |_state| middleware_seen << C.current }]
    result = A.run_agent(options, M.session(id: 'parent-session'), 'go')
    check(C.current.nil?, 'ruby correlation cleared after run')
    parent_correlation = parent_model_seen.first
    check(parent_correlation.run_id == result.run_id, 'ruby correlation run id')
    check(parent_correlation.root_run_id == result.run_id, 'ruby correlation root run id')
    check(parent_correlation.parent_run_id == '', 'ruby correlation root parent')
    check(parent_correlation.session_id == 'parent-session', 'ruby correlation session id')
    check(parent_model_seen.length == 2 && parent_model_seen.all? { |item| item.equal?(parent_correlation) },
          'ruby model correlation')
    check(!policy_seen.empty? && policy_seen.all? { |item| item.equal?(parent_correlation) },
          'ruby policy correlation')
    check(middleware_seen == [parent_correlation], 'ruby middleware correlation')
    check(tool_seen == [parent_correlation], 'ruby tool correlation')
    check(parent_correlation.frozen?, 'ruby correlation frozen')

    child_seen = []
    child_model = model do |_request|
      child_seen << C.current
      M.response(message: M.message_assistant('child-done'))
    end
    child_options = A::AgentOptions.new(child_model)
    child_options.policy = ->(_action) { M.decision(allowed: true) }
    before_child = []
    after_child = []
    child_results = []
    nested_model = model do |_request|
      before_child << C.current
      child_results << A.run_agent(child_options, M.session(id: 'child-session'), 'child')
      after_child << C.current
      M.response(message: M.message_assistant('nested-done'))
    end
    nested_options = A::AgentOptions.new(nested_model)
    nested_options.policy = ->(_action) { M.decision(allowed: true) }
    nested_result = A.run_agent(nested_options, M.session(id: 'outer-session'), 'go')
    check(C.current.nil?, 'ruby correlation cleared after nested run')
    before = before_child.first
    check(before.run_id == nested_result.run_id, 'ruby nested parent run id')
    check(after_child == [before], 'ruby nested restores parent correlation')
    child_correlation = child_seen.first
    check(child_correlation.run_id == child_results.first.run_id, 'ruby child run id')
    check(child_correlation.run_id != before.run_id, 'ruby child distinct run id')
    check(child_correlation.root_run_id == before.run_id, 'ruby child root run id')
    check(child_correlation.parent_run_id == before.run_id, 'ruby child parent run id')
    check(child_correlation.session_id == 'child-session', 'ruby child session id')
  end

  def parallel_tools_test
    model_seen = []
    tool_seen = []
    mutex = Mutex.new
    step = 0
    parallel_model = model do |_request|
      model_seen << C.current
      step += 1
      if step == 1
        M.response(message: M.message_assistant('', [
          M.tool_call(id: 'c1', name: 'a', arguments: {}),
          M.tool_call(id: 'c2', name: 'b', arguments: {})
        ]))
      else
        M.response(message: M.message_assistant('done'))
      end
    end
    registry = A::ToolRegistry.new
    %w[a b].each do |name|
      registry.register(A::FuncTool.new(name, name, lambda do |arguments|
        mutex.synchronize { tool_seen << C.current }
        arguments
      end))
    end
    options = A::AgentOptions.new(parallel_model)
    options.tools = registry
    options.allowed_tools = %w[a b]
    options.max_parallel_tools = 2
    A.run_agent(options, M.session(id: 'parallel-session'), 'go')
    check(model_seen.first.session_id == 'parallel-session', 'ruby parallel model correlation')
    check(tool_seen.length == 2 && tool_seen.all? { |item| item&.run_id == model_seen.first.run_id },
          'ruby parallel tool correlation')
  end

  def error_restore_test
    failing = model { |_request| raise 'boom' }
    options = A::AgentOptions.new(failing)
    error = nil
    begin
      A.run_agent(options, M.session(id: 'error'), 'go')
    rescue StandardError => caught
      error = caught
    end
    check(!error.nil? && error.message == 'boom', 'ruby failing model raised')
    check(C.current.nil?, 'ruby correlation cleared after error')
  end

  def concurrent_test
    started = Queue.new
    release = Queue.new
    observed = {}
    observed_mutex = Mutex.new
    threads = [['session-a', 0], ['session-b', 1]].map do |session_id, index|
      Thread.new do
        concurrent_model = model do |_request|
          observed_mutex.synchronize { observed[index] = C.current }
          started << index
          release.pop
          M.response(message: M.message_assistant('done'))
        end
        options = A::AgentOptions.new(concurrent_model)
        options.policy = ->(_action) { M.decision(allowed: true) }
        result = A.run_agent(options, M.session(id: session_id), 'go')
        check(C.current.nil?, 'ruby concurrent correlation cleared')
        result
      end
    end
    2.times { started.pop }
    2.times { release << true }
    results = threads.map(&:value)
    check(results[0].run_id != results[1].run_id, 'ruby concurrent distinct results')
    check(observed[0].run_id == results[0].run_id, 'ruby concurrent first correlation')
    check(observed[1].run_id == results[1].run_id, 'ruby concurrent second correlation')
    check(observed[0].session_id == 'session-a', 'ruby concurrent first session')
    check(observed[1].session_id == 'session-b', 'ruby concurrent second session')
    check(C.current.nil?, 'ruby concurrent main correlation unchanged')
  end
end
