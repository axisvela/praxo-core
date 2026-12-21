require 'net/http'
require 'uri'
require_relative '../models'
require_relative '../json'
require_relative '../errors'
require_relative '../sse'
require_relative 'http_budget'

module Praxo
  module Adapters
    # OpenAI-compatible chat completions adapter.
    #
    # transport is injectable for deterministic tests:
    #   ->(path, payload) { parsed_response_hash }
    class OpenAICompatible
      def initialize(base_url:, model:, api_key: nil, transport: nil,
                     stream_transport: nil, timeout: 60)
        @base_url = base_url.to_s.sub(%r{/$}, '')
        @model = model
        @api_key = api_key
        @transport = transport
        @stream_transport = stream_transport
        @timeout = timeout
      end

      def generate(request)
        payload = build_payload(request)
        data = @transport ? @transport.call('/chat/completions', payload) : post('/chat/completions', payload)
        parse_response(data)
      end

      def generate_stream(request, on_delta)
        payload = build_payload(request).merge(stream: true)
        text = @stream_transport ? @stream_transport.call('/chat/completions', payload) : post_stream('/chat/completions', payload)
        SSE.parse_response(text, on_delta)
      end

      private

      def build_payload(request)
        payload = {
          model: @model,
          messages: Array(request.messages).map { |message| message_payload(message) }
        }
        tools = Array(request.tools).map do |tool|
          {
            type: 'function',
            function: {
              name: tool.name,
              description: tool.description,
              parameters: tool.parameters || { type: 'object' }
            }
          }
        end
        payload[:tools] = tools unless tools.empty?
        payload[:tool_choice] = request.tool_choice if request.tool_choice
        payload[:temperature] = request.temperature if request.temperature
        payload[:response_format] = request.response_format if request.response_format
        payload
      end

      def message_payload(message)
        content = message.content
        if (content.nil? || content.empty?) && !Array(message.content_blocks).empty?
          content = Array(message.content_blocks)
                    .select { |block| block.type == 'text' && block.text }
                    .map(&:text)
                    .join
        end
        out = { role: message.role, content: content }
        if message.role == Models::ASSISTANT && !Array(message.tool_calls).empty?
          out[:tool_calls] = Array(message.tool_calls).map do |call|
            {
              id: call.id,
              type: 'function',
              function: {
                name: call.name,
                arguments: Json.stringify(call.arguments || {})
              }
            }
          end
        end
        out[:tool_call_id] = message.tool_id if message.role == Models::TOOL && message.tool_id
        out
      end

      def parse_response(data)
        choice = Array(data['choices']).first || {}
        message = choice['message'] || {}
        tool_calls = Array(message['tool_calls']).map do |call|
          function = call['function'] || {}
          arguments = function['arguments']
          arguments = Json.parse(arguments) if arguments.is_a?(String) && !arguments.empty?
          Models.tool_call(id: call['id'], name: function['name'], arguments: arguments || {})
        end
        usage = data['usage'] || {}
        Models.response(
          message: Models.message(
            role: Models::ASSISTANT,
            content: message['content'],
            tool_calls: tool_calls
          ),
          usage: Models.usage(
            input_tokens: usage['prompt_tokens'].to_i,
            output_tokens: usage['completion_tokens'].to_i
          ),
          finish_reason: choice['finish_reason']
        )
      end

      def post(path, payload)
        uri = URI.join(@base_url + '/', path.sub(%r{^/}, ''))
        request = Net::HTTP::Post.new(uri)
        request['Content-Type'] = 'application/json'
        request['Authorization'] = "Bearer #{@api_key}" if @api_key
        request.body = Json.stringify(payload)
        response, body = begin
          Net::HTTP.start(
            uri.host,
            uri.port,
            use_ssl: uri.scheme == 'https',
            open_timeout: @timeout,
            read_timeout: @timeout,
            write_timeout: @timeout
          ) { |http| HttpBudget.perform(http, request, HttpBudget::DEFAULT_LIMIT) }
        rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout
          Praxo.error('PROVIDER_HTTP', 'provider request timed out')
        rescue Praxo::Error
          raise
        rescue StandardError => error
          Praxo.error('PROVIDER_HTTP', "provider request failed: #{error.message}")
        end
        body = body.to_s
        unless response.is_a?(Net::HTTPSuccess)
          Praxo.error('PROVIDER_HTTP', "provider returned HTTP #{response.code}: #{body}")
        end
        Json.parse(body)
      end

      def post_stream(path, payload)
        uri = URI.join(@base_url + '/', path.sub(%r{^/}, ''))
        request = Net::HTTP::Post.new(uri)
        request['Content-Type'] = 'application/json'
        request['Accept'] = 'text/event-stream'
        request['Authorization'] = "Bearer #{@api_key}" if @api_key
        request.body = Json.stringify(payload)
        response, body = begin
          Net::HTTP.start(
            uri.host,
            uri.port,
            use_ssl: uri.scheme == 'https',
            open_timeout: @timeout,
            read_timeout: @timeout,
            write_timeout: @timeout
          ) { |http| HttpBudget.perform(http, request, HttpBudget::STREAM_LIMIT) }
        rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout
          Praxo.error('PROVIDER_HTTP', 'provider request timed out')
        rescue Praxo::Error
          raise
        rescue StandardError => error
          Praxo.error('PROVIDER_HTTP', "provider request failed: #{error.message}")
        end
        body = body.to_s
        unless response.is_a?(Net::HTTPSuccess)
          Praxo.error('PROVIDER_HTTP', "provider returned HTTP #{response.code}: #{body}")
        end
        body
      end
    end
  end
end
