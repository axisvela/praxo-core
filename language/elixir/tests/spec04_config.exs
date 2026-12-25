defmodule Praxo.Spec04.Config do
  import Praxo.Spec04.Support
  alias Praxo.Contract04.{Assembly, Config}
  alias Praxo.{Agent, Models}

  def host(overrides \\ %{}) do
    Map.merge(
      %{
        model: fn _, _ -> Agent.static_model("done") end,
        tool: fn name, _ -> Agent.new_tool(name, name) end,
        policy: fn _ -> fn _ -> Models.decision(true) end end,
        supports_capability: fn _ -> true end,
        supports_extension: fn _ -> true end,
        extension: fn _, _ -> :ok end,
        mcp_server: fn id, binding ->
          %{id: id, binding: binding, capabilities: ["tools.list", "tools.call", "tools.read"]}
        end
      },
      overrides
    )
  end

  def run do
    manifest()
    scenarios()
    legacy()
    strict_edges()
    IO.puts("spec04 config manifest=40 cases=8 passed; legacy 0.4 rejection passed")
  end

  defp strict_edges do
    doc = fixture("configuration.json")["document"]

    for value <- [true, false, 0, -1, 1.5, 2_147_483_648] do
      bad = put_in(doc, ["agent", "limits"], %{"maxSteps" => value})
      {:error, [d]} = Config.load(Praxo.Json.encode(bad), host())
      check(d.code == "CONFIG_SCHEMA_INVALID", "strict maxSteps #{inspect(value)}")
    end

    for value <- ["NaN", "Infinity", "-Infinity", "1e99999"] do
      raw = Praxo.Json.encode(doc) |> String.trim_trailing("}")
      raw = raw <> ~s(,"extensions":[{"id":"host.audit.v1","config":{"nested":[#{value}]}}]})
      {:error, [d]} = Config.load(raw, host())
      check(d.stage == "parse" and d.code == "CONFIG_JSON_INVALID", "nested nonfinite")
    end

    for raw <- [~S({"a":"\u+001"}), ~S({"a":"\uD800x"}), ~S({"a":1,}), ~S({"a":[1,]})] do
      {:error, "CONFIG_JSON_INVALID", _} = Praxo.Contract04.JsonStrict.parse_document(raw)
    end

    {:error, "CONFIG_JSON_TOO_LARGE", _} =
      Praxo.Contract04.JsonStrict.parse_document(String.duplicate(" ", 1_048_577))

    raw = String.duplicate("[", 70) <> "0" <> String.duplicate("]", 70)
    {:error, "CONFIG_JSON_TOO_DEEP", _} = Praxo.Contract04.JsonStrict.parse_document(raw)
    IO.puts("spec04 strict input edge checks=16 passed")
  end

  defp manifest do
    cases = fixture("config-manifest.json")["cases"]
    check(length(cases) == 40, "config manifest cardinality")

    for c <- cases do
      root = Path.join(spec_root(), "portable-config")
      file = Path.join([root, Path.dirname(c["source"]), c["file"]])
      file = if File.exists?(file), do: file, else: Path.join(root, c["file"])

      raw =
        File.read!(file)
        |> String.replace(~s("contractVersion": "0.3.0"), ~s("contractVersion": "0.4.0"))

      outcome = Config.load(raw, host(), allow_no_policy: c["hostAllowNoPolicy"])

      case outcome do
        {:ok, handle, _} ->
          check(c["valid"], "unexpected valid #{c["file"]}")
          {:ok, options} = {:ok, Assembly.options(handle)}
          smoke(options)
          Assembly.release(handle)

        {:error, diagnostics} ->
          check(not c["valid"], "unexpected invalid #{c["file"]}: #{inspect(diagnostics)}")
          pairs = Enum.map(diagnostics, &{&1.stage, &1.code})

          for e <- c["expect"],
              do: check({e["stage"], e["code"]} in pairs, "missing #{inspect(e)} #{c["file"]}")
      end
    end
  end

  defp smoke(options) do
    {:ok, _, _} = Praxo.Contract04.Agent.run(options, Models.session("cfg"), "go")
    bound = options.bound_tools

    if map_size(bound) > 0 do
      {name, _} = Enum.at(bound, 0)
      Process.put(:config_effect, 0)

      tools =
        Enum.map(options.tools, fn t ->
          %{
            t
            | invoke: fn a ->
                Process.put(:config_effect, Process.get(:config_effect) + 1)
                a
              end
          }
        end)

      model =
        Agent.scripted_model([
          Models.response(Models.message_assistant("", [Models.tool_call("c", name, %{})])),
          Models.response(Models.message_assistant("done"))
        ])

      bound = Map.new(tools, &{&1.name, &1})
      base = %{options | model: model, tools: tools, bound_tools: bound, allowed_tools: [name]}
      {:ok, _, _} = Praxo.Contract04.Agent.run(base, Models.session("cfg"), "go")
      check(Process.get(:config_effect) == 1, "config allow exactly once")
      denied = %{base | policy: fn a -> Models.decision(a.kind != "tool.invoke") end}
      {:error, _, _} = Praxo.Contract04.Agent.run(denied, Models.session("cfg"), "go")
      check(Process.get(:config_effect) == 1, "config deny zero additional effects")
    end
  end

  defp scenarios do
    f = fixture("configuration.json")

    for c <- f["cases"] do
      [server] = f["document"]["mcpServers"]

      server =
        if Map.has_key?(c, "required"),
          do: Map.put(server, "required", c["required"]),
          else: server

      server =
        if c["inlineCommand"], do: Map.put(server, "command", c["inlineCommand"]), else: server

      doc = Map.put(f["document"], "mcpServers", [server])

      binding = %{
        id: f["binding"]["id"],
        binding: f["binding"]["binding"],
        capabilities: f["binding"]["capabilities"]
      }

      binding =
        case c["bindings"] do
          "absent" -> nil
          "mismatched" -> %{binding | binding: "mcp.other.v1"}
          "missing-capability" -> %{binding | capabilities: ["tools.list"]}
          _ -> binding
        end

      caps = Map.get(c, "hostCapabilities", ["final-tool-reauthorization"])
      h = host(%{mcp_server: fn _, _ -> binding end, supports_capability: &(&1 in caps)})

      result =
        Config.load(Praxo.Json.encode(doc), h,
          installed_contract: c["installedContract"] || "0.4.0"
        )

      actual =
        case result do
          {:ok, handle, report} ->
            Assembly.release(handle)
            %{"decision" => "accepted", "skipped" => report.skipped_mcp_servers}

          {:error, [d | _]} ->
            decision =
              cond do
                d.stage in ["schema", "parse"] -> "schema-denied"
                d.code == "CONFIG_CONTRACT_UNSUPPORTED" -> "contract-denied"
                d.code == "CONFIG_CAPABILITY_UNSUPPORTED" -> "capability-denied"
                true -> "binding-denied"
              end

            %{"decision" => decision, "skipped" => []}
        end

      check(actual == c["expect"], "#{c["id"]}: #{inspect(actual)}")
    end
  end

  defp legacy do
    Code.require_file("../tool/portable_config.ex", __DIR__)
    raw = fixture("configuration.json")["document"] |> Praxo.Json.encode()
    {:error, _} = Praxo.Experimental.PortableConfig.load(raw, host())
    old = String.replace(raw, ~s("contractVersion":"0.4.0"), ~s("contractVersion":"0.3.0"))
    old = old |> Praxo.Json.parse!() |> Map.delete("mcpServers") |> Praxo.Json.encode()
    {:ok, _, _} = Praxo.Experimental.PortableConfig.load(old, host())
  end
end
