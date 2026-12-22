require 'net/http'
require 'time'
require 'uri'
require_relative '../errors'
require_relative '../json'
require_relative 'http_budget'

module Praxo
  module Adapters
    class OtelSink
      MAX_BODY = 512

      def initialize(endpoint: 'http://127.0.0.1:4318/v1/traces',
                     service_name: 'praxo-core', transport: nil,
                     allowed_data_keys: [], include_correlation_ids: false,
                     timeout: 10)
        @endpoint = endpoint.to_s.empty? ? 'http://127.0.0.1:4318/v1/traces' : endpoint
        @service_name = service_name.to_s.empty? ? 'praxo-core' : service_name
        @transport = transport
        @allowed_data_keys = Array(allowed_data_keys).map(&:to_s)
        @include_correlation_ids = include_correlation_ids == true
        @timeout = timeout
      end

      def emit(event)
        now = Time.now.utc
        stamp = otel_stamp(event, now)
        nanos = now.to_i * 1_000_000_000 + now.nsec
        data = event.data || {}
        key = [event.session_id, event.run_id, event.type,
               Json.stringify(data)].join('|')
        trace_id = [2166136261, 3307539480, 1540483477, 2807494644]
                   .map { |seed| hex32(fnv1a(key, seed)) }.join
        span_key = "#{key}|span"
        span_id = [2166136261, 3307539480]
                  .map { |seed| hex32(fnv1a(span_key, seed)) }.join
        attributes = [attribute('praxo.event.type', event.type)]
        if @include_correlation_ids
          if event.session_id && !event.session_id.empty?
            attributes << attribute('praxo.session.id', event.session_id)
          end
          if event.run_id && !event.run_id.empty?
            attributes << attribute('praxo.run.id', event.run_id)
          end
        end
        attributes << attribute('praxo.event.at', stamp)
        @allowed_data_keys.each do |name|
          next unless data.key?(name)

          attributes << attribute("praxo.event.data.#{name}", otel_text(data[name]))
        end
        payload = {
          'resourceSpans' => [{
            'resource' => {
              'attributes' => [attribute('service.name', @service_name)]
            },
            'scopeSpans' => [{
              'scope' => { 'name' => 'praxo-core' },
              'spans' => [{
                'traceId' => trace_id,
                'spanId' => span_id,
                'name' => "praxo.#{event.type}",
                'kind' => 1,
                'startTimeUnixNano' => nanos.to_s,
                'endTimeUnixNano' => nanos.to_s,
                'attributes' => attributes
              }]
            }]
          }]
        }
        body = Json.stringify(payload)
        headers = { 'content-type' => 'application/json' }
        status, response_body = @transport ? @transport.call(@endpoint, body, headers) : post(body, headers)
        return if status.to_i >= 200 && status.to_i < 300

        bounded = response_body.to_s[0, MAX_BODY]
        Praxo.error('OTEL_HTTP', "otel: HTTP #{status}: #{bounded}")
      end

      private

      def otel_stamp(event, now)
        if event.respond_to?(:at) && event.at
          event.at.to_s
        else
          now.iso8601(9)
        end
      end

      def attribute(key, value)
        { 'key' => key, 'value' => { 'stringValue' => value.to_s } }
      end

      def otel_text(value)
        value.is_a?(String) ? value : Json.stringify(value)
      end

      def fnv1a(text, seed)
        value = seed & 0xFFFFFFFF
        text.to_s.bytes.each do |byte|
          value ^= byte
          value = (value * 16_777_619) & 0xFFFFFFFF
        end
        value
      end

      def hex32(value)
        format('%08x', value & 0xFFFFFFFF)
      end

      def post(body, headers)
        uri = URI.parse(@endpoint)
        request = Net::HTTP::Post.new(uri)
        headers.each { |key, value| request[key] = value }
        request.body = body
        response, response_body = Net::HTTP.start(
          uri.host,
          uri.port,
          use_ssl: uri.scheme == 'https',
          open_timeout: @timeout,
          read_timeout: @timeout,
          write_timeout: @timeout
        ) do |http|
          HttpBudget.perform(
            http, request, HttpBudget::DEFAULT_LIMIT,
            'OTEL_HTTP', 'otel: HTTP response exceeds size limit'
          )
        end
        [response.code.to_i, response_body.to_s]
      rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout
        Praxo.error('OTEL_HTTP', 'otel: request timed out')
      rescue Praxo::Error
        raise
      rescue StandardError => error
        Praxo.error('OTEL_HTTP', "otel: request failed: #{error.message}")
      end
    end

    class OtelMetrics
      MAX_BODY = 512

      def initialize(endpoint: 'http://127.0.0.1:4318/v1/metrics',
                     service_name: 'praxo-core', transport: nil,
                     timeout: 10)
        @endpoint = endpoint.to_s.empty? ? 'http://127.0.0.1:4318/v1/metrics' : endpoint
        @service_name = service_name.to_s.empty? ? 'praxo-core' : service_name
        @transport = transport
        @timeout = timeout
      end

      def record_failure(labels)
        bounded = validate_labels(labels)
        now = Time.now.utc
        nanos = now.to_i * 1_000_000_000 + now.nsec
        stamp = nanos.to_s
        attributes = %w[code category operation].map do |key|
          { 'key' => key, 'value' => { 'stringValue' => bounded[key] } }
        end
        point = {
          'attributes' => attributes,
          'startTimeUnixNano' => stamp,
          'timeUnixNano' => stamp,
          'asInt' => '1'
        }
        metric = {
          'name' => 'praxo.execution.failures',
          'description' => 'Execution failures with bounded classification labels',
          'unit' => '{failure}',
          'sum' => {
            'dataPoints' => [point],
            'aggregationTemporality' => 2,
            'isMonotonic' => true
          }
        }
        payload = {
          'resourceMetrics' => [{
            'resource' => {
              'attributes' => [
                { 'key' => 'service.name',
                  'value' => { 'stringValue' => @service_name } }
              ]
            },
            'scopeMetrics' => [{
              'scope' => { 'name' => 'praxo-core' },
              'metrics' => [metric]
            }]
          }]
        }
        body = Json.stringify(payload)
        headers = { 'content-type' => 'application/json' }
        status, response_body = @transport ? @transport.call(@endpoint, body, headers) : post(body, headers)
        return if status.to_i >= 200 && status.to_i < 300

        bounded_body = response_body.to_s[0, MAX_BODY]
        Praxo.error('OTEL_HTTP', "otel: HTTP #{status}: #{bounded_body}")
      end

      private

      def validate_labels(labels)
        raise ArgumentError, 'execution: metric labels must be a Hash' unless labels.is_a?(Hash)

        allowed = %w[code category operation]
        labels.each_key do |key|
          name = key.to_s
          unless allowed.include?(name)
            raise ArgumentError, "execution: unbounded metric label: #{name}"
          end
        end
        bounded = {}
        allowed.each do |field|
          value = labels.key?(field) ? labels[field] : labels[field.to_sym]
          unless value.is_a?(String) && !value.empty?
            raise ArgumentError, "execution: missing metric label: #{field}"
          end
          bounded[field] = value
        end
        bounded
      end

      def post(body, headers)
        uri = URI.parse(@endpoint)
        request = Net::HTTP::Post.new(uri)
        headers.each { |key, value| request[key] = value }
        request.body = body
        response, response_body = Net::HTTP.start(
          uri.host,
          uri.port,
          use_ssl: uri.scheme == 'https',
          open_timeout: @timeout,
          read_timeout: @timeout,
          write_timeout: @timeout
        ) do |http|
          HttpBudget.perform(
            http, request, HttpBudget::DEFAULT_LIMIT,
            'OTEL_HTTP', 'otel: HTTP response exceeds size limit'
          )
        end
        [response.code.to_i, response_body.to_s]
      rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout
        Praxo.error('OTEL_HTTP', 'otel: request timed out')
      rescue Praxo::Error
        raise
      rescue StandardError => error
        Praxo.error('OTEL_HTTP', "otel: request failed: #{error.message}")
      end
    end
  end
end
