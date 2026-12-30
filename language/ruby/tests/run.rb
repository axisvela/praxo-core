#!/usr/bin/env ruby

require 'tmpdir'
require 'fileutils'
require 'socket'
require 'timeout'
require_relative '../lib/praxo'

J = Praxo::Json
M = Praxo::Models

def check(condition, message)
  raise message unless condition
end

def with_http_stub(handler)
  server = TCPServer.new('127.0.0.1', 0)
  port = server.addr[1]
  running = true
  thread = Thread.new do
    while running
      begin
        client = server.accept
      rescue IOError, Errno::EBADF
        break
      end
      begin
        request_line = client.gets
        next if request_line.nil?

        headers = {}
        while (line = client.gets) && line != "\r\n"
          key, value = line.split(':', 2)
          headers[key.downcase] = value.strip if value
        end
        length = headers['content-length'].to_i
        body = length.positive? ? client.read(length) : ''
        handler.call(client, request_line, headers, body)
      rescue StandardError
        nil
      ensure
        client.close unless client.nil? || client.closed?
      end
    end
  end
  yield port
ensure
  running = false
  server&.close
  thread&.join(2)
end

call = Praxo::Toolcall.parse_toolcall('{"name":"echo","input":{"text":"hi"}}')
check(!call.nil? && call.name == 'echo' && call.input['text'] == 'hi', 'toolcall')
check(Praxo::Toolcall.strip_markup(
  'hello<tool_call name="echo">{"text":"hi"}</tool_call>world'
) == 'helloworld', 'toolcall strip')

schema = J.parse('{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}')
errors = Praxo::JsonSchema.validate(schema, {})
check(errors.length == 1 && errors[0].path == '$.name', 'jsonschema')
check(Praxo::JsonSchema.validate(schema, { 'name' => 'ok' }).empty?, 'jsonschema valid')
unicode_schema = J.parse('{"type":"string","minLength":2,"maxLength":2}')
check(Praxo::JsonSchema.validate(unicode_schema, '你好').empty?, 'schema unicode two')
check(Praxo::JsonSchema.validate(unicode_schema, '你').length == 1, 'schema unicode one')
integer_schema = J.parse('{"type":"integer"}')
check(Praxo::JsonSchema.validate(integer_schema, 2).empty?, 'schema integer')
check(Praxo::JsonSchema.validate(integer_schema, 2.5).length == 1, 'schema integer fraction')
untyped_enum = J.parse('{"enum":["a",null,{"x":1},[1]]}')
check(Praxo::JsonSchema.validate(untyped_enum, 'a').empty?, 'schema untyped enum string')
check(Praxo::JsonSchema.validate(untyped_enum, nil).empty?, 'schema untyped enum null')
check(Praxo::JsonSchema.validate(untyped_enum, { 'x' => 1.0 }).empty?, 'schema untyped enum object')
check(Praxo::JsonSchema.validate(untyped_enum, [1.0]).empty?, 'schema untyped enum array')
check(Praxo::JsonSchema.validate(untyped_enum, 'b').length == 1, 'schema untyped enum reject')
check(Praxo::JsonSchema.validate(J.parse('{"enum":[]}'), 'b').empty?, 'schema empty enum')
check(Praxo::JsonSchema.validate(J.parse('{"type":"number","enum":[1]}'), 1.0).empty?, 'schema numeric enum')
check(Praxo::JsonSchema.validate(J.parse('{"type":"number","enum":[1]}'), true).length == 1, 'schema bool enum reject')
check(Praxo::JsonSchema.validate(J.parse('{"type":"object","enum":[{"x":1}]}'), { 'x' => 1.0 }).empty?, 'schema object enum')
require_relative 'portable_pattern_test'
PortablePatternTest.run

manifest = Praxo::Plugin.parse_manifest(
  '{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0",' \
  '"kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},' \
  '"protocol":"jsonrpc-2","capabilities":[],"permissions":{},"limits":{},' \
  '"health":{},"isolation":"process"}'
)
check(manifest.id == 'com.example.echo', 'plugin')

store = Praxo::Runtime::MemoryStore.new
store.put('s1', M.memory_record(id: 'm1', content: 'Alpha', created_at: '2026-01-01T00:00:00Z'))
store.put('s1', M.memory_record(id: 'm2', content: 'ALPHABET', created_at: '2026-01-02T00:00:00Z'))
check(store.search('s1', 'alpha', 10).map(&:id) == %w[m2 m1], 'memory')

allowlist = Praxo::Runtime::CheckpointAllowlist.new
allowlist.register('spec.payload')
data = allowlist.marshal('spec.payload', { 'value' => 'x' })
check(allowlist.unmarshal(data) == { 'value' => 'x' }, 'checkpoint')

Dir.mktmpdir('praxo-ruby-tests-') do |root|
  grant = File.join(root, 'root')
  FileUtils.mkdir_p(grant)
  checker = Praxo::Runtime::PathChecker.new([
    M::PathGrant.new(root: grant, access: 'readwrite')
  ])
  check(checker.check(File.join(grant, 'a.txt'), 'read').allowed, 'policy allow')
  check(!checker.check(File.join(root, 'root-evil', 'x.txt'), 'read').allowed, 'policy sibling')
end

messages = [M.message_text(M::SYSTEM, 'sys')] +
           (0...10).map { |index| M.message_text(M::USER, "message #{index}") }
check(Praxo::Runtime.estimate_tokens(messages) == 64, 'context estimate')
output, ok = Praxo::Runtime::ContextBudget.new(max_tokens: 30, keep_recent: 2).compact(messages)
check(ok, 'context compact')
check(Praxo::Runtime.estimate_tokens(output) == 25, 'context compact tokens')
check(output[1].content == '[context compacted: 8 older messages omitted]', 'context marker')

check(Praxo::Middleware.redact('email a@b.com') == 'email [REDACTED:email]', 'pii')
pii_history = {
  'messages' => [{
    'content' => 'email a@b.com',
    'toolCalls' => [{
      'arguments' => { 'email' => 'a@b.com', 'nested' => { 'ssn' => '123-45-6789' } }
    }]
  }]
}
redacted_history = Praxo::Middleware.redact_value(pii_history)
arguments = redacted_history.dig('messages', 0, 'toolCalls', 0, 'arguments')
check(arguments['email'] == '[REDACTED:email]', 'pii tool-call email')
check(arguments.dig('nested', 'ssn') == '[REDACTED:ssn]', 'pii nested tool-call ssn')
check(pii_history.dig('messages', 0, 'toolCalls', 0, 'arguments', 'email') == 'a@b.com',
      'pii input unchanged')
raw_sink = Class.new do
  attr_reader :event
  def emit(event)
    @event = event
  end
end.new
pii_sink = Praxo::Runtime::PiiRedactedSink.new(raw_sink, Praxo::Middleware::PiiRedactor.new)
pii_event = M.event(
  type: 'tool',
  session_id: 's1',
  run_id: 'r1',
  data: {
    'email' => 'a@b.com',
    'nested' => { 'note' => 'ssn 123-45-6789' }
  }
)
pii_sink.emit(pii_event)
check(pii_event.data['email'] == 'a@b.com', 'pii sink original unchanged')
check(raw_sink.event.data['email'] == '[REDACTED:email]', 'pii sink email redacted')
check(raw_sink.event.data.dig('nested', 'note') == 'ssn [REDACTED:ssn]',
      'pii sink nested redacted')
check(raw_sink.event.type == 'tool' && raw_sink.event.session_id == 's1' &&
      raw_sink.event.run_id == 'r1', 'pii sink metadata preserved')
deep_pii = { 'email' => 'a@b.com' }
34.times { deep_pii = { 'nested' => deep_pii } }
[deep_pii, { 'items' => Array.new(4096, 'x') },
 { 'value' => 'x' * ((1 << 20) + 1) }].each do |bounded_data|
  bounded_called = false
  bounded_raw = Class.new do
    define_method(:emit) { |_event| bounded_called = true }
  end.new
  bounded_sink = Praxo::Runtime::PiiRedactedSink.new(
    bounded_raw, Praxo::Middleware::PiiRedactor.new
  )
  bounded_error = nil
  begin
    bounded_sink.emit(M.event(type: 'tool', session_id: 's1', run_id: 'r1',
                              data: bounded_data))
  rescue Praxo::Error => error
    bounded_error = error
  end
  check(bounded_error&.code == 'POLICY_ERROR', 'pii sink bounded error')
  check(!bounded_called, 'pii sink skipped after rejection')
end
structured_schema = J.parse(
  '{"type":"object","properties":{"value":{"type":"integer"}},"required":["value"]}'
)
text, code = Praxo::Middleware.structured_apply(structured_schema, '{"value":1}', 0)
check(text == '{"value":1}' && code.nil?, 'structured')

limit = Praxo::Middleware::CallLimit.new(model_limit: 1, tool_limit: 0)
limit.before_model
caught = false
begin
  limit.before_model
rescue StandardError
  caught = true
end
check(caught, 'call limit')

selection = Praxo::Middleware::ToolSelection.new(['echo'])
tools = [M.tool_spec(name: 'echo'), M.tool_spec(name: 'other')]
check(selection.filter(tools).map(&:name) == ['echo'], 'tool selection')
caught = false
begin
  selection.reject('other')
rescue StandardError
  caught = true
end
check(caught, 'tool selection reject')

fallback = ->(_request) { M.response(message: M.message_assistant('fallback')) }
handler = Praxo::Middleware.fallback_model(fallback).call(->(_request) {
  Praxo.error('PRIMARY_FAILED', 'primary')
})
check(handler.call(M.request).message.content == 'fallback', 'fallback')

class TestSink
  attr_reader :types

  def initialize
    @types = []
  end

  def emit(event)
    @types << event.type
  end
end

class FailingSink
  attr_reader :types

  def initialize
    @types = []
  end

  def emit(event)
    @types << event.type
    raise 'sink unavailable' if event.type == 'run.started'
  end
end

class TestModel
  def initialize(steps)
    @steps = steps
    @next = 0
  end

  def generate(_request)
    step = @steps[@next]
    @next += 1
    calls = (step['toolCalls'] || []).map do |item|
      M.tool_call(id: item['id'], name: item['name'], arguments: item['arguments'])
    end
    M.response(message: M.message_assistant(step['content'].to_s, calls))
  end
