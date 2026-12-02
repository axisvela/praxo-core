defmodule RemoteError do
  defexception [:code, :message]
end

defmodule WorkspaceConfig do
  defstruct endpoint: "",
            session_mode: "create",
            session_id: "",
            ttl: 60.0,
            cleanup: "destroy",
            files: "read-write",
            execute: true,
            network: "deny",
            command_timeout: 30.0,
            max_output_bytes: 1_048_576

  def new(endpoint), do: %__MODULE__{endpoint: endpoint}

  def validate(%__MODULE__{} = config) do
    uri = URI.parse(config.endpoint)

    if uri.scheme not in ["http", "https"] do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "unsupported endpoint scheme"
    end

    if is_nil(uri.host) or uri.host == "" do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "endpoint host is required"
    end

    if uri.userinfo != nil do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "endpoint must not embed credentials"
    end

    if uri.query != nil or uri.fragment != nil do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "endpoint must not include query or fragment"
    end

    if uri.scheme == "http" and not loopback?(uri.host) do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "plain http is limited to loopback"
    end

    if config.session_mode not in ["create", "attach"] do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "unsupported session mode"
    end

    if config.session_mode == "create" and config.session_id != "" do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "create mode must not set a session id"
    end

    if config.session_mode == "attach" and config.session_id == "" do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "attach mode requires a session id"
    end

    if config.ttl <= 0 or config.ttl > 86_400 do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "ttl is out of range"
    end

    if config.cleanup not in ["destroy", "detach"] do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "unsupported cleanup"
    end

    if config.session_mode == "create" and config.cleanup != "destroy" do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "created sessions must be destroyed"
    end

    if config.files not in ["read", "read-write"] do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "unsupported files mode"
    end

    if config.network != "deny" do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "only network deny is supported"
    end

    if config.command_timeout <= 0 or config.command_timeout > 3_600 do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "command timeout is out of range"
    end

    if config.max_output_bytes <= 0 or config.max_output_bytes > 16_777_216 do
      raise RemoteError, code: "INVALID_ARGUMENT", message: "max output bytes is out of range"
    end
  end

  defp loopback?(host), do: host == "localhost" or host == "::1" or String.starts_with?(host, "127.")
end

