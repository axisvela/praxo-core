module Praxo
  module Agent
    module RuntimeHelpers
      private

      def with_run_correlation(run_id, session_id)
        parent = ExecutionCorrelation.current
        root_run_id =
          if parent && !parent.root_run_id.to_s.empty?
            parent.root_run_id
          elsif parent
            parent.run_id
          else
            run_id
          end
        correlation = ExecutionCorrelation.new(
          run_id: run_id, root_run_id: root_run_id,
          parent_run_id: parent ? parent.run_id : '', session_id: session_id
        )
        with_correlation(correlation) { yield correlation }
      end

      def with_correlation(correlation)
        key = ExecutionCorrelation::CORRELATION_KEY
        previous = Thread.current[key]
        Thread.current[key] = correlation
        yield
      ensure
        Thread.current[key] = previous
      end

      def before_run(options, entered, run_id, prompt)
        state = { run_id: run_id, prompt: prompt }
        options.middleware.each do |middleware|
          entered << middleware
          middleware.before_run(state) if middleware.respond_to?(:before_run)
        end
      end

      def after_run(options, entered, result, error)
        first_error = nil
        entered.each do |middleware|
          next unless middleware.respond_to?(:after_run)
          begin
            middleware.after_run(result, error)
          rescue StandardError => caught
            first_error = first_error ? Execution.attach_secondary(first_error, caught) : caught
          end
        end
        first_error
      end

      def authorize(options, action)
        return unless options.policy
        decision = options.policy.call(action)
        valid = decision.respond_to?(:allowed) &&
                (decision.allowed == true || decision.allowed == false)
        if valid && decision.respond_to?(:reason)
          valid = decision.reason.nil? || decision.reason.is_a?(String)
        end
        Praxo.error('POLICY_ERROR', 'policy: invalid authorization decision') unless valid
        Praxo.error('AGENT_POLICY_DENIED', 'policy denied the action') unless decision.allowed == true
      end

      def emit(options, type, session_id, run_id, data = nil)
        return unless options.events
        options.events.emit(Models.event(
          type: type, session_id: session_id, run_id: run_id, data: data
        ))
      end
    end
  end
end