end

invocations = 0
registry = Praxo::Agent::ToolRegistry.new
registry.register(Praxo::Agent::FuncTool.new('echo', 'Echo', ->(arguments) {
  invocations += 1
  arguments
}))
sink = TestSink.new
options = Praxo::Agent::AgentOptions.new(TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                        'arguments' => { 'text' => 'hi' } }] },
  { 'content' => 'done' }
]))
options.tools = registry
options.events = sink
result = Praxo::Agent.run_agent(options, M.session(id: 's1'), 'go')
check(result.output == 'done' && result.steps == 2 && invocations == 1, 'agent loop')
check(sink.types == %w[run.started tool.call run.completed], 'agent events')

capacity_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
capacity_options.system_prompt = 'x' * 1000
capacity_options.context = Praxo::Runtime::ContextBudget.new(max_tokens: 10, keep_recent: 0)
caught = false
begin
  Praxo::Agent.run_agent(capacity_options, M.session(id: 's1'), 'go')
rescue StandardError
  caught = true
end
check(caught, 'capacity fail closed')

policy_guard_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
policy_guard_options.require_policy = true
caught = nil
begin
  Praxo::Agent.run_agent(policy_guard_options, M.session(id: 's1'), 'go')
rescue StandardError => e
  caught = e
end
check(caught && Praxo.error_code(caught) == 'AGENT_INVALID_OPTIONS',
      'require policy guard code')
check(caught.message == 'agent: require policy: policy is required',
      'require policy guard message')

policy_configured_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
policy_configured_options.require_policy = true
policy_configured_options.policy = lambda { |_action| M.decision(allowed: true) }
configured_result = Praxo::Agent.run_agent(
  policy_configured_options, M.session(id: 's1'), 'go'
)
check(configured_result.output == 'done', 'require policy configured')

scope_guard_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
scope_guard_options.require_tool_scope = true
caught = nil
begin
  Praxo::Agent.run_agent(scope_guard_options, M.session(id: 's1'), 'go')
rescue StandardError => e
  caught = e
end
check(caught && Praxo.error_code(caught) == 'AGENT_INVALID_OPTIONS',
      'require tool scope guard code')
check(caught.message == 'agent: require tool scope: allowed_tools must not be empty',
      'require tool scope guard message')

scope_configured_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
scope_configured_options.require_tool_scope = true
scope_configured_options.allowed_tools = ['echo']
check(Praxo::Agent.run_agent(scope_configured_options, M.session(id: 's1'), 'go').output == 'done',
      'require tool scope configured')

default_guard_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
check(Praxo::Agent.run_agent(default_guard_options, M.session(id: 's1'), 'go').output == 'done',
      'agent guards default off')


class TestMiddleware
  attr_accessor :before_run_hook, :after_run_hook, :before_tool_hook

  def before_run(state)
    @before_run_hook&.call(state)
  end

  def after_run(result, error)
    @after_run_hook&.call(result, error)
  end

  def before_tool(call)
    @before_tool_hook ? @before_tool_hook.call(call) : call
  end
end

def tool_model
  TestModel.new([
    { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                          'arguments' => { 'text' => 'hi' } }] },
    { 'content' => 'done' }
  ])
end

arguments_invoked = []
arguments_registry = Praxo::Agent::ToolRegistry.new
arguments_registry.register(Praxo::Agent::FuncTool.new('echo', 'Echo', lambda { |arguments|
  arguments_invoked << arguments
  arguments
}))
arguments_policy = []
arguments_middleware = TestMiddleware.new
arguments_middleware.before_tool_hook = lambda { |call|
  call.arguments = { 'text' => 'mutated' }
  call
}
arguments_options = Praxo::Agent::AgentOptions.new(tool_model)
arguments_options.tools = arguments_registry
arguments_options.policy = lambda { |action|
  arguments_policy << action
  M.decision(allowed: true)
}
arguments_options.middleware << arguments_middleware
arguments_result = Praxo::Agent.run_agent(arguments_options, M.session(id: 's1'), 'go')
check(arguments_result.output == 'done' && arguments_invoked.first['text'] == 'mutated',
      'ruby final arguments effect')
check(arguments_policy.count { |action| action.kind == 'tool.invoke' } == 2,
      'ruby final arguments reauthorized')

inplace_invoked = []
inplace_registry = Praxo::Agent::ToolRegistry.new
inplace_registry.register(Praxo::Agent::FuncTool.new('echo', 'Echo', lambda { |arguments|
  inplace_invoked << arguments
  arguments
}))
inplace_policy = []
inplace_middleware = TestMiddleware.new
inplace_middleware.before_tool_hook = lambda { |call|
  call.arguments['text'] = 'mutated'
  call
}
inplace_options = Praxo::Agent::AgentOptions.new(tool_model)
inplace_options.tools = inplace_registry
inplace_options.policy = lambda { |action|
  inplace_policy << action
  M.decision(allowed: true)
}
inplace_options.middleware << inplace_middleware
Praxo::Agent.run_agent(inplace_options, M.session(id: 's1'), 'go')
check(inplace_invoked.first['text'] == 'mutated', 'ruby in-place final arguments effect')
check(inplace_policy.count { |action| action.kind == 'tool.invoke' } == 2,
      'ruby in-place final arguments reauthorized')

rename_invoked = []
rename_registry = Praxo::Agent::ToolRegistry.new
rename_registry.register(Praxo::Agent::FuncTool.new('echo', 'Echo', lambda { |arguments|
  arguments
}))
rename_registry.register(Praxo::Agent::FuncTool.new('other', 'Other', lambda { |arguments|
  rename_invoked << arguments
  arguments
}))
rename_middleware = TestMiddleware.new
rename_middleware.before_tool_hook = lambda { |call|
  call.name = 'other'
  call
}
rename_options = Praxo::Agent::AgentOptions.new(tool_model)
rename_options.tools = rename_registry
rename_options.middleware << rename_middleware
Praxo::Agent.run_agent(rename_options, M.session(id: 's1'), 'go')
check(rename_invoked.length == 1, 'ruby final name uses final tool')

denied_options = Praxo::Agent::AgentOptions.new(tool_model)
denied_options.tools = rename_registry
denied_options.allowed_tools = ['echo']
denied_options.middleware << rename_middleware
caught = false
begin
  Praxo::Agent.run_agent(denied_options, M.session(id: 's1'), 'go')
rescue StandardError
  caught = true
end
check(caught, 'ruby final name allowlist')

approval_invoked = []
approval_registry = Praxo::Agent::ToolRegistry.new
approval_registry.register(Praxo::Agent::FuncTool.new('echo', 'Echo', lambda { |arguments|
  arguments
}))
approval_registry.register(Praxo::Agent::FuncTool.new('other', 'Other', lambda { |arguments|
  approval_invoked << arguments
  arguments
}))
approval_options = Praxo::Agent::AgentOptions.new(tool_model)
approval_options.tools = approval_registry
approval_options.allowed_tools = ['echo']
approval_options.interrupt_on = ['echo']
approval_options.on_interrupt_decision = lambda { |interrupt|
  interrupt.call.name = 'other'
  M.interrupt_decision(action: 'approve')
}
caught = false
begin
  Praxo::Agent.run_agent(approval_options, M.session(id: 's1'), 'go')
rescue StandardError
  caught = true
end
check(caught && approval_invoked.empty?, 'ruby approval rename allowlist')

unchanged_policy = []
unchanged_options = Praxo::Agent::AgentOptions.new(tool_model)
unchanged_options.tools = arguments_registry
unchanged_options.policy = lambda { |action|
  unchanged_policy << action
  M.decision(allowed: true)
}
unchanged_options.middleware << TestMiddleware.new
Praxo::Agent.run_agent(unchanged_options, M.session(id: 's1'), 'go')
check(unchanged_policy.count { |action| action.kind == 'tool.invoke' } == 1,
      'ruby unchanged single authorization')

initial_calls = 0
initial_options = Praxo::Agent::AgentOptions.new(tool_model)
initial_options.tools = arguments_registry
initial_options.policy = lambda { |action|
  action.kind == 'tool.invoke' ? M.decision(allowed: false) : M.decision(allowed: true)
}
initial_middleware = TestMiddleware.new
initial_middleware.before_tool_hook = lambda { |call|
  initial_calls += 1
  call
}
initial_options.middleware << initial_middleware
caught = false
begin
  Praxo::Agent.run_agent(initial_options, M.session(id: 's1'), 'go')
rescue StandardError
  caught = true
end
check(caught && initial_calls.zero?, 'ruby initial denial prevents middleware')

startup_calls = []
startup_first = TestMiddleware.new
startup_first.before_run_hook = ->(_state) { startup_calls << 'first.before' }
startup_first.after_run_hook = ->(_result, _error) { startup_calls << 'first.after' }
startup_second = TestMiddleware.new
startup_second.before_run_hook = ->(_state) { raise 'startup failed' }
startup_second.after_run_hook = ->(_result, _error) { startup_calls << 'second.after' }
startup_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
startup_options.middleware = [startup_first, startup_second]
startup_sink = TestSink.new
startup_options.events = startup_sink
caught = false
begin
  Praxo::Agent.run_agent(startup_options, M.session(id: 's1'), 'go')
rescue StandardError
  caught = true
end
check(caught && startup_calls == %w[first.before first.after second.after],
      'ruby startup cleanup')
check(startup_sink.types.empty?, 'ruby startup emits no events')

startup_event_calls = []
startup_event = TestMiddleware.new
startup_event.before_run_hook = ->(_state) { startup_event_calls << 'acquire' }
startup_event.after_run_hook = lambda { |_result, error|
  startup_event_calls << "release:#{error&.message}"
}
startup_event_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
startup_event_options.middleware = [startup_event]
startup_event_sink = FailingSink.new
startup_event_options.events = startup_event_sink
caught = false
begin
  Praxo::Agent.run_agent(startup_event_options, M.session(id: 's1'), 'go')
rescue StandardError => e
  caught = e.message.include?('sink unavailable')
end
check(caught && startup_event_calls == ['acquire', 'release:sink unavailable'],
      'ruby startup event cleanup')
check(startup_event_sink.types == %w[run.started run.failed],
      'ruby startup event failure events')

