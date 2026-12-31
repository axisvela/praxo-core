defmodule Praxo.Correlation.Propagation do
  @moduledoc "Execution correlation observation, envelope, worker and MCP codecs."

  alias Praxo.Correlation.Model
  alias Praxo.Json

  @traceparent_re ~r/\A00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})\z/
  @tracestate_key_re ~r/\A(?:[a-z][a-z0-9_*\/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})\z/
  @tracestate_value_re ~r/\A[\x20-\x2B\x2D-\x3C\x3E-\x7E]+\z/
  @envelope_keys ~w(kind version runId rootRunId sessionId correlationRef sessionRef
                    processRef checkpointRef domainRefs causalLinks)
  @hash_re ~r/\A[0-9a-f]{2}\z/

  def validate_traceparent(value) do
    if not is_binary(value) or String.length(value) > 55 do
      Model.invalid!("traceparent must be a string of at most 55 characters")
    end

    case Regex.run(@traceparent_re, value, capture: :all_but_first) do
      [trace_id, span_id, flags] ->
        if zero_hex?(trace_id), do: Model.invalid!("traceparent trace-id must not be all zero")
        if zero_hex?(span_id), do: Model.invalid!("traceparent parent-id must not be all zero")

        sampled = Bitwise.band(String.to_integer(flags, 16), 1) == 1

        %{
          "version" => "00",
          "traceId" => trace_id,
          "spanId" => span_id,
          "flags" => flags,
          "sampled" => sampled
        }

      _ ->
        Model.invalid!("traceparent must be strict lowercase version 00")
    end
  end

  def format_traceparent(trace_id, span_id, flags \\ "01") do
    flags = if flags == nil, do: "01", else: flags

    if not is_binary(trace_id) or not Regex.match?(~r/\A[0-9a-f]{32}\z/, trace_id) or
         zero_hex?(trace_id) do
      Model.invalid!("trace-id must be 32 lowercase hex characters")
    end

    if not is_binary(span_id) or not Regex.match?(~r/\A[0-9a-f]{16}\z/, span_id) or
         zero_hex?(span_id) do
      Model.invalid!("span-id must be 16 lowercase hex characters")
    end

    if not is_binary(flags) or not Regex.match?(@hash_re, flags) do
      Model.invalid!("trace flags must be 2 lowercase hex characters")
    end

    value = "00-#{trace_id}-#{span_id}-#{flags}"
    validate_traceparent(value)
    value
  end

  def validate_tracestate(value) do
    cond do
      value == nil or value == :null ->
        []

      not is_binary(value) ->
        Model.invalid!("tracestate must be a string")

      Model.has_control?(value) ->
        Model.invalid!("tracestate contains control characters")

      byte_size(value) > Model.max_tracestate_bytes() ->
        Model.invalid!("tracestate exceeds byte limit")

      String.trim(value) == "" ->
        Model.invalid!("tracestate must not be empty when present")

      true ->
        members = String.split(value, ",", trim: false)

        if length(members) > Model.max_tracestate_members() do
          Model.invalid!("tracestate exceeds member limit")
        end

        {_seen, parsed} =
          Enum.reduce_while(members, {MapSet.new(), []}, fn member, {seen, acc} ->
            text = String.trim(member)

            if not String.contains?(text, "=") do
              {:halt, Model.invalid!("tracestate member missing '='")}
            end

            [key, val] = String.split(text, "=", parts: 2)

            cond do
              not Regex.match?(@tracestate_key_re, key) ->
                {:halt, Model.invalid!("tracestate key invalid")}

              MapSet.member?(seen, key) ->
                {:halt, Model.invalid!("duplicate tracestate key")}

              val == "" or not Regex.match?(@tracestate_value_re, val) or
                  String.starts_with?(val, " ") or String.ends_with?(val, " ") ->
                {:halt, Model.invalid!("tracestate value invalid")}

              true ->
                {:cont, {MapSet.put(seen, key), acc ++ [%{"key" => key, "value" => val}]}}
            end
          end)

        if is_list(parsed), do: parsed, else: raise(parsed)
    end
  end

  def encode_observation(options) when is_map(options) do
    trace_id = fetch(options, "trace_id", :trace_id)
    span_id = fetch(options, "span_id", :span_id)
    flags = fetch_default(options, "flags", :flags, "01")
    tracestate = fetch(options, "tracestate", :tracestate)
    traceparent = fetch(options, "traceparent", :traceparent)

    {trace_id, span_id, flags} =
      if traceparent != nil and traceparent != :null do
        parsed = validate_traceparent(traceparent)

        if trace_id != nil and trace_id != :null or span_id != nil and span_id != :null do
          Model.invalid!("provide traceparent or trace_id/span_id, not both")
        end

        {parsed["traceId"], parsed["spanId"], parsed["flags"]}
      else
        {trace_id, span_id, flags}
      end

    traceparent = format_traceparent(trace_id, span_id, flags)
    headers = %{"traceparent" => traceparent}

    if tracestate != nil and tracestate != :null do
      parsed_state = validate_tracestate(tracestate)

      if parsed_state != [] do
        normalized =
          parsed_state
          |> Enum.map(fn item -> item["key"] <> "=" <> item["value"] end)
          |> Enum.join(",")

        Map.put(headers, "tracestate", normalized)
      end
    else
      headers
    end
  end

  def decode_observation(headers) do
    if not Model.is_object?(headers) do
      Model.invalid!("headers must be an object")
    end

    lowered =
      Enum.reduce(headers, %{}, fn {key, value}, acc ->
        if not is_binary(key) or not is_binary(value) do
          Model.invalid!("header names and values must be strings")
        end

        if Model.has_control?(value) do
          Model.invalid!("header value contains control characters")
        end

        Map.put(acc, String.downcase(key), value)
      end)

    if not Map.has_key?(lowered, "traceparent") do
      Model.invalid!("traceparent header is required")
    end

    parsed = validate_traceparent(lowered["traceparent"])

    tracestate =
      if Map.has_key?(lowered, "tracestate") do
        parsed_state = validate_tracestate(lowered["tracestate"])

        if parsed_state == [] do
          :null
        else
          parsed_state
          |> Enum.map(fn item -> item["key"] <> "=" <> item["value"] end)
          |> Enum.join(",")
        end
      else
        :null
      end

    %{
      "traceId" => parsed["traceId"],
      "spanId" => parsed["spanId"],
      "flags" => parsed["flags"],
      "sampled" => parsed["sampled"],
      "tracestate" => tracestate
    }
  end

  def encode_envelope(snapshot) do
    validated = Model.validate_snapshot!(snapshot)

    if Map.get(validated, "runId") in [nil, ""] or Map.get(validated, "rootRunId") in [nil, ""] do
      Model.invalid!("propagated snapshot requires runId and rootRunId")
    end

    envelope = %{
      "kind" => Model.propagation_kind(),
      "version" => Model.propagation_version(),
      "runId" => validated["runId"],
      "rootRunId" => validated["rootRunId"]
    }

    envelope =
      if Map.has_key?(validated, "sessionId") do
        Map.put(envelope, "sessionId", validated["sessionId"])
      else
        envelope
      end

    envelope =
      Enum.reduce(~w(correlationRef sessionRef processRef checkpointRef), envelope, fn key, acc ->
        if Map.has_key?(validated, key) do
          Map.put(acc, key, Model.project_ref(validated[key]))
        else
          acc
        end
      end)

    envelope =
      if Map.has_key?(validated, "domainRefs") do
        refs = validated["domainRefs"]

        if length(refs) > Model.max_worker_domain_refs() do
          Model.invalid!("domainRefs exceeds propagation limit")
        end

        Map.put(envelope, "domainRefs", Enum.map(refs, &Model.project_ref/1))
      else
        envelope
      end

    envelope =
      if Map.has_key?(validated, "causalLinks") do
        links = validated["causalLinks"]

        if length(links) > Model.max_propagation_links() do
          Model.invalid!("causalLinks exceeds propagation limit")
        end

        projected =
          Enum.map(links, fn link ->
            %{"type" => link["type"], "target" => Model.project_ref(link["target"])}
          end)

        Map.put(envelope, "causalLinks", projected)
      else
        envelope
      end

    if Model.byte_len(envelope) > Model.max_envelope_bytes() do
      Model.invalid!("envelope exceeds byte budget")
    end

    envelope
  end

  def decode_envelope(value) do
    if not Model.is_object?(value) do
      Model.invalid!("envelope must be an object")
    end

    if Map.keys(value) -- @envelope_keys != [] do
      Model.invalid!("envelope contains unknown fields")
    end

    if Map.get(value, "kind") != Model.propagation_kind() or
         Map.get(value, "version") != Model.propagation_version() do
      Model.invalid!("envelope kind or version mismatch")
    end

    if Model.byte_len(value) > Model.max_envelope_bytes() do
      Model.invalid!("envelope exceeds byte budget")
    end

    snapshot =
      Enum.reduce(~w(runId rootRunId sessionId correlationRef sessionRef processRef checkpointRef), %{}, fn key, acc ->
        if Map.has_key?(value, key), do: Map.put(acc, key, value[key]), else: acc
      end)

    if not Map.has_key?(snapshot, "runId") or not Map.has_key?(snapshot, "rootRunId") do
      Model.invalid!("envelope requires runId and rootRunId")
    end

    snapshot =
      Enum.reduce([{"domainRefs", 8}, {"causalLinks", 8}], snapshot, fn {key, limit}, acc ->
        if Map.has_key?(value, key) do
          raw = value[key]

          if not is_list(raw) or length(raw) > limit do
            Model.invalid!("envelope #{key} exceeds propagation limit")
          end

          Map.put(acc, key, raw)
        else
          acc
        end
      end)

    validated = Model.validate_snapshot!(snapshot, true)

    validated =
      Enum.reduce(~w(correlationRef sessionRef processRef checkpointRef), validated, fn key, acc ->
        if Map.has_key?(acc, key) do
          Map.put(acc, key, Map.put(acc[key], "verified", false))
        else
          acc
        end
      end)

    validated =
      if Map.has_key?(validated, "domainRefs") do
        refs = Enum.map(validated["domainRefs"], fn ref -> Map.put(ref, "verified", false) end)
        Map.put(validated, "domainRefs", refs)
      else
        validated
      end

    if Map.has_key?(validated, "causalLinks") do
      links =
        Enum.map(validated["causalLinks"], fn link ->
          Map.put(link, "target", Map.put(link["target"], "verified", false))
        end)

      Map.put(validated, "causalLinks", links)
    else
      validated
    end
  end

  def encode_worker(snapshot) do
    envelope = encode_envelope(snapshot)
    encoded = Model.canonical_json(envelope)

    if byte_size(encoded) > Model.max_envelope_bytes() do
      Model.invalid!("worker envelope exceeds byte budget")
    end

    encoded
  end

  def decode_worker(payload) do
    if not is_binary(payload) do
      Model.invalid!("worker payload must be a JSON string")
    end

    if byte_size(payload) > Model.max_envelope_bytes() do
      Model.invalid!("worker envelope exceeds byte budget")
    end

    case Json.parse(payload) do
      {:ok, data} -> decode_envelope(data)
      {:error, _} -> Model.invalid!("worker payload is not valid JSON")
    end
  end

  def encode_mcp_meta(snapshot) do
    %{Model.mcp_meta_key() => encode_envelope(snapshot)}
  end

  def decode_mcp_meta(meta) do
    if not Model.is_object?(meta) do
      Model.invalid!("MCP _meta must be an object")
    end

    if not Map.has_key?(meta, Model.mcp_meta_key()) do
      Model.invalid!("MCP _meta missing correlation entry")
    end

    decode_envelope(meta[Model.mcp_meta_key()])
  end

  def adopt_context(incoming, local_run_id, session_id \\ nil, host_scope_ref \\ nil) do
    incoming = Model.validate_snapshot!(incoming, true)

    if Map.get(incoming, "runId") in [nil, ""] do
      Model.invalid!("propagated context has no runId")
    end

    run_id = Model.valid_id!(local_run_id)

    if run_id == incoming["runId"] do
      Model.invalid!("adopted runId must differ from propagated runId")
    end

    result = %{"runId" => run_id, "rootRunId" => run_id}

    result =
      cond do
        session_id != nil and session_id != :null -> Map.put(result, "sessionId", session_id)
        Map.has_key?(incoming, "sessionId") -> Map.put(result, "sessionId", incoming["sessionId"])
        true -> result
      end

    result =
      Enum.reduce(~w(correlationRef sessionRef processRef checkpointRef), result, fn key, acc ->
        if Map.has_key?(incoming, key) do
          ref = incoming[key] |> Model.project_ref() |> Map.put("verified", false)
          Map.put(acc, key, ref)
        else
          acc
        end
      end)

    result =
      if host_scope_ref != nil and host_scope_ref != :null do
        Map.put(result, "scopeRef", Model.validate_ref!(host_scope_ref, ["scope"], false))
      else
        result
      end

    result =
      if Map.has_key?(incoming, "domainRefs") do
        refs =
          incoming["domainRefs"]
          |> Enum.take(Model.max_worker_domain_refs())
          |> Enum.map(fn ref -> ref |> Model.project_ref() |> Map.put("verified", false) end)

        Map.put(result, "domainRefs", refs)
      else
        result
      end

    links =
      Enum.map(Map.get(incoming, "causalLinks", []), fn link ->
        target = link["target"] |> Model.project_ref() |> Map.put("verified", false)
        %{"type" => link["type"], "target" => target}
      end)

    new_link = %{
      "type" => "links-run",
      "target" => %{
        "source" => Model.own_run_source(),
        "type" => "run",
        "id" => incoming["runId"],
        "verified" => false
      }
    }

    links =
      if Enum.any?(links, fn item -> Model.link_key(item) == Model.link_key(new_link) end) do
        links
      else
        links ++ [new_link]
      end

    result =
      if links != [] do
        if length(links) > Model.max_causal_links() do
          Model.invalid!("adopted causalLinks exceed snapshot limit")
        end

        Map.put(result, "causalLinks", links)
      else
        result
      end

    Model.validate_snapshot!(result)
  end

  def adopt_worker_context(payload, local_run_id, session_id \\ nil, host_scope_ref \\ nil) do
    adopt_context(decode_worker(payload), local_run_id, session_id, host_scope_ref)
  end

  def adopt_mcp_context(meta, local_run_id, session_id \\ nil, host_scope_ref \\ nil) do
    adopt_context(decode_mcp_meta(meta), local_run_id, session_id, host_scope_ref)
  end

  defp zero_hex?(value), do: String.replace(value, "0", "") == ""

  defp fetch(map, string_key, atom_key) do
    cond do
      Map.has_key?(map, string_key) -> map[string_key]
      Map.has_key?(map, atom_key) -> map[atom_key]
      true -> nil
    end
  end

  defp fetch_default(map, string_key, atom_key, default) do
    case fetch(map, string_key, atom_key) do
      nil -> default
      :null -> default
      value -> value
    end
  end
end
