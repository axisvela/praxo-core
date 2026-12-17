require 'net/http'
require_relative '../errors'

module Praxo
  module Adapters
    module HttpBudget
      DEFAULT_LIMIT = 16 * 1024 * 1024
      STREAM_LIMIT = 64 * 1024 * 1024
      ERROR_LIMIT = 64 * 1024

      def self.perform(http, request, success_limit)
        response = nil
        body = +''
        http.request(request) do |current|
          response = current
          limit = current.is_a?(Net::HTTPSuccess) ? success_limit : ERROR_LIMIT
          current.read_body do |chunk|
            append_chunk(body, chunk, limit)
          end
        end
        [response, body]
      end

      def self.append_chunk(body, chunk, limit)
        if chunk.bytesize > limit - body.bytesize
          Praxo.error('PROVIDER_HTTP', 'provider response exceeds size limit')
        end
        body << chunk
        body
      end
    end
  end
end
