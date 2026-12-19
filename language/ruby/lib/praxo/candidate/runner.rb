module Praxo
  module Candidate
    class Runner
      def initialize(options)
        @options = options
        @assembly_error = nil
        @assembly_tools = nil
        @assembly_specs = []
        begin
          if options.is_a?(Options)
            registry = options.tools
            if registry
              specs = registry.specs
              tools = {}
              copied = specs.map do |spec|
                name = spec.name
                tools[name] = registry.get(name)
                copy(spec)
              end.sort_by(&:name).freeze
              @assembly_tools = tools.freeze
              @assembly_specs = copied
            end
            @assembly_scope = if options.allow_all_tools == true && options.allowed_tools.nil?
                                copy(@assembly_specs.map(&:name))
                              else
                                [].freeze
                              end
          else
            @assembly_scope = [].freeze
          end
        rescue StandardError => error
          @assembly_error = error
          @assembly_scope = [].freeze
          @assembly_tools = nil
          @assembly_specs = []
        end
      end

      def run(session, prompt)
        Boundary.call('run.execute') do
          effective = Boundary.call('run.validate') { snapshot }
          Execution.new(effective).run(session, prompt)
        end
      end

      private

      def snapshot
        source = @options
        Praxo.error('AGENT_INVALID_OPTIONS', 'candidate options required') unless source.is_a?(Options)
        Praxo.error('AGENT_MODEL_REQUIRED', 'model required') unless source.model
        [source.allow_no_policy, source.allow_all_tools].each do |flag|
          Praxo.error('AGENT_INVALID_OPTIONS', 'opt-out must be boolean') unless flag == true || flag == false
        end
        if source.policy.nil? && (!source.allow_no_policy || source.require_policy)
          Praxo.error('AGENT_POLICY_REQUIRED', 'policy required')
        end
        if source.allowed_tools.nil? && (!source.allow_all_tools || source.require_tool_scope)
          Praxo.error('AGENT_TOOL_SCOPE_REQUIRED', 'scope required')
        end
        if source.allow_all_tools && !source.allowed_tools.nil?
          Praxo.error('AGENT_INVALID_OPTIONS', 'scope conflicts with all-tools opt-out')
        end
        unless source.allowed_tools.nil? || (source.allowed_tools.is_a?(Array) &&
               source.allowed_tools.all? { |name| name.is_a?(String) && !name.empty? })
          Praxo.error('AGENT_INVALID_OPTIONS', 'scope must contain tool names')
        end
        raise @assembly_error if @assembly_error
        effective = source.dup
        %i[system_prompt tool_choice allowed_tools interrupt_on].each do |name|
          effective.public_send("#{name}=", copy(source.public_send(name)))
        end
        registry = source.tools
        names = source.allowed_tools || @assembly_scope
        effective.allowed_tools = copy(names)
        if @assembly_tools
          tools = {}
          effective.allowed_tools.each do |name|
            tools[name] = @assembly_tools[name] if @assembly_tools.key?(name)
          end
          specs = copy(@assembly_specs.select { |spec| effective.allowed_tools.include?(spec.name) })
          effective.tools = RegistrySnapshot.new(tools, specs)
        elsif registry
          effective.tools = RegistrySnapshot.new({}, [])
        end
        effective.model = ModelBoundary.new(source.model)
        if source.on_delta
          delta_handler = source.on_delta
          effective.on_delta = ->(delta) { Boundary.call('stream.deliver') { delta_handler.call(delta) } }
        end
        if source.on_tool_result
          tool_result_handler = source.on_tool_result
          effective.on_tool_result = lambda do |call, value, error|
            Boundary.call('hook.invoke') { tool_result_handler.call(call, value, error) }
          end
        end
        effective.model_middleware = source.model_middleware.map do |factory|
          model_middleware_proxy(factory)
        end.freeze
        %i[on_interrupt on_interrupt_decision].each do |name; handler|
          handler = source.public_send(name)
          next unless handler
          effective.public_send("#{name}=", ->(interrupt) { Boundary.call('hook.invoke') { handler.call(interrupt) } })
        end
        effective.middleware = source.middleware.map do |middleware|
          proxy = Object.new
          %i[before_run before_tool after_run].each do |method|
            next unless middleware.respond_to?(method)
            proxy.define_singleton_method(method) do |*args|
              Boundary.call('middleware.invoke') { middleware.public_send(method, *args) }
            end
          end
          proxy.freeze
        end.freeze
        effective.freeze
      end

      def model_middleware_proxy(factory)
        lambda do |next_handler|
          handler = Boundary.call('middleware.invoke') do
            factory.call(
              ->(request) { Boundary.call('middleware.invoke') { next_handler.call(request) } }
            )
          end
          ->(request) { Boundary.call('middleware.invoke') { handler.call(request) } }
        end
      end

      def copy(value)
        case value
        when String
          value.dup.freeze
        when Array
          value.map { |item| copy(item) }.freeze
        when Hash
          value.to_h { |key, item| [copy(key), copy(item)] }.freeze
        when Struct
          result = value.dup
          value.each_pair { |key, item| result[key] = copy(item) }
          result.freeze
        else
          value
        end
      end
    end

    class RegistrySnapshot
      def initialize(tools, specs)
        @tools = tools.freeze
        @specs = specs.sort_by(&:name).freeze
        freeze
      end

      def get(name)
        Praxo.error('TOOL_NOT_FOUND', 'tool not registered') unless @tools.key?(name)
        @tools[name]
      end

      def specs
        @specs
      end
    end

    class ModelBoundary
      def initialize(model)
        @model = model
      end

      def generate(request)
        Boundary.call('model.generate') { validate(@model.generate(request)) }
      end

      def generate_stream(request, callback)
        Boundary.call('model.stream') do
          unless @model.respond_to?(:generate_stream)
            Praxo.error('MODEL_OPERATION_UNSUPPORTED', 'streaming unsupported')
          end
          validate(@model.generate_stream(request, callback))
        end
      end

      private

      def validate(response)
        unless response.is_a?(Models::Response) && response.message.is_a?(Models::Message)
          Praxo.error('MODEL_RESPONSE', 'invalid model response')
        end
        response
      end
    end

    class Execution < Agent::Runner
      def initialize(options)
        @options = options
      end

      private

      def allowed?(options, name)
        options.allowed_tools.include?(name)
      end

      def authorize(options, action)
        Boundary.call('policy.authorize') { super }
      end

      def apply_interrupt(options, call, run_id, session_id)
        Boundary.call('approval.decide') { super }
      end

      def invoke_tool_value(tool, call)
        Boundary.call('tool.invoke') { super }
      end

      def build_tool_message(call, value)
        Boundary.call('tool.result') { super }
      end

      def emit_stream(options, part)
        Boundary.call('stream.deliver') { super }
      end

      def emit(options, type, session_id, run_id, data = nil)
        if type == 'run.failed' && $!
          data = Boundary.classify($!, 'run.execute').projection
        end
        Boundary.call('sink.emit') { super(options, type, session_id, run_id, data) }
      end
    end

    private_constant :RegistrySnapshot, :ModelBoundary, :Execution
  end
end
