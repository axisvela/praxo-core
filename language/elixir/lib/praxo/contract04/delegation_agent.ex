defmodule Praxo.Contract04.DelegationAgent do
  alias Praxo.Contract04.{Agent, Delegation}

  def run(manager, node, options, session, prompt) do
    {:ok, model_state} = Elixir.Agent.start_link(fn -> options.model end)

    try do
      model = fn request ->
        case Delegation.call(manager, node, "modelCalls") do
          "dispatched" ->
            Elixir.Agent.get_and_update(model_state, fn model ->
              case Praxo.Agent.generate(model, request) do
                {:ok, response, next} -> {{:ok, response}, next}
                {:error, code, next} -> {{:error, code}, next}
              end
            end)

          reason ->
            {:error, error_code(reason, "modelCalls")}
        end
      end

      source_tools =
        if is_map(options.bound_tools), do: Map.values(options.bound_tools), else: options.tools

      tools =
        Enum.map(source_tools, fn tool ->
          invoke = tool.invoke

          %{
            tool
            | invoke: fn arguments ->
                case Delegation.call(manager, node, "toolCalls", tool.name, arguments) do
                  "dispatched" ->
                    invoke.(arguments)

                  reason ->
                    raise Praxo.Candidate.Boundary.error_for_code(
                            error_code(reason, "toolCalls"),
                            "tool.invoke"
                          )
                end
              end
          }
        end)

      prior = options.cancellation

      cancelled = fn ->
        match?({:cancelled, _}, Delegation.status(manager, node)) or
          (is_function(prior, 0) and prior.())
      end

      effective = %{
        options
        | model: model,
          tools: tools,
          bound_tools: nil,
          cancellation: cancelled
      }

      Agent.run(effective, session, prompt)
    after
      if Process.alive?(model_state), do: Elixir.Agent.stop(model_state)
    end
  end

  defp error_code("budget-denied", "modelCalls"), do: "AGENT_MODEL_CALL_LIMIT"
  defp error_code("budget-denied", "toolCalls"), do: "AGENT_TOOL_CALL_LIMIT"
  defp error_code("scope-denied", _), do: "AGENT_TOOL_NOT_ALLOWED"
  defp error_code("policy-error", _), do: "AGENT_POLICY_FAILED"
  defp error_code("policy-denied", _), do: "AGENT_POLICY_DENIED"
  defp error_code("cancelled", _), do: "AGENT_CANCELLED"
  defp error_code(_, _), do: "AGENT_INVALID_OPTIONS"
end
