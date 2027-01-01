require_relative '../correlation_propagation'
require_relative '../errors'

module Praxo
  module Adapters
    class OtelTraceContext < Struct.new(:trace_id, :span_id, :flags, :tracestate, keyword_init: true)
    end

    class OtelW3CPropagator
      CONTEXT_KEY = :praxo_otel_trace_context
      private_constant :CONTEXT_KEY

      def inject(context = self.class.current)
        return {} unless context

        Correlation::Propagation.encode_observation(
          context.trace_id, context.span_id, context.flags || '01', context.tracestate
        )
      end

      def extract(headers)
        unless headers.is_a?(Hash) && headers.all? do |key, value|
          key.is_a?(String) && value.is_a?(String) && !/[\x00-\x1f\x7f]/.match?(value)
        end
          Praxo.error('AGENT_CORRELATION_INVALID', 'otel: invalid propagation headers')
        end
        lowered = {}
        headers.each do |key, value|
          name = key.downcase
          if %w[traceparent tracestate].include?(name) && lowered.key?(name)
            Praxo.error('AGENT_CORRELATION_INVALID', 'otel: duplicate propagation header')
          end
          lowered[name] = value
        end
        state = Correlation::Propagation.validate_tracestate(lowered['tracestate'])
        return nil unless lowered.key?('traceparent')

        parsed = Correlation::Propagation.validate_traceparent(lowered['traceparent'])
        OtelTraceContext.new(
          trace_id: parsed['traceId'].freeze, span_id: parsed['spanId'].freeze,
          flags: parsed['flags'].freeze,
          tracestate: state.empty? ? nil : Correlation::Propagation.normalize_tracestate(state).freeze
        ).freeze
      end

      def with_context(headers)
        context = extract(headers)
        previous = self.class.current
        Thread.current[CONTEXT_KEY] = context
        begin
          yield context
        ensure
          Thread.current[CONTEXT_KEY] = previous
        end
      end

      def self.current
        Thread.current[CONTEXT_KEY]
      end
    end
  end
end
