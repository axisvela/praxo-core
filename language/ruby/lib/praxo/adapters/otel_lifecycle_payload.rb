require_relative '../lifecycle'

module Praxo
  module Adapters
    module OtelLifecyclePayload
      SPAN_NAMES = {
        'run' => 'agent.run', 'policy' => 'policy.evaluate',
        'modelAction' => 'model.generate', 'modelAttempt' => 'model.attempt',
        'toolAction' => 'tool.invoke', 'toolAttempt' => 'tool.attempt'
      }.freeze
      CORRELATION_FIELDS = {
        'session' => :session_id, 'run' => :run_id, 'root_run' => :root_run_id,
        'parent_run' => :parent_run_id, 'action' => :action_id, 'attempt' => :attempt_id
      }.freeze

      private

      def attribute(key, value)
        { 'key' => key, 'value' => { 'stringValue' => value.to_s } }
      end

      def event_key(event, kind = event.kind, action = event.action_id, attempt = event.attempt_id)
        action, attempt = '', '' if kind == 'run'
        attempt = '' if %w[modelAction toolAction].include?(kind)
        [kind, event.run_id.to_s, action.to_s, attempt.to_s].freeze
      end

      def lifecycle_attributes(event)
        result = [
          attribute('praxo.lifecycle.kind', event.kind),
          attribute('praxo.lifecycle.mode', 'lifecycle-v1')
        ]
        if @include_correlation_ids
          CORRELATION_FIELDS.each do |name, field|
            value = event.public_send(field).to_s
            result << attribute("praxo.#{name}.id", value) unless value.empty?
          end
        end
        result
      end

      def bounded_error(event)
        return nil unless event.error

        code = event.error.code
        if Lifecycle::KNOWN_ERRORS.key?(code)
          category, operation = Lifecycle::KNOWN_ERRORS[code]
        elsif %w[AGENT_CANCELLED AGENT_DEADLINE_EXCEEDED].include?(code)
          category, operation = 'lifecycle', Lifecycle::OPERATIONS.fetch(event.kind)
        else
          code, category, operation = 'EXECUTION_INTERNAL', 'internal', 'run.execute'
        end
        { 'code' => code, 'category' => category, 'operation' => operation }
      end

      def terminal_span(span, event, start)
        span = span.dup
        outcome = Lifecycle::OUTCOMES.include?(event.outcome) ? event.outcome : 'unknown'
        error = bounded_error(event)
        attributes = span['attributes'].dup
        attributes << attribute('praxo.outcome', outcome)
        error&.each { |key, value| attributes << attribute("praxo.error.#{key}", value) }
        span['attributes'] = attributes
        span['endTimeUnixNano'] = [start, unix_nanos(event.at)].max.to_s
        status = case outcome
                 when 'completed' then { 'code' => 1 }
                 when 'failed', 'timeout', 'cancelled'
                   fallback = { 'failed' => 'EXECUTION_FAILED', 'timeout' => 'AGENT_DEADLINE_EXCEEDED',
                                'cancelled' => 'AGENT_CANCELLED' }.fetch(outcome)
                   { 'code' => 2, 'message' => error ? error['code'] : fallback }
                 else { 'code' => 0 }
                 end
        span['status'] = status
        [span, outcome, error]
      end

      def metrics_for(event, outcome, error, start, finish)
        labels = { 'outcome' => outcome }
        if event.kind == 'run'
          labels.merge!(error) if error
          [
            metric('praxo.execution.runs', '{run}', labels, finish),
            metric('praxo.execution.run.duration', 's', labels, finish,
                   [0, finish - start].max / 1_000_000_000.0)
          ]
        elsif %w[modelAttempt toolAttempt].include?(event.kind)
          [metric('praxo.execution.attempts', '{attempt}', labels.merge('kind' => event.kind), finish)]
        else
          []
        end
      end

      def metric(name, unit, labels, finish, duration = nil)
        point = { 'attributes' => labels.map { |key, value| attribute(key, value) },
                  'startTimeUnixNano' => finish.to_s, 'timeUnixNano' => finish.to_s }
        aggregation = { 'dataPoints' => [point], 'aggregationTemporality' => 2 }
        if duration.nil?
          point['asInt'] = '1'
          aggregation['isMonotonic'] = true
        else
          point['count'], point['sum'] = '1', duration
        end
        { 'name' => name, 'unit' => unit, duration.nil? ? 'sum' : 'histogram' => aggregation }
      end

      def payload(kind, entries)
        resource_key, scope_key, item_key = kind == :spans ?
          %w[resourceSpans scopeSpans spans] : %w[resourceMetrics scopeMetrics metrics]
        { resource_key => [{
          'resource' => { 'attributes' => [attribute('service.name', @service_name)] },
          scope_key => [{ 'scope' => { 'name' => 'praxo-core' }, item_key => entries }]
        }] }
      end

      def unix_nanos(at)
        at.to_i * 1_000_000_000 + at.nsec
      end
    end
    private_constant :OtelLifecyclePayload
  end
end
