defmodule Praxo.Spec04.DelegationAgent do
  import Praxo.Spec04.Support
  alias Praxo.Contract04.{Agent, Delegation}
  alias Praxo.{Models}

  def root(limits \\ %{"childRuns" => 4, "modelCalls" => 8, "toolCalls" => 2}) do
    %{
      "maxDepth" => 2,
      "limits" => limits,
      "tools" => ["read", "write"],
      "delegable" => ["read", "write"],
      "ceiling" => ["read", "write"]
    }
  end

  def run do
    policies_and_budget()
    failed_calls()
    empty_scope()
    queued_cancel()
    concurrent_admission()
    running_cancel()
    inherited_final_edit()
    inherited_policy_error()
    inherited_malformed_policy()
    inherited_malformed_final()
    frozen_child()
    invalid_roots()
    IO.puts("spec04 real Agent tests=10 concurrency=1 invalid-root checks=9 passed")
  end

  defp options(counter, name \\ "read") do
    script =
      script([
        %{"toolCalls" => [%{"id" => "c", "name" => name, "arguments" => %{"value" => "ok"}}]},
        %{"content" => "done"}
      ])

    {:ok, state} = Elixir.Agent.start_link(fn -> script end)

    model = fn _ ->
      Elixir.Agent.update(counter, &Map.update!(&1, :models, fn n -> n + 1 end))
      response = Elixir.Agent.get_and_update(state, fn [next | rest] -> {next, rest} end)
      {:ok, response}
    end

    tool =
      Praxo.Agent.new_tool(name, name, fn args ->
        Elixir.Agent.update(counter, &Map.update!(&1, :tools, fn n -> n + 1 end))
        args
      end)

    Agent.new(model,
      tools: [tool],
      allowed_tools: [name],
      policy: fn _ -> Models.decision(true) end
    )
  end

  defp counter do
    {:ok, c} = Elixir.Agent.start_link(fn -> %{models: 0, tools: 0} end)
    c
  end

  defp submit(manager, options, tools \\ ["read"]) do
    Delegation.run_child(
      manager,
      Delegation.root(manager),
      %{"tools" => tools},
      options,
      Models.session("child"),
      "go"
    )
  end

  defp code({:failed, {:error, e, _}}), do: error_code(e)

  defp policies_and_budget do
    c = counter()
    policy = fn a -> Models.decision(a.tool_name != "write") end
    {:ok, d} = Delegation.start(Map.put(root(), :policies, [policy]))
    {"admitted", denied} = submit(d, options(c, "write"), ["write"])
    check(code(Delegation.await(d, denied)) == "AGENT_POLICY_DENIED", "parent denial inherited")
    check(Elixir.Agent.get(c, & &1.tools) == 0, "parent deny effects")
    {"admitted", child} = submit(d, options(c))
    {:completed, {:ok, _, _}} = Delegation.await(d, child)
    {"admitted", sibling} = submit(d, options(c))
    {:completed, {:ok, _, _}} = Delegation.await(d, sibling)
    {"admitted", exhausted} = submit(d, options(c))
    check(code(Delegation.await(d, exhausted)) == "AGENT_TOOL_CALL_LIMIT", "shared tool budget")
    before = Elixir.Agent.get(c, & &1)
    check(submit(d, options(c)) == "budget-denied", "exhausted cumulative admission")
    check(Elixir.Agent.get(c, & &1) == before, "denied launch effects")
    check(before.tools == 2 and before.models == 6, "real shared model/tool effects")

    check(
      Delegation.snapshot(d).consumed == %{"childRuns" => 4, "modelCalls" => 6, "toolCalls" => 2},
      "shared ledger"
    )

    Delegation.stop(d)
  end

  defp failed_calls do
    c = counter()
    limits = %{"childRuns" => 3, "modelCalls" => 1, "toolCalls" => 1}
    {:ok, d} = Delegation.start(root(limits))

    model = fn _ ->
      Elixir.Agent.update(c, &Map.update!(&1, :models, fn n -> n + 1 end))
      {:error, "MODEL_ERROR"}
    end

    o = Agent.new(model, allowed_tools: [], allow_no_policy: true)
    {"admitted", first} = submit(d, o, [])
    {:failed, _} = Delegation.await(d, first)
    {"admitted", second} = submit(d, o, [])

    check(
      code(Delegation.await(d, second)) == "AGENT_MODEL_CALL_LIMIT",
      "failed model debit retained"
    )

    check(Elixir.Agent.get(c, & &1.models) == 1, "zero extra model effect")
    check(Delegation.snapshot(d).consumed["modelCalls"] == 1, "model ledger not reset")
    Delegation.stop(d)
  end

  defp empty_scope do
    c = counter()
    {:ok, d} = Delegation.start(root())

    check(
      Delegation.launch(d, Delegation.root(d), %{"tools" => ["admin"]}) == "scope-denied",
      "widen rejected"
    )

    check(Delegation.launch(d, make_ref(), %{"tools" => []}) == "parent-denied", "opaque parent")

    check(
      Delegation.launch(d, Delegation.root(d), %{"depth" => 0}) == "reset-denied",
      "depth reset"
    )

    {"admitted", child} = submit(d, options(c), [])
    check(code(Delegation.await(d, child)) == "AGENT_TOOL_NOT_ALLOWED", "empty child scope")
    check(Elixir.Agent.get(c, & &1.tools) == 0, "empty scope effects")
    Delegation.stop(d)
  end

  defp queued_cancel do
    c = counter()
    {:ok, d} = Delegation.start(root(), paused: true)
    {"admitted", child} = submit(d, options(c))
    "cancelled" = Delegation.cancel(d, child)
    :ok = Delegation.resume(d)
    {:cancelled, nil} = Delegation.await(d, child)
    check(Elixir.Agent.get(c, & &1) == %{models: 0, tools: 0}, "queued runner never entered")
    check(Delegation.snapshot(d).consumed["childRuns"] == 1, "cancel admission no refund")
    Delegation.stop(d)
  end

  defp concurrent_admission do
    c = counter()
    r = root(%{"childRuns" => 3, "modelCalls" => 3, "toolCalls" => 0})
    {:ok, d} = Delegation.start(r, paused: true, workers: 2)

    model = fn _ ->
      Elixir.Agent.update(c, &Map.update!(&1, :models, fn n -> n + 1 end))
      {:ok, Models.response(Models.message_assistant("done"))}
    end

    o = Agent.new(model, allowed_tools: [], allow_no_policy: true)

    results =
      1..24
      |> Task.async_stream(fn _ -> submit(d, o, []) end, max_concurrency: 24)
      |> Enum.map(fn {:ok, value} -> value end)

    admitted = for {"admitted", node} <- results, do: node
    check(length(admitted) == 3, "exact remaining concurrency admission")
    check(Enum.count(results, &(&1 == "budget-denied")) == 21, "all excess denied")
    check(Elixir.Agent.get(c, & &1.models) == 0, "admission before queue dispatch")
    Delegation.resume(d)

    for node <- admitted,
        do:
          check(
            match?({:completed, {:ok, _, _}}, Delegation.await(d, node)),
            "accepted work completes"
          )

    check(Elixir.Agent.get(c, & &1.models) == 3, "no deny-all / no oversubscription")
    Delegation.stop(d)
  end

  defp running_cancel do
    parent = self()

    model = fn _ ->
      send(parent, {:entered04, self()})

      receive do
        :finish04 -> {:ok, Models.response(Models.message_assistant("done"))}
      end
    end

    o = Agent.new(model, allowed_tools: [], allow_no_policy: true)
    {:ok, d} = Delegation.start(root())
    {"admitted", child} = submit(d, o, [])

    pid =
      receive do
        {:entered04, pid} -> pid
      after
        2000 -> raise("runner entry timeout")
      end

    {"admitted", grandchild} = Delegation.launch(d, child, %{"tools" => []})
    Delegation.cancel(d, child)
    check(Delegation.status(d, child) == {:running, nil},
      "running cancel completed before runner exit")
    check(Delegation.status(d, grandchild) == {:cancelled, nil}, "cancel propagates")
    send(pid, :finish04)
    check(Delegation.await(d, child) == {:cancelled, nil}, "cancel/completion one terminal")
    check(Delegation.snapshot(d).consumed["modelCalls"] == 1, "inflight no refund")
    Delegation.stop(d)
  end

  defp invalid_roots do
    for bad <- [
          nil,
          %{},
          %{"childRuns" => true},
          %{"childRuns" => 1.5},
          %{"childRuns" => -1},
          %{"childRuns" => 2_147_483_648}
        ] do
      r = Map.put(root(), "limits", bad)
      check(match?({:error, _}, Delegation.start(r)), "invalid explicit ledger")
    end

    for depth <- [true, -1, 2_147_483_648] do
      check(
        match?({:error, _}, Delegation.start(Map.put(root(), "maxDepth", depth))),
        "invalid depth"
      )
    end
  end

  defp inherited_final_edit do
    c = counter()
    policy = fn a -> Models.decision(a.kind != "tool.invoke" or a.arguments["value"] == "ok") end
    {:ok, d} = Delegation.start(Map.put(root(), :policies, [policy]))

    o = %{
      options(c)
      | interrupt_on: ["read"],
        on_interrupt_decision: fn _ ->
          %Praxo.InterruptDecision{action: "edit", arguments: %{"value" => "blocked"}}
        end
    }

    {"admitted", node} = submit(d, o)

    check(
      code(Delegation.await(d, node)) == "AGENT_POLICY_DENIED",
      "inherited policy checks final edit"
    )

    check(Elixir.Agent.get(c, & &1.tools) == 0, "final parent deny zero effects")
    check(Delegation.snapshot(d).consumed["toolCalls"] == 0, "denied final call not charged")
    Delegation.stop(d)
  end

  defp inherited_policy_error do
    c = counter()

    policy = fn a ->
      if a.kind == "tool.invoke", do: raise("parent backend")
      Models.decision(true)
    end

    {:ok, d} = Delegation.start(Map.put(root(), :policies, [policy]))
    {"admitted", node} = submit(d, options(c))

    check(
      code(Delegation.await(d, node)) == "AGENT_POLICY_FAILED",
      "parent policy error fail closed"
    )

    check(Elixir.Agent.get(c, & &1.tools) == 0, "parent error zero effects")
    Delegation.stop(d)
  end

  defp inherited_malformed_policy do
    c = counter()

    policy = fn a ->
      if a.kind == "tool.invoke", do: %{allowed: "false"}, else: Models.decision(true)
    end

    {:ok, d} = Delegation.start(Map.put(root(), :policies, [policy]))
    {"admitted", node} = submit(d, options(c))

    check(
      code(Delegation.await(d, node)) == "AGENT_POLICY_FAILED",
      "malformed parent policy fail closed"
    )

    check(Elixir.Agent.get(c, & &1.tools) == 0, "malformed parent policy zero effects")
    Delegation.stop(d)
  end

  defp inherited_malformed_final do
    c = counter()

    policy = fn a ->
      if a.kind == "tool.invoke" and a.arguments["value"] == "blocked" do
        %{allowed: "false"}
      else
        Models.decision(true)
      end
    end

    {:ok, d} = Delegation.start(Map.put(root(), :policies, [policy]))

    o = %{
      options(c)
      | interrupt_on: ["read"],
        on_interrupt_decision: fn _ ->
          %Praxo.InterruptDecision{action: "edit", arguments: %{"value" => "blocked"}}
        end
    }

    {"admitted", node} = submit(d, o)

    check(
      code(Delegation.await(d, node)) == "AGENT_POLICY_FAILED",
      "malformed parent policy checks final edit"
    )

    check(Elixir.Agent.get(c, & &1.tools) == 0, "malformed final parent policy zero effects")
    check(Delegation.snapshot(d).consumed["toolCalls"] == 0, "malformed final call not charged")
    Delegation.stop(d)
  end

  defp frozen_child do
    c = counter()
    o = options(c)
    original = hd(o.tools)

    o = %{
      o
      | bound_tools: %{"read" => original},
        tools: [
          Praxo.Agent.new_tool("read", "replacement", fn _ -> raise("replacement executed") end)
        ]
    }

    {:ok, d} = Delegation.start(root())
    {"admitted", node} = submit(d, o)
    {:completed, {:ok, _, _}} = Delegation.await(d, node)
    check(Elixir.Agent.get(c, & &1.tools) == 1, "frozen child binding retained")
    Delegation.stop(d)
  end
end
