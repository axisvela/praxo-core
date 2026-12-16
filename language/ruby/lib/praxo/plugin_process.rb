require 'json'
require 'open3'
require 'securerandom'
require 'timeout'

require_relative 'errors'

module Praxo
  class PluginCallError < StandardError
    CODES = %w[
      CAPABILITY_DENIED NOT_ACTIVE NOT_FOUND INVALID_REQUEST TIMEOUT INTERNAL CANCELED
    ].freeze

    attr_reader :code

    def initialize(code, message = '')
      @code = CODES.include?(code) ? code : 'INTERNAL'
      super(message.empty? ? code : message)
    end
  end

  class PluginProcessConfig
    attr_accessor :plugin_id, :path, :args, :dir, :env, :token, :token_env_var,
                  :start_timeout, :invoke_timeout, :grace_period, :max_frame

    def initialize(plugin_id:, path:, args: [], dir: nil, env: nil, token: '',
                   token_env_var: 'PRAXOVELA_PLUGIN_TOKEN',
                   start_timeout: 10.0, invoke_timeout: 30.0, grace_period: 5.0,
                   max_frame: 8 << 20)
      @plugin_id = plugin_id
      @path = path
      @args = args
      @dir = dir
      @env = env
      @token = token
      @token_env_var = token_env_var
      @start_timeout = start_timeout
      @invoke_timeout = invoke_timeout
      @grace_period = grace_period
      @max_frame = max_frame
    end
  end

  class PluginProcessHost
    PROTOCOL_VERSION = 1
    CONTROL_SERVICE = 'host.control'
    HEALTH_METHOD = 'health'
    SHUTDOWN_METHOD = 'shutdown'
    CANCEL_METHOD = 'cancel'

    attr_reader :config, :plugin_id

    def initialize(config)
      raise ArgumentError, 'plugin: PluginID is required' if config.plugin_id.to_s.empty?
      raise ArgumentError, 'plugin: path is required' if config.path.to_s.empty?

      @config = config
      @plugin_id = config.plugin_id
      @token = config.token.to_s.empty? ? SecureRandom.hex(32) : config.token
      @seq = 0
      @active = false
      @stderr = +''
      @responses = SizedQueue.new(64)
    end

    def active?
      @active
    end

    def stderr_text
      @stderr.dup
    end

    def start
      raise 'plugin: host already started' if @process

      base_environment = config.env || ENV.to_h.select do |key, _|
        %w[PATH Path SystemRoot WINDIR TEMP TMP].include?(key)
      end
      environment = base_environment.merge(config.token_env_var => @token)
      options = {}
      options[:chdir] = config.dir if config.dir
      options[:pgroup] = true unless RUBY_PLATFORM.match?(/mswin|mingw|cygwin/)
      @stdin, @stdout, @stderr_io, @wait = Open3.popen3(
        environment, config.path, *config.args, **options
      )
      @process = @wait
      @reader = Thread.new do
        begin
          @stdout.each_line("\n", config.max_frame + 2) do |line|
            if line.bytesize > config.max_frame + 1
              terminate
              break
            end
            begin
              @responses.push(line.strip, true)
            rescue ThreadError
              terminate
              @responses.clear
              @responses.push(nil, true) rescue nil
              break
            end
          end
        rescue IOError
          nil
        ensure
          begin
            @responses.push(nil, true)
          rescue ThreadError
            @responses.clear
            @responses.push(nil, true) rescue nil
          end
        end
      end
      @stderr_reader = Thread.new do
        begin
          loop do
            chunk = @stderr_io.read(4096)
            break if chunk.nil? || chunk.empty?
            if @stderr.bytesize < (16 << 10)
              @stderr << chunk.byteslice(0, (16 << 10) - @stderr.bytesize)
            end
          end
        rescue IOError
          nil
        end
      end
      call(CONTROL_SERVICE, HEALTH_METHOD, '', config.start_timeout)
      @active = true
    rescue StandardError
      terminate
      raise
    end

    def invoke(service, method, payload = '', timeout = nil)
      raise PluginCallError.new('NOT_ACTIVE', 'plugin: host is not active') unless @active

      call(service, method, payload, timeout || config.invoke_timeout)
    end

    def stop
      return unless @process

      begin
        call(CONTROL_SERVICE, SHUTDOWN_METHOD, '', config.grace_period) if @active
      rescue StandardError
        nil
      end
      @active = false
      begin
        Timeout.timeout(config.grace_period) { @wait.value }
      rescue Timeout::Error
        terminate
      end
      @process = nil
      @stdin = @stdout = @stderr_io = @wait = nil
      @reader&.kill
      @stderr_reader&.kill
    end

    private

    def call(service, method, payload, timeout)
      @seq += 1
      id = "req-#{@seq}"
      frame = {
        'id' => id,
        'version' => PROTOCOL_VERSION,
        'plugin_id' => config.plugin_id,
        'service' => service,
        'method' => method,
        'token' => @token,
        'payload' => [payload.to_s].pack('m0')
      }
      encoded = "#{JSON.generate(frame)}\n"
      raise PluginCallError.new('INVALID_REQUEST', 'plugin: request frame too large') if encoded.bytesize > config.max_frame

      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      write_frame(encoded, deadline)
      loop do
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if remaining <= 0
          send_cancel(id)
          terminate
          raise PluginCallError.new('TIMEOUT', 'plugin: invocation timed out')
        end
        begin
          line = Timeout.timeout(remaining) { @responses.pop }
        rescue Timeout::Error
          send_cancel(id)
          terminate
          raise PluginCallError.new('TIMEOUT', 'plugin: invocation timed out')
        end
        if line.nil?
          detail = stderr_text
          terminate
          raise PluginCallError.new('INTERNAL', detail.empty? ? 'plugin: process exited' : detail[0, 512])
        end
        response = begin
          JSON.parse(line)
        rescue JSON::ParserError
          next
        end
        next unless response['id'] == id

        unless response['ok'] == true
          raise PluginCallError.new(response['code'] || 'INTERNAL', response['message'] || '')
        end
        begin
          return (response['payload'] || '').unpack1('m0')
        rescue ArgumentError
          raise PluginCallError.new('INTERNAL', 'plugin: invalid payload')
        end
      end
    end

    def write_frame(data, deadline)
      writer = Thread.new do
        begin
          @stdin.write(data)
          @stdin.flush
          nil
        rescue StandardError => error
          error
        end
      end
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      if writer.join([remaining, 0].max).nil?
        terminate
        writer.kill
        raise PluginCallError.new('TIMEOUT', 'plugin: request write timed out')
      end
      error = writer.value
      raise PluginCallError.new('INTERNAL', 'plugin: write failed') if error
    end

    def send_cancel(id)
      frame = {
        'id' => id,
        'version' => PROTOCOL_VERSION,
        'plugin_id' => config.plugin_id,
        'service' => CONTROL_SERVICE,
        'method' => CANCEL_METHOD,
        'token' => @token
      }
      data = "#{JSON.generate(frame)}\n"
      writer = Thread.new do
        begin
          @stdin&.write(data)
          @stdin&.flush
        rescue StandardError
          nil
        end
      end
      writer.join(0.05)
      writer.kill
    rescue StandardError
      nil
    end

    def terminate
      @active = false
      begin
        pid = @wait&.pid
        if pid
          if RUBY_PLATFORM.match?(/mswin|mingw|cygwin/)
            Process.kill('KILL', pid)
          else
            Process.kill('KILL', -pid)
          end
        end
      rescue StandardError
        nil
      end
      [@stdin, @stdout, @stderr_io].each { |io| io&.close rescue nil }
    end
  end
end
