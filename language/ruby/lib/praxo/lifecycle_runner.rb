require_relative 'lifecycle'

module Praxo
  module Agent
    module LifecycleRunner
      def run_with_deadline(options, session, prompt, run_id)
        Lifecycle.with_run(options.lifecycle, run_id, session.id) { super }
      end

      private

      def model_response(options, messages, session_id)
        id = Lifecycle.current&.next_id('model').to_s
        Lifecycle.with_action(id) do
          Lifecycle.span('modelAction') do
            check_cancelled(options)
            authorize(options, Models.action(kind: 'model.generate', session_id: session_id))
            if options.context
              compacted, ok = options.context.compact(messages)
              Praxo.error('AGENT_CONTEXT_BUDGET', 'context budget') unless ok
              messages = compacted
            end
            request = Models.request(
              messages: messages, tools: options.tools ? options.tools.specs : [],
              tool_choice: options.tool_choice
            )
            response = generate(options, request)
            check_cancelled(options)
            [response, messages]
          end
        end
      end

      def authorize(options, action)
        return super unless options.policy

        Lifecycle.span('policy') { super }
      end

      def prepare_tool(options, call, run_id, session_id)
        state = Lifecycle.current
        id = state&.next_id('tool').to_s
        state&.start('toolAction', id, '')
        Lifecycle.with_action(id) { super + [id] }
      rescue StandardError => error
        state&.finish('toolAction', id, '', error)
        raise
      end

      def run_prepared_tool(options, tool, call, action_id = '')
        Lifecycle.with_action(action_id) do
          result = super(options, tool, call)
          Lifecycle.current&.finish('toolAction', action_id, '', result[:error])
          result
        end
      end

      def invoke_tool_value(tool, call)
        return super if tool.is_a?(RespondTool)

        Lifecycle.span('toolAttempt') { super }
      end
    end
  end
end
