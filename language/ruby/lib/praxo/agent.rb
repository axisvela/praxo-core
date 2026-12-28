require 'securerandom'

require_relative 'errors'
require_relative 'execution'
require_relative 'execution_correlation'
require_relative 'json'
require_relative 'models'
require_relative 'runtime'
require_relative 'agent_options'

module Praxo
  module Agent
    ToolScope = Struct.new(:mode, :names)

    module SpecProvider
      def spec
        Models.tool_spec(
          name: name,
          description: description,
          parameters: respond_to?(:parameters) ? parameters : nil,
          risk: respond_to?(:risk) ? risk : nil
        )
      end
    end

    class FuncTool
      include SpecProvider
      attr_reader :name, :description

      def initialize(name, description, function)
        @name = name
        @description = description
        @function = function
      end

      def invoke(arguments)
        @function.call(arguments)
      end
    end

    class ToolRegistry
      def initialize
        @tools = {}
      end

      def register(tool)
        @tools[tool.name] = tool
        tool
      end

      def get(name)
        Praxo.error('TOOL_NOT_FOUND', "tool not found: #{name}") unless @tools.key?(name)
        @tools[name]
      end

      def specs
        @tools.values.map do |tool|
          if tool.respond_to?(:spec)
            tool.spec
          else
            Models.tool_spec(
              name: tool.name,
              description: tool.description,
              parameters: tool.respond_to?(:parameters) ? tool.parameters : nil,
              risk: tool.respond_to?(:risk) ? tool.risk : nil
            )
          end
        end.sort_by(&:name)
      end
    end

    class StaticModel
      def initialize(content)
        @content = content.to_s
      end

      def generate(_request)
        Models.response(message: Models.message_assistant(@content))
      end
    end

    INTERRUPT_APPROVE = 'approve'
    INTERRUPT_EDIT = 'edit'
    INTERRUPT_REJECT = 'reject'
    INTERRUPT_RESPOND = 'respond'

    RespondTool = Struct.new(:value) do
      def invoke(_arguments)
        value
      end
    end

    class Runner
      def initialize(options)
        if options.require_policy && options.policy.nil?
          Praxo.error('AGENT_INVALID_OPTIONS',
                      'agent: require policy: policy is required')
        end
        if options.require_tool_scope && options.allowed_tools.empty?
          Praxo.error('AGENT_INVALID_OPTIONS',
                      'agent: require tool scope: allowed_tools must not be empty')
        end
        @options = options
      end

      def run(session, prompt)
        options = @options
        timeout = Execution.validate_deadline(options.deadline)
        run_id = "run-#{SecureRandom.uuid}"
        with_run_correlation(run_id, session.id) do
          Execution.deadline_scope(timeout) { run_with_deadline(options, session, prompt, run_id) }
        end
      end

      def run_with_deadline(options, session, prompt, run_id)
        max_steps = options.max_steps.to_i.positive? ? options.max_steps : 8
        messages = session.messages.dup
        unless options.system_prompt.to_s.empty?
          messages.unshift(Models.message_text(Models::SYSTEM, options.system_prompt))
        end
        messages << Models.message_text(Models::USER, prompt.to_s)
        usage = Models.usage
        entered = []
        begin
          before_run(options, entered, run_id, prompt)
        rescue StandardError => e
          final_error = Execution.map_deadline_error(e)
          cleanup_error = after_run(options, entered, nil, final_error)
          Execution.attach_secondary(final_error, cleanup_error) if cleanup_error
          Execution.record_failure_outcome(options, run_id, session.id, final_error)
          raise if final_error.equal?(e)

          raise final_error, cause: e
        end
        after_run_invoked = false
        committed = false
        begin
          raise DeadlineExceededError if Execution.deadline_expired?

          emit(options, 'run.started', session.id, run_id)
          emit_stream(options, Models.stream_part(
            run_id: run_id, session_id: session.id, kind: 'values',
            step: 0, data: prompt.to_s
          ))
          (1..max_steps).each do |step|
            check_cancelled(options)
            authorize(options, Models.action(kind: 'model.generate', session_id: session.id))
            if options.context
              compacted, ok = options.context.compact(messages)
              Praxo.error('AGENT_CONTEXT_BUDGET', 'context budget') unless ok
              messages = compacted
            end
            request = Models.request(
              messages: messages,
              tools: options.tools ? options.tools.specs : [],
              tool_choice: options.tool_choice
            )
            response = generate(options, request)
            check_cancelled(options)
            usage = usage.plus(response.usage || Models.usage)
            total = usage.input_tokens.to_i + usage.output_tokens.to_i
            if options.max_tokens.to_i.positive? && total > options.max_tokens
              Praxo.error('AGENT_MAX_TOKENS', 'token budget')
            end
            message = response.message
            calls = message.tool_calls || []
            if calls.empty?
              messages << message
              result = Models.run_result(
                run_id: run_id, output: message.content.to_s, steps: step,
                usage: usage
              )
              emit_stream(options, Models.stream_part(
                run_id: run_id, session_id: session.id, kind: 'messages',
                step: step, data: message.content.to_s
              ))
              after_run_invoked = true
              cleanup_error = after_run(options, entered, result, nil)
              raise cleanup_error if cleanup_error
              check_cancelled(options)
              committed = true
              emit(options, 'run.completed', session.id, run_id)
              Execution.record_outcome(
                options, run_id, session.id, 'succeeded', 'OK', primary: result
              )
              return result
            end
            effective_calls, tool_messages = invoke_tools(options, calls, run_id, session.id)
            messages << Models.message(
              role: message.role, content: message.content,
              content_blocks: message.content_blocks,
              tool_calls: effective_calls, tool_id: message.tool_id
            )
            messages.concat(tool_messages)
          end
          Praxo.error('AGENT_MAX_STEPS', 'maximum steps')
        rescue StandardError => e
          final_error = Execution.map_deadline_error(e)
          unless after_run_invoked
            cleanup_error = after_run(options, entered, nil, final_error)
            Execution.attach_secondary(final_error, cleanup_error) if cleanup_error
          end
          unless committed
            if Praxo.error_code(final_error) == 'AGENT_CANCELLED'
              begin
                emit_stream(options, Models.stream_part(
                  run_id: run_id, session_id: session.id, kind: 'values',
                  step: 0, data: { 'status' => 'cancelled', 'reason' => 'AGENT_CANCELLED' }
                ))
              rescue StandardError => caught
                Execution.attach_secondary(final_error, caught)
              end
            end
            begin
              emit(options, 'run.failed', session.id, run_id, { 'error' => final_error.message })
            rescue StandardError => caught
              Execution.attach_secondary(final_error, caught)
            end
          end
          Execution.record_failure_outcome(options, run_id, session.id, final_error)
          raise if final_error.equal?(e)

          raise final_error, cause: e
        end
      end

      private

      def invoke_tools(options, calls, run_id, session_id)
        limit = [options.max_parallel_tools.to_i, 1].max
        effective_calls = []
        results = []
        calls.each_slice(limit) do |batch|
          check_cancelled(options)
          prepared = batch.map do |call|
            prepare_tool(options, call, run_id, session_id)
          end
          outcomes = if limit <= 1
                       prepared.map { |tool, call| run_prepared_tool(options, tool, call) }
                     else
                       deadline_context = Execution.capture_deadline
                       correlation = ExecutionCorrelation.current
                       prepared.map do |tool, call|
                         Thread.new do
                           with_correlation(correlation) do
                             Execution.with_deadline_context(deadline_context) do
                               run_prepared_tool(options, tool, call)
                             end
                           end
                         end
                       end.map(&:value)
                     end
          observation_error = nil
          outcomes.each do |outcome|
            effective_calls << outcome[:call]
            begin
              observe_tool_result(options, outcome)
            rescue StandardError => caught
              observation_error ||= caught
            end
          end
          errors = outcomes.map { |outcome| outcome[:error] }.compact
          errors << observation_error if observation_error
          unless errors.empty?
            first_error = errors.first
            errors.drop(1).each do |extra|
              Execution.attach_secondary(first_error, extra)
            end
            raise first_error
          end
          outcomes.each { |outcome| results << outcome[:message] }
          check_cancelled(options)
        end
        [effective_calls, results]
      end

      def run_prepared_tool(_options, tool, call)
        raise DeadlineExceededError if Execution.deadline_expired?

        value = invoke_tool_value(tool, call)
        raise DeadlineExceededError if Execution.deadline_expired?

        message = build_tool_message(call, value)
        { call: call, message: message, value: value, error: nil }
      rescue StandardError => caught
        { call: call, message: nil, value: nil, error: caught }
      end

      def observe_tool_result(options, outcome)
        handler = options.on_tool_result
        return unless handler
        handler.call(outcome[:call], outcome[:value], outcome[:error])
      end

      def invoke_tool_value(tool, call)
        tool.invoke(call.arguments || {})
      end

      def build_tool_message(call, value)
        Models.message_tool(Json.stringify(value), call.id.to_s)
      end

      def invoke_tool(options, call, run_id, session_id)
        tool, prepared = prepare_tool(options, call, run_id, session_id)
        execute_tool(tool, prepared)
      end

      def prepare_tool(options, call, run_id, session_id)
        original_name = call.name
        original_arguments = deep_copy(call.arguments)
        working = Models.tool_call(
          id: call.id, name: call.name, arguments: deep_copy(call.arguments)
        )
        unless allowed?(options, original_name)
          Praxo.error('AGENT_TOOL_NOT_ALLOWED', "tool #{original_name} is not allowed")
        end
        authorize(options, Models.action(
          kind: 'tool.invoke', session_id: session_id,
          tool_name: original_name, arguments: deep_copy(original_arguments)
        ))
        options.middleware.each do |middleware|
          next unless middleware.respond_to?(:before_tool)
          working = middleware.before_tool(working) || working
        end
        unless allowed?(options, working.name)
          Praxo.error('AGENT_TOOL_NOT_ALLOWED', "tool #{working.name} is not allowed")
        end
        interrupt = apply_interrupt(options, working, run_id, session_id)
        working = interrupt[:call]
        unless allowed?(options, working.name)
          Praxo.error('AGENT_TOOL_NOT_ALLOWED', "tool #{working.name} is not allowed")
        end
        if working.name != original_name || working.arguments != original_arguments
          authorize(options, Models.action(
            kind: 'tool.invoke', session_id: session_id,
            tool_name: working.name, arguments: deep_copy(working.arguments)
          ))
        end
        execution = Models.tool_call(
          id: working.id, name: working.name, arguments: deep_copy(working.arguments)
        )
        return [RespondTool.new(interrupt[:value]), execution] if interrupt[:skip]
        Praxo.error('TOOL_NOT_FOUND', 'tool is not registered') unless options.tools
        tool = options.tools.get(execution.name)
        emit(options, 'tool.call', session_id, run_id,
             { 'name' => execution.name, 'arguments' => deep_copy(execution.arguments) })
        [tool, execution]
      end

      def apply_interrupt(options, call, run_id, session_id)
        return { call: call, skip: false } unless options.interrupt_on.include?(call.name)
        if options.on_interrupt_decision.nil? && options.on_interrupt.nil?
          Praxo.error('AGENT_INTERRUPT_UNHANDLED',
                      'agent: approval handler not configured')
        end
        emit(options, 'tool.interrupt', session_id, run_id,
             { 'name' => call.name, 'arguments' => call.arguments || {} })
        snapshot = Models.tool_call(
          id: call.id, name: call.name, arguments: deep_copy(call.arguments || {})
        )
        interrupt_call = Models.tool_call(
          id: call.id, name: call.name, arguments: deep_copy(call.arguments || {})
        )
        interrupt = Models.interrupt(
          run_id: run_id, session_id: session_id, call: interrupt_call
        )
        if options.on_interrupt_decision
          decision = options.on_interrupt_decision.call(interrupt)
          ensure_approval_call_unchanged(call, snapshot, interrupt, snapshot)
          case decision.action
          when INTERRUPT_APPROVE
            return { call: call, skip: false }
          when INTERRUPT_EDIT
            if decision.arguments.nil?
              Praxo.error('AGENT_INTERRUPT_DECISION_INVALID',
                          'agent: edit requires arguments')
            end
            call.arguments = deep_copy(decision.arguments)
            return { call: call, skip: false }
          when INTERRUPT_REJECT
            Praxo.error('AGENT_APPROVAL_DENIED',
                        "agent: tool call denied by approval: #{snapshot.name}: " \
                        "#{decision.reason}")
          when INTERRUPT_RESPOND
            return { call: call, skip: true,
                     value: decision.response || '' }
          else
            Praxo.error('AGENT_INTERRUPT_DECISION_INVALID',
                        "agent: invalid interrupt decision: #{decision.action}")
          end
        end
        approved = options.on_interrupt.call(interrupt)
        ensure_approval_call_unchanged(call, snapshot, interrupt, snapshot)
        unless approved
          Praxo.error('AGENT_APPROVAL_DENIED',
                      "agent: tool call denied by approval: #{snapshot.name}")
        end
        { call: call, skip: false }
      end

      def ensure_approval_call_unchanged(call, snapshot, interrupt, interrupt_snapshot)
        return if call.id == snapshot.id &&
                  call.name == snapshot.name &&
                  call.arguments == snapshot.arguments &&
                  interrupt.call.id == interrupt_snapshot.id &&
                  interrupt.call.name == interrupt_snapshot.name &&
                  interrupt.call.arguments == interrupt_snapshot.arguments

        Praxo.error('AGENT_APPROVAL_DENIED',
                    "agent: tool call denied by approval: #{snapshot.name}: " \
                    'arguments changed after approval')
      end

      def execute_tool(tool, call)
        build_tool_message(call, invoke_tool_value(tool, call))
      end

      def generate(options, request)
        streaming = options.on_delta && options.model.respond_to?(:generate_stream)
        handler = if streaming
                    ->(req) { options.model.generate_stream(req, options.on_delta) }
                  else
                    ->(req) { options.model.generate(req) }
                  end
        Array(options.model_middleware).reverse_each do |middleware|
          handler = middleware.call(handler)
        end
        raise DeadlineExceededError if Execution.deadline_expired?

        handler.call(request)
      end

      def check_cancelled(options)
        if options.cancellation
          cancelled = if options.cancellation.respond_to?(:cancelled?)
                        options.cancellation.cancelled?
                      elsif options.cancellation.respond_to?(:call)
                        options.cancellation.call
                      else
                        options.cancellation
                      end
          Praxo.error('AGENT_CANCELLED', 'run cancelled') if cancelled
        end
        raise DeadlineExceededError if Execution.deadline_expired?
      end

      def emit_stream(options, part)
        return unless options.on_stream
        options.on_stream.call(part)
      end

      def allowed?(options, name)
        scope = options.scope
        return options.allowed_tools.empty? || options.allowed_tools.include?(name) if scope.nil?

        case scope.mode&.to_sym
        when :none
          false
        when :named
          Array(scope.names).include?(name)
        when :all_registered
          options.tools ? options.tools.specs.any? { |spec| spec.name == name } : false
        else
          false
        end
      end

      def deep_copy(value)
        Json.parse(Json.stringify(value))
      end

      def with_run_correlation(run_id, session_id)
        parent = ExecutionCorrelation.current
        root_run_id =
          if parent && !parent.root_run_id.to_s.empty?
            parent.root_run_id
          elsif parent
            parent.run_id
          else
            run_id
          end
        correlation = ExecutionCorrelation.new(
          run_id: run_id,
          root_run_id: root_run_id,
          parent_run_id: parent ? parent.run_id : '',
          session_id: session_id
        )
        with_correlation(correlation) { yield correlation }
      end

      def with_correlation(correlation)
        key = ExecutionCorrelation::CORRELATION_KEY
        previous = Thread.current[key]
        Thread.current[key] = correlation
        yield
      ensure
        Thread.current[key] = previous
      end

      def before_run(options, entered, run_id, prompt)
        state = { run_id: run_id, prompt: prompt }
        options.middleware.each do |middleware|
          entered << middleware
          middleware.before_run(state) if middleware.respond_to?(:before_run)
        end
      end

      def after_run(options, entered, result, error)
        first_error = nil
        entered.each do |middleware|
          next unless middleware.respond_to?(:after_run)
          begin
            middleware.after_run(result, error)
          rescue StandardError => caught
            first_error = first_error ? Execution.attach_secondary(first_error, caught) : caught
          end
        end
        first_error
      end

      def authorize(options, action)
        return unless options.policy
        decision = options.policy.call(action)
        valid = decision.respond_to?(:allowed) &&
                (decision.allowed == true || decision.allowed == false)
        if valid && decision.respond_to?(:reason)
          valid = decision.reason.nil? || decision.reason.is_a?(String)
        end
        Praxo.error('POLICY_ERROR', 'policy: invalid authorization decision') unless valid
        Praxo.error('AGENT_POLICY_DENIED', 'policy denied the action') unless decision.allowed == true
      end

      def emit(options, type, session_id, run_id, data = nil)
        return unless options.events
        options.events.emit(Models.event(
          type: type, session_id: session_id, run_id: run_id, data: data
        ))
      end
    end

    module_function

    def run_agent(options, session, prompt)
      Runner.new(options).run(session, prompt)
    end
  end
end
