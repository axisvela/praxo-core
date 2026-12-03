require 'securerandom'

require_relative '../agent'

module Praxo
  module Adapters
    class KelivelaConfig
      attr_accessor :endpoint, :token, :template_id, :template_version, :ttl_seconds,
                    :capabilities, :network, :isolation, :cleanup

      def initialize(endpoint:, token:, template_id:, template_version:)
        @endpoint = endpoint
        @token = token
        @template_id = template_id
        @template_version = template_version
        @ttl_seconds = 60
        @capabilities = %w[files.read files.write commands.execute]
        @network = 'deny'
        @isolation = 'none'
        @cleanup = 'destroy'
      end

      def validate
        uri = URI.parse(endpoint)
        unless %w[https http].include?(uri.scheme)
          raise ArgumentError, 'endpoint must use https or loopback http'
        end
        if uri.scheme == 'http' && !loopback?(uri.host)
          raise ArgumentError, 'plain http is limited to loopback'
        end
        raise ArgumentError, 'token is required' if token.to_s.empty?
        if template_id.to_s.empty? || template_version.to_s.empty?
          raise ArgumentError, 'template id and version are required'
        end
        raise ArgumentError, 'cleanup must be destroy or detach' unless %w[destroy detach].include?(cleanup)
      end

      private

      def loopback?(host)
        host == 'localhost' || host == '::1' || host.to_s.start_with?('127.')
      end
    end

    class KelivelaSession
      attr_reader :id

      def initialize(client, sandbox, cleanup)
        @client = client
        @sandbox = sandbox
        @cleanup = cleanup
        @id = sandbox['id']
      end

      def read(path)
        @client.read_file(@id, path)[0]
      end

      def write(path, data)
        @client.write_file(@id, path, data)
      end

      def list(path = '')
        @client.list_entries(@id, path)
      end

      def delete(path, recursive = false)
        @client.delete_file(@id, path, recursive: recursive)
      end

      def execute(argv, cwd = '', timeout_ms = 30_000)
        raise ArgumentError, 'argv is required' if argv.empty?
        body = { 'kind' => 'command', 'argv' => argv, 'timeoutMs' => timeout_ms }
        body['dir'] = cwd unless cwd.to_s.empty?
        operation = @client.submit_operation(@id, SecureRandom.hex(8), body)
        operation = @client.wait_operation(operation['id'], (timeout_ms + 5000) / 1000.0)
        unless operation['state'] == 'succeeded'
          code = operation.dig('error', 'code') || 'UNAVAILABLE'
          raise Kelivela::APIError.new(0, code, "operation ended #{operation['state']}")
        end
        operation
      end

      def close
        return @sandbox if @cleanup == 'detach'

        @client.close_sandbox(@id, SecureRandom.hex(8))
        @client.wait_sandbox_closed(@id, 30)
      end

      def tools
        [
          Praxo::Agent::FuncTool.new('fs.read', 'Read a UTF-8 file from the remote sandbox.',
            ->(args) { { 'path' => args['path'], 'content' => read(args['path']) } }),
          Praxo::Agent::FuncTool.new('fs.write', 'Write a UTF-8 file in the remote sandbox.',
            ->(args) { write(args['path'], args['content']) }),
          Praxo::Agent::FuncTool.new('fs.list', 'List files in a remote sandbox directory.',
            ->(args) { { 'entries' => list(args['path'].to_s) } }),
          Praxo::Agent::FuncTool.new('fs.delete', 'Delete a file or directory in the remote sandbox.',
            lambda { |args|
              delete(args['path'], args['recursive'] == true)
              { 'path' => args['path'], 'status' => 'deleted' }
            }),
          Praxo::Agent::FuncTool.new('fs.execute', 'Execute a command in the remote sandbox.',
            lambda { |args|
              operation = execute(args['command'], args['cwd'].to_s, args['timeoutMs'] || 30_000)
              {
                'exitCode' => operation['exitCode'] || 0,
                'stdout' => operation['stdout'].to_s,
                'stderr' => operation['stderr'].to_s
              }
            })
        ]
      end
    end

    module Kelivela
      module_function

      def open(config, idempotency_key)
        config.validate
        raise ArgumentError, 'idempotencyKey is required' if idempotency_key.to_s.empty?

        client = ::Kelivela::Client.new(config.endpoint, config.token)
        sandbox = client.create_sandbox(idempotency_key, {
          'templateId' => config.template_id,
          'templateVersion' => config.template_version,
          'ttlSeconds' => config.ttl_seconds,
          'capabilities' => config.capabilities,
          'requirements' => { 'network' => config.network, 'isolation' => config.isolation }
        })
        sandbox = client.wait_sandbox(sandbox['id'], 30)
        raise ::Kelivela::APIError.new(0, 'UNAVAILABLE', "sandbox is #{sandbox['state']}") unless sandbox['state'] == 'ready'

        KelivelaSession.new(client, sandbox, config.cleanup)
      end

      def attach(config, sandbox_id)
        config.validate
        client = ::Kelivela::Client.new(config.endpoint, config.token)
        KelivelaSession.new(client, client.attach_sandbox(sandbox_id), config.cleanup)
      end
    end
  end
end
