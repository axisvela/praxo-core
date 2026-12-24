require 'json'
require 'timeout'
require 'thread'

module Contract04Support
  module_function

  def spec_root
    if ENV['PRAXO_SPEC_ROOT'] && File.file?(File.join(ENV['PRAXO_SPEC_ROOT'], 'proposals/0.4.0/config-manifest.json'))
      return File.realpath(ENV['PRAXO_SPEC_ROOT'])
    end
    directory = __dir__
    loop do
      candidate = File.join(directory, 'spec')
      return File.realpath(candidate) if File.file?(File.join(candidate, 'proposals/0.4.0/config-manifest.json'))

      parent = File.dirname(directory)
      break if parent == directory

      directory = parent
    end
    raise 'unable to locate spec fixtures for Contract04 tests'
  end

  def proposal_root
    File.join(spec_root, 'proposals/portable-config')
  end

  def spec04_root
    File.join(spec_root, 'proposals/0.4.0')
  end

  def read_json(path)
    JSON.parse(File.read(path, encoding: 'UTF-8'))
  end

  def check(condition, message = 'check failed')
    raise message unless condition
  end

  def capture_error(klass = StandardError)
    yield
    raise "expected #{klass} to be raised"
  rescue klass => error
    error
  end

  def timeout_after(seconds, label = 'operation timed out')
    Timeout.timeout(seconds, Timeout::Error, label) { yield }
  end

  def queue_take(queue, seconds = 3.0)
    timeout_after(seconds, 'queue take timed out') { queue.pop }
  end

  def text_response(text)
    Praxo::Models.response(message: Praxo::Models.message_assistant(text))
  end

  def tool_response(name, id: 'c1', arguments: {})
    Praxo::Models.response(
      message: Praxo::Models.message_assistant('', [Praxo::Models.tool_call(id: id, name: name, arguments: arguments)])
    )
  end

  def deep_copy(value)
    case value
    when Hash then value.each_with_object({}) { |(k, v), out| out[k] = deep_copy(v) }
    when Array then value.map { |item| deep_copy(item) }
    when String then value.dup
    else value
    end
  end

  class OwnedTransport
    attr_reader :name, :log

    def initialize(log, name, close_delay: 0.0, fail_close: false, close_gate: nil)
      @log = log
      @name = name
      @close_delay = close_delay
      @fail_close = fail_close
      @close_gate = close_gate
      @closes = 0
      @mutex = Mutex.new
    end

    def close
      count = @mutex.synchronize { @closes += 1 }
      raise "transport closed more than once: #{@name}" if count > 1

      @close_gate.pop if @close_gate
      sleep @close_delay if @close_delay.positive?
      @log << "close:#{@name}"
      raise RuntimeError, 'SECRET transport close detail' if @fail_close

      nil
    end

    def closes
      @mutex.synchronize { @closes }
    end
  end

  class FakeInstaller
    attr_accessor :fail_plan, :fail_verify, :fail_activate, :mismatch, :partial_install, :block_cleanup
    attr_reader :log

    def initialize(log)
      @log = log
      @fail_plan = nil
      @fail_verify = nil
      @fail_activate = nil
      @mismatch = nil
      @partial_install = nil
      @block_cleanup = false
    end

    def plan(id, _config)
      @log << "plan:#{id}"
      raise RuntimeError, 'plan unavailable' if @fail_plan == id

      plan = Praxo::Contract04::ExtensionPlan.new(id, '1.0.0', 'sha256:test')
      if @mismatch == id
        return Praxo::Contract04::ExtensionPlan.new('wrong.id.v1', '1.0.0', 'sha256:test')
      end
      plan
    end

    def verify(plan)
      @log << "verify:#{plan.id}"
      raise RuntimeError, 'digest mismatch' if @fail_verify == plan.id

      true
    end

    def install(plan)
      @log << "install:#{plan.id}"
      if @partial_install == plan.id
        raise Praxo::Contract04::PartialResourceError.new(plan.id)
      end
      return nil if @fail_activate == "install-#{plan.id}"

      plan.id
    end

    def activate(installed)
      @log << "activate:#{installed}"
      raise RuntimeError, 'activate failed' if @fail_activate == installed

      nil
    end

    def cleanup(installed)
      @log << "cleanup:#{installed}"
      sleep 30 if @block_cleanup

      nil
    end
  end

  class HostModel
    attr_reader :calls

    def initialize(script = nil, &block)
      @script = script
      @block = block
      @calls = 0
      @mutex = Mutex.new
    end

    def generate(request)
      @mutex.synchronize { @calls += 1 }
      return @block.call(request) if @block
      return Praxo::Models.response(message: Praxo::Models.message_assistant('done')) if @script.nil?

      @mutex.synchronize do
        step = @script.shift
        return Praxo::Models.response(message: Praxo::Models.message_assistant('done')) if step.nil?
        return step if step.is_a?(Praxo::Models::Response)

        Praxo::Models.response(message: Praxo::Models.message_assistant(step))
      end
    end
  end

  class HostTool
    attr_reader :name, :description

    def initialize(name, counter, fail_with: nil, &block)
      @name = name
      @description = name
      @counter = counter
      @fail_with = fail_with
      @block = block
    end

    def invoke(arguments)
      @counter << [@name, Contract04Support.deep_copy(arguments)]
      raise @fail_with if @fail_with

      return @block.call(arguments) if @block

      'tool-ok'
    end
  end
end
