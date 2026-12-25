defmodule Praxo.Contract04.ConfigSchema do
  @int_max 2_147_483_647

  def validate(doc, allow_no_policy) do
    try do
      ensure(portable_values?(doc))

      object(
        doc,
        ~w(apiVersion contractVersion agent extensions mcpServers),
        ~w(apiVersion contractVersion agent)
      )

      ensure(doc["apiVersion"] == "praxo.config/v1")
      text(doc["contractVersion"])
      ensure(Regex.match?(~r/^[0-9]+\.[0-9]+\.[0-9]+$/, doc["contractVersion"]))
      agent(doc["agent"])
      Enum.each(array(doc, "extensions"), &extension/1)
      Enum.each(array(doc, "mcpServers"), &server/1)
      semantics(doc, allow_no_policy)
    catch
      :schema -> [diag("schema", "CONFIG_SCHEMA_INVALID")]
    end
  end

  def diag(stage, code), do: %{stage: stage, code: code, path: [], message: code}

  defp agent(a) do
    object(a, ~w(model governance tools limits requirements), ~w(model governance))
    m = a["model"]
    object(m, ~w(adapter model baseUrl credentials timeoutMs), ~w(adapter model))
    text(m["adapter"])
    text(m["model"])

    if Map.has_key?(m, "baseUrl") do
      text(m["baseUrl"])
      ensure(Regex.match?(~r/^https?:\/\//, m["baseUrl"]))
    end

    if Map.has_key?(m, "credentials") do
      c = m["credentials"]
      object(c, ["apiKeyEnv"], ["apiKeyEnv"])
      text(c["apiKeyEnv"])
      ensure(Regex.match?(~r/^[A-Za-z_][A-Za-z0-9_]*$/, c["apiKeyEnv"]))
    end

    if Map.has_key?(m, "timeoutMs"), do: positive(m["timeoutMs"])
    g = a["governance"]
    object(g, ~w(policy toolScope), ["toolScope"])

    if Map.has_key?(g, "policy") do
      p = g["policy"]
      object(p, ~w(mode binding), ["mode"])
      ensure(p["mode"] in ["none", "required"])

      if p["mode"] == "required",
        do: text(p["binding"]),
        else: ensure(not Map.has_key?(p, "binding"))
    end

    s = g["toolScope"]
    object(s, ~w(mode names), ["mode"])
    ensure(s["mode"] in ["none", "named", "all-registered"])

    if s["mode"] == "named" do
      names = array(s, "names")
      ensure(names != [])
      Enum.each(names, &text/1)
      unique(names)
    else
      ensure(not Map.has_key?(s, "names"))
    end

    Enum.each(array(a, "tools"), fn t ->
      object(t, ~w(name binding), ~w(name binding))
      text(t["name"])
      text(t["binding"])
    end)

    if Map.has_key?(a, "limits") do
      object(a["limits"], ["maxSteps"], [])
      if Map.has_key?(a["limits"], "maxSteps"), do: positive(a["limits"]["maxSteps"])
    end

    requirements = array(a, "requirements")
    unique(requirements)

    Enum.each(requirements, fn r ->
      text(r)
      ensure(Regex.match?(~r/^[a-z0-9][a-z0-9.-]*$/, r))
    end)
  end

  defp extension(e) do
    object(e, ~w(id required config), ["id"])
    text(e["id"])
    ensure(Regex.match?(~r/^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$/, e["id"]))
    required(e)
    if Map.has_key?(e, "config"), do: ensure(is_map(e["config"]))
  end

  defp server(s) do
    object(s, ~w(id transport required capabilities binding), ~w(id transport binding))
    text(s["id"])
    ensure(Regex.match?(~r/^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$/, s["id"]))
    ensure(s["transport"] == "host-bound")
    text(s["binding"])
    required(s)
    caps = array(s, "capabilities")
    unique(caps)
    Enum.each(caps, &ensure(&1 in ["tools.list", "tools.call", "tools.read"]))
  end

  defp semantics(d, allow) do
    a = d["agent"]
    g = a["governance"]
    p = g["policy"]
    tools = array(a, "tools")
    names = Enum.map(tools, & &1["name"])

    bindings =
      Enum.map(tools, & &1["binding"]) ++ Enum.map(array(d, "mcpServers"), & &1["binding"])

    bindings = if p && p["binding"], do: [p["binding"] | bindings], else: bindings

    []
    |> add(p == nil, "CONFIG_POLICY_REQUIRED")
    |> add(p != nil and p["mode"] == "none" and not allow, "CONFIG_POLICY_NOT_PERMITTED")
    |> add(Enum.any?(bindings, &(not safe_binding?(&1))), "CONFIG_BINDING_INVALID")
    |> add(length(Enum.uniq(names)) != length(names), "CONFIG_DUPLICATE_TOOL")
    |> add(
      g["toolScope"]["mode"] == "named" and
        Enum.any?(g["toolScope"]["names"] || [], &(&1 not in names)),
      "CONFIG_SCOPE_UNKNOWN_TOOL"
    )
    |> add(duplicates?(array(d, "extensions")), "CONFIG_DUPLICATE_EXTENSION")
    |> add(duplicates?(array(d, "mcpServers")), "CONFIG_DUPLICATE_MCP_SERVER")
  end

  defp add(out, true, code), do: out ++ [diag("semantics", code)]
  defp add(out, false, _), do: out
  defp duplicates?(items), do: length(Enum.uniq_by(items, & &1["id"])) != length(items)

  defp safe_binding?(s),
    do: not String.starts_with?(s, ".") and not Regex.match?(~r/[\/\\\s]|:\/\//, s)

  defp required(m), do: if(Map.has_key?(m, "required"), do: ensure(is_boolean(m["required"])))
  defp positive(v), do: ensure(is_integer(v) and v > 0 and v <= @int_max)
  defp portable_values?(v) when is_integer(v), do: v >= -@int_max - 1 and v <= @int_max
  defp portable_values?(v) when is_map(v), do: Enum.all?(Map.values(v), &portable_values?/1)
  defp portable_values?(v) when is_list(v), do: Enum.all?(v, &portable_values?/1)
  defp portable_values?(_), do: true
  defp unique(v), do: ensure(length(Enum.uniq(v)) == length(v))
  defp text(v), do: ensure(is_binary(v) and byte_size(v) > 0)
  defp ensure(true), do: :ok
  defp ensure(_), do: throw(:schema)

  defp array(m, key) do
    v = Map.get(m, key, [])
    ensure(is_list(v))
    v
  end

  defp object(m, allowed, required) do
    ensure(is_map(m))
    ensure(Enum.all?(Map.keys(m), &(&1 in allowed)))
    ensure(Enum.all?(required, &Map.has_key?(m, &1)))
  end
end
