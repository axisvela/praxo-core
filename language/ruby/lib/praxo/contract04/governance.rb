require_relative '../candidate'

module Praxo
  module Contract04
    module Governance
      SUPPORTED_SEAMS = [].freeze
      SEAM_REASON = {
        'on-tool-call' => 'ruby has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization'
      }.freeze

      VectorResult = Struct.new(
        :vector_id, :error, :output, :invocations, :events, :policy_tool_names, keyword_init: true
      ) do
        def error_code
          error.respond_to?(:code) ? error.code : nil
        end
      end

      class ScriptModel
        def initialize(steps)
          @steps = steps.map { |step| Praxo::Contract04::Governance.deep_copy(step) }
        end

        def generate(_request)
          raise RuntimeError, 'governance candidate: script exhausted' if @steps.empty?

          step = @steps.shift
          calls = Array(step['toolCalls']).map do |call|
            Praxo::Models.tool_call(
              id: call['id'], name: call['name'], arguments: Praxo::Contract04::Governance.deep_copy(call['arguments'] || {})
            )
          end
          Praxo::Models.response(
            message: Praxo::Models.message_assistant(step['content'] || '', calls)
          )
        end
      end

      class CandidatePolicy
        attr_reader :tool_names

        def initialize(spec, error_tool = nil)
          @allow_argument = spec['allowArgument']
          @allow_nested_path = spec['allowNestedPath']
          @allow_values = Array(spec['allowValues'])
          @deny_tools = Array(spec['denyTools'])
          @error_tool = error_tool
          @tool_names = []
        end

        def call(action)
          if action.kind == 'model.generate'
            return Praxo::Models.decision(allowed: true)
          end
          unless action.kind == 'tool.invoke'
            return Praxo::Models.decision(allowed: false, reason: 'unsupported action')
          end

          @tool_names << action.tool_name
          if @error_tool && action.tool_name == @error_tool
            Praxo.error('POLICY_ERROR', 'policy backend unavailable')
          end
          if @deny_tools.include?(action.tool_name)
            return Praxo::Models.decision(allowed: false, reason: 'candidate deny')
          end

          args = action.arguments || {}
          missing = Object.new
          if @allow_nested_path
            value = Governance.nested_value(args, @allow_nested_path, missing)
            allowed = !value.equal?(missing) && @allow_values.include?(value)
            return Praxo::Models.decision(allowed: allowed, reason: 'candidate nested value denied')
          end
          if @allow_argument
            value = args.key?(@allow_argument) ? args[@allow_argument] : missing
            allowed = !value.equal?(missing) && @allow_values.include?(value)
            return Praxo::Models.decision(allowed: allowed, reason: 'candidate value denied')
          end
          Praxo::Models.decision(allowed: true)
        end
      end

      class EventSink
        attr_reader :events

        def initialize
          @events = []
        end

        def emit(event)
          @events << event.type
        end
      end

      module_function

      def deep_copy(value)
        case value
        when Hash then value.each_with_object({}) { |(k, v), out| out[k.dup] = deep_copy(v) }
        when Array then value.map { |item| deep_copy(item) }
        when String then value.dup
        else value
        end
      end

      def deep_update(target, patch)
        patch.each do |key, value|
          if value.is_a?(Hash) && target[key].is_a?(Hash)
            deep_update(target[key], value)
          else
            target[key] = deep_copy(value)
          end
        end
      end

      def nested_value(arguments, path, fallback)
        current = arguments
        path.split('.').each do |part|
          return fallback unless current.is_a?(Hash) && current.key?(part)

          current = current[part]
        end
        current
      end

      def run_vector(vector)
        invocations = []
        registry = Praxo::Agent::ToolRegistry.new
        Array(vector['tools']).each do |name|
          registry.register(Praxo::Agent::FuncTool.new(name, name, lambda { |args|
            invocations << [name.dup, deep_copy(args)]
            deep_copy(args)
          }))
        end
        sink = EventSink.new
        policy = CandidatePolicy.new(vector['policy'] || {}, vector['policyErrorOnTool'])
        options = Praxo::Agent::AgentOptions.new(ScriptModel.new(Array(vector['script'])))
        options.tools = registry
        options.events = sink
        options.policy = policy
        options.max_steps = (vector['maxSteps'] || 8).to_i
        options.allowed_tools = Array(vector['tools']).map(&:dup)

        patch = vector['beforeToolPatch']
        deep_patch = vector['beforeToolDeepPatch']
        rename = vector['beforeToolRename']
        if patch || deep_patch || rename
          options.middleware = [build_middleware(patch, deep_patch, rename)]
        end

        if vector['interrupt']
          tool_name = vector['interruptTool'] || vector['tools'].first
          options.interrupt_on = [tool_name]
          approval_patch = vector['approvalCallbackPatch']
          base_decision = decision_handler(vector)
          options.on_interrupt_decision = lambda do |interrupt|
            interrupt.call.arguments.merge!(deep_copy(approval_patch)) if approval_patch
            base_decision.call(interrupt)
          end
        end

        result = nil
        error = nil
        begin
          result = Praxo::Agent::Runner.new(options).run(Praxo::Models.session(id: 's1'), 'go')
        rescue StandardError => caught
          error = caught
        end
        VectorResult.new(
          vector_id: vector['id'], error: error, output: result&.output,
          invocations: invocations, events: sink.events, policy_tool_names: policy.tool_names
        )
      end

      def build_middleware(patch, deep_patch, rename)
        Object.new.tap do |object|
          object.define_singleton_method(:before_tool) do |call|
            call.arguments.merge!(Governance.deep_copy(patch)) if patch
            Governance.deep_update(call.arguments, deep_patch) if deep_patch
            call.name = rename if rename
            call
          end
        end
      end

      def decision_handler(vector)
        lambda do |_interrupt|
          action = vector['interrupt']
          case action
          when 'approve'
            Praxo::Models.interrupt_decision(action: Praxo::Agent::INTERRUPT_APPROVE)
          when 'edit'
            Praxo::Models.interrupt_decision(
              action: Praxo::Agent::INTERRUPT_EDIT, arguments: deep_copy(vector['interruptArguments'] || {})
            )
          when 'reject'
            Praxo::Models.interrupt_decision(action: Praxo::Agent::INTERRUPT_REJECT, reason: 'candidate reject')
          when 'respond'
            Praxo::Models.interrupt_decision(action: Praxo::Agent::INTERRUPT_RESPOND, response: 'human answer')
          else
            raise ArgumentError, "unknown interrupt #{action.inspect}"
          end
        end
      end

      def outcome_problem(outcome, result)
        error = result.error
        if outcome['error']
          return 'expected an error' if error.nil?

          contains = outcome['errorContains']
          if contains && !error.message.to_s.include?(contains)
            return "error #{error.message.inspect} lacks #{contains.inspect}"
          end
          code = outcome['errorCode']
          return "error code #{result.error_code.inspect} != #{code}" if code && result.error_code != code
        elsif error
          return "unexpected error #{error.class}: #{error.message}"
        end

        if outcome['output'] && result.output != outcome['output']
          return "output mismatch: #{result.output.inspect} != #{outcome['output'].inspect}"
        end
        expected_invocations = outcome.key?('toolInvocations') ? outcome['toolInvocations'] : 0
        return "invocations #{result.invocations.length} != #{expected_invocations}" if result.invocations.length != expected_invocations

        if outcome['invokedArguments'] && result.invocations.map { |_, args| args } != outcome['invokedArguments']
          return 'invoked arguments mismatch'
        end
        return "events mismatch: #{result.events.inspect}" if outcome['events'] && result.events != outcome['events']

        if outcome['invokedToolNames'] && result.invocations.map(&:first) != outcome['invokedToolNames']
          return 'invoked tool names mismatch'
        end
        if outcome.key?('lastAuthorizedToolName') && result.policy_tool_names.last != outcome['lastAuthorizedToolName']
          return "last authorized tool #{result.policy_tool_names.last.inspect} != #{outcome['lastAuthorizedToolName'].inspect}"
        end
        nil
      end

      def vector_problems(vector, result)
        expect = vector['expect']
        accepted = expect['acceptedOutcomes']
        if accepted && !accepted.empty?
          problems = []
          accepted.each do |outcome|
            problem = outcome_problem(outcome, result)
            return [] if problem.nil?

            problems << "#{outcome['name']}: #{problem}"
          end
          return ['no accepted outcome matched: ' + problems.join('; ')]
        end

        problems = []
        error_problem = outcome_problem(expect, result)
        problems << error_problem if error_problem
        if expect['invokedToolNames'] && result.invocations.map(&:first) != expect['invokedToolNames']
          problems << 'invoked tool names mismatch'
        end
        if expect.key?('lastAuthorizedToolName') && result.policy_tool_names.last != expect['lastAuthorizedToolName']
          problems << "last authorized tool #{result.policy_tool_names.last.inspect} != #{expect['lastAuthorizedToolName'].inspect}"
        end
        problems.uniq
      end

      def common_vectors(fixture)
        Array(fixture['vectors']).select { |vector| vector['scope'] == 'common' }
      end

      def evaluate_fixture(fixture)
        passed = []
        skipped = []
        failures = []
        Array(fixture['vectors']).each do |vector|
          seam = vector['requiresSeam']
          if seam && !SUPPORTED_SEAMS.include?(seam)
            raise RuntimeError, "missing seam reason for #{seam}" unless SEAM_REASON.key?(seam)

            skipped << vector['id']
            next
          end
          next unless vector['scope'] == 'common'

          raise RuntimeError, 'common vector declares unsupported seam' if seam

          result = run_vector(vector)
          problems = vector_problems(vector, result)
          if problems.empty?
            passed << vector['id']
          else
            failures << { 'id' => vector['id'], 'problems' => problems }
          end
        end
        { 'passed' => passed, 'skipped' => skipped, 'failures' => failures }
      end

      def run_common_vectors(fixture)
        common = common_vectors(fixture)
        raise RuntimeError, "expected 11 common vectors, got #{common.size}" unless common.size == 11

        report = evaluate_fixture(fixture)
        raise RuntimeError, "governance vectors failed: #{report['failures'].inspect}" unless report['failures'].empty?

        report
      end
    end
  end
end
