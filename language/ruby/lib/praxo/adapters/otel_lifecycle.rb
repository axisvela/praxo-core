require 'securerandom'
require 'net/http'
require 'uri'
require_relative '../json'
require_relative 'http_budget'
require_relative 'otel_propagation'
require_relative 'otel_lifecycle_payload'

module Praxo
  module Adapters
    class OtelLifecycle
      include OtelLifecyclePayload

      def initialize(endpoint: 'http://127.0.0.1:4318/v1/traces',
                     metrics_endpoint: 'http://127.0.0.1:4318/v1/metrics',
                     service_name: 'praxo-core', transport: nil, timeout: 10,
                     include_correlation_ids: false, metrics_enabled: true,
                     traceparent: nil, tracestate: nil, links: nil,
                     mode: 'lifecycle-v1', max_pending: 1024)
        raise ArgumentError, 'otel: lifecycle mode must be lifecycle-v1' unless mode == 'lifecycle-v1'
        raise ArgumentError, 'otel: max_pending must be positive' unless max_pending.is_a?(Integer) && max_pending.positive?

        @endpoint, @metrics_endpoint = endpoint, metrics_endpoint
        @service_name = service_name.to_s.empty? ? 'praxo-core' : service_name
        @transport, @timeout, @links = transport, timeout, links
        @include_correlation_ids = include_correlation_ids == true
        @metrics_enabled = metrics_enabled == true
        @max_pending = max_pending
        @mutex, @flush_mutex = Mutex.new, Mutex.new
        @active, @queue, @dropped = {}, [], 0
        headers = {}
        headers['traceparent'] = traceparent unless traceparent.nil?
        headers['tracestate'] = tracestate unless tracestate.nil?
        @incoming = OtelW3CPropagator.new.extract(headers)
      end

      def observe_lifecycle(event)
        return unless Lifecycle::KINDS.include?(event.kind)

        links = event.phase == 'start' ? links_for(event) : []
        @mutex.synchronize do
          case event.phase
          when 'start' then start_span(event, links)
          when 'end' then end_span(event)
          end
        end
        nil
      rescue StandardError
        nil
      end

      def pending
        @mutex.synchronize { @queue.length }
      end

      def active_count
        @mutex.synchronize { @active.length }
      end

      def dropped
        @mutex.synchronize { @dropped }
      end

      def flush
        @flush_mutex.synchronize do
          sent = 0
          loop do
            request = @mutex.synchronize { @queue.first }
            break unless request

            url, body = request
            headers = { 'content-type' => 'application/json' }
            status, detail = @transport ? @transport.call(url, body, headers) : post(url, body, headers)
            unless (200...300).cover?(status.to_i)
              Praxo.error('OTEL_HTTP', "otel: HTTP #{status.to_i}: #{detail.to_s[0, 512]}")
            end
            @mutex.synchronize { @queue.shift }
            sent += 1
          end
          sent
        end
      end

      private

      def start_span(event, links)
        key = event_key(event)
        return if @active.key?(key)

        parent = parent_for(event)
        incoming = event.kind == 'run' ? (OtelW3CPropagator.current || @incoming) : nil
        trace_id = parent ? parent['traceId'] : incoming&.trace_id
        parent_id = parent ? parent['spanId'] : incoming&.span_id
        flags = parent ? parent['flags'] : (incoming&.flags || '01').to_i(16) & 1
        state = parent ? parent['traceState'] : incoming&.tracestate
        start = unix_nanos(event.at)
        span = {
          'traceId' => trace_id || nonzero_hex(16), 'spanId' => nonzero_hex(8),
          'name' => SPAN_NAMES.fetch(event.kind), 'kind' => 1, 'flags' => flags,
          'startTimeUnixNano' => start.to_s, 'attributes' => lifecycle_attributes(event)
        }
        span['parentSpanId'] = parent_id if parent_id
        span['traceState'] = state if state && !state.empty?
        span['links'] = links unless links.empty?
        @active[key] = [span, start]
      end

      def parent_for(event)
        kinds = case event.kind
                when 'modelAttempt' then ['modelAction']
                when 'toolAttempt' then ['toolAction']
                when 'policy' then %w[modelAction toolAction run]
                when 'modelAction', 'toolAction' then ['run']
                else []
                end
        kinds.each do |kind|
          active = @active[event_key(event, kind, event.action_id, '')]
          return active[0] if active
        end
        nil
      end

      def end_span(event)
        active = @active.delete(event_key(event))
        return unless active

        span, start = active
        span, outcome, error = terminal_span(span, event, start)
        enqueue(@endpoint, payload(:spans, [span]))
        return unless @metrics_enabled

        metrics = metrics_for(event, outcome, error, start, span['endTimeUnixNano'].to_i)
        enqueue(@metrics_endpoint, payload(:metrics, metrics)) unless metrics.empty?
      end

      def enqueue(url, payload)
        if @queue.length >= @max_pending
          @dropped += 1
          return
        end
        @queue << [url, Json.stringify(payload)]
      end

      def links_for(event)
        return [] unless @links.respond_to?(:call)

        Array(@links.call(event)).filter_map do |context|
          begin
            headers = context.is_a?(Hash) ? context : OtelW3CPropagator.new.inject(context)
            parsed = OtelW3CPropagator.new.extract(headers)
            next unless parsed

            link = { 'traceId' => parsed.trace_id, 'spanId' => parsed.span_id,
                     'flags' => parsed.flags.to_i(16) & 1 }
            link['traceState'] = parsed.tracestate if parsed.tracestate
            link
          rescue StandardError
            nil
          end
        end
      rescue StandardError
        []
      end

      def nonzero_hex(bytes)
        loop do
          value = SecureRandom.hex(bytes)
          return value unless /\A0+\z/.match?(value)
        end
      end

      def post(url, body, headers)
        uri = URI.parse(url)
        request = Net::HTTP::Post.new(uri)
        headers.each { |key, value| request[key] = value }
        request.body = body
        response, detail = Net::HTTP.start(
          uri.host, uri.port, use_ssl: uri.scheme == 'https',
          open_timeout: @timeout, read_timeout: @timeout, write_timeout: @timeout
        ) do |http|
          HttpBudget.perform(http, request, HttpBudget::DEFAULT_LIMIT,
                             'OTEL_HTTP', 'otel: HTTP response exceeds size limit')
        end
        [response.code.to_i, detail.to_s]
      end
    end
  end
end
