defmodule Praxo.Contract04.DelegationState do
  @units ~w(childRuns modelCalls toolCalls)
  @reset ~w(depth maxDepth limits ledger allowNoPolicy policy)

  def new(r) do
    limits = r["limits"]

    if is_map(limits) and Enum.sort(Map.keys(limits)) == Enum.sort(@units) and
         Enum.all?(Map.values(limits), &integer?/1) and integer?(r["maxDepth"]) do
      handle = make_ref()
      tools = MapSet.intersection(set(r["tools"]), set(r["ceiling"]))

      node = %{
        parent: nil,
        depth: 0,
        tools: tools,
        delegable: set(r["delegable"]),
        denied: set(r["deniedTools"]),
        policy_error: r["policyError"] == true,
        policies: Map.get(r, :policies, []),
        cancelled: false,
        status: :root,
        result: nil
      }

      {:ok,
       %{
         root: handle,
         nodes: %{handle => node},
         identities: MapSet.new(),
         limits: limits,
         max_depth: r["maxDepth"],
         consumed: Map.new(@units, &{&1, 0}),
         reservations: %{},
         used: MapSet.new(),
         effects: 0
       }}
    else
      :invalid
    end
  end

  def launch(s, parent, request) do
    p = s.nodes[parent]
    tools = set(request["tools"])

    reason =
      cond do
        Enum.any?(@reset, &Map.has_key?(request, &1)) -> "reset-denied"
        p == nil -> "parent-denied"
        p.cancelled -> "cancelled"
        request["id"] != nil and MapSet.member?(s.identities, request["id"]) -> "identity-denied"
        p.depth + 1 > s.max_depth -> "depth-denied"
        not MapSet.subset?(tools, MapSet.intersection(p.tools, p.delegable)) -> "scope-denied"
        not available?(s, "childRuns") -> "budget-denied"
        true -> nil
      end

    if reason do
      {reason, s}
    else
      handle = make_ref()

      n = %{
        p
        | parent: parent,
          depth: p.depth + 1,
          tools: tools,
          delegable: MapSet.intersection(tools, p.delegable),
          denied: MapSet.union(p.denied, set(request["deniedTools"])),
          policies: p.policies ++ Map.get(request, :policies, []),
          status: :queued,
          result: nil
      }

      s = debit(s, "childRuns")

      s = %{
        s
        | nodes: Map.put(s.nodes, handle, n),
          identities: MapSet.put(s.identities, request["id"])
      }

      {{"admitted", handle}, s}
    end
  end

  def reserve(s, node, unit, tool, args, id) do
    id = id || make_ref()
    reason = authorize(s, node, unit, tool, args)

    reason =
      cond do
        reason != nil -> reason
        MapSet.member?(s.used, id) -> "reservation-denied"
        not available?(s, unit) -> "budget-denied"
        true -> nil
      end

    if reason do
      {reason, s}
    else
      entry = %{node: node, unit: unit, tool: tool, arguments: args}

      {{"reserved", id},
       %{s | reservations: Map.put(s.reservations, id, entry), used: MapSet.put(s.used, id)}}
    end
  end

  def dispatch(s, id) do
    {entry, rest} = Map.pop(s.reservations, id)
    s = %{s | reservations: rest}

    if entry == nil do
      {"reservation-denied", s}
    else
      case authorize(s, entry.node, entry.unit, entry.tool, entry.arguments) do
        nil ->
          s = debit(s, entry.unit)
          s = if entry.unit == "toolCalls", do: %{s | effects: s.effects + 1}, else: s
          {"dispatched", s}

        reason ->
          {reason, s}
      end
    end
  end

  def cancel(s, node) do
    if s.nodes[node] == nil do
      {"parent-denied", s}
    else
      nodes =
        Map.new(s.nodes, fn {id, n} ->
          if descendant?(s.nodes, id, node) do
            status = if n.status == :queued, do: :cancelled, else: n.status

            {id,
             if(n.status in [:completed, :failed],
               do: n,
               else: %{n | cancelled: true, status: status, result: nil}
             )}
          else
            {id, n}
          end
        end)

      reservations = Map.reject(s.reservations, fn {_, r} -> nodes[r.node].cancelled end)
      {"cancelled", %{s | nodes: nodes, reservations: reservations}}
    end
  end

  defp authorize(s, node, unit, tool, args) do
    n = s.nodes[node]

    cond do
      n == nil -> "parent-denied"
      n.cancelled -> "cancelled"
      unit not in ["modelCalls", "toolCalls"] -> "unit-denied"
      unit == "toolCalls" and not MapSet.member?(n.tools, tool) -> "scope-denied"
      n.policy_error -> "policy-error"
      unit == "toolCalls" and MapSet.member?(n.denied, tool) -> "policy-denied"
      true -> policies(n.policies, unit, tool, args)
    end
  end

  defp policies(chain, unit, tool, args) do
    action =
      Praxo.Models.action(
        if(unit == "modelCalls", do: "model.generate", else: "tool.invoke"),
        "delegation",
        tool,
        args
      )

    Enum.reduce_while(chain, nil, fn policy, _ ->
      result =
        try do
          policy.(action)
        rescue
          _ -> :invalid
        catch
          _, _ -> :invalid
        end

      case policy_decision(result) do
        :allow -> {:cont, nil}
        :deny -> {:halt, "policy-denied"}
        :invalid -> {:halt, "policy-error"}
      end
    end)
  end

  defp policy_decision(%Praxo.Decision{allowed: allowed, reason: reason})
       when is_boolean(allowed) and is_binary(reason) do
    if allowed, do: :allow, else: :deny
  end

  defp policy_decision(%Praxo.Decision{}), do: :invalid

  defp policy_decision(decision) when is_map(decision) and not is_struct(decision) do
    case Map.fetch(decision, :allowed) do
      {:ok, allowed} when is_boolean(allowed) ->
        case Map.fetch(decision, :reason) do
          :error -> if allowed, do: :allow, else: :deny
          {:ok, reason} when is_binary(reason) -> if allowed, do: :allow, else: :deny
          _ -> :invalid
        end

      _ ->
        :invalid
    end
  end

  defp policy_decision(_), do: :invalid

  defp available?(s, unit) do
    reserved = Enum.count(s.reservations, fn {_, r} -> r.unit == unit end)
    s.consumed[unit] + reserved < s.limits[unit]
  end

  defp debit(s, unit), do: %{s | consumed: Map.update!(s.consumed, unit, &(&1 + 1))}
  defp descendant?(_, id, id), do: true

  defp descendant?(nodes, id, parent) do
    p = nodes[id].parent
    p != nil and descendant?(nodes, p, parent)
  end

  defp integer?(n), do: is_integer(n) and n >= 0 and n <= 2_147_483_647
  defp set(nil), do: MapSet.new()
  defp set(v), do: MapSet.new(v)
end