continue_calls = []
continue_first = TestMiddleware.new
continue_first.after_run_hook = lambda { |_result, _error|
  continue_calls << 'first.after'
  raise 'cleanup failed'
}
continue_second = TestMiddleware.new
continue_second.after_run_hook = ->(_result, _error) { continue_calls << 'second.after' }
continue_options = Praxo::Agent::AgentOptions.new(Praxo::Agent::FuncTool.new('unused', 'unused', nil))
continue_options.middleware = [continue_first, continue_second]
continue_options.model = Object.new
continue_options.model.define_singleton_method(:generate) do |_request|
  raise 'run failed'
end
caught = false
begin
  Praxo::Agent.run_agent(continue_options, M.session(id: 's1'), 'go')
rescue StandardError => e
  caught = e.message.include?('run failed')
end
check(caught && continue_calls == %w[first.after second.after],
      'ruby after-run continues')

cleanup_calls = []
cleanup_first = TestMiddleware.new
cleanup_first.after_run_hook = lambda { |_result, _error|
  cleanup_calls << 'first.after'
  raise 'cleanup failed'
}
cleanup_second = TestMiddleware.new
cleanup_second.after_run_hook = ->(_result, _error) { cleanup_calls << 'second.after' }
cleanup_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
cleanup_options.middleware = [cleanup_first, cleanup_second]
cleanup_sink = TestSink.new
cleanup_options.events = cleanup_sink
caught = false
begin
  Praxo::Agent.run_agent(cleanup_options, M.session(id: 's1'), 'go')
rescue StandardError => e
  caught = e.message.include?('cleanup failed')
end
check(caught && cleanup_calls == %w[first.after second.after],
      'ruby cleanup fail closed')
check(cleanup_sink.types == %w[run.started run.failed], 'ruby cleanup emits failed')

sse_complete = Praxo::SSE.parse(
  "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n" \
  "data: [DONE]\n\n"
)
check(sse_complete == 'hi', 'sse complete')
caught = false
begin
  Praxo::SSE.parse("data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n")
rescue Praxo::Error => e
  caught = e.code == 'MODEL_STREAM'
end
check(caught, 'sse truncated')
caught = false
begin
  Praxo::SSE.parse("data: {\"choices\"\n\n")
rescue Praxo::Error => e
  caught = e.code == 'MODEL_STREAM'
end
check(caught, 'sse half packet')

isolation = Praxo::Middleware::CallLimit.new(model_limit: 1, tool_limit: 0)
isolation.before_model('a')
caught = false
begin
  isolation.before_model('a')
rescue StandardError => e
  caught = e.code == 'AGENT_MODEL_CALL_LIMIT'
end
check(caught, 'call limit run a')
isolation.before_model('b')
check(true, 'call limit isolated run')

failed_limit = Praxo::Middleware::CallLimit.new(model_limit: 1, tool_limit: 0)
failed_limit.before_run(run_id: 'failed')
failed_limit.before_model('failed')
failed_limit.after_run(nil, RuntimeError.new('run failed'))
caught = false
begin
  failed_limit.before_model('failed')
rescue StandardError => e
  caught = e.code == 'AGENT_MODEL_CALL_LIMIT'
end
check(!caught, 'call limit releases failed run')

cancel_flag = { value: false }
cancel_model = Object.new
cancel_model.define_singleton_method(:generate) do |_request|
  cancel_flag[:value] = true
  M.response(message: M.message_assistant('done'))
end
cancel_after = []
cancel_middleware = TestMiddleware.new
cancel_middleware.after_run_hook = lambda { |_result, error|
  cancel_after << Praxo.error_code(error)
}
cancel_options = Praxo::Agent::AgentOptions.new(cancel_model)
cancel_options.cancellation = -> { cancel_flag[:value] }
cancel_options.middleware = [cancel_middleware]
cancel_sink = TestSink.new
cancel_options.events = cancel_sink
cancel_projections = []
cancel_options.on_stream = lambda { |part|
  if part.kind == 'values' && part.data.is_a?(Hash) && part.data['status']
    cancel_projections << part.data
  end
}
caught = false
begin
  Praxo::Agent.run_agent(cancel_options, M.session(id: 's1'), 'go')
rescue Praxo::Error => e
  caught = e.code == 'AGENT_CANCELLED'
end
check(caught && cancel_after == ['AGENT_CANCELLED'], 'ruby model cancellation cleanup')
check(cancel_sink.types == %w[run.started run.failed], 'ruby model cancellation events')
check(cancel_projections == [{ 'status' => 'cancelled', 'reason' => 'AGENT_CANCELLED' }],
      'ruby cancellation stream projection')

tool_cancel_flag = { value: false }
tool_cancel_tool = Praxo::Agent::FuncTool.new('wait', 'wait', lambda { |_args|
  tool_cancel_flag[:value] = true
  'ok'
})
tool_cancel_tools = Praxo::Agent::ToolRegistry.new
tool_cancel_tools.register(tool_cancel_tool)
tool_cancel_model = Object.new
tool_cancel_model.define_singleton_method(:generate) do |request|
  if request.messages.any? { |item| item.role == M::TOOL }
    M.response(message: M.message_assistant('done'))
  else
    M.response(message: M.message(
      role: M::ASSISTANT,
      content: '',
      tool_calls: [M.tool_call(id: 'c1', name: 'wait', arguments: {})]
    ))
  end
end
tool_cancel_after = []
tool_cancel_middleware = TestMiddleware.new
tool_cancel_middleware.after_run_hook = lambda { |_result, error|
  tool_cancel_after << Praxo.error_code(error)
}
tool_cancel_options = Praxo::Agent::AgentOptions.new(tool_cancel_model)
tool_cancel_options.tools = tool_cancel_tools
tool_cancel_options.cancellation = -> { tool_cancel_flag[:value] }
tool_cancel_options.middleware = [tool_cancel_middleware]
tool_cancel_sink = TestSink.new
tool_cancel_options.events = tool_cancel_sink
caught = false
begin
  Praxo::Agent.run_agent(tool_cancel_options, M.session(id: 's1'), 'go')
rescue Praxo::Error => e
  caught = e.code == 'AGENT_CANCELLED'
end
check(caught && tool_cancel_after == ['AGENT_CANCELLED'], 'ruby tool cancellation cleanup')
check(tool_cancel_sink.types == %w[run.started tool.call run.failed],
      'ruby tool cancellation events')

stream_parts = []
stream_after = []
stream_middleware = TestMiddleware.new
stream_middleware.after_run_hook = lambda { |_result, _error|
  stream_after << true
}
stream_options = Praxo::Agent::AgentOptions.new(TestModel.new([{ 'content' => 'done' }]))
stream_options.on_stream = lambda { |part|
  stream_parts << part.kind
  raise 'stream failed' if part.kind == 'messages'
}
stream_options.middleware = [stream_middleware]
stream_sink = TestSink.new
stream_options.events = stream_sink
caught = false
begin
  Praxo::Agent.run_agent(stream_options, M.session(id: 's1'), 'go')
rescue StandardError => e
  caught = e.message.include?('stream failed')
end
check(caught && stream_parts == %w[values messages], 'ruby stream failure aborts run')
check(stream_sink.types == %w[run.started run.failed], 'ruby stream failure events')
check(stream_after.length == 1, 'ruby stream failure cleanup')

started = Queue.new
release = Queue.new
parallel_a = Praxo::Agent::FuncTool.new('a', 'a', lambda { |_args|
  started << 'a'
  release.pop
  'a'
})
parallel_b = Praxo::Agent::FuncTool.new('b', 'b', lambda { |_args|
  started << 'b'
  release.pop
  'b'
})
parallel_registry = Praxo::Agent::ToolRegistry.new
parallel_registry.register(parallel_a)
parallel_registry.register(parallel_b)
parallel_requests = []
parallel_model = Object.new
parallel_model.define_singleton_method(:generate) do |request|
  parallel_requests << request
  if request.messages.any? { |item| item.role == M::TOOL }
    M.response(message: M.message_assistant('done'))
  else
    M.response(message: M.message(
      role: M::ASSISTANT,
      content: '',
      tool_calls: [
        M.tool_call(id: 'c1', name: 'a', arguments: {}),
        M.tool_call(id: 'c2', name: 'b', arguments: {})
      ]
    ))
  end
end
parallel_options = Praxo::Agent::AgentOptions.new(parallel_model)
parallel_options.tools = parallel_registry
parallel_options.max_parallel_tools = 2
parallel_run = Thread.new do
  Praxo::Agent.run_agent(parallel_options, M.session(id: 's1'), 'go')
end
begin
  Timeout.timeout(3) do
    first = started.pop
    second = started.pop
    check([first, second].sort == %w[a b], 'parallel tools start together')
  end
rescue Timeout::Error
  parallel_run.kill
  raise 'parallel tools did not start together'
ensure
  release << true
  release << true
end
parallel_result = parallel_run.value
check(parallel_result.output == 'done', 'parallel tools result')
tool_messages = parallel_requests.last.messages.select { |item| item.role == M::TOOL }
check(tool_messages.map(&:tool_id) == %w[c1 c2], 'parallel tools preserve result order')

hitl_invocations = 0
hitl_registry = Praxo::Agent::ToolRegistry.new
hitl_registry.register(Praxo::Agent::FuncTool.new('echo', 'Echo', lambda { |arguments|
  hitl_invocations += 1
  arguments
}))
hitl_model = TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                       'arguments' => { 'value' => 'original' } }] },
  { 'content' => 'done' }
])
hitl_options = Praxo::Agent::AgentOptions.new(hitl_model)
hitl_options.tools = hitl_registry
hitl_options.interrupt_on = ['echo']
hitl_options.on_interrupt_decision = lambda { |_interrupt|
  M.interrupt_decision(action: Praxo::Agent::INTERRUPT_APPROVE)
}
hitl_result = Praxo::Agent.run_agent(hitl_options, M.session(id: 's1'), 'go')
check(hitl_result.output == 'done' && hitl_invocations == 1,
      'ruby hitl approve')

