defmodule Praxo.Contract04.Delegation do
  use GenServer
  alias Praxo.Contract04.DelegationState, as: State

  def start(root, opts \\ []), do: GenServer.start(__MODULE__, {root, opts})
  def root(manager), do: GenServer.call(manager, :root)
  def launch(manager, parent, request), do: GenServer.call(manager, {:launch, parent, request})

  def reserve(manager, node, unit, tool \\ nil, arguments \\ %{}, identity \\ nil),
    do: GenServer.call(manager, {:reserve, node, unit, tool, arguments, identity})

  def dispatch(manager, reservation), do: GenServer.call(manager, {:dispatch, reservation})
  def release(manager, reservation), do: GenServer.call(manager, {:release, reservation})
  def cancel(manager, node), do: GenServer.call(manager, {:cancel, node})
  def snapshot(manager), do: GenServer.call(manager, :snapshot)
  def status(manager, node), do: GenServer.call(manager, {:status, node})
  def resume(manager), do: GenServer.call(manager, :resume)
  def stop(manager), do: GenServer.stop(manager)

  def call(manager, node, unit, tool \\ nil, arguments \\ %{}) do
    case reserve(manager, node, unit, tool, arguments) do
      {"reserved", reservation} -> dispatch(manager, reservation)
      reason -> reason
    end
  end

  def run_child(manager, parent, request, options, session, prompt) do
    case launch(manager, parent, request) do
      {"admitted", node} ->
        :ok = GenServer.call(manager, {:queue, node, options, session, prompt})
        {"admitted", node}

      reason ->
        reason
    end
  end

  def await(manager, node, timeout \\ 5_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_until(manager, node, deadline)
  end

  defp await_until(manager, node, deadline) do
    case status(manager, node) do
      {state, result} when state in [:completed, :failed, :cancelled] ->
        {state, result}

      _ ->
        if System.monotonic_time(:millisecond) >= deadline do
          {:error, :timeout}
        else
          receive do
          after
            2 -> await_until(manager, node, deadline)
          end
        end
    end
  end

  @impl true
  def init({root, opts}) do
    workers = Keyword.get(opts, :workers, 2)
    paused = Keyword.get(opts, :paused, false)

    case {State.new(root),
          is_integer(workers) and workers > 0 and workers <= 128 and is_boolean(paused)} do
      {{:ok, s}, true} ->
        {:ok, Map.merge(s, %{queue: [], active: %{}, paused: paused, workers: workers})}

      _ ->
        {:stop, :invalid_root}
    end
  end

  @impl true
  def handle_call(:root, _, s), do: {:reply, s.root, s}
  def handle_call(:snapshot, _, s), do: {:reply, %{consumed: s.consumed, effects: s.effects}, s}

  def handle_call({:status, node}, _, s) do
    n = s.nodes[node]
    {:reply, if(n, do: {n.status, n.result}, else: {:error, :unknown}), s}
  end

  def handle_call({:launch, parent, request}, _, s) do
    {result, s} = State.launch(s, parent, request)
    {:reply, result, s}
  end

  def handle_call({:reserve, node, unit, tool, args, id}, _, s) do
    {result, s} = State.reserve(s, node, unit, tool, args, id)
    {:reply, result, s}
  end

  def handle_call({:dispatch, reservation}, _, s) do
    {result, s} = State.dispatch(s, reservation)
    {:reply, result, s}
  end

  def handle_call({:release, reservation}, _, s) do
    {entry, rest} = Map.pop(s.reservations, reservation)
    {:reply, if(entry, do: "released", else: "reservation-denied"), %{s | reservations: rest}}
  end

  def handle_call({:cancel, node}, _, s) do
    {result, s} = State.cancel(s, node)
    {:reply, result, s}
  end

  def handle_call({:queue, node, options, session, prompt}, _, s) do
    {:reply, :ok, schedule(%{s | queue: s.queue ++ [{node, options, session, prompt}]})}
  end

  def handle_call(:resume, _, s), do: {:reply, :ok, schedule(%{s | paused: false})}

  @impl true
  def handle_info({:done, node, result}, s) do
    n = s.nodes[node]
    status = if match?({:ok, _, _}, result), do: :completed, else: :failed

    n =
      if n.cancelled do
        %{n | status: :cancelled, result: nil}
      else
        %{n | status: status, result: result}
      end

    s = %{s | nodes: Map.put(s.nodes, node, n), active: Map.delete(s.active, node)}
    {:noreply, schedule(s)}
  end

  defp schedule(%{paused: true} = s), do: s
  defp schedule(%{queue: []} = s), do: s
  defp schedule(s) when map_size(s.active) >= s.workers, do: s

  defp schedule(s) do
    [{node, options, session, prompt} | rest] = s.queue
    s = %{s | queue: rest}

    if s.nodes[node].cancelled do
      schedule(s)
    else
      manager = self()

      pid =
        spawn(fn ->
          result =
            try do
              Praxo.Contract04.DelegationAgent.run(manager, node, options, session, prompt)
            rescue
              _ -> {:error, "EXECUTION_INTERNAL", options}
            catch
              _, _ -> {:error, "EXECUTION_INTERNAL", options}
            end

          send(manager, {:done, node, result})
        end)

      n = %{s.nodes[node] | status: :running}
      schedule(%{s | nodes: Map.put(s.nodes, node, n), active: Map.put(s.active, node, pid)})
    end
  end
end
