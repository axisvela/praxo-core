sdk = System.get_env("KELIVELA_OPEN_SDK_PATH")

if sdk in [nil, ""] do
  IO.puts("Elixir KELIVELA adapter test skipped (KELIVELA_OPEN_SDK_PATH not set)")
  System.halt(0)
end


files = :ets.new(:files, [:set, :public])

transport = fn method, url, _headers, body ->
  path = URI.parse(url).path
  query = URI.parse(url).query || ""
  target = URI.decode_query(query)["path"] || ""
  send = fn status, payload -> {status, if(payload == nil) do "" else IO.iodata_to_binary(:json.encode(payload)) end} end

  cond do
    String.ends_with?(path, "/files") ->
      case method do
        "PUT" ->
          payload = :json.decode(body)
          :ets.insert(files, {target, payload["contentBase64"]})
          send.(200, %{"path" => target, "name" => target, "size" => 5})

        "DELETE" ->
          :ets.delete(files, target)
          send.(204, nil)

        _ ->
          [{^target, data}] = :ets.lookup(files, target)
          send.(200, %{"path" => target, "name" => target, "contentBase64" => data})
      end

    String.starts_with?(path, "/sandbox/v1/operations/") ->
      send.(200, %{"id" => "op-1", "sandboxId" => "sbx-1", "kind" => "command",
        "state" => "succeeded", "exitCode" => 0, "stdout" => "ok"})

    String.ends_with?(path, "/operations") ->
      send.(202, %{"id" => "op-1", "sandboxId" => "sbx-1", "kind" => "command", "state" => "queued"})

    String.ends_with?(path, "/entries") ->
      entries = :ets.tab2list(files) |> Enum.map(fn {name, _} -> %{"path" => name, "name" => name} end)
      send.(200, %{"entries" => entries})

    true ->
      send.(404, %{"error" => %{"code" => "NOT_FOUND"}})
  end
end

client = KelivelaOpen.new("http://127.0.0.1:18080", "token", transport)
session = struct(Praxo.Kelivela, client: client, sandbox: %{"id" => "sbx-1"}, cleanup: "destroy")
tools = Praxo.Kelivela.tools(session)
names = Enum.map(tools, & &1.name) |> Enum.sort()
expected = ["fs.delete", "fs.execute", "fs.list", "fs.read", "fs.write"]
if names != expected, do: raise("tools #{inspect(names)}")
write = Enum.find(tools, &(&1.name == "fs.write"))
read = Enum.find(tools, &(&1.name == "fs.read"))
execute = Enum.find(tools, &(&1.name == "fs.execute"))
write.invoke.(%{"path" => "a.txt", "content" => "hello"})
if read.invoke.(%{"path" => "a.txt"})["content"] != "hello", do: raise("read")
if execute.invoke.(%{"command" => ["echo", "ok"]})["stdout"] != "ok", do: raise("execute")
IO.puts("Elixir KELIVELA adapter self-test passed")
