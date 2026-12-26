defmodule Praxo.Experimental.PortableConfig do
  @moduledoc """
  Experimental portable-configuration loader. Not compiled into lib/ and not
  part of the declared API snapshot.
  """

  alias Praxo.Json
  alias Praxo.Candidate.Options

  @api_version "praxo.config/v1"
  @max_portable_int 2_147_483_647
  @max_input_bytes 1_048_576
  @max_depth 64
  @semver ~r/^[0-9]+\.[0-9]+\.[0-9]+$/
  @env_name ~r/^[A-Za-z_][A-Za-z0-9_]*$/
  @requirement ~r/^[a-z0-9][a-z0-9.-]*$/
  @extension_id ~r/^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.[v][0-9]+$/

  def validate(data, allow_no_policy \\ false) do
    case parse_document(data) do
      {:ok, document} ->
        diagnostics = schema(document) ++ semantics(document, allow_no_policy)

        Enum.sort_by(diagnostics, fn item ->
          {stage_order(item.stage), Enum.join(item.path, "."), item.code}
        end)

      {:error, diagnostic} ->
        [diagnostic]
    end
  end

  def load(data, bindings, allow_no_policy \\ false, max_steps_ceiling \\ nil) do
    with [] <- validate(data, allow_no_policy),
         {:ok, document} <- parse_document(data),
         true <- document["contractVersion"] == "0.3.0" do
      assemble(document, bindings, allow_no_policy, max_steps_ceiling)
    else
      diagnostics when is_list(diagnostics) -> {:error, diagnostics}
      false -> {:error, [failure("CONFIG_CONTRACT_UNSUPPORTED", ["contractVersion"], "legacy loader requires 0.3.0")]}
    end
  end

  defp assemble(document, bindings, allow_no_policy, max_steps_ceiling) do
    agent = document["agent"]
    report = %{extensions: [], skipped_extensions: [], mcp_servers: [], skipped_mcp_servers: []}

    with {:ok, report} <- resolve_mcp_servers(document, bindings, report),
         :ok <- check_capabilities(agent, bindings),
         {:ok, tools} <- resolve_tools(agent, bindings),
         {:ok, policy, allow_no_policy_value} <- resolve_policy(agent, bindings, allow_no_policy),
         {:ok, max_steps} <- resolve_max_steps(agent, max_steps_ceiling) do
      model_spec = agent["model"]
      model = bindings.model.(model_spec["adapter"], model_spec["model"])

      with {:ok, report} <- resolve_extensions(document, bindings, report) do
        scope = agent["governance"]["toolScope"]

        {allowed_tools, allow_all_tools} =
          case scope["mode"] do
            "none" -> {[], false}
            "named" -> {scope["names"], false}
            _ -> {nil, true}
          end

        options = %Options{
          model: model,
          tools: tools,
          policy: policy,
          allowed_tools: allowed_tools,
          allow_all_tools: allow_all_tools,
          allow_no_policy: allow_no_policy_value,
          max_steps: max_steps
        }

        {:ok, options, report}
      end
    else
      {:error, diagnostics} -> {:error, diagnostics}
    end
  end

  defp resolve_mcp_servers(document, bindings, report) do
    resolver =
      case Map.get(bindings, :mcp_server) do
        fun when is_function(fun, 2) -> fun
        _ -> fn _id, _binding -> nil end
      end

    (document["mcpServers"] || [])
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, report}, fn {server, index}, {:ok, report} ->
      id = server["id"]
      binding = server["binding"]
      required = get(server, "required", true)
      instance = resolver.(id, binding)
      path = ["mcpServers", Integer.to_string(index)]

      matched =
        is_map(instance) and instance[:id] == id and instance[:binding] == binding

      if matched do
        supplied = MapSet.new(instance[:capabilities] || [])

        missing =
          Enum.find(server["capabilities"] || [], fn cap ->
            not MapSet.member?(supplied, cap)
          end)

        cond do
          missing != nil and required ->
            {:halt,
             {:error,
              [binding_failure("CONFIG_BINDING_UNRESOLVED", path ++ ["capabilities"],
                 "MCP server capability is not supplied by the host")]}}

          missing != nil ->
            {:cont, {:ok, %{report | skipped_mcp_servers: report.skipped_mcp_servers ++ [id]}}}

          true ->
            {:cont, {:ok, %{report | mcp_servers: report.mcp_servers ++ [id]}}}
        end
      else
        if required do
          {:halt,
           {:error,
            [binding_failure("CONFIG_BINDING_UNRESOLVED", path,
               "MCP server binding is not supplied by the host")]}}
        else
          {:cont, {:ok, %{report | skipped_mcp_servers: report.skipped_mcp_servers ++ [id]}}}
        end
      end
    end)
  end

  defp check_capabilities(agent, bindings) do
    missing =
      Enum.find(agent["requirements"] || [], fn requirement ->
        not bindings.supports_capability.(requirement)
      end)

    if missing do
      {:error,
       [failure("CONFIG_CAPABILITY_UNSUPPORTED", ["agent", "requirements"],
          "mandatory capability is not supported by the selected implementation")]}
    else
      :ok
    end
  end

  defp resolve_extensions(document, bindings, report) do
    Enum.reduce_while(document["extensions"] || [], {:ok, report}, fn extension, {:ok, report} ->
      id = extension["id"]
      required = get(extension, "required", true)

      if bindings.supports_extension.(id) do
        try do
          bindings.extension.(id, get(extension, "config", %{}))
          {:cont, {:ok, %{report | extensions: report.extensions ++ [id]}}}
        rescue
          _ ->
            {:halt,
             {:error,
              [failure("CONFIG_EXTENSION_UNRESOLVED", ["extensions"],
                 "extension binding is not supplied by the host")]}}
        end
      else
        if required do
          {:halt,
           {:error,
            [failure("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"],
               "required extension is not supported by the selected implementation")]}}
        else
          {:cont, {:ok, %{report | skipped_extensions: report.skipped_extensions ++ [id]}}}
        end
      end
    end)
  end

  defp resolve_tools(agent, bindings) do
    tools =
      Enum.map(agent["tools"] || [], fn item ->
        tool = bindings.tool.(item["name"], item["binding"])

        if tool.name == item["name"] do
          tool
        else
          throw({:error,
                 [failure("CONFIG_BINDING_UNRESOLVED", ["agent", "tools"],
                    "declared tool binding is not supplied by the host")]})
        end
      end)

    {:ok, tools}
  catch
    {:error, diagnostics} -> {:error, diagnostics}
  end

  defp resolve_policy(agent, bindings, _allow_no_policy) do
    case agent["governance"]["policy"] do
      %{"mode" => "required"} = policy ->
        case bindings.policy.(policy["binding"]) do
          nil ->
            {:error,
             [failure("CONFIG_BINDING_UNRESOLVED", ["agent", "governance", "policy"],
                "policy binding is not supplied by the host")]}

          hook ->
            {:ok, hook, false}
        end

      %{"mode" => "none"} ->
        {:ok, nil, true}

      _ ->
        {:ok, nil, false}
    end
  end

  defp resolve_max_steps(agent, max_steps_ceiling) do
    max_steps = get(map(agent["limits"]), "maxSteps", 8)

    if max_steps_ceiling != nil and max_steps > max_steps_ceiling do
      {:error,
       [failure("CONFIG_LIMIT_EXCEEDS_CEILING", ["agent", "limits", "maxSteps"],
          "maxSteps exceeds the host ceiling")]}
    else
      {:ok, max_steps}
    end
  end

  defp parse_document(data) do
    cond do
      byte_size(data) > @max_input_bytes ->
        {:error, parse_error("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")}

      not String.valid?(data) ->
        {:error, parse_error("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8")}

      true ->
        case scan_status(data) do
          :duplicate ->
            {:error, parse_error("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key")}

          :trailing ->
            {:error, parse_error("CONFIG_JSON_TRAILING", "trailing data after the JSON object")}

          :too_deep ->
            {:error, parse_error("CONFIG_JSON_TOO_DEEP", "configuration exceeds the nesting limit")}

          :ok ->
            case Json.parse(data) do
              {:ok, document} when is_map(document) ->
                {:ok, document}

              {:ok, _other} ->
                {:error, parse_error("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object")}

              {:error, _} ->
                {:error, parse_error("CONFIG_JSON_INVALID", "configuration is not valid JSON")}
            end
        end
    end
  end

  defp scan_status(data) do
    bytes = data |> :binary.bin_to_list() |> List.to_tuple()
    scan(data, bytes, 0, [], false)
  end

  defp scan(_data, _bytes, _index, stack, _finished) when length(stack) > @max_depth, do: :too_deep

  defp scan(_data, bytes, index, _stack, _finished) when index >= tuple_size(bytes), do: :ok

  defp scan(data, bytes, index, stack, finished) do
    byte = elem(bytes, index)

    cond do
      finished ->
        if byte in [0x20, 0x09, 0x0A, 0x0D] do
          scan(data, bytes, index + 1, stack, true)
        else
          :trailing
        end

      byte == ?" ->
        case string_end(bytes, index + 1) do
          nil ->
            :ok

          end_index ->
            raw = binary_part(data, index, end_index - index + 1)

            decoded =
              try do
                {:ok, :json.decode(raw)}
              rescue
                _ -> :error
              catch
                _, _ -> :error
              end

            case {decoded, stack} do
              {{:ok, key}, [%{object: true, expect: true} = top | rest]} ->
                next = skip_space(bytes, end_index + 1)

                if next < tuple_size(bytes) and elem(bytes, next) == ?: do
                  if MapSet.member?(top.keys, key) do
                    :duplicate
                  else
                    scan(
                      data,
                      bytes,
                      end_index + 1,
                      [%{top | keys: MapSet.put(top.keys, key), expect: false} | rest],
                      false
                    )
                  end
                else
                  scan(data, bytes, end_index + 1, stack, false)
                end

              _ ->
                scan(data, bytes, end_index + 1, stack, false)
            end
        end

      byte == ?{ ->
        scan(data, bytes, index + 1, [%{object: true, keys: MapSet.new(), expect: true} | stack], false)

      byte == ?[ ->
        scan(data, bytes, index + 1, [%{object: false, keys: MapSet.new(), expect: false} | stack], false)

      byte == ?} or byte == ?] ->
        rest =
          case stack do
            [] -> []
            [_ | tail] -> tail
          end

        scan(data, bytes, index + 1, rest, rest == [])

      byte == ?, ->
        stack =
          case stack do
            [%{object: true} = top | rest] -> [%{top | expect: true} | rest]
            _ -> stack
          end

        scan(data, bytes, index + 1, stack, false)

      true ->
        scan(data, bytes, index + 1, stack, false)
    end
  end

  defp string_end(bytes, index) when index >= tuple_size(bytes), do: nil

  defp string_end(bytes, index) do
    case elem(bytes, index) do
      ?" -> index
      ?\\ -> string_end(bytes, index + 2)
      _ -> string_end(bytes, index + 1)
    end
  end

  defp skip_space(bytes, index) when index >= tuple_size(bytes), do: index

  defp skip_space(bytes, index) do
    if elem(bytes, index) in [0x20, 0x09, 0x0A, 0x0D] do
      skip_space(bytes, index + 1)
    else
      index
    end
  end

  defp schema(document) do
    out = []
    out = unknown(out, document, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"], [])
    out = if has_null?(document), do: add(out, [], "null is not a supported value"), else: out

    out =
      if document["apiVersion"] == @api_version do
        out
      else
        add(out, ["apiVersion"], "unsupported apiVersion")
      end

    contract = document["contractVersion"]

    out =
      if is_binary(contract) and Regex.match?(@semver, contract) do
        out
      else
        add(out, ["contractVersion"], "contractVersion must be a semantic version")
      end

    case document["agent"] do
      agent when is_map(agent) ->
        agent_schema(agent, document, out)

      _ ->
        add(out, ["agent"], "agent is required")
    end
  end

  defp agent_schema(agent, document, out) do
    out = unknown(out, agent, ["model", "governance", "tools", "limits", "requirements"], ["agent"])
    model = if is_map(agent["model"]), do: agent["model"], else: %{}

    out =
      if is_map(agent["model"]),
        do: out,
        else: add(out, ["agent", "model"], "model is required")

    out =
      unknown(out, model, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"], [
        "agent",
        "model"
      ])

    out =
      if nonempty?(model["adapter"]),
        do: out,
        else: add(out, ["agent", "model", "adapter"], "adapter is required")

    out =
      if nonempty?(model["model"]),
        do: out,
        else: add(out, ["agent", "model", "model"], "model is required")

    out =
      if Map.has_key?(model, "baseUrl") and
           (not is_binary(model["baseUrl"]) or
              not (String.starts_with?(model["baseUrl"], "http://") or
                     String.starts_with?(model["baseUrl"], "https://"))) do
        add(out, ["agent", "model", "baseUrl"], "baseUrl must be an HTTP(S) URL")
      else
        out
      end

    out =
      case model["credentials"] do
        nil ->
          out

        credentials when is_map(credentials) ->
          out =
            unknown(out, credentials, ["apiKeyEnv"], ["agent", "model", "credentials"])

          if is_binary(credentials["apiKeyEnv"]) and
               Regex.match?(@env_name, credentials["apiKeyEnv"]) do
            out
          else
            add(out, ["agent", "model", "credentials", "apiKeyEnv"],
              "apiKeyEnv must be an environment variable name")
          end

        _ ->
          add(out, ["agent", "model", "credentials"], "credentials must be an object")
      end

    out =
      if Map.has_key?(model, "timeoutMs") and
           (not is_integer(model["timeoutMs"]) or model["timeoutMs"] < 1 or
              model["timeoutMs"] > @max_portable_int) do
        add(out, ["agent", "model", "timeoutMs"], "timeoutMs is outside the portable range")
      else
        out
      end

    governance = if is_map(agent["governance"]), do: agent["governance"], else: %{}

    out =
      if is_map(agent["governance"]),
        do: out,
        else: add(out, ["agent", "governance"], "governance is required")

    out = unknown(out, governance, ["policy", "toolScope"], ["agent", "governance"])

    out =
      case governance["policy"] do
        nil ->
          out

        policy when is_map(policy) ->
          out = unknown(out, policy, ["mode", "binding"], ["agent", "governance", "policy"])

          case policy["mode"] do
            "required" ->
              if nonempty?(policy["binding"]) do
                out
              else
                add(out, ["agent", "governance", "policy", "binding"],
                  "required policy needs a binding")
              end

            "none" ->
              if nonempty?(policy["binding"]) do
                add(out, ["agent", "governance", "policy", "binding"],
                  "no-policy mode must not set a binding")
              else
                out
              end

            _ ->
              add(out, ["agent", "governance", "policy", "mode"], "unsupported policy mode")
          end

        _ ->
          add(out, ["agent", "governance", "policy"], "policy must be an object")
      end

    scope = if is_map(governance["toolScope"]), do: governance["toolScope"], else: %{}

    out =
      if is_map(governance["toolScope"]),
        do: out,
        else: add(out, ["agent", "governance", "toolScope"], "toolScope is required")

    out = unknown(out, scope, ["mode", "names"], ["agent", "governance", "toolScope"])
    names = scope["names"]

    out =
      case scope["mode"] do
        mode when mode in ["none", "all-registered"] ->
          if is_list(names) and names != [] do
            add(out, ["agent", "governance", "toolScope", "names"],
              "names are not valid for this scope mode")
          else
            out
          end

        "named" ->
          valid = is_list(names) and names != [] and Enum.all?(names, &nonempty?/1)

          cond do
            not valid ->
              add(out, ["agent", "governance", "toolScope", "names"],
                "named scope needs non-empty names")

            length(Enum.uniq(names)) != length(names) ->
              add(out, ["agent", "governance", "toolScope", "names"],
                "named scope names must be unique")

            true ->
              out
          end

        _ ->
          add(out, ["agent", "governance", "toolScope", "mode"], "unsupported tool scope mode")
      end

    out =
      case agent["tools"] do
        nil ->
          out

        tools when is_list(tools) ->
          tools
          |> Enum.with_index()
          |> Enum.reduce(out, fn {item, index}, acc ->
            path = ["agent", "tools", Integer.to_string(index)]

            if is_map(item) do
              acc = unknown(acc, item, ["name", "binding"], path)

              acc =
                if nonempty?(item["name"]),
                  do: acc,
                  else: add(acc, path ++ ["name"], "tool name is required")

              if nonempty?(item["binding"]),
                do: acc,
                else: add(acc, path ++ ["binding"], "tool binding is required")
            else
              add(acc, path, "tool entry must be an object")
            end
          end)

        _ ->
          add(out, ["agent", "tools"], "tools must be an array")
      end

    out =
      case agent["limits"] do
        nil ->
          out

        limits when is_map(limits) ->
          out = unknown(out, limits, ["maxSteps"], ["agent", "limits"])

          if Map.has_key?(limits, "maxSteps") and
               (not is_integer(limits["maxSteps"]) or limits["maxSteps"] < 1 or
                  limits["maxSteps"] > @max_portable_int) do
            add(out, ["agent", "limits", "maxSteps"], "maxSteps is outside the portable range")
          else
            out
          end

        _ ->
          add(out, ["agent", "limits"], "limits must be an object")
      end

    out =
      case agent["requirements"] do
        nil ->
          out

        requirements when is_list(requirements) ->
          {out, _seen} =
            requirements
            |> Enum.with_index()
            |> Enum.reduce({out, MapSet.new()}, fn {requirement, index}, {acc, seen} ->
              path = ["agent", "requirements", Integer.to_string(index)]

              if is_binary(requirement) and Regex.match?(@requirement, requirement) do
                if MapSet.member?(seen, requirement) do
                  {add(acc, path, "duplicate capability identifier"), seen}
                else
                  {acc, MapSet.put(seen, requirement)}
                end
              else
                {add(acc, path, "invalid capability identifier"), seen}
              end
            end)

          out

        _ ->
          add(out, ["agent", "requirements"], "requirements must be an array")
      end

    out =
      case document["extensions"] do
        nil ->
          out

        extensions when is_list(extensions) ->
          extensions
          |> Enum.with_index()
          |> Enum.reduce(out, fn {extension, index}, acc ->
            path = ["extensions", Integer.to_string(index)]

            if is_map(extension) do
              acc = unknown(acc, extension, ["id", "required", "config"], path)

              acc =
                if is_binary(extension["id"]) and Regex.match?(@extension_id, extension["id"]),
                  do: acc,
                  else:
                    add(acc, path ++ ["id"],
                      "extension id must be a versioned stable identifier")

              acc =
                if Map.has_key?(extension, "required") and not is_boolean(extension["required"]),
                  do: add(acc, path ++ ["required"], "required must be a boolean"),
                  else: acc

              if Map.has_key?(extension, "config") and not is_map(extension["config"]),
                do: add(acc, path ++ ["config"], "extension config must be a JSON object"),
                else: acc
            else
              add(acc, path, "extension entry must be an object")
            end
          end)

        _ ->
          add(out, ["extensions"], "extensions must be an array")
      end

    case document["mcpServers"] do
      nil ->
        out

      servers when is_list(servers) ->
        allowed = ["tools.list", "tools.call", "tools.read"]

        servers
        |> Enum.with_index()
        |> Enum.reduce(out, fn {server, index}, acc ->
          path = ["mcpServers", Integer.to_string(index)]

          if is_map(server) do
            acc = unknown(acc, server, ["id", "transport", "required", "capabilities", "binding"], path)

            acc =
              if is_binary(server["id"]) and Regex.match?(@extension_id, server["id"]),
                do: acc,
                else: add(acc, path ++ ["id"], "MCP server id must be a versioned stable identifier")

            acc =
              if server["transport"] == "host-bound",
                do: acc,
                else: add(acc, path ++ ["transport"], "only host-bound MCP transport is supported")

            acc =
              if Map.has_key?(server, "required") and not is_boolean(server["required"]),
                do: add(acc, path ++ ["required"], "required must be a boolean"),
                else: acc

            acc =
              if nonempty?(server["binding"]),
                do: acc,
                else: add(acc, path ++ ["binding"], "MCP server binding is required")

            if Map.has_key?(server, "capabilities") do
              case server["capabilities"] do
                capabilities when is_list(capabilities) ->
                  capabilities
                  |> Enum.with_index()
                  |> Enum.reduce(acc, fn {capability, cap_index}, cap_acc ->
                    cap_path = path ++ ["capabilities", Integer.to_string(cap_index)]

                    cond do
                      not is_binary(capability) or capability not in allowed ->
                        add(cap_acc, cap_path, "unsupported MCP capability")

                      Enum.count(capabilities, &(&1 == capability)) > 1 ->
                        add(cap_acc, cap_path, "duplicate MCP capability")

                      true ->
                        cap_acc
                    end
                  end)

                _ ->
                  add(acc, path ++ ["capabilities"], "capabilities must be an array")
              end
            else
              acc
            end
          else
            add(acc, path, "MCP server entry must be an object")
          end
        end)

      _ ->
        add(out, ["mcpServers"], "mcpServers must be an array")
    end
  end

  defp semantics(document, allow_no_policy) do
    agent = if is_map(document["agent"]), do: document["agent"], else: %{}
    governance = if is_map(agent["governance"]), do: agent["governance"], else: %{}
    policy = governance["policy"]
    out = []

    out =
      case policy do
        nil ->
          semantic(out, "CONFIG_POLICY_REQUIRED", ["agent", "governance", "policy"],
            "policy must be explicitly configured or explicitly opted out")

        policy when is_map(policy) ->
          out =
            if policy["mode"] == "none" and not allow_no_policy,
              do:
                semantic(out, "CONFIG_POLICY_NOT_PERMITTED",
                  ["agent", "governance", "policy", "mode"],
                  "no-policy mode requires a trusted host opt-in"),
              else: out

          binding = policy["binding"]

          if nonempty?(binding) and not binding_safe?(binding),
            do:
              semantic(out, "CONFIG_BINDING_INVALID",
                ["agent", "governance", "policy", "binding"],
                "binding must be a stable identifier, not a URL or path"),
            else: out

        _ ->
          out
      end

    {out, declared} =
      list(agent["tools"])
      |> Enum.with_index()
      |> Enum.reduce({out, MapSet.new()}, fn {tool, index}, {acc, declared} ->
        if is_map(tool) do
          declared =
            if is_binary(tool["name"]),
              do: MapSet.put(declared, tool["name"]),
              else: declared

          acc =
            if is_binary(tool["binding"]) and tool["binding"] != "" and
                 not binding_safe?(tool["binding"]) do
              semantic(acc, "CONFIG_BINDING_INVALID",
                ["agent", "tools", Integer.to_string(index), "binding"],
                "binding must be a stable identifier, not a URL or path")
            else
              acc
            end

          {acc, declared}
        else
          {acc, declared}
        end
      end)

    duplicate_names =
      list(agent["tools"])
      |> Enum.map(fn tool -> if is_map(tool), do: tool["name"], else: nil end)
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()
      |> Enum.filter(fn {_name, count} -> count > 1 end)
      |> Enum.map(fn {name, _count} -> name end)

    out =
      Enum.reduce(duplicate_names, out, fn _name, acc ->
        semantic(acc, "CONFIG_DUPLICATE_TOOL", ["agent", "tools"], "duplicate tool name")
      end)

    out =
      case governance["toolScope"] do
        %{"mode" => "named"} = scope ->
          list(scope["names"])
          |> Enum.with_index()
          |> Enum.reduce(out, fn {name, index}, acc ->
            if is_binary(name) and not MapSet.member?(declared, name) do
              semantic(acc, "CONFIG_SCOPE_UNKNOWN_TOOL",
                ["agent", "governance", "toolScope", "names", Integer.to_string(index)],
                "named scope references an undeclared tool")
            else
              acc
            end
          end)

        _ ->
          out
      end

    duplicate_extension =
      list(document["extensions"])
      |> Enum.map(fn extension -> if is_map(extension), do: extension["id"], else: nil end)
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()
      |> Enum.any?(fn {_id, count} -> count > 1 end)

    out =
      if duplicate_extension do
        semantic(out, "CONFIG_DUPLICATE_EXTENSION", ["extensions"], "duplicate extension id")
      else
        out
      end

    out =
      list(document["mcpServers"])
      |> Enum.with_index()
      |> Enum.reduce(out, fn {server, index}, acc ->
        if is_map(server) do
          binding = server["binding"]

          if is_binary(binding) and binding != "" and not binding_safe?(binding) do
            semantic(acc, "CONFIG_BINDING_INVALID",
              ["mcpServers", Integer.to_string(index), "binding"],
              "binding must be a stable identifier, not a URL or path")
          else
            acc
          end
        else
          acc
        end
      end)

    duplicate_server =
      list(document["mcpServers"])
      |> Enum.map(fn server -> if is_map(server), do: server["id"], else: nil end)
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()
      |> Enum.any?(fn {_id, count} -> count > 1 end)

    if duplicate_server do
      semantic(out, "CONFIG_DUPLICATE_MCP_SERVER", ["mcpServers"], "duplicate MCP server id")
    else
      out
    end
  end

  defp unknown(out, value, allowed, path) when is_map(value) do
    Enum.reduce(Map.keys(value), out, fn key, acc ->
      if key in allowed, do: acc, else: add(acc, path ++ [key], "unknown field")
    end)
  end

  defp unknown(out, _value, _allowed, _path), do: out

  defp add(out, path, message), do: out ++ [schema_diagnostic(path, message)]

  defp schema_diagnostic(path, message) do
    %{stage: "schema", code: "CONFIG_SCHEMA_INVALID", path: path, message: message}
  end

  defp semantic(out, code, path, message) do
    out ++ [%{stage: "semantics", code: code, path: path, message: message}]
  end

  defp parse_error(code, message) do
    %{stage: "parse", code: code, path: [], message: message}
  end

  defp failure(code, path, message) do
    %{stage: "semantics", code: code, path: path, message: message}
  end

  defp binding_failure(code, path, message) do
    %{stage: "binding", code: code, path: path, message: message}
  end

  defp stage_order("parse"), do: 0
  defp stage_order("schema"), do: 1
  defp stage_order("semantics"), do: 2
  defp stage_order("binding"), do: 3
  defp stage_order(_), do: 4

  defp get(value, key, fallback)
  defp get(value, key, fallback) when is_map(value), do: Map.get(value, key, fallback)
  defp get(_value, _key, fallback), do: fallback

  defp list(value) when is_list(value), do: value
  defp list(_), do: []

  defp map(value) when is_map(value), do: value
  defp map(_), do: %{}

  defp nonempty?(value), do: is_binary(value) and value != ""

  defp binding_safe?(value) do
    is_binary(value) and value != "" and not String.starts_with?(value, ".") and
      not String.contains?(value, "://") and not String.contains?(value, "/") and
      not String.contains?(value, "\\") and not String.contains?(value, " ") and
      not String.contains?(value, "\t") and not String.contains?(value, "\n")
  end

  defp has_null?(:null), do: true
  defp has_null?(nil), do: true

  defp has_null?(value) when is_map(value),
    do: Enum.any?(Map.values(value), &has_null?/1)

  defp has_null?(value) when is_list(value), do: Enum.any?(value, &has_null?/1)
  defp has_null?(_), do: false
end
