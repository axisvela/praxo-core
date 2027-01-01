require_relative 'errors'

module Praxo
  module Delegation
    SubagentRequest = Struct.new(
      :parent_session_id, :agent_id, :prompt, :context, :mode, :history,
      keyword_init: true
    )
    SubagentResult = Struct.new(
      :task_id, :agent_id, :output, :usage, keyword_init: true
    )
    SubagentTask = Struct.new(
      :id, :parent_session_id, :agent_id, :mode, :status, :output, :error,
      :created_at, :updated_at, keyword_init: true
    )
  end
end