hitl_invocations = 0
hitl_actions = []
hitl_options = Praxo::Agent::AgentOptions.new(TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                       'arguments' => { 'value' => 'original' } }] },
  { 'content' => 'done' }
]))
hitl_options.tools = hitl_registry
hitl_options.interrupt_on = ['echo']
hitl_options.policy = lambda { |action|
  hitl_actions << action if action.kind == 'tool.invoke'
  M::Decision.new(allowed: true, reason: '')
}
hitl_options.on_interrupt_decision = lambda { |_interrupt|
  M.interrupt_decision(action: Praxo::Agent::INTERRUPT_EDIT,
                       arguments: { 'value' => 'edited' })
}
Praxo::Agent.run_agent(hitl_options, M.session(id: 's1'), 'go')
check(hitl_invocations == 1 && hitl_actions.length == 2,
      'ruby hitl edit reauthorizes')

hitl_invocations = 0
hitl_options = Praxo::Agent::AgentOptions.new(TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                       'arguments' => { 'value' => 'original' } }] }
]))
hitl_options.tools = hitl_registry
hitl_options.interrupt_on = ['echo']
hitl_options.on_interrupt_decision = lambda { |_interrupt|
  M.interrupt_decision(action: Praxo::Agent::INTERRUPT_REJECT, reason: 'no')
}
hitl_error = nil
begin
  Praxo::Agent.run_agent(hitl_options, M.session(id: 's1'), 'go')
rescue Praxo::Error => caught
  hitl_error = caught
end
check(hitl_error&.code == 'AGENT_APPROVAL_DENIED' && hitl_invocations.zero?,
      'ruby hitl reject')

hitl_options = Praxo::Agent::AgentOptions.new(TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                       'arguments' => { 'value' => 'original' } }] }
]))
hitl_options.tools = hitl_registry
hitl_options.interrupt_on = ['echo']
hitl_error = nil
begin
  Praxo::Agent.run_agent(hitl_options, M.session(id: 's1'), 'go')
rescue Praxo::Error => caught
  hitl_error = caught
end
check(hitl_error&.code == 'AGENT_INTERRUPT_UNHANDLED', 'ruby hitl unhandled')

hitl_sink = TestSink.new
hitl_options = Praxo::Agent::AgentOptions.new(TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                       'arguments' => { 'value' => 'original' } }] },
  { 'content' => 'done' }
]))
hitl_options.tools = hitl_registry
hitl_options.events = hitl_sink
hitl_options.interrupt_on = ['echo']
hitl_options.on_interrupt_decision = lambda { |_interrupt|
  M.interrupt_decision(action: Praxo::Agent::INTERRUPT_APPROVE)
}
Praxo::Agent.run_agent(hitl_options, M.session(id: 's1'), 'go')
check(hitl_sink.types.count('tool.interrupt') == 1, 'ruby hitl event')

hitl_invocations = 0
hitl_mutation_options = Praxo::Agent::AgentOptions.new(TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                       'arguments' => { 'value' => 'original' } }] },
  { 'content' => 'done' }
]))
hitl_mutation_options.tools = hitl_registry
hitl_mutation_options.interrupt_on = ['echo']
hitl_mutation_options.policy = lambda { |_action|
  M::Decision.new(allowed: true, reason: '')
}
hitl_mutation_options.on_interrupt_decision = lambda { |interrupt|
  interrupt.call.arguments['value'] = 'blocked'
  M.interrupt_decision(action: Praxo::Agent::INTERRUPT_APPROVE)
}
hitl_mutation_error = nil
begin
  Praxo::Agent.run_agent(hitl_mutation_options, M.session(id: 's1'), 'go')
rescue Praxo::Error => caught
  hitl_mutation_error = caught
end
check(hitl_mutation_error&.code == 'AGENT_APPROVAL_DENIED' &&
      hitl_mutation_error.message.include?('changed after approval') &&
      hitl_invocations.zero?, 'ruby hitl approval cannot mutate call')

hitl_boolean_options = Praxo::Agent::AgentOptions.new(TestModel.new([
  { 'content' => '', 'toolCalls' => [{ 'id' => 'c1', 'name' => 'echo',
                                       'arguments' => { 'value' => 'original' } }] },
  { 'content' => 'done' }
]))
hitl_boolean_options.tools = hitl_registry
hitl_boolean_options.interrupt_on = ['echo']
hitl_boolean_options.on_interrupt = lambda { |interrupt|
  interrupt.call.arguments['value'] = 'blocked'
  true
}
hitl_boolean_error = nil
begin
  Praxo::Agent.run_agent(hitl_boolean_options, M.session(id: 's1'), 'go')
rescue Praxo::Error => caught
  hitl_boolean_error = caught
end
check(hitl_boolean_error&.code == 'AGENT_APPROVAL_DENIED' &&
      hitl_invocations.zero?, 'ruby hitl boolean approval cannot mutate call')


budget = Praxo::Adapters::HttpBudget
budget_body = +''
budget.append_chunk(budget_body, 'abcd', 4)
check(budget_body == 'abcd', 'ruby exact response limit')
budget_rejected = false
begin
  budget.append_chunk(budget_body, 'e', 4)
rescue Praxo::Error => budget_error
  budget_rejected = budget_error.code == 'PROVIDER_HTTP'
end
check(budget_rejected, 'ruby oversized response rejected')
budget_code_rejected = false
begin
  budget.append_chunk(+'', 'abcde', 4, 'MCP_TRANSPORT', 'mcp: too large')
rescue Praxo::Error => budget_error
  budget_code_rejected = budget_error.code == 'MCP_TRANSPORT' &&
                         budget_error.message.include?('too large')
end
check(budget_code_rejected, 'ruby response budget preserves error code')

adapter_payload = nil
adapter = Praxo::Adapters::OpenAICompatible.new(
  base_url: 'http://example.test/v1',
  model: 'test-model',
  transport: lambda do |path, payload|
    check(path == '/chat/completions', 'adapter path')
    check(payload[:model] == 'test-model', 'adapter model')
    check(payload[:messages].last[:role] == 'user', 'adapter message role')
    check(payload[:tools].first[:function][:name] == 'echo', 'adapter tool')
    adapter_payload = payload
    {
      'choices' => [{
        'message' => {
          'content' => 'hello',
          'tool_calls' => [{
            'id' => 'c1',
            'function' => { 'name' => 'echo', 'arguments' => '{"text":"hi"}' }
          }]
        },
        'finish_reason' => 'tool_calls'
      }],
      'usage' => { 'prompt_tokens' => 3, 'completion_tokens' => 2 }
    }
  end
)
adapter_request = M.request(
  messages: [M.message_text(M::USER, 'hi')],
  tools: [M.tool_spec(name: 'echo', description: 'echo', parameters: { 'type' => 'object' })]
)
adapter_response = adapter.generate(adapter_request)
check(adapter_response.message.content == 'hello', 'adapter content')
check(adapter_response.message.tool_calls.first.name == 'echo', 'adapter tool name')
check(adapter_response.message.tool_calls.first.arguments['text'] == 'hi', 'adapter args')
check(adapter_response.usage.input_tokens == 3 && adapter_response.usage.output_tokens == 2, 'adapter usage')
check(adapter_response.finish_reason == 'tool_calls', 'adapter finish')

stream_payload = nil
stream_deltas = []
stream_adapter = Praxo::Adapters::OpenAICompatible.new(
  base_url: 'http://example.test/v1',
  model: 'test-model',
  stream_transport: lambda do |path, payload|
    check(path == '/chat/completions', 'adapter stream path')
    stream_payload = payload
    "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n" \
      "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n" \
      "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0," \
      "\"id\":\"call-1\",\"function\":{\"name\":\"ec\"," \
      "\"arguments\":\"{\\\"text\\\":\"}}]}}]}\n\n" \
      "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0," \
      "\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}]," \
      "\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}\n\n" \
      "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n" \
      "data: [DONE]\n\n"
  end
)
stream_response = stream_adapter.generate_stream(
  adapter_request,
  ->(delta) { stream_deltas << delta }
)
check(stream_payload[:stream] == true, 'adapter stream flag')
check(stream_deltas == %w[he llo], 'adapter stream deltas')
check(stream_response.message.content == 'hello', 'adapter stream content')
check(stream_response.message.tool_calls.first.id == 'call-1', 'adapter stream call id')
check(stream_response.message.tool_calls.first.name == 'echo', 'adapter stream call name')
check(stream_response.message.tool_calls.first.arguments['text'] == 'hi', 'adapter stream args')
check(stream_response.usage.input_tokens == 4 && stream_response.usage.output_tokens == 2, 'adapter stream usage')
check(stream_response.finish_reason == 'tool_calls', 'adapter stream finish')

agent_stream_adapter = Praxo::Adapters::OpenAICompatible.new(
  base_url: 'http://example.test/v1',
  model: 'test-model',
  stream_transport: lambda do |_path, payload|
    if payload[:stream]
      "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n" \
        "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n" \
        "data: [DONE]\n\n"
    else
      ''
    end
  end
)
agent_deltas = []
agent_stream_options = Praxo::Agent::AgentOptions.new(agent_stream_adapter)
agent_stream_options.on_delta = ->(delta) { agent_deltas << delta }
agent_stream_result = Praxo::Agent.run_agent(
  agent_stream_options, M.session(id: 's1'), 'go'
)
check(agent_stream_result.output == 'ok', 'adapter agent stream output')
check(agent_deltas == ['ok'], 'adapter agent stream deltas')

captured = nil
adapter_tool = Praxo::Adapters::OpenAICompatible.new(
  base_url: 'http://example.test/v1',
  model: 'test-model',
  transport: lambda do |_path, payload|
    captured = payload
    { 'choices' => [{ 'message' => { 'content' => 'ok' } }] }
  end
)
adapter_tool.generate(M.request(messages: [
  M.message_assistant('', [M.tool_call(id: 'c1', name: 'echo', arguments: { 'text' => 'hi' })]),
  M.message_tool('result', 'c1')
]))
check(captured[:messages][0][:tool_calls][0][:id] == 'c1', 'adapter assistant tool call')
check(captured[:messages][0][:tool_calls][0][:function][:arguments] == '{"text":"hi"}', 'adapter tool arguments')
check(captured[:messages][1][:tool_call_id] == 'c1', 'adapter tool id')

