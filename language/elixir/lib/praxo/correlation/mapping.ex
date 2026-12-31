defmodule Praxo.Correlation.Mapping do
  @moduledoc "Product reference mappings for execution correlation 0.5.0."

  alias Praxo.Correlation.Model

  @product_types %{
    "nomivela" => %{
      "registryAgent" => "registryAgent",
      "namespace" => "namespace",
      "instance" => "instance",
      "evidence" => "external"
    },
    "eidovela" => %{"verifiedContext" => "principal"},
    "symbivela" => %{"approval" => "approval", "humanDecision" => "humanDecision"},
    "rheovela" => %{"process" => "process", "event" => "event"},
    "aegivela" => %{
      "policyEvaluation" => "policyEvaluation",
      "policyDecision" => "policyDecision",
      "approval" => "approval",
      "grant" => "grant",
      "evidence" => "external"
    },
    "harmovela" => %{"envelope" => "correlation", "event" => "event"},
    "kelivela" => %{"sandbox" => "sandbox", "operation" => "operation"},
    "ontovela" => %{
      "twin" => "twin",
      "assertion" => "assertion",
      "snapshot" => "snapshot",
      "effect" => "effect",
      "receipt" => "receipt"
    }
  }

  @state_kinds ~w(observed reported derived inferred predicted simulated)
  @basis_statuses ~w(ready stale unknown conflicted)
  @real_basis_kinds ~w(observed reported derived)

  def product_types, do: @product_types

  def map_ref(product, kind, record, trusted \\ false) do
    mapping = Map.get(@product_types, product)
    if mapping == nil, do: Model.invalid!("unknown product: #{product}")

    core_type = Map.get(mapping, kind)
    if core_type == nil, do: Model.invalid!("unknown #{product} mapping kind: #{kind}")

    record = record!(record, "product record")
    ref = %{"source" => product, "type" => core_type, "id" => text!(record, "id")}

    ref =
      if Map.has_key?(record, "version") do
        Map.put(ref, "version", text!(record, "version"))
      else
        ref
      end

    if Map.has_key?(record, "verified") and not is_boolean(record["verified"]) do
      Model.invalid!("verified must be boolean")
    end

    verified = if trusted, do: Map.get(record, "verified", false), else: false
    ref = Map.put(ref, "verified", verified)
    Model.validate_ref!(ref, [core_type], not trusted)
  end

  def map_nomivela_evidence(record) do
    record = record!(record, "NOMIVELA evidence")
    source = text!(record, "source", "evidence source")
    correlation_id = text!(record, "correlationId", "evidence correlationId")

    evidence_id =
      cond do
        Map.has_key?(record, "id") and not absent?(record["id"]) and record["id"] != "" ->
          record["id"]

        true ->
          "#{source}:#{correlation_id}"
      end

    mapped = %{"id" => evidence_id}

    mapped =
      if Map.has_key?(record, "version") do
        Map.put(mapped, "version", record["version"])
      else
        mapped
      end

    map_ref("nomivela", "evidence", mapped, false)
  end

  def map_eidovela_context(record, profile) do
    record = record!(record, "EIDOVELA verified context")

    if profile not in ["v2", "v3"] do
      Model.invalid!("EIDOVELA profile must be v2 or v3")
    end

    issuer = text!(record, "issuer", "EIDOVELA issuer")
    subject = Map.get(record, "subjectRef")

    subject_id =
      cond do
        Model.is_object?(subject) -> text!(subject, "id", "EIDOVELA subjectRef.id")
        is_binary(subject) -> text!(record, "subjectRef", "EIDOVELA subjectRef")
        true -> Model.invalid!("EIDOVELA verified context requires subjectRef")
      end

    namespace =
      if profile == "v3" do
        if Map.has_key?(record, "tenant_id") do
          Model.invalid!("EIDOVELA v3 uses namespace, not legacy tenant_id")
        end

        text!(record, "namespace", "EIDOVELA v3 namespace")
      else
        :null
      end

    namespace_text = if namespace == :null, do: "-", else: namespace
    composite_id = "#{issuer}:#{namespace_text}:#{subject_id}"

    principal_ref =
      map_ref(
        "eidovela",
        "verifiedContext",
        %{
          "id" => composite_id,
          "version" => profile,
          "verified" => Map.get(record, "verified", false)
        },
        false
      )

    result = %{
      "profile" => profile,
      "issuer" => issuer,
      "principalRef" => principal_ref,
      "namespace" => namespace
    }

    if profile == "v2" and Map.has_key?(record, "tenant_id") do
      raw = record["tenant_id"]

      if not is_binary(raw) or String.trim(raw) == "" do
        Model.invalid!("EIDOVELA raw tenant_id invalid")
      end

      Map.put(result, "rawTenantClaim", raw)
    else
      result
    end
  end

  def map_symbivela_record(record) do
    record = record!(record, "SYMBIVELA record")

    case Map.get(record, "kind") do
      "approval" ->
        identifier = Map.get(record, "approval_id") || Map.get(record, "id")
        build_simple_ref("symbivela", "approval", record, identifier)

      "humanDecision" ->
        identifier = Map.get(record, "decision_id") || Map.get(record, "id")
        build_simple_ref("symbivela", "humanDecision", record, identifier)

      _ ->
        Model.invalid!("unknown SYMBIVELA mapping kind")
    end
  end

  def map_rheovela_record(record) do
    record = record!(record, "RHEOVELA record")

    ref =
      case Map.get(record, "kind") do
        "process" ->
          identifier = Map.get(record, "stream_id") || Map.get(record, "id")
          map_ref("rheovela", "process", %{"id" => identifier}, false)

        "event" ->
          map_ref("rheovela", "event", %{"id" => text!(record, "id")}, false)

        _ ->
          Model.invalid!("unknown RHEOVELA mapping kind")
      end

    %{"ref" => ref, "orderingAuthority" => "rheovela"}
  end

  def map_aegivela_record(record) do
    record = record!(record, "AEGIVELA record")
    kind = text!(record, "kind")

    if kind not in ~w(policyEvaluation policyDecision approval grant evidence) do
      Model.invalid!("unknown AEGIVELA mapping kind")
    end

    mapped = %{"id" => Map.get(record, "id")}

    mapped =
      if Map.has_key?(record, "version") do
        Map.put(mapped, "version", record["version"])
      else
        mapped
      end

    %{"ref" => map_ref("aegivela", kind, mapped, false)}
  end

  def map_harmovela_envelope(record) do
    record = record!(record, "Harmovela envelope")
    envelope_id = text!(record, "id")
    text!(record, "source")
    event_ref = map_ref("harmovela", "event", %{"id" => envelope_id}, false)
    result = %{"eventRef" => event_ref, "causalLinks" => []}

    result =
      if Map.has_key?(record, "correlation_id") do
        ref = %{
          "source" => "harmovela",
          "type" => "correlation",
          "id" => text!(record, "correlation_id"),
          "verified" => false
        }

        Map.put(result, "correlationRef", ref)
      else
        result
      end

    if Map.has_key?(record, "causation_id") do
      link = %{
        "type" => "triggered-by",
        "target" => %{
          "source" => "harmovela",
          "type" => "event",
          "id" => text!(record, "causation_id"),
          "verified" => false
        }
      }

      Map.put(result, "causalLinks", result["causalLinks"] ++ [link])
    else
      result
    end
  end

  def map_ontovela_assertion(record) do
    record = record!(record, "ONTOVELA StateAssertion")
    assertion_id = text!(record, "id")
    text!(record, "source")
    state_kind = text!(record, "stateKind")

    if state_kind not in @state_kinds do
      Model.invalid!("ONTOVELA stateKind not in frozen enum")
    end

    basis_status =
      if Map.has_key?(record, "basisStatus"), do: record["basisStatus"], else: "ready"

    if basis_status not in @basis_statuses do
      Model.invalid!("ONTOVELA basisStatus not in frozen enum")
    end

    if basis_status == "ready" and state_kind not in @real_basis_kinds do
      Model.invalid!("ONTOVELA ready basis requires observed, reported or derived state")
    end

    if state_kind == "observed", do: validate_observed!(record, "ONTOVELA assertion")

    ref = map_ref("ontovela", "assertion", %{"id" => assertion_id}, false)

    result = %{
      "assertionRef" => ref,
      "stateKind" => state_kind,
      "basisStatus" => basis_status
    }

    if Map.has_key?(record, "evidenceRef") do
      Map.put(result, "evidenceRef", Model.validate_ref!(record["evidenceRef"], nil, true))
    else
      result
    end
  end

  def map_ontovela_effect(record) do
    record = record!(record, "ONTOVELA effect")
    effect_id = text!(record, "effectId")
    state_kind = text!(record, "stateKind")

    if state_kind not in @state_kinds do
      Model.invalid!("ONTOVELA effect stateKind is required and must be in frozen enum")
    end

    if state_kind == "observed", do: validate_observed!(record, "ONTOVELA effect")

    evidence = Map.get(record, "evidenceRef")

    if not Model.is_object?(evidence) do
      Model.invalid!("ONTOVELA effect requires evidenceRef")
    end

    evidence_ref = Model.validate_ref!(evidence, nil, true)
    effect_ref = map_ref("ontovela", "effect", %{"id" => effect_id}, false)

    assertion_id =
      case Map.get(record, "assertionId") do
        nil -> "effect:#{effect_id}"
        :null -> "effect:#{effect_id}"
        "" -> "effect:#{effect_id}"
        false -> "effect:#{effect_id}"
        value when is_binary(value) -> value
        _ -> Model.invalid!("ONTOVELA assertionId must be a string")
      end

    assertion_ref = map_ref("ontovela", "assertion", %{"id" => assertion_id}, false)

    %{
      "effectRef" => effect_ref,
      "assertionRef" => assertion_ref,
      "stateKind" => state_kind,
      "evidenceRef" => evidence_ref
    }
  end

  def map_kelivela_record(record) do
    record = record!(record, "Kelivela record")

    ref =
      case Map.get(record, "kind") do
        "sandbox" -> map_ref("kelivela", "sandbox", %{"id" => text!(record, "id")}, false)
        "operation" -> map_ref("kelivela", "operation", %{"id" => text!(record, "id")}, false)
        _ -> Model.invalid!("unknown Kelivela mapping kind")
      end

    %{"ref" => ref}
  end

  defp validate_observed!(record, label) do
    if Map.get(record, "sourceVerified") != true do
      Model.invalid!("#{label}: observed state requires sourceVerified")
    end

    if Map.get(record, "sourceClass") != "independent-observer" do
      Model.invalid!("#{label}: observed state requires independent-observer")
    end

    evidence = Map.get(record, "evidenceRef")

    if not Model.is_object?(evidence) or map_size(evidence) == 0 do
      Model.invalid!("#{label}: observed state requires evidenceRef")
    end

    Model.validate_ref!(evidence)
  end

  defp build_simple_ref(product, kind, record, identifier) do
    mapped = %{"id" => identifier}

    mapped =
      if Map.has_key?(record, "version") do
        Map.put(mapped, "version", record["version"])
      else
        mapped
      end

    map_ref(product, kind, mapped, false)
  end

  defp record!(value, label) do
    if not Model.is_object?(value), do: Model.invalid!("#{label} must be an object")
    value
  end

  defp text!(record, key, label \\ nil) do
    value = Map.get(record, key)
    label = label || key

    if not is_binary(value) or value == "" or not Model.trimmed?(value) or
         Model.has_control?(value) do
      Model.invalid!("#{label} must be a non-empty trimmed string")
    end

    value
  end

  defp absent?(value), do: value == nil or value == :null
end
