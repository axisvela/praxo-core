Code.require_file("../tool/portable_config.ex", __DIR__)

defmodule Praxo.PortableConfigTests do
  alias Praxo.{Agent, Json, Models, Tool}
  alias Praxo.Candidate.{Error, Runner}
  alias Praxo.Experimental.PortableConfig

  @root Path.join(
          Path.expand(System.get_env("PRAXO_SPEC_ROOT") || "../../../spec", __DIR__),
          "proposals/portable-config"
        )

  def run do
    test_manifest()
    test_tool_loop()
    test_policy_denial()
    test_required_extension()
    test_optional_extension()
    test_resolved_extension()
    test_input_limits()
    test_default_ceiling()
    test_mcp_binding()
    IO.puts("elixir portable config tests passed")
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp test_manifest do
    for manifest_name <- ["manifest.json", "mcp-manifest.json"] do
      manifest = Json.parse!(File.read!(Path.join(@root, "fixtures/#{manifest_name}")))

      for item <- manifest["cases"] do
        diagnostics =
          PortableConfig.validate(
            File.read!(Path.join(@root, item["file"])),
            item["hostAllowNoPolicy"] || false
          )

        keys = Enum.map(diagnostics, fn diagnostic -> "#{diagnostic.stage}/#{diagnostic.code}" end)

        check(
          (diagnostics == []) == item["valid"],
          "portable config manifest #{item["file"]}: #{inspect(keys)}"
        )

        for expected <- item["expect"] || [] do
          key = "#{expected["stage"]}/#{expected["code"]}"
          check(key in keys, "portable config manifest #{item["file"]} missing #{key}")
        end
      end
    end
  end

  defp test_tool_loop do
    ref = make_ref()
    test_pid = self()

    tool = %Tool{
      name: "catalog.lookup",
      description: "catalog.lookup",
      invoke: fn arguments ->
        send(test_pid, {:tool_called, ref})
        arguments
      end
    }

    model =
      Agent.scripted_model([
        Models.response(
          Models.message_assistant("", [Models.tool_call("c1", "catalog.lookup", %{})])
        ),
        Models.response(Models.message_assistant("done"))
      ])

    bindings = %{
      model: fn _adapter, _name -> model end,
      tool: fn _name, _binding -> tool end,
      policy: fn _binding -> fn _action -> Models.decision(true) end end,
      supports_capability: fn id -> id == "final-tool-reauthorization" end,
      supports_extension: fn _id -> false end,
      extension: fn _id, _config -> :ok end
    }

    {:ok, options, _report} =
      PortableConfig.load(File.read!(Path.join(@root, "example.catalog-read.json")), bindings)

    {:ok, result, _source} = Runner.run(options, Models.session("s"), "go")
    check(result.output == "done", "portable config tool loop output")
    check(called?(ref), "portable config tool loop call")
  end

  defp test_policy_denial do
    ref = make_ref()
    test_pid = self()

    tool = %Tool{
      name: "catalog.lookup",
      description: "catalog.lookup",
      invoke: fn arguments ->
        send(test_pid, {:tool_called, ref})
        arguments
      end
    }

    model =
      Agent.scripted_model([
        Models.response(
          Models.message_assistant("", [Models.tool_call("c1", "catalog.lookup", %{})])
        ),
        Models.response(Models.message_assistant("done"))
      ])

    bindings = %{
      model: fn _adapter, _name -> model end,
      tool: fn _name, _binding -> tool end,
      policy: fn _binding ->
        fn action -> Models.decision(action.kind != "tool.invoke", "denied") end
      end,
      supports_capability: fn id -> id == "final-tool-reauthorization" end,
      supports_extension: fn _id -> false end,
      extension: fn _id, _config -> :ok end
    }

    {:ok, options, _report} =
      PortableConfig.load(File.read!(Path.join(@root, "example.catalog-read.json")), bindings)

    check(
      match?({:error, %Error{code: "AGENT_POLICY_DENIED"}, _}, Runner.run(options, Models.session("s"), "go")),
      "portable config policy denial"
    )

    check(not called?(ref), "portable config policy denial effects")
  end

  defp test_required_extension do
    bindings = extension_bindings(fn _id -> false end)

    check(
      match?({:error, diagnostics} when is_list(diagnostics), PortableConfig.load(extension_data(), bindings)),
      "portable config required extension"
    )

    {:error, diagnostics} = PortableConfig.load(extension_data(), bindings)
    check(Enum.any?(diagnostics, &(&1.code == "CONFIG_EXTENSION_UNSUPPORTED")), "extension code")
  end

  defp test_optional_extension do
    bindings = extension_bindings(fn id -> id == "middleware.pii-redaction.v1" end)
    {:ok, _options, report} = PortableConfig.load(extension_data(), bindings)
    check(report.extensions == ["middleware.pii-redaction.v1"], "optional extension resolved")
    check(report.skipped_extensions == ["memory.vector.v1"], "optional extension skipped")
  end

  defp test_resolved_extension do
    bindings =
      extension_bindings(fn id -> id in ["middleware.pii-redaction.v1", "memory.vector.v1"] end)

    {:ok, _options, report} = PortableConfig.load(extension_data(), bindings)
    check(report.skipped_extensions == [], "resolved extension skips none")
    check("memory.vector.v1" in report.extensions, "resolved extension present")
  end

  defp test_input_limits do
    too_large = PortableConfig.validate(String.duplicate(" ", 1_048_577))
    check(Enum.any?(too_large, &(&1.code == "CONFIG_JSON_TOO_LARGE")), "input limit")
    deep = "{\"agent\":" <> String.duplicate("[", 65) <> String.duplicate("]", 65) <> "}"
    check(Enum.any?(PortableConfig.validate(deep), &(&1.code == "CONFIG_JSON_TOO_DEEP")), "depth limit")
  end

  defp test_default_ceiling do
    no_limits =
      ~s({"apiVersion":"praxo.config/v1","contractVersion":"0.3.0",) <>
        ~s("agent":{"model":{"adapter":"reference","model":"fixture"},) <>
        ~s("governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}}}})

    {:error, diagnostics} =
      PortableConfig.load(no_limits, extension_bindings(fn _id -> false end), true, 4)

    check(Enum.any?(diagnostics, &(&1.code == "CONFIG_LIMIT_EXCEEDS_CEILING")),
      "default maxSteps ceiling")
  end

  defp test_mcp_binding do
    data = File.read!(Path.join(@root, "valid/with-mcp-servers.json"))

    base =
      extension_bindings(fn _id -> false end)
      |> Map.put(:supports_capability, fn id -> id == "final-tool-reauthorization" end)
      |> Map.put(:mcp_server, fn _id, _binding -> nil end)

    {:error, diagnostics} = PortableConfig.load(data, base)

    check(
      Enum.any?(diagnostics, &(&1.stage == "binding" and &1.code == "CONFIG_BINDING_UNRESOLVED")),
      "required MCP binding"
    )

    resolved =
      Map.put(base, :mcp_server, fn id, binding ->
        if id == "calendar.calendar-read.v1" and binding == "calendar.remote.v1" do
          %{id: id, binding: binding, capabilities: ["tools.list", "tools.call"]}
        end
      end)

    {:ok, _options, report} = PortableConfig.load(data, resolved)
    check(report.mcp_servers == ["calendar.calendar-read.v1"], "MCP binding resolved")
    check(report.skipped_mcp_servers == [], "MCP binding skips none")

    optional_document = Json.parse!(data)
    [server] = optional_document["mcpServers"]
    optional_document = put_in(optional_document, ["mcpServers"], [Map.put(server, "required", false)])
    optional = Map.put(base, :mcp_server, fn _id, _binding -> nil end)
    {:ok, _options, report} = PortableConfig.load(Json.encode(optional_document), optional)
    check(report.mcp_servers == [], "optional MCP skipped")
    check(report.skipped_mcp_servers == ["calendar.calendar-read.v1"], "optional MCP reported")
  end

  defp extension_bindings(supports_extension) do
    model = Agent.static_model("done")

    %{
      model: fn _adapter, _name -> model end,
      tool: fn _name, _binding -> %Tool{name: "catalog.lookup", description: "catalog.lookup"} end,
      policy: fn _binding -> fn _action -> Models.decision(true) end end,
      supports_capability: fn _id -> false end,
      supports_extension: supports_extension,
      extension: fn _id, _config -> :ok end
    }
  end

  defp extension_data, do: File.read!(Path.join(@root, "valid/with-extensions.json"))

  defp called?(ref) do
    receive do
      {:tool_called, ^ref} -> true
    after
      0 -> false
    end
  end
end
