defmodule Praxo.Correlation.Model do
  @moduledoc "Execution correlation profile 0.5.0 validation helpers."

  @spec_version "0.5.0"
  @invalid "AGENT_CORRELATION_INVALID"
  @conflict "AGENT_CORRELATION_CONFLICT"

  @ref_types ~w(scope correlation session process checkpoint run event namespace
                registryAgent principal instance policyEvaluation policyDecision
                approval grant humanDecision effect receipt operation twin assertion
                snapshot sandbox external)

  @causal_edges %{
    "triggered-by" => ["event", "operation", "process"],
    "retry-of" => ["run", "operation"],
    "resume-of" => ["run", "checkpoint"],
    "compensates" => ["effect", "operation"],
    "authorized-by" => ["policyDecision"],
    "approved-by" => ["approval"],
    "human-decided-by" => ["humanDecision"],
    "evaluated-by" => ["policyEvaluation"],
    "observes" => ["effect", "receipt", "assertion"],
    "links-run" => ["run"]
  }

  @snapshot_fields ~w(runId rootRunId parentRunId actionId attemptId sessionId
                      scopeRef correlationRef sessionRef processRef checkpointRef
                      domainRefs causalLinks)
  @string_fields ~w(runId rootRunId parentRunId actionId attemptId sessionId)
  @ref_fields %{
    "scopeRef" => ["scope"],
    "correlationRef" => ["correlation"],
    "sessionRef" => ["session"],
    "processRef" => ["process"],
    "checkpointRef" => ["checkpoint"]
  }
  @ref_keys ~w(source type id version verified)
  @max_id 128
  @max_snapshot_bytes 4096
  @max_domain_refs 32
  @max_causal_links 16
  @max_ref_id 256
  @max_ref_version 64

  def spec_version, do: @spec_version
  def invalid_code, do: @invalid
  def conflict_code, do: @conflict
  def propagation_kind, do: "praxo/correlation"
  def propagation_version, do: "0.5.0"
  def mcp_meta_key, do: "praxo.correlation/0.5.0"
  def ref_types, do: @ref_types
  def ref_fields, do: @ref_fields
  def causal_edges, do: @causal_edges
  def max_envelope_bytes, do: 4096
  def max_snapshot_bytes, do: @max_snapshot_bytes
  def max_domain_refs, do: @max_domain_refs
  def max_causal_links, do: @max_causal_links
  def max_worker_domain_refs, do: 8
  def max_propagation_links, do: 8
  def max_tracestate_bytes, do: 512
  def max_tracestate_members, do: 32
  def own_run_source, do: "praxo-core"

  def error(code, detail \\ nil) do
    %Praxo.Error{code: code, message: detail || code}
  end

  def invalid!(detail \\ nil), do: raise(error(@invalid, detail))
  def conflict!(detail \\ nil), do: raise(error(@conflict, detail))

  def has_control?(value) when is_binary(value) do
    value
    |> String.to_charlist()
    |> Enum.any?(fn c -> c < 32 or c == 127 end)
  end

  def has_control?(_), do: false

  def trimmed?(value) when is_binary(value), do: String.trim(value) == value
  def trimmed?(_), do: false

  def valid_id!(value) do
    cond do
      not is_binary(value) or value == "" or not trimmed?(value) ->
        invalid!("id must be a non-empty trimmed string")

      String.length(value) > @max_id or has_control?(value) ->
        invalid!("id exceeds length or contains control characters")

      not Regex.match?(~r/\A[A-Za-z0-9._:-]{1,128}\z/, value) ->
        invalid!("id format rejected")

      true ->
        value
    end
  end

  def valid_session_id!(value) do
    if not is_binary(value) or value == "" or String.length(value) > @max_id or
         not trimmed?(value) or has_control?(value) do
      invalid!("sessionId invalid")
    else
      value
    end
  end

  def is_object?(value), do: is_map(value) and not is_struct(value)

  def validate_ref!(value, expected_types \\ nil, untrusted \\ false) do
    cond do
      not is_object?(value) ->
        invalid!("ref must be an object")

      Map.keys(value) |> Enum.any?(fn key -> key not in @ref_keys end) ->
        invalid!("ref contains unknown fields")

      true ->
        validate_ref_fields!(value, expected_types, untrusted)
    end
  end

  defp validate_ref_fields!(value, expected_types, untrusted) do
    source = Map.get(value, "source")
    type = Map.get(value, "type")
    id = Map.get(value, "id")

    if not is_binary(source) or not Regex.match?(~r/\A[a-z0-9][a-z0-9._-]{0,63}\z/, source) do
      invalid!("ref source invalid")
    end

    if not is_binary(type) or type not in @ref_types or
         not Regex.match?(~r/\A[a-z][a-zA-Z0-9]{0,63}\z/, type) do
      invalid!("ref type not in frozen enum")
    end

    if expected_types != nil and type not in expected_types do
      invalid!("ref type not allowed for this field or edge")
    end

    if not is_binary(id) or id == "" or not trimmed?(id) or
         String.length(id) > @max_ref_id or has_control?(id) do
      invalid!("ref id invalid")
    end

    result = %{"source" => source, "type" => type, "id" => id}

    result =
      if Map.has_key?(value, "version") do
        version = value["version"]

        if not is_binary(version) or version == "" or
             String.length(version) > @max_ref_version or has_control?(version) do
          invalid!("ref version invalid")
        end

        Map.put(result, "version", version)
      else
        result
      end

    verified =
      if Map.has_key?(value, "verified") do
        item = value["verified"]

        if not is_boolean(item) do
          invalid!("ref verified must be a boolean")
        end

        item
      else
        false
      end

    Map.put(result, "verified", if(untrusted, do: false, else: verified))
  end

  def project_ref(ref) when is_map(ref) do
    result = Map.take(ref, ["source", "type", "id"])
    if Map.has_key?(ref, "version"), do: Map.put(result, "version", ref["version"]), else: result
  end

  def project_ref(_), do: invalid!("ref must be an object")

  def validate_link!(value, untrusted \\ false) do
    cond do
      not is_object?(value) or MapSet.new(Map.keys(value)) != MapSet.new(["type", "target"]) ->
        invalid!("causal link must have exactly type and target")

      true ->
        type = value["type"]
        edges = @causal_edges

        if not is_binary(type) or not Map.has_key?(edges, type) do
          invalid!("causal edge type not in frozen enum")
        end

        target = validate_ref!(value["target"], edges[type], untrusted)
        %{"type" => type, "target" => target}
    end
  end

  def ref_key(ref), do: {ref["source"], ref["type"], ref["id"], Map.get(ref, "version")}

  def link_key(link), do: {link["type"], ref_key(link["target"])}

  def validate_snapshot!(value, untrusted \\ false) do
    if not is_object?(value) do
      invalid!("snapshot must be an object")
    end

    unknown = Map.keys(value) -- @snapshot_fields
    if unknown != [], do: invalid!("snapshot contains unknown fields")

    result =
      Enum.reduce(@string_fields, %{}, fn key, acc ->
        if Map.has_key?(value, key) do
          item = value[key]

          value =
            if key == "sessionId" do
              valid_session_id!(item)
            else
              valid_id!(item)
            end

          Map.put(acc, key, value)
        else
          acc
        end
      end)

    if Map.has_key?(result, "runId") and Map.has_key?(result, "parentRunId") and
         result["runId"] == result["parentRunId"] do
      invalid!("run cannot be its own parent")
    end

    result =
      Enum.reduce(@ref_fields, result, fn {key, allowed}, acc ->
        if Map.has_key?(value, key) do
          item = value[key]

          if item == :null or item == nil do
            invalid!("#{key} must be omitted when absent, not null")
          end

          Map.put(acc, key, validate_ref!(item, allowed, untrusted))
        else
          acc
        end
      end)

    result = add_domain_refs!(result, value, untrusted)
    result = add_causal_links!(result, value, untrusted)

    if byte_len(result) > @max_snapshot_bytes do
      invalid!("snapshot exceeds byte budget")
    end

    deep_copy(result)
  end

  def validate_snapshot_untrusted!(value), do: validate_snapshot!(value, true)

  defp add_domain_refs!(result, value, untrusted) do
    if Map.has_key?(value, "domainRefs") do
      raw = value["domainRefs"]

      if not is_list(raw) or length(raw) > @max_domain_refs do
        invalid!("domainRefs exceeds limit")
      end

      merged =
        Enum.reduce(raw, [], fn item, acc ->
          ref = validate_ref!(item, nil, untrusted)
          key = ref_key(ref)

          if Enum.any?(acc, fn existing -> ref_key(existing) == key end) do
            acc
          else
            acc ++ [ref]
          end
        end)

      if merged != [], do: Map.put(result, "domainRefs", merged), else: result
    else
      result
    end
  end

  defp add_causal_links!(result, value, untrusted) do
    if Map.has_key?(value, "causalLinks") do
      raw = value["causalLinks"]

      if not is_list(raw) or length(raw) > @max_causal_links do
        invalid!("causalLinks exceeds limit")
      end

      merged =
        Enum.reduce(raw, [], fn item, acc ->
          link = validate_link!(item, untrusted)
          key = link_key(link)

          if Enum.any?(acc, fn existing -> link_key(existing) == key end) do
            acc
          else
            acc ++ [link]
          end
        end)

      if merged != [], do: Map.put(result, "causalLinks", merged), else: result
    else
      result
    end
  end

  def deep_copy(value) when is_map(value), do: Map.new(value, fn {k, v} -> {k, deep_copy(v)} end)
  def deep_copy(value) when is_list(value), do: Enum.map(value, &deep_copy/1)
  def deep_copy(value), do: value

  def canonical_json(value) do
    value
    |> encode_canonical()
    |> IO.iodata_to_binary()
  end

  def byte_len(value) when is_binary(value), do: byte_size(value)
  def byte_len(value), do: value |> canonical_json() |> byte_size()

  defp encode_canonical(nil), do: "null"
  defp encode_canonical(:null), do: "null"
  defp encode_canonical(true), do: "true"
  defp encode_canonical(false), do: "false"
  defp encode_canonical(value) when is_integer(value), do: Integer.to_string(value)
  defp encode_canonical(value) when is_binary(value), do: "\"" <> escape_string(value) <> "\""

  defp encode_canonical(value) when is_list(value) do
    body = value |> Enum.map(&encode_canonical/1) |> Enum.intersperse(",")
    ["[", body, "]"]
  end

  defp encode_canonical(value) when is_map(value) do
    body =
      value
      |> Enum.map(fn {key, item} -> {to_string(key), item} end)
      |> Enum.sort_by(fn {key, _} -> key end)
      |> Enum.map(fn {key, item} ->
        ["\"", escape_string(key), "\":", encode_canonical(item)]
      end)
      |> Enum.intersperse(",")

    ["{", body, "}"]
  end

  defp escape_string(value) do
    value
    |> String.to_charlist()
    |> Enum.map(fn
      ?" -> "\\\""
      ?\\ -> "\\\\"
      8 -> "\\b"
      12 -> "\\f"
      10 -> "\\n"
      13 -> "\\r"
      9 -> "\\t"
      c when c < 32 -> "\\u" <> String.pad_leading(Integer.to_string(c, 16), 4, "0")
      c -> <<c::utf8>>
    end)
    |> IO.iodata_to_binary()
  end
end
