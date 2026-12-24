require_relative '../agent'
require_relative 'delegation_input'
require_relative 'delegation_ledger'

module Praxo
  module Contract04
    def self.delegation_cancelled_currently?
      token = Thread.current[:praxo_delegation_cancel]
      token ? token.call : false
    end

    module DelegationUtil
      module_function

      def deep_copy(value)
        case value
        when Hash
          value.each_with_object({}) { |(key, item), out| out[key.is_a?(String) ? key.dup.freeze : key] = deep_copy(item) }
        when Array
          value.map { |item| deep_copy(item) }
        when String
          value.dup
        else
          value
        end
      end

      def policy_callable?(hook)
        hook && (hook.respond_to?(:authorize) || hook.respond_to?(:call))
      end

      def invoke_policy(hook, action)
        raw = hook.respond_to?(:authorize) ? hook.authorize(action) : hook.call(action)
        if raw.respond_to?(:allowed)
          raw.allowed == true
        elsif raw.is_a?(Hash)
          (raw['allowed'] || raw[:allowed]) == true
        else
          false
        end
      end
    end

    class DelegationNode
      attr_reader :model, :scope, :delegable, :ceiling, :policies, :parent, :depth, :ledger

      def self.new_root(model, tools, delegable, ceiling, policy, limits)
        raise DelegationInputError, 'root requires model.generate and policy' unless model.respond_to?(:generate) && DelegationUtil.policy_callable?(policy)
        limits = DelegationInput.parse_limits(limits) unless limits.is_a?(CandidateLimits)
        raise DelegationInputError, 'limits must be CandidateLimits' unless limits.is_a?(CandidateLimits)

        scope = {}
        Array(tools).each do |tool|
          name = tool.name if tool.respond_to?(:name)
          if !name.is_a?(String) || name.empty? || scope.key?(name) || !tool.respond_to?(:invoke)
            raise DelegationScopeError, 'invalid or duplicate tool'
          end
          scope[name.dup.freeze] = tool
        end
        delegable_names = string_list(delegable)
        ceiling_names = string_list(ceiling)
        delegable_names.each do |name|
          raise DelegationScopeError, 'delegable tool missing from frozen scope' unless scope.key?(name)
        end

        new(
          model: model, scope: scope.freeze, delegable: delegable_names.freeze,
          ceiling: ceiling_names.freeze, policies: [policy].freeze,
          ledger: BudgetLedger.new(limits), limits: limits, parent: nil, depth: 0
        )
      end

      def self.string_list(values)
        raise DelegationScopeError, 'tool names must be an array' unless values.is_a?(Array)
        raise DelegationScopeError, 'tool names must be strings' unless values.all? { |v| v.is_a?(String) }

        values.map { |v| v.dup.freeze }.uniq
      end

      def initialize(model:, scope:, delegable:, ceiling:, policies:, ledger:, limits:, parent: nil, depth: 0)
        @model = model
        @scope = scope.each_with_object({}) { |(k, v), out| out[k.dup.freeze] = v }.freeze
        @delegable = delegable.map { |v| v.dup.freeze }.uniq.freeze
        @ceiling = ceiling.map { |v| v.dup.freeze }.uniq.freeze
        @policies = policies.dup.freeze
        @ledger = ledger
        @limits = limits
        @parent = parent
        @depth = depth
        @canceled_flag = false
        @hooks_mutex = Mutex.new
        @cancel_hooks = []
      end

      def canceled_flag?
        @canceled_flag
      end

      def cancelled?
        node = self
        while node
          return true if node.canceled_flag?

          node = node.parent
        end
        false
      end

      def cancel
        hooks = @hooks_mutex.synchronize do
          @canceled_flag = true
          current = @cancel_hooks.dup
          @cancel_hooks.clear
          current
        end
        @ledger.release_canceled
        hooks.each do |hook|
          begin
            hook.call
          rescue StandardError
            nil
          end
        end
        nil
      end

      def on_cancel(&block)
        raise ArgumentError, 'cancel hook block required' unless block

        run_now = false
        @hooks_mutex.synchronize do
          if @canceled_flag
            run_now = true
          else
            @cancel_hooks << block
          end
        end
        block.call if run_now
        nil
      end

      def child(scope_names, additional_policy = nil)
        raise DelegationInputError, 'child policy must provide authorize' if !additional_policy.nil? && !DelegationUtil.policy_callable?(additional_policy)
        raise DelegationCancelledError, 'delegation node is canceled' if cancelled?
        raise DelegationDepthError, 'delegation depth limit reached' if @depth >= @ledger.limits.max_depth

        requested = scope_names.nil? ? [] : scope_names
        raise DelegationScopeError, 'child scope must be an array' unless requested.is_a?(Array)
        raise DelegationScopeError, 'child scope names must be strings' unless requested.all? { |name| name.is_a?(String) }

        child_scope = {}
        requested.each do |name|
          unless @delegable.include?(name) && @ceiling.include?(name) && @scope.key?(name)
            raise DelegationScopeError, 'child tool exceeds delegable scope'
          end
          child_scope[name.dup.freeze] = @scope[name]
        end
        reservation = @ledger.reserve(self, 'childRuns')
        reservation.dispatch
        next_policies = @policies.dup
        next_policies << additional_policy if additional_policy
        self.class.new(
          model: @model, scope: child_scope.freeze, delegable: child_scope.keys.freeze,
          ceiling: @ceiling, policies: next_policies.freeze, ledger: @ledger,
          limits: @ledger.limits, parent: self, depth: @depth + 1
        )
      end

      def authorize(action)
        kind = action.respond_to?(:kind) ? action.kind : action['kind']
        tool_name = action.respond_to?(:tool_name) ? action.tool_name : action['tool_name']
        session_id = action.respond_to?(:session_id) ? action.session_id : action['session_id']
        arguments = (action.respond_to?(:arguments) ? action.arguments : action['arguments']) || {}
        if kind == 'tool.invoke' && !@scope.key?(tool_name)
          raise DelegationScopeError, 'tool is outside frozen delegation scope'
        end

        @policies.each do |hook|
          owned = Praxo::Models.action(
            kind: kind, session_id: session_id, tool_name: tool_name,
            arguments: DelegationUtil.deep_copy(arguments)
          )
          begin
            allowed = DelegationUtil.invoke_policy(hook, owned)
          rescue DelegationError
            raise
          rescue StandardError => error
            raise DelegationPolicyError, error.message
          end
          raise DelegationPolicyDeniedError, 'policy denied delegation operation' unless allowed
        end
        Praxo::Models.decision(allowed: true)
      end

      def prepare_model(request)
        reservation = @ledger.reserve(self, 'modelCalls')
        PreparedCall.new(reservation, invoke: -> { @model.generate(request) })
      end

      def prepare_tool(name, arguments = nil, session_id: nil)
        if !arguments.nil? && !arguments.is_a?(Hash)
          raise DelegationInputError, 'tool arguments must be an object'
        end
        owned = DelegationUtil.deep_copy(arguments || {})
        sid = session_id || Thread.current[:praxo_delegation_session_id].to_s
        authorize_hook = lambda do
          raise DelegationCancelledError, 'delegation node is canceled' if cancelled?

          authorize(Praxo::Models.action(
                      kind: 'tool.invoke', session_id: sid, tool_name: name, arguments: owned
                    ))
        end
        authorize_hook.call
        reservation = @ledger.reserve(self, 'toolCalls')
        tool = @scope[name]
        PreparedCall.new(
          reservation,
          invoke: -> { tool.invoke(owned) },
          authorize: authorize_hook
        )
      end

      def usage
        @ledger.usage
      end

      def run(session, prompt, session_id = nil)
        raise DelegationCancelledError, 'delegation node is canceled' if cancelled?

        node = self
        budget_model = DelegationBudgetModel.new(self)
        registry = Praxo::Agent::ToolRegistry.new
        @scope.keys.sort.each do |name|
          registry.register(DelegationBudgetTool.new(@scope[name], self))
        end
        names = @scope.keys.sort.freeze
        scope_obj = names.empty? ? Praxo::Agent::ToolScope.new(:none, []) : Praxo::Agent::ToolScope.new(:named, names)
        policy_proc = lambda do |action|
          begin
            node.authorize(action)
            Praxo::Models.decision(allowed: true)
          rescue DelegationPolicyDeniedError
            Praxo::Models.decision(allowed: false, reason: 'delegation policy denied')
          end
        end

        options = Praxo::Agent::AgentOptions.new(budget_model)
        options.tools = registry
        options.policy = policy_proc
        options.scope = scope_obj
        options.allowed_tools = names
        options.max_steps = 8
        options.cancellation = -> { node.cancelled? }

        target_session = if session.is_a?(String)
                           Praxo::Models.session(id: session)
                         elsif session.respond_to?(:messages) && !session.messages.nil?
                           session
                         else
                           Praxo::Models.session(id: session.respond_to?(:id) ? session.id.to_s : session.to_s)
                         end
        sid = session_id || target_session.id
        previous_session = Thread.current[:praxo_delegation_session_id]
        previous_cancel = Thread.current[:praxo_delegation_cancel]
        Thread.current[:praxo_delegation_session_id] = sid
        Thread.current[:praxo_delegation_cancel] = -> { node.cancelled? }
        begin
          Praxo::Agent::Runner.new(options).run(target_session, prompt)
        ensure
          Thread.current[:praxo_delegation_session_id] = previous_session
          Thread.current[:praxo_delegation_cancel] = previous_cancel
        end
      end
    end

    class DelegationBudgetModel
      def initialize(node)
        @node = node
      end

      def generate(request)
        call = @node.prepare_model(request)
        call.dispatch
      end
    end

    class DelegationBudgetTool
      attr_reader :name, :description

      def initialize(tool, node)
        @tool = tool
        @node = node
        @name = tool.name
        @description = tool.respond_to?(:description) ? tool.description : tool.name
      end

      def invoke(arguments)
        call = @node.prepare_tool(@name, arguments)
        call.dispatch
      end
    end
  end
end
