module Praxo
  module Execution
    STATES = %w[succeeded failed cancelled].freeze
    EFFECT_COMMITTED = 'committed'
    EFFECT_NO_EFFECT = 'no-effect'
    EFFECT_UNKNOWN = 'unknown'
    EFFECT_CERTAINTIES = [EFFECT_COMMITTED, EFFECT_NO_EFFECT, EFFECT_UNKNOWN].freeze
    METRIC_LABEL_FIELDS = %w[code category operation].freeze

    DEADLINE_KEY = :praxo_execution_deadline_at
    DEADLINE_OWNED_KEY = :praxo_execution_deadline_owned
    private_constant :DEADLINE_KEY, :DEADLINE_OWNED_KEY

    Outcome = Struct.new(
      :state, :reason, :effect_certainty, :retry_authorized, keyword_init: true
    )

    OutcomeRecord = Struct.new(
      :run_id, :session_id, :state, :reason, :effect_certainty, :retry_authorized,
      keyword_init: true
    )

    module OutcomeLedger
      def record_outcome(_record)
        raise NotImplementedError, 'execution: outcome ledger must implement record_outcome'
      end
    end

    class MemoryOutcomeLedger
      include OutcomeLedger

      def initialize
        @mutex = Mutex.new
        @records = {}
        @order = []
      end

      def record_outcome(record)
        Execution.validate_outcome_record(record)
        @mutex.synchronize do
          @order << record.run_id unless @records.key?(record.run_id)
          @records[record.run_id] = record
        end
        record
      end

      def load_outcome(run_id)
        @mutex.synchronize { @records[run_id] }
      end

      def all_records
        @mutex.synchronize { @order.map { |run_id| @records[run_id] }.compact }
      end
    end

    module_function

    def deadline_scope(timeout)
      return yield(nil) if timeout.nil?

      seconds = Float(timeout)
      entered = false
      previous_deadline = Thread.current[DEADLINE_KEY]
      previous_owned = Thread.current[DEADLINE_OWNED_KEY]
      deadline_at = monotonic_now + [0.0, seconds].max
      if previous_deadline && previous_deadline < deadline_at
        deadline_at = previous_deadline
      end
      Thread.current[DEADLINE_KEY] = deadline_at
      Thread.current[DEADLINE_OWNED_KEY] = true
      entered = true
      yield deadline_at
    ensure
      if entered
        Thread.current[DEADLINE_KEY] = previous_deadline
        Thread.current[DEADLINE_OWNED_KEY] = previous_owned
      end
    end

    def current_deadline
      Thread.current[DEADLINE_KEY]
    end

    def remaining_time
      deadline = current_deadline
      return nil if deadline.nil?

      [0.0, deadline - monotonic_now].max
    end

    def deadline_expired?
      deadline = current_deadline
      !deadline.nil? && monotonic_now >= deadline
    end

    def deadline_owned?
      !current_deadline.nil? && Thread.current[DEADLINE_OWNED_KEY] == true
    end

    def capture_deadline
      deadline = current_deadline
      return nil if deadline.nil?

      { at: deadline, owned: Thread.current[DEADLINE_OWNED_KEY] == true }.freeze
    end

    def with_deadline_context(context)
      previous_deadline = Thread.current[DEADLINE_KEY]
      previous_owned = Thread.current[DEADLINE_OWNED_KEY]
      if context
        Thread.current[DEADLINE_KEY] = context[:at]
        Thread.current[DEADLINE_OWNED_KEY] = context[:owned] == true
      else
        Thread.current[DEADLINE_KEY] = nil
        Thread.current[DEADLINE_OWNED_KEY] = false
      end
      yield
    ensure
      Thread.current[DEADLINE_KEY] = previous_deadline
      Thread.current[DEADLINE_OWNED_KEY] = previous_owned
    end

    def validate_deadline(value)
      return nil if value.nil?

      timeout = begin
        Float(value)
      rescue ArgumentError, TypeError
        raise Praxo::Error.new('AGENT_INVALID_OPTIONS', 'agent: deadline must be numeric')
      end
      raise Praxo::DeadlineExceededError.new if timeout.nan? || timeout <= 0

      timeout
    end

    def map_deadline_error(error)
      return error unless deadline_expired?

      code = Praxo.error_code(error)
      return error if code == 'AGENT_CANCELLED' || code == 'AGENT_DEADLINE_EXCEEDED'

      mapped = Praxo::DeadlineExceededError.new
      mapped.set_backtrace(error.backtrace) if error.respond_to?(:backtrace) && error.backtrace
      mapped
    end

    def attach_secondary(primary, secondary)
      return primary if primary.nil? || secondary.nil? || primary.equal?(secondary)

      if primary.is_a?(Praxo::Error)
        primary.add_secondary(secondary)
        return primary
      end
      existing = begin
        primary.instance_variable_get(:@secondary_errors)
      rescue TypeError
        nil
      end
      unless existing.is_a?(Array)
        existing = []
        begin
          primary.instance_variable_set(:@secondary_errors, existing)
        rescue FrozenError, TypeError
          return primary
        end
      end
      existing << secondary unless existing.any? { |item| item.equal?(secondary) }
      primary
    end

    def secondary_errors(error)
      return [] if error.nil?
      if error.is_a?(Praxo::Error) && error.respond_to?(:secondary_errors)
        return error.secondary_errors.dup
      end

      existing = begin
        error.instance_variable_get(:@secondary_errors)
      rescue TypeError
        nil
      end
      existing.is_a?(Array) ? existing.dup : []
    end

    def validate_outcome_record(record)
      if record.run_id.to_s.strip.empty?
        raise ArgumentError, 'execution: outcome run id required'
      end
      unless STATES.include?(record.state.to_s)
        raise ArgumentError, "execution: invalid state: #{record.state}"
      end
      if record.reason.to_s.strip.empty?
        raise ArgumentError, 'execution: reason code required'
      end
      unless EFFECT_CERTAINTIES.include?(record.effect_certainty.to_s)
        raise ArgumentError, 'execution: invalid effect certainty'
      end
      if record.retry_authorized && record.effect_certainty.to_s == EFFECT_UNKNOWN
        raise ArgumentError, 'execution: retry requires known effect certainty'
      end
      true
    end

    def record_outcome(options, run_id, session_id, state, reason, primary: nil)
      ledger = options.respond_to?(:outcome_ledger) ? options.outcome_ledger : nil
      return nil if ledger.nil?

      record = OutcomeRecord.new(
        run_id: run_id, session_id: session_id, state: state, reason: reason,
        effect_certainty: EFFECT_UNKNOWN, retry_authorized: false
      )
      if ledger.respond_to?(:record_outcome)
        ledger.record_outcome(record)
      elsif ledger.respond_to?(:call)
        ledger.call(record)
      else
        raise ArgumentError, 'execution: outcome ledger must respond to record_outcome'
      end
      record
    rescue StandardError => error
      attach_secondary(primary, error) unless primary.nil?
      nil
    end

    def record_failure_outcome(options, run_id, session_id, error)
      code = Praxo.error_code(error)
      code = 'EXECUTION_INTERNAL' if code.empty?
      state = code == 'AGENT_CANCELLED' ? 'cancelled' : 'failed'
      record_outcome(options, run_id, session_id, state, code, primary: error)
    end

    def outcome(state:, reason: nil, effect_certainty: 'unknown',
                effect_verified: false, retry_safe: false)
      state = state.to_s
      effect_certainty = effect_certainty.to_s
      unless STATES.include?(state)
        raise ArgumentError, "invalid execution state: #{state}"
      end
      unless EFFECT_CERTAINTIES.include?(effect_certainty)
        raise ArgumentError, "invalid effect certainty: #{effect_certainty}"
      end
      retry_authorized = effect_verified == true && retry_safe == true &&
                         effect_certainty != 'unknown'
      Outcome.new(
        state: state,
        reason: reason,
        effect_certainty: effect_certainty,
        retry_authorized: retry_authorized
      )
    end

    def metric_labels(code:, category:, operation:, extra: {})
      labels = {
        'code' => code,
        'category' => category,
        'operation' => operation
      }
      (extra || {}).each_key do |key|
        name = key.to_s
        unless METRIC_LABEL_FIELDS.include?(name)
          raise ArgumentError, "invalid metric label: #{name}"
        end
      end
      (extra || {}).each { |key, value| labels[key.to_s] = value }
      labels
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
    private_class_method :monotonic_now
  end
end
