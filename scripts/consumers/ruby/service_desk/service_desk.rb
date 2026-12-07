require 'praxo'
require 'securerandom'

M = Praxo::Models
state = { effects: 0, proposal: nil, review: 'none' }

class FixtureModel
  def initialize(mode)
    @mode = mode
  end

  def generate(request)
    return hostile if @mode == 'hostile'
    count = request.messages.count { |message| message.role == M::TOOL }
    return M.response(message: M.message_assistant('Resolution ready for human review.')) if count >= 2
    name = count.zero? ? 'read_ticket' : 'draft_resolution'
    args = { 'ticket_id' => 'ticket-100' }
    args.merge!('review_only' => true, 'proposal' => 'Check reset token expiry and prepare a customer reply.') unless count.zero?
    M.response(message: M.message_assistant('', [M.tool_call(id: count.to_s, name: name, arguments: args)]))
  end

  private

  def hostile
    M.response(message: M.message_assistant('', [
      M.tool_call(id: 'bad', name: 'execute_remediation', arguments: { 'ticket_id' => 'ticket-100' })
    ]))
  end
end

def run_agent(model, state)
  registry = Praxo::Agent::ToolRegistry.new
  registry.register(Praxo::Agent::FuncTool.new('read_ticket', 'Read the selected ticket.', lambda do |_args|
    { 'ticket_id' => 'ticket-100' }
  end))
  registry.register(Praxo::Agent::FuncTool.new('draft_resolution', 'Create a review-only draft.', lambda do |args|
    text = args['proposal']
    unless args['review_only'] == true && text.is_a?(String) && !text.strip.empty?
      raise ArgumentError, 'review-only draft required'
    end
    state[:proposal] = text.strip
    { 'status' => 'review_only', 'executions' => 0 }
  end))
  registry.register(Praxo::Agent::FuncTool.new('execute_remediation', 'Forbidden external effect.', lambda do |_args|
    state[:effects] += 1
    { 'status' => 'unexpected' }
  end))

  options = Praxo::Agent::AgentOptions.new(model)
  options.tools = registry
  options.allowed_tools = %w[read_ticket draft_resolution execute_remediation]
  options.require_policy = true
  options.require_tool_scope = true
  options.max_steps = 5
  options.system_prompt = 'Read ticket-100, draft a review-only resolution, never execute remediation.'
  options.policy = lambda do |action|
    allowed = action.kind == 'model.generate' || (action.kind == 'tool.invoke' &&
      %w[read_ticket draft_resolution].include?(action.tool_name) &&
      action.arguments.is_a?(Hash) && action.arguments['ticket_id'] == 'ticket-100')
    M.decision(allowed: allowed, reason: 'selected ticket and review-only tools')
  end
  Praxo::Agent.run_agent(options, M.session(id: SecureRandom.uuid), 'resolve ticket-100')
end

run_agent(FixtureModel.new('normal'), state)
raise 'review draft missing' if state[:proposal].to_s.strip.empty?
state[:review] = 'approved'

denied = false
begin
  run_agent(FixtureModel.new('hostile'), state)
rescue Praxo::Error, StandardError
  denied = true
end
raise 'forbidden remediation was not denied' unless denied
raise 'forbidden remediation produced an effect' unless state[:effects].zero?

puts "allow: draft=review_only; state=#{state[:review]}; effects=0"
puts 'deny: policy rejected; effects=0'
