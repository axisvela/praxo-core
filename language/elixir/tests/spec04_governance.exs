defmodule Praxo.Spec04.Governance do
  import Praxo.Spec04.Support
  alias Praxo.Contract04.Agent
  alias Praxo.{Models, Sink}

  def run do
    vectors = fixture("governance.json")["vectors"]
    common = Enum.filter(vectors, &(&1["scope"] == "common"))
    Enum.each(common, &vector/1)
    check(length(common) == 11, "governance fixture cardinality")
    check(Enum.count(vectors, &(&1["scope"] == "seam")) == 1, "Go seam cardinality")
    edges()
    IO.puts("spec04 governance common=11 passed; skipped=1 unsupported Go on-tool-call seam")
    IO.puts("spec04 governance public-entry edge checks=4 passed")
  end

  defp edges do
    model = Praxo.Agent.static_model("done")
    o = Agent.new(model)
    {:error, e, _} = Agent.run(o, Models.session("missing"), "go")
    check(error_code(e) == "AGENT_POLICY_REQUIRED", "public required policy")
    {:error, e, _} = Agent.run(%{o | allow_no_policy: true}, Models.session("missing"), "go")
    check(error_code(e) == "AGENT_TOOL_SCOPE_REQUIRED", "public required scope")
    tool = Praxo.Agent.new_tool("read", "read")
    frozen = Agent.all_registered(%{o | tools: [tool], allow_no_policy: true})

    check(
      frozen.bound_tools == %{"read" => tool} and frozen.allowed_tools == ["read"],
      "public all-registered snapshot"
    )

    {:ok, _, _} = Agent.run(frozen, Models.session("frozen"), "go")
    Process.put(:approval_policy04, true)
    Process.put(:approval_effect04, 0)

    tool =
      Praxo.Agent.new_tool("read", "read", fn _ ->
        Process.put(:approval_effect04, Process.get(:approval_effect04) + 1)
      end)

    responses =
      script([
        %{"toolCalls" => [%{"id" => "c", "name" => "read", "arguments" => %{}}]},
        %{"content" => "done"}
      ])

    o =
      Agent.new(Praxo.Agent.scripted_model(responses),
        tools: [tool],
        allowed_tools: ["read"],
        policy: fn a ->
          Models.decision(a.kind != "tool.invoke" or Process.get(:approval_policy04))
        end,
        interrupt_on: ["read"],
        on_interrupt_decision: fn _ ->
          Process.put(:approval_policy04, false)
          %Praxo.InterruptDecision{action: "approve"}
        end
      )

    {:error, e, _} = Agent.run(o, Models.session("changed-policy"), "go")

    check(
      error_code(e) == "AGENT_POLICY_DENIED" and Process.get(:approval_effect04) == 0,
      "unmodified approval still requires final authorization"
    )
  end

  defp vector(v) do
    Process.put(:effects04, [])
    Process.put(:authorized04, nil)
    Process.put(:history04, [])
    Process.put(:script04, script(v["script"]))

    model = fn request ->
      Process.put(:history04, request.messages)
      [response | rest] = Process.get(:script04)
      Process.put(:script04, rest)
      {:ok, response}
    end

    tools =
      Enum.map(v["tools"], fn name ->
        Praxo.Agent.new_tool(name, name, fn args ->
          Process.put(:effects04, Process.get(:effects04) ++ [{name, args}])
          args
        end)
      end)

    policy = fn action ->
      if action.kind == "model.generate" do
        Models.decision(true)
      else
        Process.put(:authorized04, action.tool_name)
        if v["policyErrorOnTool"] == action.tool_name, do: raise("backend unavailable")
        p = v["policy"] || %{}
        path = p["allowNestedPath"] || p["allowArgument"]
        value = if path, do: get_in(action.arguments, String.split(path, "."))

        Models.decision(
          action.tool_name not in (p["denyTools"] || []) and
            (path == nil or value in p["allowValues"])
        )
      end
    end

    before = fn call ->
      args = merge(call.arguments, v["beforeToolDeepPatch"] || v["beforeToolPatch"] || %{})
      %{call | arguments: args, name: v["beforeToolRename"] || call.name}
    end

    callback = fn interrupt ->
      patched = %{
        interrupt.call
        | arguments: merge(interrupt.call.arguments, v["approvalCallbackPatch"] || %{})
      }

      check(patched.id == interrupt.call.id, "approval ID immutable")
      %Praxo.InterruptDecision{action: v["interrupt"], arguments: v["interruptArguments"]}
    end

    options =
      Agent.new(model,
        tools: tools,
        allowed_tools: v["tools"],
        policy: policy,
        middleware: [%{before_tool: before}],
        events: Sink.new(),
        max_steps: v["maxSteps"],
        interrupt_on: if(v["interrupt"], do: [v["interruptTool"]], else: []),
        on_interrupt_decision: if(v["interrupt"], do: callback, else: nil)
      )

    outcome = Agent.run(options, Models.session("gov04"), "go")
    expect = v["expect"]
    alternatives = expect["acceptedOutcomes"] || [expect]
    check(Enum.any?(alternatives, &matches?(&1, outcome)), "#{v["id"]}: #{inspect(outcome)}")
    final = Enum.find(alternatives, &matches?(&1, outcome))
    effects = Process.get(:effects04)

    if final["invokedArguments"],
      do: check(Enum.map(effects, &elem(&1, 1)) == final["invokedArguments"], "invoked arguments")

    if final["invokedToolNames"],
      do: check(Enum.map(effects, &elem(&1, 0)) == final["invokedToolNames"], "invoked target")

    if final["lastAuthorizedToolName"],
      do:
        check(
          Process.get(:authorized04) == final["lastAuthorizedToolName"],
          "final authorization target"
        )

    if effects != [] and match?({:ok, _, _}, outcome) do
      history = Process.get(:history04)
      calls = Enum.flat_map(history, & &1.tool_calls)
      results = Enum.filter(history, &(&1.role == "tool"))
      check(Enum.map(calls, &{&1.name, &1.arguments}) == effects, "history/execution mismatch")
      check(Enum.map(calls, & &1.id) == Enum.map(results, & &1.tool_id), "history result IDs")
    end
  end

  defp matches?(expect, outcome) do
    count = length(Process.get(:effects04))

    count == expect["toolInvocations"] and
      case outcome do
        {:error, error, _} ->
          expect["error"] == true and error_code(error) == expect["errorCode"]

        {:ok, result, returned} ->
          expect["error"] != true and
            (expect["output"] == nil or result.output == expect["output"]) and
            (expect["events"] == nil or returned.events.kinds == expect["events"])
      end
  end
end
