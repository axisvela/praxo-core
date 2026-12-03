defmodule Praxo.Kelivela do
  @moduledoc false
  alias Praxo.Tool

  defstruct [:client, :sandbox, :cleanup]

  def open(endpoint, token, template_id, template_version, key, cleanup \\ "destroy") do
    if key in [nil, ""], do: raise(ArgumentError, "idempotencyKey is required")

    client = KelivelaOpen.new(endpoint, token)

    sandbox =
      KelivelaOpen.create_sandbox(client, key, %{
        "templateId" => template_id,
        "templateVersion" => template_version,
        "ttlSeconds" => 60,
        "capabilities" => ["files.read", "files.write", "commands.execute"],
        "requirements" => %{"network" => "deny", "isolation" => "none"}
      })

    sandbox = KelivelaOpen.wait_sandbox(client, sandbox["id"], 30)
    if sandbox["state"] != "ready", do: raise("kelivela: sandbox is #{sandbox["state"]}")
    %__MODULE__{client: client, sandbox: sandbox, cleanup: cleanup}
  end

  def attach(endpoint, token, sandbox_id, cleanup \\ "destroy") do
    client = KelivelaOpen.new(endpoint, token)
    %__MODULE__{client: client, sandbox: KelivelaOpen.attach_sandbox(client, sandbox_id), cleanup: cleanup}
  end

  def tools(%__MODULE__{} = session) do
    [
      %Tool{
        name: "fs.read",
        description: "Read a UTF-8 file from the remote sandbox.",
        invoke: fn args -> %{"path" => args["path"], "content" => read(session, args["path"])} end
      },
      %Tool{
        name: "fs.write",
        description: "Write a UTF-8 file in the remote sandbox.",
        invoke: fn args -> write(session, args["path"], args["content"]) end
      },
      %Tool{
        name: "fs.list",
        description: "List files in a remote sandbox directory.",
        invoke: fn args -> %{"entries" => list(session, args["path"] || "")} end
      },
      %Tool{
        name: "fs.delete",
        description: "Delete a file or directory in the remote sandbox.",
        invoke: fn args ->
          delete(session, args["path"], args["recursive"] || false)
          %{"path" => args["path"], "status" => "deleted"}
        end
      },
      %Tool{
        name: "fs.execute",
        description: "Execute a command in the remote sandbox.",
        invoke: fn args ->
          operation = execute(session, args["command"], args["cwd"] || "", args["timeoutMs"] || 30_000)
          %{
            "exitCode" => operation["exitCode"] || 0,
            "stdout" => operation["stdout"] || "",
            "stderr" => operation["stderr"] || ""
          }
        end
      }
    ]
  end

  def read(session, path) do
    {data, _entry} = KelivelaOpen.read_file(session.client, session.sandbox["id"], path)
    data
  end

  def write(session, path, data) do
    KelivelaOpen.write_file(session.client, session.sandbox["id"], path, data)
  end

  def list(session, path), do: KelivelaOpen.list_entries(session.client, session.sandbox["id"], path)

  def delete(session, path, recursive \\ false) do
    KelivelaOpen.delete_file(session.client, session.sandbox["id"], path, recursive)
  end

  def execute(session, argv, cwd \\ "", timeout_ms \\ 30_000) do
    body = %{"kind" => "command", "argv" => argv, "timeoutMs" => timeout_ms}
    body = if cwd != "", do: Map.put(body, "dir", cwd), else: body
    key = :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
    operation = KelivelaOpen.submit_operation(session.client, session.sandbox["id"], key, body)
    operation = KelivelaOpen.wait_operation(session.client, operation["id"], (timeout_ms + 5000) / 1000)
    if operation["state"] != "succeeded", do: raise("kelivela: operation ended #{operation["state"]}")
    operation
  end

  def close(%__MODULE__{cleanup: "detach"} = session), do: session.sandbox

  def close(session) do
    key = :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
    KelivelaOpen.close_sandbox(session.client, session.sandbox["id"], key)
    KelivelaOpen.wait_sandbox(session.client, session.sandbox["id"], 30, true)
  end
end