harmovela_fixed = Time.at(1_700_000_000, 123_456_789, :nsec).utc
harmovela_calls = []
harmovela = Praxo::Adapters::HarmovelaSink.new(
  base_url: 'http://example.test/aep/api/',
  clock: -> { harmovela_fixed },
  transport: lambda do |path, body, headers|
    harmovela_calls << [path, body, headers]
    [200, '']
  end
)
harmovela_event = M.event(
  type: 'tool.call', session_id: 's1', run_id: 'run-123', data: { 'name' => 'echo' }
)
check(harmovela.emit(harmovela_event).nil?, 'harmovela success')
harmovela_path, harmovela_body, harmovela_headers = harmovela_calls.first
check(harmovela_path == '/events', 'harmovela path')
check(harmovela_headers['content-type'] == 'application/json', 'harmovela content type')
harmovela_envelope = J.parse(harmovela_body)
check(harmovela_envelope['spec_version'] == '0.2', 'harmovela spec version')
check(harmovela_envelope['id'] == 'run-123-1700000000123456789', 'harmovela id')
check(harmovela_envelope['type'] == 'tool.call', 'harmovela type')
check(harmovela_envelope['source'] == 'praxo-core', 'harmovela source')
check(harmovela_envelope['created_at'] == '2023-11-14T22:13:20.123456789Z', 'harmovela created at')
check(
  harmovela_envelope['payload'] ==
    { 'name' => 'echo', 'session_id' => 's1', 'run_id' => 'run-123' },
  'harmovela payload'
)

harmovela_failed = Praxo::Adapters::HarmovelaSink.new(
  base_url: 'http://example.test/aep/api',
  clock: -> { harmovela_fixed },
  transport: ->(_path, _body, _headers) { [500, 'boom'] }
)
harmovela_error = nil
begin
  harmovela_failed.emit(harmovela_event)
rescue Praxo::Error => caught
  harmovela_error = caught
end
check(harmovela_error&.code == 'HARMOVELA_HTTP', 'harmovela non-2xx code')
check(
  harmovela_error&.message&.include?('500') && harmovela_error&.message&.include?('boom'),
  'harmovela non-2xx body'
)

anthropic_payload = nil
anthropic = Praxo::Adapters::Anthropic.new(
  model: 'claude-test',
  api_key: 'ak',
  transport: lambda do |path, payload|
    check(path == '/v1/messages', 'anthropic path')
    anthropic_payload = payload
    {
      'content' => [
        { 'type' => 'text', 'text' => 'hello' },
        { 'type' => 'tool_use', 'id' => 'tool-1', 'name' => 'echo', 'input' => { 'text' => 'hi' } }
      ],
      'stop_reason' => 'end_turn',
      'usage' => { 'input_tokens' => 3, 'output_tokens' => 4, 'cache_read_input_tokens' => 2 }
    }
  end
)
anthropic_response = anthropic.generate(M.request(
  messages: [M.message_text(M::SYSTEM, 'be brief'), M.message_text(M::USER, 'hi')],
  tools: [M.tool_spec(name: 'echo', description: 'Echo', parameters: { 'type' => 'object' })]
))
check(anthropic_response.message.content == 'hello', 'anthropic content')
check(anthropic_response.message.tool_calls.first.id == 'tool-1', 'anthropic call id')
check(anthropic_response.message.tool_calls.first.arguments['text'] == 'hi', 'anthropic args')
check(anthropic_response.usage.cached_tokens == 2, 'anthropic cached')
check(anthropic_payload[:system] == 'be brief', 'anthropic system')
check(anthropic_payload[:tools].first[:input_schema]['type'] == 'object', 'anthropic tools')

anthropic_events = [
  { 'type' => 'message_start', 'message' => { 'usage' => { 'input_tokens' => 4, 'cache_read_input_tokens' => 1 } } },
  { 'type' => 'content_block_start', 'index' => 0, 'content_block' => { 'type' => 'text', 'text' => '' } },
  { 'type' => 'content_block_delta', 'index' => 0, 'delta' => { 'type' => 'text_delta', 'text' => 'he' } },
  { 'type' => 'content_block_delta', 'index' => 0, 'delta' => { 'type' => 'text_delta', 'text' => 'llo' } },
  { 'type' => 'content_block_start', 'index' => 1, 'content_block' => { 'type' => 'tool_use', 'id' => 'call-1', 'name' => 'echo', 'input' => {} } },
  { 'type' => 'content_block_delta', 'index' => 1, 'delta' => { 'type' => 'input_json_delta', 'partial_json' => '{"text":' } },
  { 'type' => 'content_block_delta', 'index' => 1, 'delta' => { 'type' => 'input_json_delta', 'partial_json' => '"hi"}' } },
  { 'type' => 'message_delta', 'delta' => { 'stop_reason' => 'tool_use' }, 'usage' => { 'output_tokens' => 2 } },
  { 'type' => 'message_stop' }
]
anthropic_stream_text = anthropic_events.map do |event|
  "data: #{Praxo::Json.stringify(event)}"
end.join("\n\n")
anthropic_stream = Praxo::Adapters::Anthropic.new(
  model: 'claude-test',
  api_key: 'ak',
  stream_transport: lambda do |path, payload|
    check(path == '/v1/messages', 'anthropic stream path')
    check(payload[:stream] == true, 'anthropic stream flag')
    anthropic_stream_text
  end
)
anthropic_deltas = []
anthropic_stream_response = anthropic_stream.generate_stream(
  M.request(messages: [M.message_text(M::USER, 'hi')]),
  ->(delta) { anthropic_deltas << delta }
)
check(anthropic_deltas == %w[he llo], 'anthropic stream deltas')
check(anthropic_stream_response.message.content == 'hello', 'anthropic stream content')
check(anthropic_stream_response.message.tool_calls.first.id == 'call-1', 'anthropic stream call id')
check(anthropic_stream_response.message.tool_calls.first.arguments['text'] == 'hi', 'anthropic stream args')
check(anthropic_stream_response.usage.input_tokens == 4, 'anthropic stream input tokens')
check(anthropic_stream_response.usage.output_tokens == 2, 'anthropic stream output tokens')
check(anthropic_stream_response.usage.cached_tokens == 1, 'anthropic stream cached')
check(anthropic_stream_response.finish_reason == 'tool_use', 'anthropic stream finish')

gemini_payload = nil
gemini = Praxo::Adapters::Gemini.new(
  model: 'gemini-test',
  api_key: 'gk',
  transport: lambda do |path, payload|
    check(path.end_with?(':generateContent'), 'gemini path')
    gemini_payload = payload
    {
      'candidates' => [{
        'content' => { 'parts' => [
          { 'text' => 'hello' },
          { 'functionCall' => { 'name' => 'echo', 'args' => { 'text' => 'hi' } } }
        ] },
        'finishReason' => 'STOP'
      }],
      'usageMetadata' => { 'promptTokenCount' => 3, 'candidatesTokenCount' => 4 }
    }
  end
)
gemini_response = gemini.generate(M.request(
  messages: [M.message_text(M::SYSTEM, 'be brief'), M.message_text(M::USER, 'hi')],
  tools: [M.tool_spec(name: 'echo', description: 'Echo', parameters: { 'type' => 'object' })]
))
check(gemini_response.message.content == 'hello', 'gemini content')
check(gemini_response.message.tool_calls.first.name == 'echo', 'gemini call name')
check(gemini_response.usage.input_tokens == 3, 'gemini usage')
check(gemini_payload[:system_instruction][:parts].first[:text] == 'be brief', 'gemini system')
check(gemini_payload[:toolConfig][:functionCallingConfig][:mode] == 'AUTO', 'gemini tool mode')

gemini_stream_payload = nil
gemini_stream = Praxo::Adapters::Gemini.new(
  model: 'gemini-test',
  api_key: 'gk',
  stream_transport: lambda do |path, payload|
    check(path.include?(':streamGenerateContent'), 'gemini stream path')
    check(path.include?('alt=sse'), 'gemini stream alt')
    gemini_stream_payload = payload
    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}\n\n" \
      "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"}," \
      "{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]}," \
      "\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":4," \
      "\"candidatesTokenCount\":2,\"cachedContentTokenCount\":1}}"
  end
)
gemini_deltas = []
gemini_stream_response = gemini_stream.generate_stream(
  M.request(messages: [M.message_text(M::USER, 'hi')]),
  ->(delta) { gemini_deltas << delta }
)
check(gemini_deltas == %w[he llo], 'gemini stream deltas')
check(gemini_stream_response.message.content == 'hello', 'gemini stream content')
check(gemini_stream_response.message.tool_calls.first.name == 'echo', 'gemini stream call')
check(gemini_stream_response.usage.input_tokens == 4, 'gemini stream usage')
check(gemini_stream_response.usage.output_tokens == 2, 'gemini stream output')
check(gemini_stream_response.usage.cached_tokens == 1, 'gemini stream cached')
check(gemini_stream_response.finish_reason == 'STOP', 'gemini stream finish')
check(gemini_stream_payload[:contents], 'gemini stream payload')


client_to_server_r, client_to_server_w = IO.pipe
server_to_client_r, server_to_client_w = IO.pipe
mcp_thread = Thread.new do
  while (line = client_to_server_r.gets)
    message = JSON.parse(line)
    next if message['method'] == 'notifications/initialized' ||
            message['method'] == 'notifications/cancelled'

    response = case message['method']
               when 'initialize'
                 { 'protocolVersion' => '2024-11-05', 'serverInfo' => { 'name' => 'fake' } }
               when 'tools/list'
                 if message.dig('params', 'cursor')
                   { 'tools' => [{ 'name' => 'echo', 'inputSchema' => { 'type' => 'object' } }] }
                 else
                   {
                     'tools' => [{ 'name' => 'add', 'inputSchema' => { 'type' => 'object' } }],
                     'nextCursor' => 'next'
                   }
                 end
               when 'tools/call'
                 case message.dig('params', 'name')
                 when 'echo'
                   { 'structuredContent' => { 'ok' => true } }
                 when 'text'
                   { 'content' => [{ 'type' => 'text', 'text' => 'hello' }] }
                 when 'fail'
                   { 'isError' => true }
                 else
                   next
                 end
               end
    server_to_client_w.puts(JSON.generate(
      'jsonrpc' => '2.0', 'id' => message['id'], 'result' => response
    ))
    server_to_client_w.flush
  end
rescue IOError, EOFError
  nil
end

