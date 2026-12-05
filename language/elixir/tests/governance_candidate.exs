defmodule Praxo.GovernanceCandidate do
  alias Praxo.{Agent, InterruptDecision, Json, Models, Sink}

  @seam_reason %{
    "on-tool-call" =>
      "elixir has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization"
  }

  def run do
    root = Path.expand("../../..", __DIR__)
    path = Path.join([root, "internal", "spec", "testdata", "governance-candidate.json"])
    fixture = Json.parse!(File.read!(path))
    vectors = Json.get_array(fixture, "vectors")
    seams = Json.get_object(fixture, "seams")

    required =
      vectors
      |> Enum.map(&Json.get_string(&1, "requiresSeam"))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    Enum.each(required, fn seam ->
      true = Map.has_key?(seams, seam)

      if not supported_seam?(seam) do
        true = Map.has_key?(@seam_reason, seam)
      end
    end)

    passed =
      Enum.reduce(vectors, 0, fn vector, acc ->
        seam = Json.get_string(vector, "requiresSeam")

        if seam != nil and not supported_seam?(seam) do
          acc
        else
          run_vector(vector)
          acc + 1
        end
      end)

    IO.puts("elixir governance candidate ok (#{passed}, skipped #{length(vectors) - passed})")
  end

  defp run_vector(vector) do
    id = Json.get_string(vector, "id")
    tool_names = Json.get_array(vector, "tools")

    tools =
      Enum.map(tool_names, fn name ->
        Agent.new_tool(name, name, fn arguments ->
          send(self(), {:invoked, name, arguments})
          arguments
        end)
      end)

    script =
      vector
      |> Json.get_array("script")
      |> Enum.map(fn step ->
        calls =
          step
          |> Json.get_array("toolCalls")
          |> Enum.map(fn call ->
            Models.tool_call(
              Json.get_string(call, "id") || "",
              Json.get_string(call, "name"),
              Json.get_object(call, "arguments")
            )
          end)

        Models.response(
          Models.message_assistant(Json.get_string(step, "content") || "", calls)
        )
      end)

    policy_spec = Json.get_object(vector, "policy")
    allow_argument = Json.get_string(policy_spec, "allowArgument")
    allow_values = Json.get_array(policy_spec, "allowValues")
    deny_tools = Json.get_array(policy_spec, "denyTools")

    policy = fn action ->
      cond do
        action.kind == "model.generate" ->
          Models.decision(true)

        action.kind != "tool.invoke" ->
          Models.decision(false, "unsupported action")

        action.tool_name in deny_tools ->
          Models.decision(false, "candidate deny")

        allow_argument != nil ->
          value = Map.get(action.arguments || %{}, allow_argument)

          if value in allow_values do
            Models.decision(true)
          else
            Models.decision(false, "candidate value denied")
          end

        true ->
          Models.decision(true)
      end
    end

    middleware =
      case Json.get(vector, "beforeToolPatch") do
        patch when is_map(patch) ->
          [
            %{
              before_tool: fn call ->
                %{call | arguments: Map.merge(call.arguments || %{}, patch)}
              end
            }
          ]

        _ ->
          []
      end

    options = %{
      Agent.new_agent_options(Agent.scripted_model(script))
      | tools: tools,
        policy: policy,
        middleware: middleware,
        events: Sink.new(),
        max_steps: Json.get_int(vector, "maxSteps", 8)
    }

    options =
      case Json.get_string(vector, "interrupt") do
        nil ->
          options

        action ->
          tool_name = Json.get_string(vector, "interruptTool") || hd(tool_names)
          arguments = Json.get_object(vector, "interruptArguments")
          decision = decision(action, arguments)

          %{
            options
            | interrupt_on: [tool_name],
              on_interrupt_decision: fn _interrupt -> decision end
          }
      end

    outcome = Agent.run_agent(options, Models.session("s1"), "go")
    expect = Json.get_object(vector, "expect")

    if Json.get_bool(expect, "error", false) do
      case outcome do
        {:error, code, _returned} ->
          expected = Json.get_string(expect, "errorCode")
          if expected != nil, do: true = code == expected
          :ok

        {:ok, _, _} ->
          raise "#{id}: expected an error"
      end
    else
      case outcome do
        {:ok, result, returned} ->
          check_success(id, vector, expect, result, returned)

        {:error, code, _returned} ->
          raise "#{id}: unexpected error #{code}"
      end
    end
  end

  defp check_success(id, vector, expect, result, returned) do
    expected_output = Json.get_string(expect, "output")

    if expected_output != nil do
      true = result.output == expected_output
    end

    expected_calls = Json.get_int(expect, "toolInvocations", 0)
    calls = returned.tools |> Enum.map(& &1.calls) |> Enum.sum()
    true = calls == expected_calls

    events = Json.get(expect, "events")

    if is_list(events) do
      true = returned.events.kinds == events
    end

    _ = vector
    _ = id
    :ok
  end

  defp supported_seam?(seam) do
    seam in Application.get_env(:praxo, :governance_supported_seams, [])
  end

  defp decision("approve", _arguments), do: %InterruptDecision{action: "approve"}
  defp decision("edit", arguments), do: %InterruptDecision{action: "edit", arguments: arguments}
  defp decision("reject", _arguments), do: %InterruptDecision{action: "reject", reason: "candidate reject"}

  defp decision("respond", _arguments),
    do: %InterruptDecision{action: "respond", response: "human answer"}

  defp decision(other, _arguments), do: raise("unknown interrupt #{other}")
end

Praxo.GovernanceCandidate.run()
