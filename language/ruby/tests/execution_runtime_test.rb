require_relative '../lib/praxo/candidate'

module ExecutionRuntimeTests
  A = Praxo::Agent
  C = Praxo::Candidate
  E = Praxo::Execution
  M = Praxo::Models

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

  def candidate_options(model, ledger: nil, deadline: nil)
    options = C::Options.new(model)
    options.policy = ->(_action) { M::Decision.new(allowed: true) }
    options.allowed_tools = []
    options.deadline = deadline
    options.outcome_ledger = ledger
    options
  end

  def capture_error
    yield
    raise 'expected an error'
  rescue StandardError => error
    error
  end

  def run
    deadline_propagation_test
    deadline_expiry_test
    cancellation_outcome_test
    secondary_error_tests
    outcome_validation_test
    puts 'ruby execution runtime tests passed'
  end

  def deadline_propagation_test
    seen = {}
    probe = model do |_request|
      seen[:remaining] = E.remaining_time
      seen[:owned] = E.deadline_owned?
      seen[:current] = E.current_deadline
      M.response(message: M.message_assistant('done'))
    end
    ledger = E::MemoryOutcomeLedger.new
    options = candidate_options(probe, ledger: ledger, deadline: 1.0)
    result = C::Runner.new(options).run(M.session(id: 'exec-s1'), 'go')
    check(result.output == 'done', 'deadline success output')
    check(seen[:remaining] && seen[:remaining] > 0.0 && seen[:remaining] <= 1.0,
          'deadline remaining propagated')
    check(seen[:owned] == true, 'deadline ownership propagated')
    check(!seen[:current].nil?, 'deadline current propagated')
    check(E.current_deadline.nil? && !E.deadline_owned? && !E.deadline_expired?,
          'deadline scope restored')
    records = ledger.all_records
    check(records.length == 1, 'success outcome count')
    record = records.first
    check(record.run_id == result.run_id && record.session_id == 'exec-s1',
          'success outcome ids')
    check(record.state == 'succeeded' && record.reason == 'OK',
          'success outcome state')
    check(record.effect_certainty == 'unknown' && record.retry_authorized == false,
          'success outcome effects')
    check(ledger.load_outcome(result.run_id) == record, 'outcome load')

    callback_records = []
    legacy = A::AgentOptions.new(A::StaticModel.new('legacy'))
    legacy.deadline = 1.0
    legacy.outcome_ledger = ->(item) { callback_records << item }
    legacy_result = A.run_agent(legacy, M.session(id: 'legacy'), 'go')
    check(legacy_result.output == 'legacy', 'legacy deadline output')
    check(callback_records.length == 1 && callback_records.first.state == 'succeeded' &&
          callback_records.first.reason == 'OK', 'callable outcome ledger')

    nested = E.deadline_scope(0.5) do |outer|
      check(!outer.nil? && E.current_deadline == outer && E.deadline_owned?,
            'deadline scope helpers')
      E.deadline_scope(0.01) do |inner|
        check(inner <= outer && E.current_deadline == inner, 'nested deadline caps')
      end
      check(E.current_deadline == outer, 'nested deadline restored')
      true
    end
    check(nested == true && E.current_deadline.nil?, 'outer deadline restored')
  end

  def deadline_expiry_test
    slow = model do |_request|
      sleep 0.05
      M.response(message: M.message_assistant('late'))
    end
    ledger = E::MemoryOutcomeLedger.new
    options = candidate_options(slow, ledger: ledger, deadline: 0.01)
    error = capture_error { C::Runner.new(options).run(M.session(id: 'deadline'), 'go') }
    check(error.is_a?(C::Error) && error.code == 'AGENT_DEADLINE_EXCEEDED',
          "deadline code #{error.class}: #{error.message}")
    check(error.projection == {
      'code' => 'AGENT_DEADLINE_EXCEEDED', 'category' => 'lifecycle',
      'operation' => 'run.execute'
    }, 'deadline projection')
    records = ledger.all_records
    check(records.length == 1 && records[0].state == 'failed' &&
          records[0].reason == 'AGENT_DEADLINE_EXCEEDED', 'deadline ledger')
    check(records[0].effect_certainty == 'unknown' && records[0].retry_authorized == false,
          'deadline ledger effects')
    check(!E.deadline_expired? && E.current_deadline.nil?, 'expired deadline restored')

    model_calls = 0
    never = model do |_request|
      model_calls += 1
      M.response(message: M.message_assistant('never'))
    end
    zero_ledger = E::MemoryOutcomeLedger.new
    zero_options = candidate_options(never, ledger: zero_ledger, deadline: 0)
    zero_error = capture_error do
      C::Runner.new(zero_options).run(M.session(id: 'zero'), 'go')
    end
    check(zero_error.code == 'AGENT_DEADLINE_EXCEEDED' && model_calls.zero?,
          'non-positive deadline rejected before model')
    check(zero_ledger.all_records.empty?, 'non-positive deadline starts no run')

    legacy = A::AgentOptions.new(never)
    legacy.deadline = -0.1
    legacy_error = capture_error { A.run_agent(legacy, M.session(id: 'neg'), 'go') }
    check(legacy_error.is_a?(Praxo::DeadlineExceededError) &&
          legacy_error.code == 'AGENT_DEADLINE_EXCEEDED', 'legacy non-positive deadline')
  end

  def cancellation_outcome_test
    ledger = E::MemoryOutcomeLedger.new
    options = candidate_options(A::StaticModel.new('done'), ledger: ledger, deadline: 1.0)
    options.cancellation = -> { true }
    error = capture_error { C::Runner.new(options).run(M.session(id: 'cancel'), 'go') }
    check(error.code == 'AGENT_CANCELLED', 'cancellation primary code')
    records = ledger.all_records
    check(records.length == 1 && records[0].state == 'cancelled' &&
          records[0].reason == 'AGENT_CANCELLED', 'cancellation ledger')
    check(records[0].effect_certainty == 'unknown' && !records[0].retry_authorized,
          'cancellation ledger effects')
  end

  def secondary_error_tests
    primary = RuntimeError.new('model failed')
    cleanup = RuntimeError.new('cleanup failed')
    report = RuntimeError.new('reporting failed')
    ledger_failure = RuntimeError.new('ledger failed')
    failing_ledger = Object.new
    failing_ledger.define_singleton_method(:record_outcome) { |_record| raise ledger_failure }
    sink = hook(:emit) do |event|
      raise report if event.type == 'run.failed'
    end
    options = A::AgentOptions.new(model { |_request| raise primary })
    options.middleware = [hook(:after_run) { |_result, _error| raise cleanup }]
    options.events = sink
    options.outcome_ledger = failing_ledger
    error = capture_error { A.run_agent(options, M.session(id: 'secondary'), 'go') }
    check(error.equal?(primary), 'primary error identity preserved')
    secondaries = E.secondary_errors(error)
    check(secondaries.length == 3, "secondary count #{secondaries.length}")
    check(secondaries.any? { |item| item.equal?(cleanup) }, 'cleanup secondary retained')
    check(secondaries.any? { |item| item.equal?(report) }, 'reporting secondary retained')
    check(secondaries.any? { |item| item.equal?(ledger_failure) }, 'ledger secondary retained')

    candidate_primary = RuntimeError.new('candidate model failed')
    candidate_ledger_failure = RuntimeError.new('candidate ledger failed')
    candidate_ledger = Object.new
    candidate_ledger.define_singleton_method(:record_outcome) do |_record|
      raise candidate_ledger_failure
    end
    candidate = candidate_options(
      model { |_request| raise candidate_primary },
      ledger: candidate_ledger
    )
    candidate.middleware = [hook(:after_run) { |_result, _error| raise cleanup }]
    candidate_error = capture_error { C::Runner.new(candidate).run(M.session(id: 'c'), 'go') }
    check(candidate_error.code == 'AGENT_MODEL_FAILED' &&
          candidate_error.cause.equal?(candidate_primary), 'candidate primary retained')
    candidate_secondaries = E.secondary_errors(candidate_error)
    check(candidate_secondaries.any? do |item|
      item.is_a?(C::Error) && item.code == 'MIDDLEWARE_FAILED' && item.cause.equal?(cleanup)
    end, 'candidate cleanup secondary retained')
    check(candidate_secondaries.any? { |item| item.equal?(candidate_ledger_failure) },
          'candidate ledger secondary retained')

    success_ledger_failure = RuntimeError.new('success ledger failed')
    success_ledger = Object.new
    success_ledger.define_singleton_method(:record_outcome) do |_record|
      raise success_ledger_failure
    end
    success_options = candidate_options(A::StaticModel.new('still done'),
                                        ledger: success_ledger)
    result = C::Runner.new(success_options).run(M.session(id: 'ok'), 'go')
    check(result.output == 'still done', 'ledger failure does not replace result')
    check(E.secondary_errors(result).any? { |item| item.equal?(success_ledger_failure) },
          'success ledger secondary retained')

    duplicate = RuntimeError.new('duplicate secondary')
    check(E.attach_secondary(primary, duplicate).equal?(primary), 'attach returns primary')
    E.attach_secondary(primary, duplicate)
    E.attach_secondary(primary, duplicate)
    E.attach_secondary(primary, primary)
    E.attach_secondary(primary, nil)
    check(E.secondary_errors(primary).count { |item| item.equal?(duplicate) } == 1,
          'secondary deduped by identity')
  end

  def outcome_validation_test
    ledger = E::MemoryOutcomeLedger.new
    record = E::OutcomeRecord.new(
      run_id: 'r1', session_id: 's1', state: 'failed', reason: 'MODEL_HTTP',
      effect_certainty: 'no-effect', retry_authorized: true
    )
    ledger.record_outcome(record)
    check(ledger.load_outcome('r1') == record, 'outcome record load')
    replacement = E::OutcomeRecord.new(
      run_id: 'r1', session_id: 's1', state: 'succeeded', reason: 'OK',
      effect_certainty: 'unknown', retry_authorized: false
    )
    ledger.record_outcome(replacement)
    second = E::OutcomeRecord.new(
      run_id: 'r2', session_id: 's2', state: 'cancelled', reason: 'AGENT_CANCELLED',
      effect_certainty: 'unknown', retry_authorized: false
    )
    ledger.record_outcome(second)
    check(ledger.all_records == [replacement, second], 'outcome order and replacement')
    check(ledger.load_outcome('missing').nil?, 'missing outcome nil')

    invalid = [
      { run_id: '', session_id: 's1', state: 'failed', reason: 'X',
        effect_certainty: 'unknown', retry_authorized: false },
      { run_id: '   ', session_id: 's1', state: 'failed', reason: 'X',
        effect_certainty: 'unknown', retry_authorized: false },
      { run_id: 'r', session_id: 's1', state: 'running', reason: 'X',
        effect_certainty: 'unknown', retry_authorized: false },
      { run_id: 'r', session_id: 's1', state: 'failed', reason: '',
        effect_certainty: 'unknown', retry_authorized: false },
      { run_id: 'r', session_id: 's1', state: 'failed', reason: 'X',
        effect_certainty: 'maybe', retry_authorized: false },
      { run_id: 'r', session_id: 's1', state: 'failed', reason: 'X',
        effect_certainty: 'unknown', retry_authorized: true }
    ]
    invalid.each do |attributes|
      raised = false
      begin
        ledger.record_outcome(E::OutcomeRecord.new(**attributes))
      rescue ArgumentError
        raised = true
      end
      check(raised, "invalid outcome rejected #{attributes.inspect}")
    end
  end
end
