sdk = System.get_env("KELIVELA_OPEN_SDK_PATH")

if sdk in [nil, ""] do
  IO.puts(:stderr, "set KELIVELA_OPEN_SDK_PATH to the kelivela-open Elixir sdk")
  System.halt(1)
end

unless Code.ensure_loaded?(KelivelaOpen) do
  Code.require_file(Path.join(sdk, "lib/kelivela.ex"))
end

files = :ets.new(:files, [:set, :public])
closed = :atomics.new(1, [])

transport = fn method, url, _headers, body ->
  path = URI.parse(url).path
  query = URI.parse(url).query || ""
  target = URI.decode_query(query)["path"] || ""

  send = fn status, payload ->
    {status, if(payload == nil, do: "", else: IO.iodata_to_binary(:json.encode(payload)))}
  end

  cond do
    path == "/sandbox/v1/sandboxes" ->
      send.(202, %{"id" => "sbx-demo", "state" => "creating"})

    path == "/sandbox/v1/sandboxes/sbx-demo" ->
      state = if :atomics.get(closed, 1) == 1, do: "closed", else: "ready"
      send.(200, %{"id" => "sbx-demo", "state" => state})

    String.ends_with?(path, "/files") ->
      case method do
        "PUT" ->
          payload = :json.decode(body)
          :ets.insert(files, {target, payload["contentBase64"]})
          send.(200, %{"path" => target, "name" => target, "size" => 19})

        "DELETE" ->
          :ets.delete(files, target)
          send.(204, nil)

        _ ->
          [{^target, data}] = :ets.lookup(files, target)
          send.(200, %{"path" => target, "name" => target, "contentBase64" => data})
      end

    String.ends_with?(path, "/entries") ->
      entries =
        :ets.tab2list(files)
        |> Enum.map(fn {name, _} -> %{"path" => name, "name" => name} end)
      send.(200, %{"entries" => entries})

    String.ends_with?(path, "/operations") ->
      send.(202, %{
        "id" => "op-demo", "sandboxId" => "sbx-demo",
        "kind" => "command", "state" => "queued"
      })

    String.starts_with?(path, "/sandbox/v1/operations/") ->
      send.(200, %{
        "id" => "op-demo", "sandboxId" => "sbx-demo", "kind" => "command",
        "state" => "succeeded", "exitCode" => 0, "stdout" => "ok\n"
      })

    String.ends_with?(path, "/close") ->
      :atomics.put(closed, 1, 1)
      send.(200, %{"id" => "sbx-demo", "state" => "closed"})

    true ->
      send.(404, %{"error" => %{"code" => "NOT_FOUND"}})
  end
end

client = KelivelaOpen.new("http://127.0.0.1:18080", "demo-token", transport)
session = %Praxo.Kelivela{
  client: client,
  sandbox: %{"id" => "sbx-demo", "state" => "ready"},
  cleanup: "destroy"
}

tools = Praxo.Kelivela.tools(session)
names = Enum.map(tools, & &1.name) |> Enum.sort()
expected = ["fs.delete", "fs.execute", "fs.list", "fs.read", "fs.write"]
if names != expected, do: raise("tools #{inspect(names)}")

write = Enum.find(tools, &(&1.name == "fs.write"))
read = Enum.find(tools, &(&1.name == "fs.read"))
list = Enum.find(tools, &(&1.name == "fs.list"))
execute = Enum.find(tools, &(&1.name == "fs.execute"))

write.invoke.(%{"path" => "notes.txt", "content" => "hello from KELIVELA"})
if read.invoke.(%{"path" => "notes.txt"})["content"] != "hello from KELIVELA",
  do: raise("read")

if length(list.invoke.(%{})["entries"]) != 1, do: raise("list")

if execute.invoke.(%{"command" => ["sh", "-c", "printf ok"]})["stdout"] != "ok\n",
  do: raise("execute")

Praxo.Kelivela.close(session)
if :atomics.get(closed, 1) != 1, do: raise("close")

IO.puts("kelivela example: ok")
