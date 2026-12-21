require 'net/http'
require 'uri'
require_relative '../models'
require_relative '../json'
require_relative '../errors'
require_relative 'http_budget'

module Praxo
  module Adapters
    # Gemini generateContent adapter with an injectable transport.
    class Gemini
      DEFAULT_BASE_URL = 'https://generativelanguage.googleapis.com'

      def initialize(base_url: DEFAULT_BASE_URL, model:, api_key: nil,
                     max_output_tokens: 0, transport: nil, stream_transport: nil,
                     timeout: 60)
        @base_url = base_url.to_s.sub(%r{/$}, '')
        @model = model
        @api_key = api_key
        @max_output_tokens = max_output_tokens
        @transport = transport
        @stream_transport = stream_transport
        @timeout = timeout
      end

      def generate(request)
        Praxo.error('MODEL_CONFIG', 'gemini: API key is required') unless @api_key && !@api_key.empty?
        Praxo.error('MODEL_CONFIG', 'gemini: model is required') unless @model && !@model.empty?

        payload = build_payload(request)
        path = "/v1beta/models/#{URI.encode_www_form_component(@model)}:generateContent"
        data = @transport ? @transport.call(path, payload) : post(path, payload)
        parse_response(data)
      end

      def generate_stream(request, on_delta)
        Praxo.error('MODEL_CONFIG', 'gemini: API key is required') unless @api_key && !@api_key.empty?
        Praxo.error('MODEL_CONFIG', 'gemini: model is required') unless @model && !@model.empty?

        payload = build_payload(request)
        path = "/v1beta/models/#{URI.encode_www_form_component(@model)}:streamGenerateContent?alt=sse"
        text = if @stream_transport
                 @stream_transport.call(path, payload)
               else
                 post_stream(path, payload)
               end
        parse_stream(text, on_delta)
      end

      private

      def build_payload(request)
        system, contents = build_contents(request.messages)
        payload = { contents: contents }
        payload[:system_instruction] = { parts: system } unless system.empty?
        tools = Array(request.tools).map do |tool|
          {
            name: tool.name,
            description: tool.description,
            parameters: tool.parameters || { type: 'object', properties: {} }
          }
        end
        unless tools.empty?
          payload[:tools] = [{ functionDeclarations: tools }]
          payload[:toolConfig] = {
            functionCallingConfig: { mode: tool_mode(request.tool_choice) }
          }
        end
        if (request.temperature && request.temperature != 0) || @max_output_tokens.to_i.positive?
          payload[:generationConfig] = {
            temperature: request.temperature || 0,
            maxOutputTokens: @max_output_tokens
          }
        end
        payload
      end

      def build_contents(messages)
        system = []
        out = []
        pending = []
        names = {}
        flush = lambda do
          unless pending.empty?
            out << { role: 'user', parts: pending.dup }
            pending.clear
          end
        end
        Array(messages).each do |message|
          if message.role == Models::SYSTEM
            system << { text: message.content } if message.content && !message.content.empty?
            next
          end
          if message.role == Models::TOOL
            name = names[message.tool_id] || message.tool_id || 'tool'
            pending << {
              functionResponse: {
                name: name,
                response: { result: message.content || '' }
              }
            }
            next
          end
          flush.call
          parts = message_parts(message)
          unless parts.empty?
            out << {
              role: message.role == Models::ASSISTANT ? 'model' : 'user',
              parts: parts
            }
          end
          Array(message.tool_calls).each do |call|
            names[call.id] = call.name if call.id && !call.id.empty? && call.name && !call.name.empty?
          end
        end
        flush.call
        [system, out]
      end

      def message_parts(message)
        parts = []
        parts << { text: message.content } if message.content && !message.content.empty?
        Array(message.content_blocks).each do |block|
          if block.type == 'text' && block.text && !block.text.empty?
            parts << { text: block.text }
          end
        end
        Array(message.tool_calls).each do |call|
          parts << { functionCall: { name: call.name, args: call.arguments || {} } }
        end
        parts
      end

      def tool_mode(choice)
        case choice
        when 'required' then 'ANY'
        when 'none' then 'NONE'
        else 'AUTO'
        end
      end

      def parse_response(data)
        Praxo.error('MODEL_HTTP', "gemini: #{data['error']['message']}") if data['error']

        candidate = Array(data['candidates']).first
        Praxo.error('MODEL_HTTP', 'gemini: empty response') unless candidate

        text = +''
        calls = []
        Array((candidate['content'] || {})['parts']).each do |part|
          text << part['text'].to_s if part['text']
          call = part['functionCall']
          next unless call

          calls << Models.tool_call(
            id: "call-#{calls.length + 1}",
            name: call['name'] || '',
            arguments: call['args'] || {}
          )
        end
        usage = data['usageMetadata'] || {}
        Models.response(
          message: Models.message(
            role: Models::ASSISTANT,
            content: text,
            tool_calls: calls
          ),
          usage: Models.usage(
            input_tokens: usage['promptTokenCount'].to_i,
            output_tokens: usage['candidatesTokenCount'].to_i,
            cached_tokens: usage['cachedContentTokenCount'].to_i
          ),
          finish_reason: candidate['finishReason']
        )
      end

      def parse_stream(text, on_delta)
        content = +''
        calls = []
        input_tokens = 0
        output_tokens = 0
        cached_tokens = 0
        finish_reason = nil
        text.to_s.each_line do |raw|
          line = raw.strip
          next unless line.start_with?('data:')

          chunk_text = line[5..].to_s.strip
          next if chunk_text.empty? || chunk_text == '[DONE]'

          chunk = Json.parse(chunk_text)
          Praxo.error('MODEL_STREAM', "gemini: #{chunk.dig('error', 'message') || 'stream error'}") if chunk['error']

          usage = chunk['usageMetadata'] || {}
          input_tokens = usage['promptTokenCount'] if usage['promptTokenCount']
          output_tokens = usage['candidatesTokenCount'] if usage['candidatesTokenCount']
          cached_tokens = usage['cachedContentTokenCount'] if usage['cachedContentTokenCount']

          candidate = Array(chunk['candidates']).first
          next unless candidate

          finish_reason = candidate['finishReason'] if candidate['finishReason']
          Array((candidate['content'] || {})['parts']).each do |part|
            piece = part['text'].to_s
            if !piece.empty?
              content << piece
              on_delta.call(piece)
            end
            call = part['functionCall']
            next unless call

            calls << Models.tool_call(
              id: "call-#{calls.length + 1}",
              name: call['name'] || '',
              arguments: call['args'] || {}
            )
          end
        end
        Models.response(
          message: Models.message(
            role: Models::ASSISTANT,
            content: content,
            tool_calls: calls
          ),
          usage: Models.usage(
            input_tokens: input_tokens.to_i,
            output_tokens: output_tokens.to_i,
            cached_tokens: cached_tokens.to_i
          ),
          finish_reason: finish_reason
        )
      end

      def post_stream(path, payload)
        uri = URI.join(@base_url + '/', path.sub(%r{^/}, ''))
        request = Net::HTTP::Post.new(uri)
        request['Content-Type'] = 'application/json'
        request['Accept'] = 'text/event-stream'
        request['x-goog-api-key'] = @api_key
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

      def post(path, payload)
        uri = URI.join(@base_url + '/', path.sub(%r{^/}, ''))
        request = Net::HTTP::Post.new(uri)
        request['Content-Type'] = 'application/json'
        request['x-goog-api-key'] = @api_key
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
    end
  end
end
