require_relative 'errors'
require_relative 'execution_correlation'

module Praxo
  module Lifecycle
    KINDS = %w[run policy modelAction modelAttempt toolAction toolAttempt].freeze
    OUTCOMES = %w[completed policy-denied failed cancelled timeout unknown].freeze
    class Event < Struct.new(
      :kind, :phase, :run_id, :root_run_id, :parent_run_id, :session_id,
      :action_id, :attempt_id, :at, :outcome, :error, keyword_init: true
    )
    end
    class ErrorClass < Struct.new(:code, :category, :operation, keyword_init: true)
    end
    OPERATIONS = {
      'run' => 'run.execute', 'policy' => 'policy.authorize',
      'modelAction' => 'model.generate', 'modelAttempt' => 'model.generate',
      'toolAction' => 'tool.invoke', 'toolAttempt' => 'tool.invoke'
    }.freeze
    KNOWN_ERRORS = {
      'AGENT_POLICY_DENIED' => %w[governance policy.authorize],
      'AGENT_APPROVAL_DENIED' => %w[governance approval.decide],
      'POLICY_ERROR' => %w[governance policy.authorize],
      'AGENT_POLICY_FAILED' => %w[governance policy.authorize],
      'AGENT_MODEL_FAILED' => %w[model model.generate],
      'TOOL_INVOCATION_FAILED' => %w[tool tool.invoke],
      'TOOL_NOT_FOUND' => %w[tool tool.resolve],
      'AGENT_TOOL_NOT_ALLOWED' => %w[governance tool.authorize],
      'AGENT_TOOL_NOT_SELECTED' => %w[governance tool.authorize],
      'AGENT_MAX_STEPS' => %w[resource run.execute],
      'AGENT_MAX_TOKENS' => %w[resource run.execute],
      'AGENT_CONTEXT_BUDGET' => %w[resource context.prepare],
      'AGENT_MODEL_CALL_LIMIT' => %w[resource model.generate],
      'AGENT_TOOL_CALL_LIMIT' => %w[resource tool.invoke],
      'AGENT_INTERRUPT_UNHANDLED' => %w[configuration approval.decide],
      'AGENT_INTERRUPT_DECISION_INVALID' => %w[governance approval.decide]
    }.freeze
    CONTEXT_KEY = :praxo_lifecycle_context
    ACTION_KEY = :praxo_lifecycle_action
    private_constant :CONTEXT_KEY, :ACTION_KEY

    class RunState
      attr_reader :observer

      def initialize(observer, run_id, session_id)
        @observer = observer
        correlation = ExecutionCorrelation.current
        @identity = {
          run_id: run_id.to_s.dup.freeze,
          root_run_id: (correlation&.root_run_id || run_id).to_s.dup.freeze,
          parent_run_id: correlation&.parent_run_id.to_s.dup.freeze,
          session_id: session_id.to_s.dup.freeze
        }.freeze
        @mutex = Mutex.new
        @sequence = 0
        @active = {}
      end

      def next_id(kind)
        @mutex.synchronize do
          @sequence += 1
          "#{@identity[:run_id]}:#{kind}:#{@sequence}".freeze
        end
      end

      def start(kind, action_id, attempt_id)
        event = Event.new(**@identity, kind: kind.freeze, phase: 'start'.freeze,
                          action_id: action_id.to_s.dup.freeze,
                          attempt_id: attempt_id.to_s.dup.freeze, at: Time.now.utc.freeze).freeze
        @mutex.synchronize { @active[[kind, action_id, attempt_id]] = event }
        notify(event)
      end

      def finish(kind, action_id, attempt_id, error = nil)
        started = @mutex.synchronize { @active.delete([kind, action_id, attempt_id]) }
        return unless started

        notify(Event.new(**started.to_h.merge(
          phase: 'end'.freeze, at: Time.now.utc.freeze,
          outcome: error ? Lifecycle.outcome(error) : 'completed',
          error: error ? Lifecycle.classify(error, kind) : nil
        )).freeze)
      end

      def finish_run(error = nil)
        pending = @mutex.synchronize { @active.keys.reject { |key| key[0] == 'run' } }
        pending.reverse_each { |kind, action_id, attempt_id| finish(kind, action_id, attempt_id, error) }
        finish('run', '', '', error)
      end

      private

      def notify(event)
        if @observer.respond_to?(:observe_lifecycle)
          @observer.observe_lifecycle(event)
        elsif @observer.respond_to?(:call)
          @observer.call(event)
        end
      rescue StandardError
        nil
      end
    end
    private_constant :RunState

    module_function

    def current
      Thread.current[CONTEXT_KEY]
    end

    def with_context(state)
      previous = current
      previous_action = Thread.current[ACTION_KEY]
      Thread.current[CONTEXT_KEY] = state
      Thread.current[ACTION_KEY] = ''
      yield
    ensure
      Thread.current[CONTEXT_KEY] = previous
      Thread.current[ACTION_KEY] = previous_action
    end

    def with_run(observer, run_id, session_id)
      state = observer ? RunState.new(observer, run_id, session_id) : nil
      with_context(state) { yield }
    end

    def action_id
      Thread.current[ACTION_KEY].to_s
    end

    def with_action(id)
      previous = Thread.current[ACTION_KEY]
      Thread.current[ACTION_KEY] = id
      yield
    ensure
      Thread.current[ACTION_KEY] = previous
    end

    def span(kind)
      state = current
      return yield unless state

      id = action_id
      attempt = %w[policy modelAttempt toolAttempt].include?(kind) ? state.next_id(kind) : ''
      state.start(kind, id, attempt)
      begin
        value = yield
      rescue StandardError => error
        state.finish(kind, id, attempt, error)
        raise
      else
        state.finish(kind, id, attempt)
        value
      end
    end

    def outcome(error)
      case Praxo.error_code(error)
      when 'AGENT_POLICY_DENIED', 'AGENT_APPROVAL_DENIED' then 'policy-denied'
      when 'AGENT_CANCELLED' then 'cancelled'
      when 'AGENT_DEADLINE_EXCEEDED' then 'timeout'
      else 'failed'
      end
    end

    def classify(error, kind)
      code = Praxo.error_code(error)
      operation = OPERATIONS.fetch(kind, 'run.execute')
      if KNOWN_ERRORS.key?(code)
        category, operation = KNOWN_ERRORS[code]
      elsif %w[AGENT_CANCELLED AGENT_DEADLINE_EXCEEDED].include?(code)
        category = 'lifecycle'
      else
        code, category = case kind
                         when 'policy' then %w[AGENT_POLICY_FAILED governance]
                         when 'modelAction', 'modelAttempt' then %w[AGENT_MODEL_FAILED model]
                         when 'toolAction', 'toolAttempt' then %w[TOOL_INVOCATION_FAILED tool]
                         else %w[EXECUTION_INTERNAL internal]
                         end
      end
      ErrorClass.new(code: code.dup.freeze, category: category.freeze, operation: operation.freeze).freeze
    end
  end
end
