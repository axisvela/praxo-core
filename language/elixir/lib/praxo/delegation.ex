defmodule Praxo.SubagentRequest do
  defstruct parent_session_id: "", agent_id: "", prompt: "",
            context: %{}, mode: "isolated", history: []
end

defmodule Praxo.SubagentResult do
  defstruct task_id: "", agent_id: "", output: "", usage: nil
end

defmodule Praxo.SubagentTask do
  defstruct id: "", parent_session_id: "", agent_id: "", mode: "isolated",
            status: "queued", output: "", error: "",
            created_at: nil, updated_at: nil
end
