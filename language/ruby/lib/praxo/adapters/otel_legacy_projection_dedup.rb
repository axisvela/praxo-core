require_relative '../json'

module Praxo
  module Adapters
    class OtelLegacyProjectionDedup
      COVERED = %w[run.started run.completed run.failed tool.call].freeze

      def initialize(inner, skip_lifecycle_covered_events: false, max_seen: 1024)
        raise ArgumentError, 'otel: max_seen must be positive' unless max_seen.is_a?(Integer) && max_seen.positive?

        @inner, @skip, @max_seen = inner, skip_lifecycle_covered_events, max_seen
        @mutex, @seen = Mutex.new, {}
      end

      def emit(event)
        return if @skip && COVERED.include?(event.type)

        key = Json.stringify([event.session_id, event.run_id, event.type,
                              event.respond_to?(:at) ? event.at.to_s : '', event.data])
        send_event = @mutex.synchronize do
          next false if @seen.key?(key)

          @seen.shift if @seen.length >= @max_seen
          @seen[key] = true
        end
        @inner.emit(event) if send_event
      end
    end
  end
end
