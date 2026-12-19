defmodule Praxo.PluginProcess do
  @moduledoc """
  JSON-Lines process plugin host with token authentication, health handshake,
  invocation timeout, cooperative cancel, and typed call errors.
  """

  defmodule CallError do
    defexception [:code, :message]

    @codes ~w(CAPABILITY_DENIED NOT_ACTIVE NOT_FOUND INVALID_REQUEST TIMEOUT INTERNAL CANCELED)

    @impl true
    def exception(opts) do
      raw = to_string(Keyword.get(opts, :code, "INTERNAL"))
      code = if raw in @codes, do: raw, else: "INTERNAL"
      message = Keyword.get(opts, :message, "")
      %__MODULE__{code: code, message: if(message == "", do: code, else: message)}
    end
  end

  alias Praxo.Json

  defstruct [:port, :plugin_id, :token, :seq, :os_pid, active: false, process_group: false]

  @protocol_version 1
  @control_service "host.control"

  def start(config) do
    plugin_id = Map.fetch!(config, :plugin_id)
    path = Map.fetch!(config, :path)
    args = Map.get(config, :args, [])
    token = Map.get(config, :token, "")
    token = if token in [nil, ""], do: random_token(), else: token
    token_env = Map.get(config, :token_env_var, "PRAXOVELA_PLUGIN_TOKEN")

    resolved = System.find_executable(path) || path
    {executable, launch_args, process_group} =
      case {:os.type(), System.find_executable("setsid")} do
        {{:unix, _}, setsid} when is_binary(setsid) ->
          {setsid, [resolved | args], true}

        _ ->
          {resolved, args, false}
      end
    token_key = String.upcase(token_env)

    clear_env =
      System.get_env()
      |> Map.keys()
      |> Enum.reject(&(String.upcase(&1) == token_key))
      |> Enum.map(&{String.to_charlist(&1), false})

    port =
      Port.open({:spawn_executable, String.to_charlist(executable)}, [
        :binary,
        :exit_status,
        {:line, 8 * 1024 * 1024},
        {:args, Enum.map(launch_args, &String.to_charlist/1)},
        {:env,
         [{String.to_charlist(token_env), String.to_charlist(token)} | clear_env]}
      ])

    os_pid =
      case Port.info(port, :os_pid) do
        {:os_pid, pid} -> pid
        _ -> nil
      end

    state = %__MODULE__{
      port: port,
      plugin_id: plugin_id,
      token: token,
      seq: 0,
      os_pid: os_pid,
      process_group: process_group
    }

    case call(state, @control_service, "health", "", Map.get(config, :start_timeout, 10_000)) do
      {:ok, _payload} -> {:ok, %{state | active: true}}
      {:error, error} ->
        close_port(state)
        {:error, error}
    end
  end

  def invoke(state, service, method, payload, timeout \\ 30_000)

  def invoke(%__MODULE__{active: false}, _service, _method, _payload, _timeout) do
    {:error, %CallError{code: "NOT_ACTIVE", message: "plugin: host is not active"}}
  end

  def invoke(state, service, method, payload, timeout) do
    call(state, service, method, payload, timeout)
  end

  def stop(%__MODULE__{} = state) do
    _ =
      if state.active do
        call(state, @control_service, "shutdown", "", 5_000)
      end

    close_port(state)
    :ok
  end

  defp close_port(state) do
    if Port.info(state.port) != nil, do: Port.close(state.port)
    kill_process_tree(state)
    :ok
  end

  defp kill_process_tree(%__MODULE__{os_pid: pid, process_group: grouped}) do
    cond do
      not is_integer(pid) or pid <= 0 ->
        :ok

      match?({:unix, _}, :os.type()) and grouped ->
        case System.find_executable("kill") do
          nil -> :ok
          kill -> run_kill(kill, ["-9", "-#{pid}"])
        end

      match?({:win32, _}, :os.type()) ->
        case System.find_executable("taskkill") do
          nil -> :ok
          taskkill -> run_kill(taskkill, ["/PID", Integer.to_string(pid), "/T", "/F"])
        end

      true ->
        :ok
    end
  end

  defp run_kill(executable, args) do
    System.cmd(executable, args, stderr_to_stdout: true)
  rescue
    _ -> :ok
  end

  defp call(state, service, method, payload, timeout) do
    seq = state.seq + 1
    id = "req-#{seq}"
    frame = %{
      "id" => id,
      "version" => @protocol_version,
      "plugin_id" => state.plugin_id,
      "service" => service,
      "method" => method,
      "token" => state.token,
      "payload" => Base.encode64(payload || "")
    }

    case Port.command(state.port, Json.encode(frame) <> "\n") do
      true -> await(state, id, timeout)
      false -> {:error, %CallError{code: "INTERNAL", message: "plugin: process closed"}}
    end
  end

  defp await(state, id, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_until(state, id, deadline)
  end

  defp await_until(state, id, deadline) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining <= 0 do
      await_timeout(state, id)
    else
      receive do
        {port, {:data, {:eol, line}}} when port == state.port ->
          case Json.parse(line) do
            {:ok, response} when is_map(response) ->
              cond do
                response["id"] != id ->
                  await_until(state, id, deadline)

                response["ok"] != true ->
                  {:error, error(response["code"], response["message"])}

                true ->
                  case Base.decode64(to_string(response["payload"] || "")) do
                    {:ok, payload} -> {:ok, payload}
                    :error -> {:error, %CallError{code: "INTERNAL", message: "plugin: invalid payload"}}
                  end
              end

            _ ->
              await_until(state, id, deadline)
          end

        {port, {:exit_status, status}} when port == state.port ->
          {:error, %CallError{code: "INTERNAL", message: "plugin: process exited #{status}"}}
      after
        remaining ->
          await_timeout(state, id)
      end
    end
  end

  defp await_timeout(state, id) do
    send_cancel(state, id)
    close_port(state)
    {:error, %CallError{code: "TIMEOUT", message: "plugin: invocation timed out"}}
  end

  defp send_cancel(state, id) do
    frame = %{
      "id" => id,
      "version" => @protocol_version,
      "plugin_id" => state.plugin_id,
      "service" => @control_service,
      "method" => "cancel",
      "token" => state.token
    }

    Port.command(state.port, Json.encode(frame) <> "\n")
  rescue
    _ -> false
  end

  defp error(code, message) do
    raw = to_string(code || "INTERNAL")
    allowed = ~w(CAPABILITY_DENIED NOT_ACTIVE NOT_FOUND INVALID_REQUEST TIMEOUT INTERNAL CANCELED)
    %CallError{code: if(raw in allowed, do: raw, else: "INTERNAL"), message: to_string(message || "")}
  end

  defp random_token do
    :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)
  end
end
