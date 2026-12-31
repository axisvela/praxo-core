defmodule Praxo.Candidate do
  @moduledoc """
  Historical execution-contract 0.3.0 compatibility surface.

  The public 0.4.0 runtime binding and native entries live in `Praxo.Contract04`.
  """

  def version, do: "0.27.0"

  def target_spec_version, do: "0.3.0"
end

defmodule Praxo.Candidate.Options do
  @moduledoc """
  Candidate option record with an omitted-or-explicit tool scope.

  `allowed_tools: nil` means the scope was omitted. `allowed_tools: []` is an
  explicit empty scope that permits zero tools.

  `deadline_ms` (or `deadline`) bounds the run in milliseconds and
  `outcome_ledger` records the terminal outcome.
  """

  defstruct model: nil,
            tools: [],
            tool_selection: nil,
            pii: false,
            structured_output: nil,
            call_limit: nil,
            events: nil,
            system_prompt: "",
            context: nil,
            max_steps: 8,
            max_tokens: 0,
            session_id: "s1",
            policy: nil,
            middleware: [],
            allowed_tools: nil,
            cancellation: nil,
            on_delta: nil,
            on_stream: nil,
            max_parallel_tools: 1,
            interrupt_on: [],
            on_interrupt_decision: nil,
            on_interrupt: nil,
            require_policy: false,
            require_tool_scope: false,
            entered: [],
            model_middleware: [],
            on_tool_result: nil,
            allow_no_policy: false,
            allow_all_tools: false,
            bound_tools: nil,
            deadline_ms: nil,
            deadline: nil,
            outcome_ledger: nil,
            lifecycle: nil

  def all_registered_tools(%__MODULE__{} = options) do
    names =
      case options.tools do
        tools when is_list(tools) -> Enum.map(tools, fn tool -> tool.name end)
        _ -> []
      end

    %{options | allowed_tools: names, bound_tools: bind_tools(options.tools, names)}
  end

  defp bind_tools(tools, names) when is_list(tools) do
    wanted = MapSet.new(names)

    Enum.reduce(tools, %{}, fn tool, acc ->
      if MapSet.member?(wanted, tool.name) and not Map.has_key?(acc, tool.name) do
        Map.put(acc, tool.name, tool)
      else
        acc
      end
    end)
  end

  defp bind_tools(_tools, _names), do: %{}
end
