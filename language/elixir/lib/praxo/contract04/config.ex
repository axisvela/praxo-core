defmodule Praxo.Contract04.Config do
  alias Praxo.Contract04.{Agent, Assembly, ConfigSchema, JsonStrict}

  def load(raw, host, opts \\ []) do
    with {:ok, doc} <- parse(raw),
         [] <- ConfigSchema.validate(doc, Keyword.get(opts, :allow_no_policy, false)),
         :ok <- contract(doc, Keyword.get(opts, :installed_contract, "0.4.0")),
         {:ok, plan} <- preflight(doc, host, opts) do
      activate(plan)
    else
      diagnostics when is_list(diagnostics) -> {:error, diagnostics}
      {:error, diagnostics} -> {:error, diagnostics}
    end
  rescue
    _ -> failure("binding", "CONFIG_BINDING_UNRESOLVED")
  end

  defp parse(raw) do
    case JsonStrict.parse_document(raw) do
      {:ok, doc} -> {:ok, doc}
      {:error, code, _} -> failure("parse", code)
    end
  end

  defp contract(%{"contractVersion" => "0.4.0"}, "0.4.0"), do: :ok
  defp contract(_, _), do: failure("semantics", "CONFIG_CONTRACT_UNSUPPORTED")

  defp preflight(doc, host, opts) do
    a = doc["agent"]

    with :ok <- capabilities(a, host),
         {:ok, servers, skipped} <- servers(doc, host),
         {:ok, extensions, skipped_ext} <- extensions(doc, host),
         {:ok, tools} <- tools(a, host),
         {:ok, policy} <- policy(a, host) do
      max_steps = get_in(a, ["limits", "maxSteps"]) || 8
      ceiling = Keyword.get(opts, :max_steps_ceiling, 2_147_483_647)

      if max_steps > ceiling do
        failure("semantics", "CONFIG_LIMIT_EXCEEDS_CEILING")
      else
        model = host.model.(a["model"]["adapter"], a["model"]["model"])
        if model == nil, do: throw(:binding)
        scope = a["governance"]["toolScope"]

        names =
          case scope["mode"] do
            "none" -> []
            "named" -> scope["names"]
            "all-registered" -> Enum.map(tools, & &1.name)
          end

        bound = Map.new(Enum.filter(tools, &(&1.name in names)), &{&1.name, &1})

        options =
          Agent.new(model,
            tools: tools,
            bound_tools: bound,
            allowed_tools: names,
            policy: policy,
            allow_no_policy: policy == nil,
            max_steps: max_steps
          )

        report = %{
          mcp_servers: Enum.map(servers, & &1.id),
          skipped_mcp_servers: skipped,
          extensions: Enum.map(extensions, &elem(&1, 0)),
          skipped_extensions: skipped_ext
        }

        {:ok, %{options: options, servers: servers, extensions: extensions, report: report}}
      end
    end
  catch
    :binding -> failure("binding", "CONFIG_BINDING_UNRESOLVED")
  end

  defp capabilities(a, host) do
    supports = Map.get(host, :supports_capability, fn _ -> false end)

    if Enum.all?(a["requirements"] || [], supports),
      do: :ok,
      else: failure("semantics", "CONFIG_CAPABILITY_UNSUPPORTED")
  end

  defp servers(doc, host) do
    resolver = Map.get(host, :mcp_server, fn _, _ -> nil end)

    Enum.reduce_while(doc["mcpServers"] || [], {:ok, [], []}, fn s, {:ok, found, skipped} ->
      instance = resolver.(s["id"], s["binding"])

      cond do
        instance == nil and not Map.get(s, "required", true) ->
          {:cont, {:ok, found, skipped ++ [s["id"]]}}

        instance == nil ->
          {:halt, failure("binding", "CONFIG_BINDING_UNRESOLVED")}

        not is_map(instance) ->
          {:halt, failure("binding", "CONFIG_BINDING_UNRESOLVED")}

        instance[:id] != s["id"] or instance[:binding] != s["binding"] ->
          {:halt, failure("binding", "CONFIG_BINDING_UNRESOLVED")}

        not Enum.all?(s["capabilities"] || [], &(&1 in (instance[:capabilities] || []))) ->
          {:halt, failure("binding", "CONFIG_BINDING_UNRESOLVED")}

        true ->
          {:cont, {:ok, found ++ [instance], skipped}}
      end
    end)
  end

  defp extensions(doc, host) do
    supports = Map.get(host, :supports_extension, fn _ -> false end)

    Enum.reduce_while(doc["extensions"] || [], {:ok, [], []}, fn e, {:ok, plan, skipped} ->
      cond do
        supports.(e["id"]) ->
          {:cont, {:ok, plan ++ [{e["id"], Map.get(e, "config", %{}), host.extension}], skipped}}

        Map.get(e, "required", true) ->
          {:halt, failure("semantics", "CONFIG_EXTENSION_UNSUPPORTED")}

        true ->
          {:cont, {:ok, plan, skipped ++ [e["id"]]}}
      end
    end)
  end

  defp tools(a, host) do
    resolved =
      Enum.map(a["tools"] || [], fn t ->
        tool = host.tool.(t["name"], t["binding"])
        if tool == nil or tool.name != t["name"], do: throw(:binding)
        tool
      end)

    {:ok, resolved}
  end

  defp policy(a, host) do
    case a["governance"]["policy"] do
      %{"mode" => "none"} ->
        {:ok, nil}

      %{"binding" => binding} ->
        case host.policy.(binding) do
          fun when is_function(fun, 1) -> {:ok, fun}
          _ -> throw(:binding)
        end
    end
  end

  defp activate(plan) do
    Enum.reduce_while(plan.servers, {:ok, []}, fn binding, {:ok, leases} ->
      try do
        lease = if binding[:open], do: binding.open.(), else: %{owned: false}
        if not is_map(lease), do: raise("invalid lease")
        {:cont, {:ok, [lease | leases]}}
      rescue
        _ -> {:halt, {:failed, leases, "CONFIG_BINDING_UNRESOLVED"}}
      catch
        _, _ -> {:halt, {:failed, leases, "CONFIG_BINDING_UNRESOLVED"}}
      end
    end)
    |> finish_activation(plan)
  end

  defp finish_activation({:failed, leases, code}, _) do
    Assembly.cleanup(leases)
    failure("binding", code)
  end

  defp finish_activation({:ok, leases}, plan) do
    try do
      Enum.each(plan.extensions, fn {id, config, fun} ->
        case fun.(id, config) do
          {:error, _} -> throw(:extension)
          _ -> :ok
        end
      end)

      {:ok, handle} = Assembly.start(plan.options, leases, plan.report)
      {:ok, handle, plan.report}
    rescue
      _ ->
        Assembly.cleanup(leases)
        failure("semantics", "CONFIG_EXTENSION_UNRESOLVED")
    catch
      _, _ ->
        Assembly.cleanup(leases)
        failure("semantics", "CONFIG_EXTENSION_UNRESOLVED")
    end
  end

  defp failure(stage, code), do: {:error, [ConfigSchema.diag(stage, code)]}
end
