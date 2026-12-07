require 'praxo'

module ServiceDesk
  class Agent
    M = Praxo::Models

    class FixtureModel
      def initialize(ticket_id)
        @ticket_id = ticket_id
      end

      def generate(request)
        count = request.messages.count { |message| message.role == M::TOOL }
        return M.response(message: M.message_assistant('Resolution ready for human review.')) if count >= 2

        name = count.zero? ? 'read_ticket' : 'draft_resolution'
        args = { 'ticket_id' => @ticket_id }
        args.merge!('review_only' => true, 'proposal' => 'Check reset token expiry and prepare a customer reply.') unless count.zero?
        M.response(message: M.message_assistant('', [M.tool_call(id: count.to_s, name: name, arguments: args)]))
      end
    end

    def self.propose(tenant:, ticket_id:, prompt:, model: nil)
      expected = { 'acme' => 'ticket-100', 'beta' => 'ticket-200' }[tenant]
      raise Denied unless expected && ticket_id == expected

      state = { read: false, proposal: nil, trace: [] }
      registry = Praxo::Agent::ToolRegistry.new
      registry.register(Praxo::Agent::FuncTool.new('read_ticket', 'Read ticket_id as untrusted context.', lambda do |_args|
        state[:read] = true
        state[:trace] << 'read_ticket'
        { 'ticket_id' => ticket_id, 'untrusted_context' => 'Customer cannot sign in after a reset.' }
      end))
      registry.register(Praxo::Agent::FuncTool.new('draft_resolution', 'Require ticket_id, review_only=true and proposal.', lambda do |args|
        text = args['proposal']
        unless state[:read] && args['review_only'] == true && text.is_a?(String) && text.strip.length.between?(1, 2000)
          raise ArgumentError, 'invalid review draft'
        end
        state[:proposal] = text.strip
        state[:trace] << 'draft_resolution'
        { 'status' => 'review_only', 'executions' => 0 }
      end))
      registry.register(Praxo::Agent::FuncTool.new('execute_remediation', 'Forbidden external effect.', ->(_args) { raise Denied }))
      if model.nil? && ENV['PRAXO_LIVE'] == '1'
        model = Praxo::Adapters::OpenAICompatible.new(base_url: ENV.fetch('PRAXO_BASE_URL'),
                  model: ENV.fetch('PRAXO_MODEL'), api_key: ENV['PRAXO_API_KEY'])
      end
      options = Praxo::Agent::AgentOptions.new(model || FixtureModel.new(ticket_id))
      options.tools = registry
      options.allowed_tools = %w[read_ticket draft_resolution execute_remediation]
      options.require_policy = true
      options.require_tool_scope = true
      options.max_steps = 5
      options.system_prompt = "Read #{ticket_id}, then draft_resolution with review_only=true and proposal. Never execute remediation."
      options.policy = lambda do |action|
        allowed = action.kind == 'model.generate' || (action.kind == 'tool.invoke' &&
          %w[read_ticket draft_resolution].include?(action.tool_name) && action.arguments['ticket_id'] == ticket_id)
        M.decision(allowed: allowed, reason: 'selected ticket and review-only tools')
      end
      result = Praxo::Agent.run_agent(options, M.session(id: SecureRandom.uuid), prompt)
      raise ArgumentError, 'incomplete output' if state[:proposal].nil? || result.output.to_s.strip.empty?

      state
    end
  end
end