defmodule Client do
  defstruct base: "", token: ""

  def new(base, token) do
    _ = Application.ensure_all_started(:inets)
    _ = Application.ensure_all_started(:ssl)
    %__MODULE__{base: String.trim_trailing(base, "/"), token: token}
  end

  def open(client, config, idempotency_key) do
    WorkspaceConfig.validate(config)

    if config.session_mode == "attach" do
      attached = request(client, "POST", "/sessions/#{encode(config.session_id)}/attach")
      attached["id"]
    else
      capabilities = ["files.read"]
      capabilities = if config.files == "read-write", do: capabilities ++ ["files.write"], else: capabilities
      capabilities = if config.execute, do: capabilities ++ ["commands.execute"], else: capabilities

      created =
        create_session(client, %{
          "idempotencyKey" => idempotency_key,
          "ttlMs" => round(config.ttl * 1000),
          "capabilities" => capabilities
        })

      created["id"]
    end
  end

  def create_session(client, body) do
    key = body["idempotencyKey"] || ""
    if key == "", do: raise(RemoteError, code: "INVALID_ARGUMENT", message: "idempotency key is required")
    request(client, "POST", "/sessions", [], body, key)
  end

  def submit_command(client, session_id, body) do
    key = body["idempotencyKey"] || ""
    if key == "", do: raise(RemoteError, code: "INVALID_ARGUMENT", message: "idempotency key is required")
    request(client, "POST", "/sessions/#{encode(session_id)}/operations", [], body, key)
  end

  def get_operation(client, id), do: request(client, "GET", "/operations/#{encode(id)}")

  def cancel(client, id, key), do: request(client, "POST", "/operations/#{encode(id)}/cancel", [], nil, key)

  def close_session(client, id, key), do: request(client, "POST", "/sessions/#{encode(id)}/close", [], nil, key)

  def read_file(client, session_id, path) do
    payload = request(client, "GET", "/sessions/#{encode(session_id)}/files", [{"path", path}])
    {Base.decode64!(payload["contentBase64"] || ""), payload}
  end

  def write_file(client, session_id, path, data) do
    request(
      client,
      "PUT",
      "/sessions/#{encode(session_id)}/files",
      [{"path", path}],
      %{"contentBase64" => Base.encode64(data)}
    )
  end

  def delete_file(client, session_id, path) do
    request(client, "DELETE", "/sessions/#{encode(session_id)}/files", [{"path", path}])
  end

  def list_entries(client, session_id, path) do
    payload = request(client, "GET", "/sessions/#{encode(session_id)}/entries", [{"path", path}])
    payload["entries"] || []
  end

  def run(client, session_id, argv) do
    if argv == [], do: raise(RemoteError, code: "INVALID_ARGUMENT", message: "argv is required")

    operation =
      submit_command(client, session_id, %{
        "idempotencyKey" => operation_key("run"),
        "argv" => argv,
        "timeoutMs" => 30_000,
        "maxOutputBytes" => 1_048_576
      })

    operation = await(client, operation, System.monotonic_time(:millisecond) + 35_000)

    if operation["state"] != "succeeded" do
      code = get_in(operation, ["error", "code"]) || "UNAVAILABLE"
      raise RemoteError, code: code, message: "operation ended #{operation["state"]}"
    end

    operation
  end

  defp await(client, operation, deadline) do
    if operation["state"] in ["succeeded", "failed", "canceled", "outcome_unknown"] do
      operation
    else
      if System.monotonic_time(:millisecond) > deadline do
        try do
          cancel(client, operation["id"], operation_key("cancel"))
        rescue
          RemoteError -> :ok
        end

        raise RemoteError, code: "OUTCOME_UNKNOWN", message: "command did not finish"
      end

      Process.sleep(10)
      await(client, get_operation(client, operation["id"]), deadline)
    end
  end

  defp request(client, method, path, query \\ [], body \\ nil, key \\ nil) do
    url = client.base <> "/workspace/v1" <> path <> query_string(query)

    headers = [{~c"authorization", String.to_charlist("Bearer " <> client.token)}]
    headers = if key, do: [{~c"idempotency-key", String.to_charlist(key)} | headers], else: headers

    request =
      if body do
        {String.to_charlist(url), headers, ~c"application/json", :json.encode(body)}
      else
        {String.to_charlist(url), headers}
      end

    http_method = method |> String.downcase() |> String.to_atom()

    case :httpc.request(http_method, request, [timeout: 10_000, autoredirect: false], body_format: :binary) do
      {:ok, {{_, status, _}, _, response}} ->
        if status >= 300 do
          http_error(status, response)
        else
          if response == "", do: %{}, else: :json.decode(response)
        end

      {:error, reason} ->
        raise RemoteError, code: "UNAVAILABLE", message: inspect(reason)
    end
  end

  defp query_string([]), do: ""

  defp query_string(query) do
    "?" <>
      Enum.map_join(query, "&", fn {key, value} ->
        URI.encode_www_form(to_string(key)) <> "=" <> URI.encode_www_form(to_string(value))
      end)
  end

  defp http_error(status, body) do
    try do
      case :json.decode(body) do
        %{"error" => %{"code" => code, "message" => message}} ->
          raise RemoteError, code: code, message: message

        _ ->
          codes = %{
            400 => "INVALID_ARGUMENT",
            401 => "UNAUTHENTICATED",
            403 => "PERMISSION_DENIED",
            404 => "NOT_FOUND",
            409 => "CONFLICT",
            422 => "CAPABILITY_UNSUPPORTED",
            429 => "RESOURCE_EXHAUSTED",
            503 => "UNAVAILABLE",
            504 => "DEADLINE_EXCEEDED"
          }

          raise RemoteError, code: Map.get(codes, status, "UNAVAILABLE"), message: "unexpected status #{status}"
      end
    rescue
      error in RemoteError -> reraise(error, __STACKTRACE__)
      _ -> raise RemoteError, code: "UNAVAILABLE", message: "invalid error response"
    end
  end

  defp operation_key(prefix), do: prefix <> "-" <> Integer.to_string(System.unique_integer([:positive]))

  def encode(value), do: URI.encode_www_form_component(value)
