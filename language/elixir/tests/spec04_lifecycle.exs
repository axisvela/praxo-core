defmodule Praxo.Spec04.Lifecycle do
  import Praxo.Spec04.Support
  alias Praxo.Contract04.{Agent, Assembly, Config}
  alias Praxo.{Json, Mcp, Models}

  def run do
    preflight_rollback()
    pins_and_freeze()
    for transport <- [:stdio, :http], rollback <- [false, true], do: live(transport, rollback)
    IO.puts("spec04 lifecycle checks=6 live stdio+HTTP allow/deny+rollback+cleanup passed")
  end

  defp document do
    fixture("configuration.json")["document"]
  end

  defp preflight_rollback do
    {:ok, events} = Elixir.Agent.start_link(fn -> [] end)
    record = fn item -> Elixir.Agent.update(events, &(&1 ++ [item])) end

    binding = fn id, key ->
      %{
        id: id,
        binding: key,
        capabilities: ["tools.list", "tools.call"],
        open: fn ->
          record.({:open, id})
          %{owned: true, close: fn -> record.({:close, id}) end}
        end
      }
    end

    host = Praxo.Spec04.Config.host(%{mcp_server: binding})
    d = document()
    bad = Map.put(d, "extensions", [%{"id" => "unsupported.audit.v1"}])
    {:error, _} = Config.load(Json.encode(bad), %{host | supports_extension: fn _ -> false end})
    check(Elixir.Agent.get(events, & &1) == [], "extension preflight before transport")
    [server] = d["mcpServers"]

    d =
      Map.put(d, "mcpServers", [
        server,
        %{server | "id" => "second.v1", "binding" => "mcp.second.v1"}
      ])

    d = Map.put(d, "extensions", [%{"id" => "host.audit.v1"}])
    host = %{host | extension: fn _, _ -> raise("activation primary") end}
    {:error, [diag]} = Config.load(Json.encode(d), host)
    check(diag.code == "CONFIG_EXTENSION_UNRESOLVED", "primary preserved")

    check(
      Elixir.Agent.get(events, & &1) == [
        {:open, "catalog.v1"},
        {:open, "second.v1"},
        {:close, "second.v1"},
        {:close, "catalog.v1"}
      ],
      "reverse close exactly once"
    )

    Elixir.Agent.update(events, fn _ -> [] end)

    borrowed = fn id, key ->
      %{
        id: id,
        binding: key,
        capabilities: ["tools.list", "tools.call"],
        open: fn -> %{owned: false, close: fn -> record.(:forbidden) end} end
      }
    end

    {:ok, handle, _} = Config.load(Json.encode(document()), %{host | mcp_server: borrowed})
    Assembly.release(handle)
    Assembly.release(handle)
    check(Elixir.Agent.get(events, & &1) == [], "borrowed resources never close")
  end

  defp pins_and_freeze do
    owner = self()
    {:ok, store} = Elixir.Agent.start_link(fn -> %{} end)
    original = Praxo.Agent.new_tool("echo", "original", fn _ -> "original" end)
    Elixir.Agent.update(store, &Map.put(&1, :tool, original))
    doc = document()
    doc = put_in(doc, ["agent", "tools"], [%{"name" => "echo", "binding" => "tool.echo.v1"}])
    doc = put_in(doc, ["agent", "governance", "toolScope"], %{"mode" => "all-registered"})

    model = fn _ ->
      send(owner, {:pin_enter, self()})

      receive do
        :pin_finish -> {:ok, Models.response(Models.message_assistant("done"))}
      end
    end

    host =
      Praxo.Spec04.Config.host(%{
        model: fn _, _ -> model end,
        tool: fn _, _ -> Elixir.Agent.get(store, & &1.tool) end,
        mcp_server: fn id, binding ->
          %{
            id: id,
            binding: binding,
            capabilities: ["tools.list", "tools.call"],
            open: fn -> %{owned: true, close: fn -> send(owner, :pin_closed) end} end
          }
        end
      })

    {:ok, handle, _} = Config.load(Json.encode(doc), host)
    effective = Assembly.options(handle)
    replacement = Praxo.Agent.new_tool("echo", "replacement", fn _ -> "replacement" end)
    Elixir.Agent.update(store, &Map.put(&1, :tool, replacement))
    changed = %{effective | tools: [replacement, Praxo.Agent.new_tool("admin", "admin")]}
    check(changed.bound_tools["echo"] == original, "frozen identity")
    check(changed.allowed_tools == ["echo"], "frozen names")
    task = Task.async(fn -> Assembly.run(handle, Models.session("pin"), "go") end)

    runner =
      receive do
        {:pin_enter, pid} -> pid
      after
        2000 -> raise("pin entry")
      end

    Assembly.release(handle)

    receive do
      :pin_closed -> raise("lease closed with pinned run")
    after
      20 -> :ok
    end

    send(runner, :pin_finish)
    {revision, {:ok, _, _}} = Task.await(task)
    check(is_reference(revision), "pinned revision")

    receive do
      :pin_closed -> :ok
    after
      2000 -> raise("lease not closed")
    end

    Assembly.release(handle)

    receive do
      :pin_closed -> raise("double close")
    after
      20 -> :ok
    end

    check(
      Assembly.run(handle, Models.session("released"), "go") == {:error, :released},
      "released handle"
    )

    calls =
      script([
        %{"toolCalls" => [%{"id" => "c", "name" => "echo", "arguments" => %{}}]},
        %{"content" => "done"}
      ])

    opts = %{
      changed
      | model: Praxo.Agent.scripted_model(calls),
        on_tool_result: fn _, value, _ -> send(owner, {:frozen_value, value}) end
    }

    {:ok, _, _} = Agent.run(opts, Models.session("freeze"), "go")

    receive do
      {:frozen_value, "original"} -> :ok
    after
      1000 -> raise("same name replacement widened authority")
    end
  end

  defp live(kind, rollback) do
    temp = Path.expand("../build/spec04", __DIR__)
    File.mkdir_p!(temp)
    log = Path.join(temp, "#{kind}-#{rollback}-#{System.unique_integer([:positive])}.jsonl")
    {:ok, state} = Elixir.Agent.start_link(fn -> %{} end)
    root = Path.join(spec_root(), "portable-config/fixtures")

    open = fn ->
      client =
        case kind do
          :stdio ->
            {:ok, client} =
              Mcp.connect(
                command: System.find_executable("python"),
                args: [Path.join(root, "fake_mcp_server.py"), "--mode", "contract"],
                env: %{"PRAXO_FAKE_MCP_LOG" => log},
                timeout: 3000
              )

            client

          :http ->
            port =
              Port.open(
                {:spawn_executable, System.find_executable("python")},
                [
                  :binary,
                  :exit_status,
                  {:line, 1_048_576},
                  {:args, [Path.join(root, "fake_mcp_http_server.py"), "--exit-on-delete"]},
                  {:env, [{~c"PRAXO_FAKE_MCP_LOG", String.to_charlist(log)}]}
                ]
              )

            endpoint =
              receive do
                {^port, {:data, {:eol, line}}} -> Json.parse!(line)["url"]
              after
                5000 -> raise("HTTP fake server startup")
              end

            Elixir.Agent.update(state, &Map.put(&1, :server_port, port))

            {:ok, client} =
              Mcp.connect(transport: Praxo.McpHttp.transport(endpoint), timeout: 3000)

            client
        end

      {:ok, discovered} = Mcp.tools(client)
      check(Enum.any?(discovered, &(&1.name == "echo")), "native discovery")
      Elixir.Agent.update(state, &Map.merge(&1, %{client: client, discovered: discovered}))

      %{
        owned: true,
        close: fn ->
          Mcp.close(client)
          Elixir.Agent.update(state, &Map.put(&1, :closed, true))
        end
      }
    end

    tool =
      Praxo.Agent.new_tool("echo", "MCP echo", fn args ->
        client = Elixir.Agent.get(state, & &1.client)
        {:ok, value} = Mcp.call_tool(client, "echo", args)
        value
      end)

    calls =
      script([
        %{"toolCalls" => [%{"id" => "c", "name" => "echo", "arguments" => %{"text" => "hello"}}]},
        %{"content" => "done"}
      ])

    host =
      Praxo.Spec04.Config.host(%{
        model: fn _, _ -> Praxo.Agent.scripted_model(calls) end,
        tool: fn _, _ -> tool end,
        mcp_server: fn id, binding ->
          %{id: id, binding: binding, capabilities: ["tools.list", "tools.call"], open: open}
        end,
        extension: fn _, _ -> raise("later activation fails") end
      })

    doc = document()
    doc = put_in(doc, ["agent", "tools"], [%{"name" => "echo", "binding" => "tool.echo.v1"}])

    doc =
      put_in(doc, ["agent", "governance", "toolScope"], %{"mode" => "named", "names" => ["echo"]})

    if rollback do
      doc = Map.put(doc, "extensions", [%{"id" => "host.audit.v1"}])
      {:error, [error]} = Config.load(Json.encode(doc), host)
      check(error.code == "CONFIG_EXTENSION_UNRESOLVED", "live rollback primary")
    else
      {:ok, handle, _} = Config.load(Json.encode(doc), host)
      {_, {:ok, _, _}} = Assembly.run(handle, Models.session("mcp"), "go")

      opts = %{
        Assembly.options(handle)
        | policy: fn a -> Models.decision(a.kind != "tool.invoke") end
      }

      {:error, _, _} = Agent.run(opts, Models.session("deny"), "go")
      Assembly.release(handle)
      Assembly.release(handle)
    end

    state_value = Elixir.Agent.get(state, & &1)
    check(state_value[:closed] == true, "live owned cleanup completed")

    if kind == :stdio do
      check(Port.info(state_value.client.port) == nil, "stdio port reaped")
    else
      port = state_value.server_port

      receive do
        {^port, {:exit_status, 0}} -> :ok
      after
        5000 -> raise("HTTP server not reaped")
      end
    end

    entries = File.read!(log) |> String.split("\n", trim: true) |> Enum.map(&Json.parse!/1)

    check(
      Enum.count(entries, &(&1["method"] == "tools/call")) == if(rollback, do: 0, else: 1),
      "live allow/deny effects"
    )

    if kind == :http,
      do: check(Enum.count(entries, &(&1["method"] == "DELETE")) == 1, "HTTP session DELETE once")
  end
end
