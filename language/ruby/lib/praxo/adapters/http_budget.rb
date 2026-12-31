require 'net/http'
require_relative '../errors'

module Praxo
  module Adapters
    module HttpBudget
      DEFAULT_LIMIT = 16 * 1024 * 1024
      STREAM_LIMIT = 64 * 1024 * 1024
      ERROR_LIMIT = 64 * 1024

      def self.perform(http, request, success_limit,
                        error_code = 'PROVIDER_HTTP',
                        error_message = 'provider response exceeds size limit')
        response = nil
        body = +''
        http.request(request) do |current|
          response = current
          if current.is_a?(Net::HTTPRedirection)
            Praxo.error(error_code, 'redirect refused: redirects are never followed')
          end
          limit = current.is_a?(Net::HTTPSuccess) ? success_limit : ERROR_LIMIT
          current.read_body do |chunk|
            append_chunk(body, chunk, limit, error_code, error_message)
          end
        end
        [response, body]
      end

      def self.append_chunk(body, chunk, limit,
                            error_code = 'PROVIDER_HTTP',
                            error_message = 'provider response exceeds size limit')
        if chunk.bytesize > limit - body.bytesize
          Praxo.error(error_code, error_message)
        end
        body << chunk
        body
      end
    end
  end
end
