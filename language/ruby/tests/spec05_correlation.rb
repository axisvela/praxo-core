require 'json'
require_relative '../lib/praxo'
require_relative 'spec05_cor'

module Spec05CorrelationTests
  C = Praxo::ExecutionCorrelation

  module_function

  def check(condition, message)
    raise message unless condition
  end

  def object!(value)
    raise Praxo::Error.new('AGENT_CORRELATION_INVALID', 'vector input must be an object') unless value.is_a?(Hash)

    value
  end

  def arg(data, key, fallback = nil)
    data.key?(key) ? data[key] : fallback
  end

  def bool_arg(data, key)
    data.key?(key) ? data[key] : false
  end

  def execute(op, input)
    case op
    when 'validate'
      data = object!(input)
      C.validate(data['snapshot'], bool_arg(data, 'untrusted'))
    when 'start_run'
      data = object!(input)
      C.start_run(arg(data, 'parent'), data['run_id'], arg(data, 'session_id'), arg(data, 'host'))
    when 'start_action'
      data = object!(input)
      C.start_action(data['snapshot'], data['action_id'])
    when 'start_attempt'
      data = object!(input)
      C.start_attempt(data['snapshot'], data['attempt_id'])
    when 'authorize_retry'
      C.authorize_retry(object!(input))
    when 'resume_run'
      data = object!(input)
      C.resume_run(arg(data, 'previous'), data['new_run_id'], arg(data, 'checkpoint_ref'),
                   arg(data, 'relation', 'resume-of'), arg(data, 'host_scope_ref'))
    when 'add_causal_link'
      data = object!(input)
      C.add_causal_link(data['snapshot'], data['link'], bool_arg(data, 'untrusted'))
    when 'add_domain_ref'
      data = object!(input)
      C.add_domain_ref(data['snapshot'], data['ref'], bool_arg(data, 'untrusted'))
    when 'resolve_context'
      data = object!(input)
      C.resolve_context(arg(data, 'explicit'), arg(data, 'ambient'),
                        bool_arg(data, 'untrusted_explicit'))
    when 'project'
      data = object!(input)
      C.project(data['snapshot'], bool_arg(data, 'include_scope_ref'),
                bool_arg(data, 'include_domain_refs'))
    when 'validate_traceparent'
      C.validate_traceparent(input)
    when 'format_traceparent'
      data = object!(input)
      C.format_traceparent(data['trace_id'], data['span_id'], arg(data, 'flags', '01'))
    when 'validate_tracestate'
      C.validate_tracestate(input)
    when 'encode_observation'
      data = object!(input)
      C.encode_observation(arg(data, 'trace_id'), arg(data, 'span_id'),
                           arg(data, 'flags', '01'), arg(data, 'tracestate'),
                           arg(data, 'traceparent'))
    when 'decode_observation'
      C.decode_observation(input)
    when 'encode_envelope'
      data = object!(input)
      C.encode_envelope(data['snapshot'])
    when 'decode_envelope'
      C.decode_envelope(input)
    when 'encode_worker'
      data = object!(input)
      C.encode_worker(data['snapshot'])
    when 'decode_worker'
      data = object!(input)
      C.decode_worker(data['payload'])
    when 'encode_mcp_meta'
      data = object!(input)
      C.encode_mcp_meta(data['snapshot'])
    when 'decode_mcp_meta'
      C.decode_mcp_meta(input)
    when 'adopt_worker_context'
      data = object!(input)
      C.adopt_worker_context(data['payload'], data['local_run_id'],
                             arg(data, 'session_id'), arg(data, 'host_scope_ref'))
    when 'adopt_mcp_context'
      data = object!(input)
      C.adopt_mcp_context(arg(data, 'meta'), data['local_run_id'],
                          arg(data, 'session_id'), arg(data, 'host_scope_ref'))
    when 'map_ref'
      data = object!(input)
      C.map_ref(data['product'], data['kind'], arg(data, 'record'), bool_arg(data, 'trusted'))
    when 'map_nomivela_evidence'
      data = object!(input)
      C.map_nomivela_evidence(arg(data, 'record'))
    when 'map_eidovela_context'
      data = object!(input)
      C.map_eidovela_context(arg(data, 'record'), data['profile'])
    when 'map_symbivela_record'
      data = object!(input)
      C.map_symbivela_record(arg(data, 'record'))
    when 'map_rheovela_record'
      data = object!(input)
      C.map_rheovela_record(arg(data, 'record'))
    when 'map_aegivela_record'
      data = object!(input)
      C.map_aegivela_record(arg(data, 'record'))
    when 'map_harmovela_envelope'
      data = object!(input)
      C.map_harmovela_envelope(arg(data, 'record'))
    when 'map_ontovela_assertion'
      data = object!(input)
      C.map_ontovela_assertion(arg(data, 'record'))
    when 'map_ontovela_effect'
      data = object!(input)
      C.map_ontovela_effect(arg(data, 'record'))
    when 'map_kelivela_record'
      data = object!(input)
      C.map_kelivela_record(arg(data, 'record'))
    else
      raise "unknown vector op: #{op}"
    end
  end

  def spec_root
    env = ENV['PRAXO_SPEC_ROOT']
    return File.realpath(env) if env && File.file?(File.join(env, 'contract-0.5.0', 'correlation.json'))

    directory = __dir__
    loop do
      candidate = File.join(directory, 'spec')
      if File.file?(File.join(candidate, 'contract-0.5.0', 'correlation.json'))
        return File.realpath(candidate)
      end
      parent = File.dirname(directory)
      raise 'unable to locate spec/contract-0.5.0 fixtures' if parent == directory

      directory = parent
    end
  end

  def run
    directory = File.join(spec_root, 'contract-0.5.0')
    total = 0
    %w[correlation.json propagation.json mapping.json].each do |name|
      fixture = JSON.parse(File.read(File.join(directory, name), encoding: 'UTF-8'))
      check(fixture['specVersion'] == '0.5.0', "#{name}: specVersion mismatch")
      cases = fixture['cases']
      check(cases.is_a?(Array) && !cases.empty?, "#{name}: cases missing")
      cases.each do |item|
        actual = begin
          { 'ok' => true, 'result' => execute(item['op'], item['input']) }
        rescue Praxo::Error => error
          { 'ok' => false, 'code' => error.code }
        end
        check(actual == item['expect'],
              "#{name}/#{item['id']} expected #{item['expect'].inspect} got #{actual.inspect}")
        total += 1
      end
    end
    check(total == 56, "expected 56 vectors, got #{total}")
    cor_fixture = JSON.parse(File.read(File.join(directory, 'cor.json'), encoding: 'UTF-8'))
    scenarios = Spec05CorTests.run(cor_fixture)
    check(scenarios == 24, "expected 24 cor scenarios, got #{scenarios}")
    direct_api_checks
    puts "ruby spec05 correlation tests passed (#{total} vectors, #{scenarios} cor scenarios)"
    total + scenarios
  end

  def direct_api_checks
    root = C.start_run(nil, 'run-1', 'session-1', {
      'scopeRef' => { 'source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true }
    })
    action = C.start_action(root, 'action-1')
    attempt = C.start_attempt(action, 'attempt-1')
    check(attempt['attemptId'] == 'attempt-1' && attempt['actionId'] == 'action-1', 'typed attempt')
    fresh_code = begin
      C.start_attempt(attempt, 'attempt-1')
      'ok'
    rescue Praxo::Error => error
      error.code
    end
    check(fresh_code == C::ERROR_INVALID, 'fresh attempt failure code')
    conflict_code = begin
      C.resolve_context(
        { 'runId' => 'run-1', 'rootRunId' => 'run-1' },
        { 'runId' => 'run-2', 'rootRunId' => 'run-2' }
      )
      'ok'
    rescue Praxo::Error => error
      error.code
    end
    check(conflict_code == C::ERROR_CONFLICT, 'conflict failure code')
    untrusted = C.validate_ref(
      { 'source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true },
      nil, true
    )
    check(untrusted['verified'] == false, 'untrusted ref forced false')
    linked = C.add_causal_link(attempt, {
      'type' => 'authorized-by',
      'target' => { 'source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1' }
    })
    check(linked['causalLinks'].length == 1, 'causal link add')
    decoded = C.decode_envelope(C.encode_envelope(root))
    check(decoded['runId'] == 'run-1' && !decoded.key?('scopeRef'), 'envelope decode')
    adopted = C.adopt_worker_context(C.encode_worker(root), 'run-local')
    check(adopted['runId'] == 'run-local' && adopted['causalLinks'].length == 1, 'worker adopt')
    trace = C.validate_traceparent('00-0123456789abcdef0123456789abcdef-0123456789abcdef-01')
    check(trace['sampled'] == true, 'traceparent')
    projection = C.project(root)
    check(projection['specVersion'] == '0.5.0' && !projection.key?('scopeRef'), 'projection')
  end
end

if __FILE__ == $PROGRAM_NAME
  Spec05CorrelationTests.run
end