mcp = Praxo::Adapters::MCPClient.new(
  reader: server_to_client_r,
  writer: client_to_server_w,
  timeout: 0.5
)
mcp.start
check(mcp.protocol_version == '2024-11-05', 'mcp protocol version')
check(mcp.server_info['name'] == 'fake', 'mcp server info')
tools = mcp.list_tools
check(tools.map { |tool| tool['name'] } == %w[add echo], 'mcp paginated tools')
check(mcp.call_tool('echo', { 'text' => 'hi' }) == { 'ok' => true }, 'mcp structured tool')
check(mcp.call_tool('text') == 'hello', 'mcp text tool')
mcp_error = nil
begin
  mcp.call_tool('fail')
rescue Praxo::Error => caught
  mcp_error = caught
end
check(mcp_error&.code == 'MCP_TOOL_ERROR', 'mcp tool error')
timeout_error = nil
begin
  mcp.call_tool('hang', timeout: 0.05)
rescue Praxo::Error => caught
  timeout_error = caught
end
check(timeout_error&.code == 'MCP_TIMEOUT', 'mcp timeout')
mcp.close
check(mcp.instance_variable_get(:@closed), 'mcp closed')
mcp_thread.join(2)

http_server = TCPServer.new('127.0.0.1', 0)
http_port = http_server.addr[1]
http_running = true
http_requests = []
http_thread = Thread.new do
  while http_running
    begin
      client = http_server.accept
    rescue IOError
      break
    end
    request_line = client.gets
    if request_line.nil?
      client.close
      next
    end
    http_method = request_line.split.first
    headers = {}
    while (line = client.gets) && line != "\r\n"
      key, value = line.split(':', 2)
      headers[key.downcase] = value.strip if value
    end
    length = headers['content-length'].to_i
    body = length.positive? ? client.read(length) : ''
    if http_method == 'DELETE'
      http_requests << { method: 'DELETE', headers: headers }
      client.write "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"
      client.close
      next
    end
    message = JSON.parse(body)
    http_requests << { method: message['method'], headers: headers }
    id = message['id']
    case message['method']
    when 'initialize'
      payload = JSON.generate({
        jsonrpc: '2.0', id: id,
        result: {
          protocolVersion: '2025-03-26',
          capabilities: {},
          serverInfo: { name: 'fake-http', version: '1' }
        }
      })
      client.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
                   "Mcp-Session-Id: sess-1\r\nContent-Length: #{payload.bytesize}\r\n\r\n#{payload}"
    when 'notifications/initialized'
      client.write "HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\n\r\n"
    when 'tools/list'
      payload = JSON.generate({
        jsonrpc: '2.0', id: id,
        result: {
          tools: [{
            name: 'echo', description: 'Echo input',
            inputSchema: {
              type: 'object', properties: { text: { type: 'string' } }, required: ['text']
            }
          }]
        }
      })
      client.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
                   "Content-Length: #{payload.bytesize}\r\n\r\n#{payload}"
    when 'tools/call'
      payload = JSON.generate({
        jsonrpc: '2.0', id: id,
        result: { content: [{ type: 'text', text: 'sse-ok' }] }
      })
      sse = "event: message\ndata: #{payload}\n\n"
      client.write "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n" \
                   "Content-Length: #{sse.bytesize}\r\n\r\n#{sse}"
    else
      payload = JSON.generate({ jsonrpc: '2.0', id: id, result: {} })
      client.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
                   "Content-Length: #{payload.bytesize}\r\n\r\n#{payload}"
    end
    client.close
  end
end

transport = Praxo::Adapters::HttpMCPTransport.new("http://127.0.0.1:#{http_port}/mcp")
http_client = Praxo::Adapters::MCPClient.new(
  transport: transport, protocol_version: '2025-03-26'
)
http_client.start
check(http_client.protocol_version == '2025-03-26', 'http mcp protocol version')
check(http_client.list_tools.map { |tool| tool['name'] } == ['echo'], 'http mcp tools')
check(http_client.call_tool('echo', { 'text' => 'hi' }) == 'sse-ok', 'http mcp sse call')
http_client.close
listed = http_requests.find { |item| item[:method] == 'tools/list' }
check(listed && listed[:headers]['mcp-session-id'] == 'sess-1', 'http mcp session header')
check(listed && listed[:headers]['mcp-protocol-version'] == '2025-03-26', 'http mcp protocol header')
check(http_requests.any? { |item| item[:method] == 'DELETE' }, 'http mcp delete')
http_running = false
http_server.close
http_thread.join(2)

redirect_requests = 0
with_http_stub(lambda do |client, _request_line, _headers, _body|
  redirect_requests += 1
  client.write "HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 0\r\n\r\n"
end) do |port|
  transport = Praxo::Adapters::HttpMCPTransport.new("http://127.0.0.1:#{port}/mcp")
  redirect_error = nil
  begin
    transport.request('initialize', {})
  rescue Praxo::Error => error
    redirect_error = error
  end
  check(redirect_error&.code == 'MCP_TRANSPORT', 'http mcp redirect refused')
  check(redirect_requests == 1, 'http mcp redirect target not followed')
  transport.close
end

with_http_stub(lambda do |client, _request_line, _headers, _body|
  client.write "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\n\r\n"
end) do |port|
  transport = Praxo::Adapters::HttpMCPTransport.new("http://127.0.0.1:#{port}/mcp")
  empty_error = nil
  begin
    transport.request('initialize', {})
  rescue Praxo::Error => error
    empty_error = error
  end
  check(empty_error&.code == 'MCP_TRANSPORT', 'http mcp empty non-2xx rejected')
  transport.close
end

with_http_stub(lambda do |client, _request_line, _headers, _body|
  sleep 0.4
  client.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"
end) do |port|
  transport = Praxo::Adapters::HttpMCPTransport.new(
    "http://127.0.0.1:#{port}/mcp", timeout: 0.1
  )
  timeout_error = nil
  begin
    transport.request('initialize', {})
  rescue Praxo::Error => error
    timeout_error = error
  end
  check(timeout_error&.code == 'MCP_TIMEOUT', 'http mcp timeout')
  transport.close
end

http_rejected = nil
begin
  Praxo::Adapters::HttpMCPTransport.new('http://example.com/mcp')
rescue Praxo::Error => error
  http_rejected = error
end
check(http_rejected&.code == 'MCP_TRANSPORT', 'http mcp https required')

otel_calls = []
otel_transport = lambda do |url, body, headers|
  otel_calls << { url: url, body: body, headers: headers }
  [200, '']
end
otel = Praxo::Adapters::OtelSink.new(
  endpoint: 'http://otel.test/v1/traces',
  service_name: 'praxo-test',
  transport: otel_transport,
  allowed_data_keys: ['name']
)
otel_event = Praxo::Models::Event.new(
  type: 'tool.call', session_id: 's1', run_id: 'run-123',
  data: { 'name' => 'echo', 'secret' => 'hidden' }
)
otel.emit(otel_event)
check(otel_calls.length == 1, 'otel single request')
check(otel_calls[0][:url] == 'http://otel.test/v1/traces', 'otel url')
check(otel_calls[0][:headers]['content-type'] == 'application/json', 'otel content type')
otel_payload = JSON.parse(otel_calls[0][:body])
otel_span = otel_payload['resourceSpans'][0]['scopeSpans'][0]['spans'][0]
check(otel_span['name'] == 'praxo.tool.call', 'otel span name')
check(otel_span['traceId'].length == 32, 'otel trace id')
check(otel_span['spanId'].length == 16, 'otel span id')
otel_attributes = otel_span['attributes'].to_h do |item|
  [item['key'], item['value']['stringValue']]
end
check(otel_attributes['praxo.event.data.name'] == 'echo', 'otel allowed data')
check(!otel_attributes.key?('praxo.event.data.secret'), 'otel data excluded')
check(!otel_attributes.key?('praxo.session.id'), 'otel correlation omitted')
check(!otel_attributes.key?('praxo.run.id'), 'otel run correlation omitted')
correlated_calls = []
correlated_otel = Praxo::Adapters::OtelSink.new(
  endpoint: 'http://otel.test/v1/traces',
  include_correlation_ids: true,
  transport: lambda do |url, body, headers|
    correlated_calls << { url: url, body: body, headers: headers }
    [200, '']
  end
)
correlated_otel.emit(otel_event)
correlated_payload = JSON.parse(correlated_calls[0][:body])
correlated_span = correlated_payload['resourceSpans'][0]['scopeSpans'][0]['spans'][0]
correlated_attributes = correlated_span['attributes'].to_h do |item|
  [item['key'], item['value']['stringValue']]
end
check(correlated_attributes['praxo.session.id'] == 's1', 'otel correlated session')
check(correlated_attributes['praxo.run.id'] == 'run-123', 'otel correlated run')
otel.emit(otel_event)
otel_second = JSON.parse(otel_calls[1][:body])
otel_second_span = otel_second['resourceSpans'][0]['scopeSpans'][0]['spans'][0]
check(otel_second_span['traceId'] == otel_span['traceId'], 'otel deterministic trace')
check(otel_second_span['spanId'] == otel_span['spanId'], 'otel deterministic span')
otel_error = nil
begin
  Praxo::Adapters::OtelSink.new(
    endpoint: 'http://otel.test/v1/traces',
    transport: ->(_url, _body, _headers) { [503, 'down'] }
  ).emit(otel_event)
rescue Praxo::Error => error
  otel_error = error
end
check(otel_error&.code == 'OTEL_HTTP', 'otel error')

metric_calls = []
metric_transport = lambda do |url, body, headers|
  metric_calls << { url: url, body: body, headers: headers }
  [200, '']
end
otel_metrics = Praxo::Adapters::OtelMetrics.new(
  endpoint: 'http://otel.test/v1/metrics',
  service_name: 'praxo-test',
  transport: metric_transport
)
otel_metrics.record_failure(
  'code' => 'AGENT_MAX_STEPS',
  'category' => 'resource',
  'operation' => 'run.execute'
)
check(metric_calls.length == 1, 'otel metrics request')
check(metric_calls[0][:url] == 'http://otel.test/v1/metrics', 'otel metrics url')
metric_payload = JSON.parse(metric_calls[0][:body])
metric = metric_payload['resourceMetrics'][0]['scopeMetrics'][0]['metrics'][0]
check(metric['name'] == 'praxo.execution.failures', 'otel metric name')
metric_point = metric['sum']['dataPoints'][0]
metric_attributes = metric_point['attributes'].to_h do |item|
  [item['key'], item['value']['stringValue']]
