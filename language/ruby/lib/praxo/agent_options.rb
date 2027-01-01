module Praxo
  module Agent
    class AgentOptions
      attr_accessor :model, :tools, :events, :policy, :system_prompt, :context,
                    :max_steps, :max_tokens, :tool_choice, :middleware,
                    :allowed_tools, :cancellation, :on_delta, :on_stream,
                    :max_parallel_tools, :interrupt_on, :on_interrupt_decision,
                    :on_interrupt, :require_policy, :require_tool_scope,
                    :model_middleware, :on_tool_result, :scope, :deadline,
                    :outcome_ledger, :lifecycle

      def initialize(model)
        @model = model
        @tools = nil
        @events = nil
        @policy = nil
        @system_prompt = ''
        @context = nil
        @max_steps = 8
        @max_tokens = 0
        @tool_choice = nil
        @middleware = []
        @allowed_tools = []
        @cancellation = nil
        @on_delta = nil
        @on_stream = nil
        @max_parallel_tools = 1
        @interrupt_on = []
        @on_interrupt_decision = nil
        @on_interrupt = nil
        @require_policy = false
        @require_tool_scope = false
        @model_middleware = []
        @on_tool_result = nil
        @scope = nil
        @deadline = nil
        @outcome_ledger = nil
        @lifecycle = nil
      end
    end
  end
end
