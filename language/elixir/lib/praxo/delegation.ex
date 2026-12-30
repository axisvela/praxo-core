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

defmodule Praxo.SubagentManager do
  @terminal ["completed", "failed", "canceled"]

  defstruct run: nil, update: nil, state: nil

  def new(run, update \\ nil) when is_function(run, 1) do
    {:ok, state} = Agent.start_link(fn -> %{tasks: %{}, sequence: 0} end)
    %__MODULE__{run: run, update: update, state: state}
  end

  def launch(%__MODULE__{state: state} = manager, %Praxo.SubagentRequest{} = request) do
    if request.parent_session_id == "" or request.agent_id == "" do
      raise Praxo.Error,
        code: "SUBAGENT_INVALID",
        message: "agent: subagent parent session and agent id are required"
    end

    {id, task} =
      Agent.get_and_update(state, fn current ->
        sequence = current.sequence + 1
        id = "subagent-#{sequence}"
        now = timestamp()

        task = %Praxo.SubagentTask{
          id: id,
          parent_session_id: request.parent_session_id,
          agent_id: request.agent_id,
          mode: if(request.mode == "fork", do: "fork", else: "isolated"),
          status: "queued",
          created_at: now,
          updated_at: now
        }

        {{id, task},
         %{
           current
           | sequence: sequence,
             tasks:
               Map.put(current.tasks, id, %{
                 task: task,
                 pid: nil,
                 cancel_requested: false
               })
         }}
      end)

    deadline_context = Praxo.Execution.deadline_context()

    pid =
      spawn(fn ->
        receive do
          :start ->
            Praxo.Execution.with_deadline_context(deadline_context, fn ->
              execute(manager, id, request)
            end)
        end
      end)

    Agent.update(state, fn current ->
      update_in(current.tasks[id], fn entry -> %{entry | pid: pid} end)
    end)
    send(pid, :start)
    task
  end

  def check(%__MODULE__{state: state}, task_id) do
    Agent.get(state, fn current ->
      case Map.get(current.tasks, task_id) do
        nil -> nil
        entry -> entry.task
      end
    end)
  end

  def wait(%__MODULE__{state: state} = manager, task_id, timeout \\ nil) do
    deadline = if timeout == nil, do: nil, else: System.monotonic_time(:millisecond) + timeout
    do_wait(manager, state, task_id, deadline)
  end

  def update(%__MODULE__{state: state, update: update} = _manager, task_id, prompt) do
    if update == nil do
      raise Praxo.Error,
        code: "SUBAGENT_UPDATE_UNSUPPORTED",
        message: "agent: subagent update unsupported"
    end

    entry = Agent.get(state, fn current -> Map.get(current.tasks, task_id) end)

    cond do
      entry == nil ->
        raise Praxo.Error, code: "SUBAGENT_NOT_FOUND",
          message: "agent: unknown subagent task \"#{task_id}\""

      entry.task.status != "running" or entry.cancel_requested ->
        raise Praxo.Error, code: "SUBAGENT_NOT_RUNNING",
          message: "agent: subagent task \"#{task_id}\" is not running"

      true ->
        update.(task_id, prompt)
    end
  end

  def cancel(%__MODULE__{state: state}, task_id) do
    result =
      Agent.get_and_update(state, fn current ->
        case Map.get(current.tasks, task_id) do
          nil ->
            {:missing, current}

          entry ->
            if entry.task.status in @terminal or entry.cancel_requested do
              {:noop, current}
            else
              entry = %{entry | cancel_requested: true}

              {entry.pid,
               %{current | tasks: Map.put(current.tasks, task_id, entry)}}
            end
        end
      end)

    case result do
      :missing ->
        raise Praxo.Error, code: "SUBAGENT_NOT_FOUND",
          message: "agent: unknown subagent task \"#{task_id}\""

      :noop ->
        :ok

      pid ->
        cancel_pid(state, task_id, pid)
        :ok
    end
  end

  defp do_wait(manager, state, task_id, deadline) do
    task = check(%__MODULE__{state: state}, task_id)
    cond do
      task == nil ->
        raise Praxo.Error, code: "SUBAGENT_NOT_FOUND",
          message: "agent: unknown subagent task \"#{task_id}\""
      task.status in @terminal ->
        task
      deadline != nil and System.monotonic_time(:millisecond) >= deadline ->
        raise Praxo.Error, code: "SUBAGENT_TIMEOUT",
          message: "agent: subagent wait timed out"
      true ->
        Process.sleep(10)
        do_wait(manager, state, task_id, deadline)
    end
  end

  defp cancel_pid(state, task_id, pid) do
    spawn(fn ->
      if is_pid(pid) and Process.alive?(pid) do
        ref = Process.monitor(pid)
        Process.exit(pid, :kill)

        receive do
          {:DOWN, ^ref, :process, ^pid, _reason} ->
            finish(state, task_id, "canceled")
        after
          30_000 ->
            Process.demonitor(ref, [:flush])
        end
      else
        finish(state, task_id, "canceled")
      end
    end)
  end

  defp execute(manager, task_id, request) do
    if start(manager.state, task_id) do
      try do
        result = manager.run.(request)
        finish(manager.state, task_id, "completed", output: result.output)
      rescue
        error ->
          finish(manager.state, task_id, "failed",
            error: Exception.message(error)
          )
      end
    end
  end

  defp start(state, task_id) do
    Agent.get_and_update(state, fn current ->
      entry = Map.get(current.tasks, task_id)

      cond do
        entry == nil or entry.task.status in @terminal ->
          {false, current}

        entry.cancel_requested ->
          entry = put_task(entry, "canceled", "", "")
          {false, %{current | tasks: Map.put(current.tasks, task_id, entry)}}

        true ->
          entry = put_task(entry, "running", "", "")
          {true, %{current | tasks: Map.put(current.tasks, task_id, entry)}}
      end
    end)
  end

  defp finish(state, task_id, status, opts \\ []) do
    Agent.update(state, fn current ->
      entry = Map.get(current.tasks, task_id)

      if entry == nil or entry.task.status in @terminal do
        current
      else
        {status, output, error} =
          if entry.cancel_requested do
            {"canceled", "", ""}
          else
            {status, Keyword.get(opts, :output, ""),
             Keyword.get(opts, :error, "")}
          end

        entry = put_task(entry, status, output, error)
        %{current | tasks: Map.put(current.tasks, task_id, entry)}
      end
    end)
  end

  defp put_task(entry, status, output, error) do
    task = %{
      entry.task
      | status: status,
        output: output,
        error: error,
        updated_at: timestamp()
    }

    %{entry | task: task}
  end

  defp timestamp, do: DateTime.utc_now() |> DateTime.to_iso8601()
end