end
check(metric_attributes == {
  'code' => 'AGENT_MAX_STEPS',
  'category' => 'resource',
  'operation' => 'run.execute'
}, 'otel bounded metric labels')
metric_rejected = nil
begin
  Praxo::Adapters::OtelMetrics.new(
    endpoint: 'http://otel.test/v1/metrics',
    transport: ->(_url, _body, _headers) { raise 'must not send' }
  ).record_failure(
    'code' => 'AGENT_MAX_STEPS',
    'category' => 'resource',
    'operation' => 'run.execute',
    'run_id' => 'run-123'
  )
rescue ArgumentError => error
  metric_rejected = error
end
check(!metric_rejected.nil?, 'otel metrics rejects unbounded labels')
metric_failed = nil
begin
  Praxo::Adapters::OtelMetrics.new(
    endpoint: 'http://otel.test/v1/metrics',
    transport: ->(_url, _body, _headers) { [503, 'down'] }
  ).record_failure(
    'code' => 'AGENT_MAX_STEPS',
    'category' => 'resource',
    'operation' => 'run.execute'
  )
rescue Praxo::Error => error
  metric_failed = error
end
check(metric_failed&.code == 'OTEL_HTTP', 'otel metrics error')

redirect_target_requests = 0
with_http_stub(lambda do |client, _request_line, _headers, _body|
  redirect_target_requests += 1
  client.write "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"
end) do |target_port|
  source_handler = lambda do |client, _request_line, _headers, _body|
    client.write "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:#{target_port}/capture\r\n" \
                 "Content-Length: 0\r\n\r\n"
  end
  with_http_stub(source_handler) do |source_port|
    base = "http://127.0.0.1:#{source_port}"
    calls = [
      ['harmovela', 'HARMOVELA_HTTP',
       -> { Praxo::Adapters::HarmovelaSink.new(base_url: base, timeout: 0.2).emit(harmovela_event) }],
      ['otel', 'OTEL_HTTP',
       -> { Praxo::Adapters::OtelSink.new(endpoint: "#{base}/v1/traces", timeout: 0.2).emit(otel_event) }],
      ['otel-metrics', 'OTEL_HTTP',
       lambda do
         Praxo::Adapters::OtelMetrics.new(
           endpoint: "#{base}/v1/metrics", timeout: 0.2
         ).record_failure(
           'code' => 'AGENT_MAX_STEPS',
           'category' => 'resource',
           'operation' => 'run.execute'
         )
       end]
    ]
    calls.each do |name, code, call|
      error = nil
      begin
        call.call
      rescue Praxo::Error => caught
        error = caught
      end
      check(error&.code == code, "#{name} redirect refused")
    end
  end
end
check(redirect_target_requests.zero?, 'event redirect target not followed')

with_http_stub(lambda do |client, _request_line, _headers, _body|
  sleep 0.4
  client.write "HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nx"
end) do |port|
  base = "http://127.0.0.1:#{port}"
  calls = [
    ['harmovela', 'HARMOVELA_HTTP',
     -> { Praxo::Adapters::HarmovelaSink.new(base_url: base, timeout: 0.05).emit(harmovela_event) }],
    ['otel', 'OTEL_HTTP',
     -> { Praxo::Adapters::OtelSink.new(endpoint: "#{base}/v1/traces", timeout: 0.05).emit(otel_event) }],
    ['otel-metrics', 'OTEL_HTTP',
     lambda do
       Praxo::Adapters::OtelMetrics.new(
         endpoint: "#{base}/v1/metrics", timeout: 0.05
       ).record_failure(
         'code' => 'AGENT_MAX_STEPS',
         'category' => 'resource',
         'operation' => 'run.execute'
       )
     end]
  ]
  calls.each do |name, code, call|
    error = nil
    begin
      call.call
    rescue Praxo::Error => caught
      error = caught
    end
    check(error&.code == code && error.message.include?('timed out'),
          "#{name} timeout classified")
  end
end

with_http_stub(lambda do |client, _request_line, _headers, _body|
  client.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
               "Content-Length: 2\r\n\r\n{"
  sleep 0.4
end) do |port|
  base = "http://127.0.0.1:#{port}"
  provider_request = M.request(messages: [M.message_text(M::USER, 'hi')])
  providers = [
    ['openai', Praxo::Adapters::OpenAICompatible.new(
      base_url: "#{base}/v1", model: 'm', api_key: 'k', timeout: 0.05
    )],
    ['anthropic', Praxo::Adapters::Anthropic.new(
      base_url: base, model: 'm', api_key: 'k', timeout: 0.05
    )],
    ['gemini', Praxo::Adapters::Gemini.new(
      base_url: base, model: 'm', api_key: 'k', timeout: 0.05
    )],
  ]
  providers.each do |name, adapter|
    error = nil
    begin
      adapter.generate(provider_request)
    rescue Praxo::Error => caught
      error = caught
    end
    check(error&.code == 'PROVIDER_HTTP' && error.message.include?('timed out'),
          "#{name} provider timeout classified")
    stream_error = nil
    begin
      adapter.generate_stream(provider_request, ->(_delta) {})
    rescue Praxo::Error => caught
      stream_error = caught
    end
    check(stream_error&.code == 'PROVIDER_HTTP' &&
          stream_error.message.include?('timed out'),
          "#{name} provider stream timeout classified")
  end
end

document_value = Praxo::Document.new(
  id: 'doc-1', content: 'hello:3',
  metadata: { 'source' => 'test' }, score: 0.5
)
check(document_value.to_wire['score'] == 0.5, 'retriever wire')
retriever = Praxo::FuncRetriever.new do |query, limit|
  [Praxo::Document.new(id: 'doc-1', content: "#{query}:#{limit}")]
end
documents = retriever.retrieve('hello', 3)
check(documents.length == 1 && documents[0].content == 'hello:3', 'retriever')

immediate = Class.new do
  def run(_request)
    Praxo::Delegation::SubagentResult.new(output: 'done')
  end
end.new
manager = Praxo::Delegation::SubagentManager.new(immediate)
request = Praxo::Delegation::SubagentRequest.new(
  parent_session_id: 'parent', agent_id: 'child',
  prompt: 'do', mode: 'fork'
)
task = manager.launch(request)
final_task = manager.wait(task.id, 2)
check(final_task.status == 'completed' && final_task.output == 'done',
      'delegation completed')

failing = Class.new do
  def run(_request)
    raise 'boom'
  end
end.new
failure_manager = Praxo::Delegation::SubagentManager.new(failing)
failed_task = failure_manager.wait(
  failure_manager.launch(request).id, 2
)
check(failed_task.status == 'failed' && failed_task.error.include?('boom'),
      'delegation failed')

blocking_queue = Queue.new
blocking = Class.new do
  def initialize(queue)
    @queue = queue
  end

  def run(_request)
    @queue.pop
    Praxo::Delegation::SubagentResult.new(output: 'released')
  end
end.new(blocking_queue)
cancel_manager = Praxo::Delegation::SubagentManager.new(blocking)
cancel_task = cancel_manager.launch(request)
sleep 0.01 until cancel_manager.check(cancel_task.id)&.status == 'running'
cancel_manager.cancel(cancel_task.id)
check(cancel_manager.check(cancel_task.id).status == 'running',
      'delegation cancel completed before runner exit')
begin
  cancel_manager.wait(cancel_task.id, 0.05)
  check(false, 'delegation wait completed before runner exit')
rescue Praxo::Error => error
  check(error.code == 'SUBAGENT_TIMEOUT', 'delegation wait timeout code')
end
blocking_queue << true
canceled = cancel_manager.wait(cancel_task.id, 2)
check(canceled.status == 'canceled' && canceled.output.empty? &&
      canceled.error.empty?, 'delegation canceled suppresses late output')

failure_queue = Queue.new
late_failing = Class.new do
  def initialize(queue)
    @queue = queue
  end

  def run(_request)
    @queue.pop
    raise 'late failure'
  end
end.new(failure_queue)
late_failure_manager = Praxo::Delegation::SubagentManager.new(late_failing)
late_failure_task = late_failure_manager.launch(request)
sleep 0.01 until late_failure_manager.check(late_failure_task.id)&.status == 'running'
late_failure_manager.cancel(late_failure_task.id)
failure_queue << true
late_failure = late_failure_manager.wait(late_failure_task.id, 2)
check(late_failure.status == 'canceled' && late_failure.error.empty?,
      'delegation late failure suppressed after cancel')

terminal_manager =
  Praxo::Delegation::SubagentManager.new(immediate)
terminal_task = terminal_manager.launch(request)
completed_terminal = terminal_manager.wait(terminal_task.id, 2)
terminal_manager.cancel(terminal_task.id)
check(
  completed_terminal.status == 'completed' &&
  terminal_manager.check(terminal_task.id).status == 'completed' &&
  terminal_manager.check(terminal_task.id).output == 'done',
  'delegation cancel changed terminal snapshot'
)

updates = []
update_queue = Queue.new
controllable = Class.new do
  def initialize(queue, updates)
    @queue = queue
    @updates = updates
  end

  def run(_request)
    @queue.pop
    Praxo::Delegation::SubagentResult.new(output: 'released')
  end

  def update(task_id, prompt)
    @updates << [task_id, prompt]
  end
end.new(update_queue, updates)
update_manager = Praxo::Delegation::SubagentManager.new(controllable)
update_task = update_manager.launch(request)
sleep 0.01 until update_manager.check(update_task.id)&.status == 'running'
update_manager.update(update_task.id, 'steer')
check(updates == [[update_task.id, 'steer']], 'delegation update')
update_queue << true
check(update_manager.wait(update_task.id, 2).status == 'completed',
      'delegation update completed')

reject_updates = []
reject_queue = Queue.new
reject_controllable = Class.new do
  def initialize(queue, updates)
    @queue = queue
    @updates = updates
  end

  def run(_request)
    @queue.pop
    Praxo::Delegation::SubagentResult.new(output: 'late')
  end

  def update(task_id, prompt)
    @updates << [task_id, prompt]
  end
end.new(reject_queue, reject_updates)
reject_manager =
  Praxo::Delegation::SubagentManager.new(reject_controllable)
reject_task = reject_manager.launch(request)
sleep 0.01 until reject_manager.check(reject_task.id)&.status == 'running'
reject_manager.cancel(reject_task.id)
begin
  reject_manager.update(reject_task.id, 'steer')
  check(false, 'delegation update accepted after cancel request')
