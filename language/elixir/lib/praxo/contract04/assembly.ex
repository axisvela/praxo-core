defmodule Praxo.Contract04.Assembly do
  use GenServer

  def start(options, leases, report), do: GenServer.start(__MODULE__, {options, leases, report})

  def run(handle, session, prompt) do
    case GenServer.call(handle, :pin) do
      {:ok, options, revision} ->
        try do
          {revision, Praxo.Contract04.Agent.run(options, session, prompt)}
        after
          GenServer.call(handle, :unpin)
        end

      :released ->
        {:error, :released}
    end
  end

  def release(handle), do: GenServer.call(handle, :release, 10_000)
  def options(handle), do: GenServer.call(handle, :options)

  def cleanup(leases) do
    Enum.each(leases, fn lease ->
      if lease[:owned] == true and is_function(lease[:close], 0) do
        task =
          Task.async(fn ->
            try do
              lease.close.()
            rescue
              _ -> :cleanup_failed
            catch
              _, _ -> :cleanup_failed
            end
          end)

        Task.yield(task, 2_000) || Task.shutdown(task, :brutal_kill)
      end
    end)

    :ok
  end

  @impl true
  def init({options, leases, report}) do
    {:ok,
     %{
       options: options,
       leases: leases,
       report: report,
       pins: 0,
       released: false,
       revision: make_ref()
     }}
  end

  @impl true
  def handle_call(:options, _, s), do: {:reply, s.options, s}
  def handle_call(:pin, _, %{released: true} = s), do: {:reply, :released, s}
  def handle_call(:pin, _, s), do: {:reply, {:ok, s.options, s.revision}, %{s | pins: s.pins + 1}}
  def handle_call(:unpin, _, s), do: {:reply, :ok, close_if_ready(%{s | pins: s.pins - 1})}
  def handle_call(:release, _, s), do: {:reply, :ok, close_if_ready(%{s | released: true})}

  defp close_if_ready(%{released: true, pins: 0} = s) do
    cleanup(s.leases)
    %{s | leases: []}
  end

  defp close_if_ready(s), do: s
end