end

defmodule Scenario do
  alias RemoteError

  def text(node, key) when is_map(node), do: Map.get(node, key, "")
  def optional(node, key) when is_map(node), do: Map.get(node, key)
  def integer(node, key) when is_map(node), do: Map.get(node, key, -1)
  def strings(node, key) when is_map(node), do: Map.get(node, key, [])

  def run_step(scenario_id, step, client, session) do
    case text(step, "op") do
      "write" ->
        data = Base.decode64!(text(step, "contentBase64"))
        expected = optional(step, "errorCode")

        if expected do
          expect_error(expected, fn -> Client.write_file(client, session, text(step, "path"), data) end)
        else
          Client.write_file(client, session, text(step, "path"), data)
        end

      "read" ->
        expected = optional(step, "errorCode")

        if expected do
          expect_error(expected, fn -> Client.read_file(client, session, text(step, "path")) end)
        else
          {actual, _} = Client.read_file(client, session, text(step, "path"))

          if actual != Base.decode64!(text(step, "contentBase64")) do
            raise "file content differs"
          end
        end

      "list" ->
        paths = Enum.map(Client.list_entries(client, session, text(step, "path")), &text(&1, "path"))

        if paths != strings(step, "paths") do
          raise "paths differ"
        end

      "delete" ->
        Client.delete_file(client, session, text(step, "path"))

      "run" ->
        result = Client.run(client, session, strings(step, "argv"))
        state = optional(step, "state") || "succeeded"

        if text(result, "state") != state do
          raise "state differs"
        end

        if Map.has_key?(step, "exitCode") and integer(result, "exitCode") != integer(step, "exitCode") do
          raise "exit code differs"
        end

        if Map.has_key?(step, "stdout") and text(result, "stdout") != text(step, "stdout") do
          raise "stdout differs"
        end

      "idempotent" ->
        body = %{"idempotencyKey" => scenario_id <> "-key", "argv" => strings(step, "argv")}
        first = Client.submit_command(client, session, body)
        second = Client.submit_command(client, session, body)

        if first["id"] != second["id"] do
          raise "idempotent operation id changed"
        end

      other ->
        raise "unknown scenario operation #{other}"
    end
  end

  defp expect_error(code, action) do
    try do
      action.()
      raise "expected error #{code}"
    rescue
      error in RemoteError ->
        if error.code != code, do: raise("error #{error.code} != #{code}")
    end
  end
end

arguments = System.argv()

if length(arguments) < 3 do
  IO.puts(:stderr, "usage: remote_workspace_scenarios.exs <baseUrl> <token> <scenarios.json>")
  System.halt(2)
end

[base, token, scenario_file] = arguments

fixture = File.read!(scenario_file) |> :json.decode()
client = Client.new(base, token)
config = WorkspaceConfig.new(base)

try do
  WorkspaceConfig.validate(config)
  session = Client.open(client, config, "scenario-session")

  failures =
    Enum.reduce(fixture["scenarios"] || [], 0, fn scenario, failures ->
      id = Scenario.text(scenario, "id")

      try do
        Enum.each(scenario["steps"] || [], &Scenario.run_step(id, &1, client, session))
        IO.puts("PASS #{id}")
        failures
      rescue
        error ->
          IO.puts("FAIL #{id}: #{Exception.message(error)}")
          failures + 1
      end
    end)

  try do
    Client.close_session(client, session, "scenario-close")
  rescue
    RemoteError -> :ok
  end

  System.halt(if failures == 0, do: 0, else: 1)
rescue
  error in RemoteError ->
    IO.puts(:stderr, Exception.message(error))
    System.halt(2)
end