rescue Praxo::Error => error
  check(error.code == 'SUBAGENT_NOT_RUNNING',
        'delegation update after cancel code')
end
check(reject_updates.empty?, 'delegation update forwarded after cancel')
reject_queue << true
check(
  reject_manager.wait(reject_task.id, 2).status == 'canceled',
  'delegation canceled after rejected update'
)

schema_registry = Praxo::Agent::ToolRegistry.new
schema_registry.register(Class.new do
  def name = 'record'
  def description = 'Record a target.'
  def risk = 'write'
  def parameters = {
    'type' => 'object',
    'required' => ['target'],
    'properties' => { 'target' => { 'type' => 'string' } }
  }
  def invoke(_arguments) = 'recorded'
end.new)
schema_spec = schema_registry.specs.first
check(schema_spec.parameters['required'] == ['target'] && schema_spec.risk == 'write',
      'tool schema')

provider_registry = Praxo::Agent::ToolRegistry.new
provider_registry.register(Praxo::Agent::FuncTool.new('plain', 'Plain tool', ->(_args) { 'ok' }))
provider_tool = Class.new do
  include Praxo::Agent::SpecProvider
  def name = 'custom'
  def description = 'Custom tool'
  def parameters = {
    'type' => 'object',
    'properties' => { 'value' => { 'type' => 'string' } }
  }
  def risk = 'read'
  def invoke(_arguments) = 'custom'
end.new
provider_registry.register(provider_tool)
provider_specs = provider_registry.specs
check(provider_specs.map(&:name) == %w[custom plain], 'spec provider order')
check(provider_specs[0].parameters['properties']['value']['type'] == 'string', 'spec provider parameters')
check(provider_specs[0].risk == 'read', 'spec provider risk')
check(provider_specs[1].parameters.nil? && provider_specs[1].description == 'Plain tool',
      'spec provider default')

plugin_fixture = File.expand_path('fixtures/process_plugin.py', __dir__)
python_path = ENV['PYTHON'] || ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).flat_map do |dir|
  %w[python3 python python3.exe python.exe].map { |name| File.join(dir, name) }
end.find { |candidate| File.executable?(candidate) } || 'python'
plugin_config = Praxo::PluginProcessConfig.new(
  plugin_id: 'com.example.echo',
  path: python_path,
  args: [plugin_fixture],
  invoke_timeout: 2.0,
  grace_period: 2.0
)
plugin_host = Praxo::PluginProcessHost.new(plugin_config)
plugin_host.start
check(plugin_host.active?, 'plugin process active')
check(plugin_host.invoke('tool.provider', 'echo', '{"text":"hi"}') == '{"text":"hi"}',
      'plugin process echo')
begin
  plugin_host.invoke('tool.provider', 'denied')
  raise 'expected capability denial'
rescue Praxo::PluginCallError => error
  check(error.code == 'CAPABILITY_DENIED', 'plugin process denied')
end
plugin_host.stop
check(!plugin_host.active?, 'plugin process stopped')

isolated_host = Praxo::PluginProcessHost.new(Praxo::PluginProcessConfig.new(
  plugin_id: 'com.example.echo',
  path: python_path,
  args: [plugin_fixture],
  invoke_timeout: 2.0,
  grace_period: 2.0
))
isolated_host.start
begin
  check(isolated_host.invoke('tool.provider', 'env', 'PATH').empty?,
        'plugin default environment isolated')
  check(!isolated_host.invoke('tool.provider', 'env', 'PRAXOVELA_PLUGIN_TOKEN').empty?,
        'plugin token environment present')
ensure
  isolated_host.stop
end
explicit_host = Praxo::PluginProcessHost.new(Praxo::PluginProcessConfig.new(
  plugin_id: 'com.example.echo',
  path: python_path,
  args: [plugin_fixture],
  env: { 'PRAXO_TEST_ENV' => 'replaced' },
  invoke_timeout: 2.0,
  grace_period: 2.0
))
explicit_host.start
begin
  check(explicit_host.invoke('tool.provider', 'env', 'PRAXO_TEST_ENV') == 'replaced',
        'plugin explicit environment present')
  check(explicit_host.invoke('tool.provider', 'env', 'PATH').empty?,
        'plugin parent environment excluded')
ensure
  explicit_host.stop
end

idle_host = Praxo::PluginProcessHost.new(plugin_config)
begin
  idle_host.invoke('tool.provider', 'echo')
  raise 'expected not active'
rescue Praxo::PluginCallError => error
  check(error.code == 'NOT_ACTIVE', 'plugin process not active')
end

slow_host = Praxo::PluginProcessHost.new(Praxo::PluginProcessConfig.new(
  plugin_id: 'com.example.echo',
  path: python_path,
  args: [plugin_fixture],
  invoke_timeout: 0.2,
  grace_period: 1.0
))
slow_host.start
begin
  slow_host.invoke('tool.provider', 'block')
  raise 'expected timeout'
rescue Praxo::PluginCallError => error
  check(error.code == 'TIMEOUT', 'plugin process timeout')
ensure
  slow_host.stop
end

no_gems_script = File.join(Dir.tmpdir, "praxo-no-gems-#{Process.pid}.rb")
File.write(no_gems_script, "$LOAD_PATH.unshift(ARGV[0])\nrequire 'praxo'\nputs 'loaded'\n")
begin
  output = IO.popen(
    [RbConfig.ruby, '--disable-gems', no_gems_script, File.expand_path('../lib', __dir__)],
    err: [:child, :out],
    &:read
  )
  check($?.success?, "load without rubygems: #{output}")
  check(output.include?('loaded'), 'load without rubygems output')
ensure
  FileUtils.rm_f(no_gems_script)
end

blocked_script = <<~'RUBY'
  require 'json'
  line = STDIN.gets
  req = JSON.parse(line)
  STDOUT.write(JSON.generate({'id' => req['id'], 'version' => 1, 'ok' => true, 'payload' => ''}) + "\n")
  STDOUT.flush
  sleep 60
RUBY
blocked_host = Praxo::PluginProcessHost.new(Praxo::PluginProcessConfig.new(
  plugin_id: 'audit.blocked',
  path: RbConfig.ruby,
  args: ['-e', blocked_script],
  invoke_timeout: 0.2,
  grace_period: 0.2
))
blocked_host.start
blocked_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
blocked_code = nil
begin
  blocked_host.invoke('audit', 'blocked', 'x' * (2 << 20))
rescue Praxo::PluginCallError => error
  blocked_code = error.code
ensure
  blocked_host.stop
end
blocked_elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - blocked_started
check(blocked_code == 'TIMEOUT', "plugin blocked write code=#{blocked_code.inspect}")
check(blocked_elapsed < 2.0, "plugin blocked write took #{blocked_elapsed}")

empty_root_rejected = false
begin
  Praxo::Runtime::PathChecker.new([M::PathGrant.new(root: '', access: 'read')])
rescue Praxo::Error
  empty_root_rejected = true
end
check(empty_root_rejected, 'empty path root rejected')

Dir.mktmpdir('praxo-ruby-symlink-') do |base|
  safe = File.join(base, 'safe')
  outside = File.join(base, 'outside')
  FileUtils.mkdir_p(safe)
  FileUtils.mkdir_p(outside)
  File.write(File.join(outside, 'secret.txt'), 'secret')
  begin
    File.symlink(outside, File.join(safe, 'link'))
  rescue NotImplementedError, Errno::EPERM, Errno::EACCES
    next
  end
  checker = Praxo::Runtime::PathChecker.new([
    M::PathGrant.new(root: safe, access: 'readwrite')
  ])
  escaped = checker.check(File.join(safe, 'link', '..', 'outside', 'secret.txt'), 'read')
  check(!escaped.allowed, 'symlink dot-dot traversal denied')
end

require_relative 'portable_config_test'
PortableConfigTests.run(->(condition, message) { check(condition, message) })

require_relative 'execution_runtime_test'
ExecutionRuntimeTests.run

require_relative 'correlation_test'
CorrelationTests.run

require_relative 'contract04_suite'
Contract04Suite.run

require_relative 'contract04_package_test'
Contract04PackageTests.run

class MalformedDecisionModel
  attr_reader :calls

  def initialize
    @calls = 0
  end

  def generate(_request)
    @calls += 1
    M.response(message: M.message_assistant('done'))
  end
end

[
  ['nil', ->(_action) { nil }],
  ['raw boolean', ->(_action) { true }],
  ['string false', ->(_action) { { 'allowed' => 'false' } }],
  ['string true', ->(_action) { M.decision(allowed: 'true') }],
  ['number one', ->(_action) { M.decision(allowed: 1) }],
  ['missing allowed', ->(_action) { Struct.new(:reason).new('bad') }],
  ['non-string reason', ->(_action) { M::Decision.new(allowed: true, reason: {}) }],
].each do |name, policy|
  model = MalformedDecisionModel.new
  effects = 0
  registry = Praxo::Agent::ToolRegistry.new
  registry.register(Praxo::Agent::FuncTool.new('safe', 'Safe', ->(_arguments) { effects += 1 }))
  options = Praxo::Agent::AgentOptions.new(model)
  options.tools = registry
  options.allowed_tools = ['safe']
  options.policy = policy
  error = nil
  begin
    Praxo::Agent.run_agent(options, M.session(id: 'malformed'), 'go')
  rescue Praxo::Error => caught
    error = caught
  end
  check(error&.code == 'POLICY_ERROR', "ruby #{name} decision rejected")
  check(model.calls.zero? && effects.zero?, "ruby #{name} decision has zero effects")
end

denied_model = MalformedDecisionModel.new
denied_options = Praxo::Agent::AgentOptions.new(denied_model)
denied_options.scope = Praxo::Agent::ToolScope.new(:none, [])
denied_options.policy = ->(_action) { M.decision(allowed: false, reason: 'denied') }
denied_error = nil
begin
  Praxo::Agent.run_agent(denied_options, M.session(id: 'denied'), 'go')
rescue Praxo::Error => caught
  denied_error = caught
end
check(denied_error&.code == 'AGENT_POLICY_DENIED', 'ruby valid denial keeps AGENT_POLICY_DENIED')
check(denied_model.calls.zero?, 'ruby valid denial has zero effects')

puts 'ruby core tests passed'
