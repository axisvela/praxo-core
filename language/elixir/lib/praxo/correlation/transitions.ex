defmodule Praxo.Correlation.Transitions do
  @moduledoc "Execution correlation snapshot transitions and context resolution."

  alias Praxo.Correlation.Model

  def start_run(parent, run_id, session_id \\ nil, host \\ %{}) do
    run_id = Model.valid_id!(run_id)
    host = normalize_optional_map(host)

    allowed = ~w(scopeRef correlationRef sessionRef processRef)
    if Map.keys(host) -- allowed != [], do: Model.invalid!("host context contains non-host keys")

    host_refs =
      Map.new(host, fn {key, value} ->
        allowed_types = Model.ref_fields()[key]
        {key, Model.validate_ref!(value, allowed_types, false)}
      end)

    result =
      if absent?(parent) do
        base = %{"runId" => run_id, "rootRunId" => run_id}
        if session_id != nil and session_id != :null, do: Map.put(base, "sessionId", session_id), else: base
      else
        p = Model.validate_snapshot!(parent)

        if not Map.has_key?(p, "runId") do
          Model.invalid!("parent run has no runId")
        end

        if p["runId"] == run_id do
          Model.invalid!("spawn runId must differ from parent runId")
        end

        root = if Map.get(p, "rootRunId") in [nil, ""], do: p["runId"], else: p["rootRunId"]

        base = %{
          "runId" => run_id,
          "rootRunId" => root,
          "parentRunId" => p["runId"]
        }

        base =
          Enum.reduce(~w(scopeRef correlationRef processRef sessionRef), base, fn key, acc ->
            if Map.has_key?(p, key), do: Map.put(acc, key, Model.deep_copy(p[key])), else: acc
          end)

        base =
          cond do
            session_id != nil and session_id != :null -> Map.put(base, "sessionId", session_id)
            Map.has_key?(p, "sessionId") -> Map.put(base, "sessionId", p["sessionId"])
            true -> base
          end

        base
      end

    result =
      Enum.reduce(host_refs, result, fn {key, ref}, acc -> Map.put(acc, key, ref) end)

    Model.validate_snapshot!(result)
  end

  def start_action(snapshot, action_id) do
    result = Model.validate_snapshot!(snapshot)
    result = Map.put(result, "actionId", Model.valid_id!(action_id))
    result = Map.delete(result, "attemptId")
    Model.validate_snapshot!(result)
  end

  def start_attempt(snapshot, attempt_id) do
    result = Model.validate_snapshot!(snapshot)

    if Map.get(result, "actionId") in [nil, ""] do
      Model.invalid!("attempt requires actionId")
    end

    attempt_id = Model.valid_id!(attempt_id)

    if Map.get(result, "attemptId") == attempt_id do
      Model.invalid!("attemptId must be fresh per dispatch")
    end

    result = Map.put(result, "attemptId", attempt_id)
    Model.validate_snapshot!(result)
  end

  def authorize_retry(input) do
    if not Model.is_object?(input), do: Model.invalid!("retry input must be an object")

    certainty = Map.get(input, "effectCertainty")

    if certainty not in ~w(not-started proven-no-effect committed unknown) do
      Model.invalid!("unknown effectCertainty")
    end

    Enum.each(~w(idempotent hasIdempotencyKey reconciled effectConfirmedAbsent), fn key ->
      if Map.has_key?(input, key) and not is_boolean(input[key]) do
        Model.invalid!("#{key} must be boolean")
      end
    end)

    idempotent = Map.get(input, "idempotent", false)
    has_key = Map.get(input, "hasIdempotencyKey", false)
    reconciled = Map.get(input, "reconciled", false)
    absent = Map.get(input, "effectConfirmedAbsent", false)

    cond do
      certainty == "committed" ->
        %{"allowRetry" => false, "reason" => "committed-effect"}

      certainty in ["not-started", "proven-no-effect"] ->
        %{"allowRetry" => true, "reason" => "no-effect-evidence"}

      reconciled and absent ->
        %{"allowRetry" => true, "reason" => "reconciled-absent"}

      idempotent and has_key ->
        %{"allowRetry" => true, "reason" => "idempotency-key"}

      true ->
        %{"allowRetry" => false, "reason" => "unknown-effect-no-idempotency"}
    end
  end

  def resume_run(previous, new_run_id, checkpoint_ref \\ nil, relation \\ "resume-of", host_scope_ref \\ nil) do
    p = Model.validate_snapshot!(previous)

    if Map.get(p, "runId") in [nil, ""] do
      Model.invalid!("previous run has no runId")
    end

    new_run_id = Model.valid_id!(new_run_id)

    if new_run_id == p["runId"] do
      Model.invalid!("resume must mint a new runId")
    end

    relation = if absent?(relation), do: "resume-of", else: relation

    if relation not in ~w(resume-of retry-of) do
      Model.invalid!("resume relation must be resume-of or retry-of")
    end

    run_target = %{
      "source" => "praxo-core",
      "type" => "run",
      "id" => p["runId"],
      "verified" => true
    }

    base = %{
      "runId" => new_run_id,
      "rootRunId" => new_run_id,
      "causalLinks" => [%{"type" => relation, "target" => run_target}]
    }

    {result, links} =
      if not absent?(checkpoint_ref) do
        cref = Model.validate_ref!(checkpoint_ref, ["checkpoint"], false)
        r = Map.put(base, "checkpointRef", cref)
        {r, r["causalLinks"] ++ [%{"type" => relation, "target" => cref}]}
      else
        {base, base["causalLinks"]}
      end

    result = Map.put(result, "causalLinks", links)

    result =
      Enum.reduce(~w(sessionId correlationRef processRef), result, fn key, acc ->
        if Map.has_key?(p, key), do: Map.put(acc, key, Model.deep_copy(p[key])), else: acc
      end)

    result =
      if not absent?(host_scope_ref) do
        Map.put(result, "scopeRef", Model.validate_ref!(host_scope_ref, ["scope"], false))
      else
        result
      end

    Model.validate_snapshot!(result)
  end

  def add_causal_link(snapshot, link, untrusted \\ false) do
    result = Model.validate_snapshot!(snapshot)
    item = Model.validate_link!(link, untrusted)
    links = Map.get(result, "causalLinks", [])
    key = Model.link_key(item)

    if Enum.any?(links, fn existing -> Model.link_key(existing) == key end) do
      Model.validate_snapshot!(result)
    else
      if length(links) >= Model.max_causal_links() do
        Model.invalid!("causalLinks limit reached")
      end

      result = Map.put(result, "causalLinks", links ++ [item])
      Model.validate_snapshot!(result)
    end
  end

  def add_domain_ref(snapshot, ref, untrusted \\ false) do
    result = Model.validate_snapshot!(snapshot)
    item = Model.validate_ref!(ref, nil, untrusted)
    refs = Map.get(result, "domainRefs", [])
    key = Model.ref_key(item)

    case Enum.find_index(refs, fn existing -> Model.ref_key(existing) == key end) do
      nil ->
        if length(refs) >= Model.max_domain_refs() do
          Model.invalid!("domainRefs limit reached")
        end

        result = Map.put(result, "domainRefs", refs ++ [item])
        Model.validate_snapshot!(result)

      index ->
        existing = Enum.at(refs, index)
        updated = Map.put(existing, "verified", existing["verified"] and item["verified"])
        refs = List.replace_at(refs, index, updated)
        result = Map.put(result, "domainRefs", refs)
        Model.validate_snapshot!(result)
    end
  end

  def resolve_context(explicit, ambient, untrusted_explicit \\ false) do
    if absent?(explicit) and absent?(ambient) do
      Model.invalid!("no context provided")
    end

    a = if absent?(ambient), do: nil, else: Model.validate_snapshot!(ambient)
    e = if absent?(explicit), do: nil, else: Model.validate_snapshot!(explicit, untrusted_explicit)

    cond do
      e == nil ->
        Model.deep_copy(a)

      a == nil ->
        Model.deep_copy(e)

      true ->
        merge_contexts(a, e)
    end
  end

  defp merge_contexts(a, e) do
    for key <- ~w(runId rootRunId sessionId parentRunId),
        Map.has_key?(a, key) and Map.has_key?(e, key) and a[key] != e[key] do
      Model.conflict!("explicit and ambient disagree on #{key}")
    end

    ref_fields = ~w(scopeRef correlationRef sessionRef processRef checkpointRef)

    for key <- ref_fields,
        Map.has_key?(a, key) and Map.has_key?(e, key) and
          Model.ref_key(a[key]) != Model.ref_key(e[key]) do
      Model.conflict!("explicit and ambient disagree on #{key}")
    end

    merged = Model.deep_copy(a)

    merged =
      Enum.reduce(~w(runId rootRunId sessionId parentRunId), merged, fn key, acc ->
        if not Map.has_key?(acc, key) and Map.has_key?(e, key) do
          Map.put(acc, key, e[key])
        else
          acc
        end
      end)

    merged =
      Enum.reduce(~w(actionId attemptId), merged, fn key, acc ->
        cond do
          Map.has_key?(e, key) -> Map.put(acc, key, e[key])
          Map.has_key?(a, key) -> Map.put(acc, key, a[key])
          true -> acc
        end
      end)

    merged =
      Enum.reduce(ref_fields, merged, fn key, acc ->
        cond do
          Map.has_key?(a, key) and Map.has_key?(e, key) ->
            pair = Model.deep_copy(e[key])
            Map.put(acc, key, Map.put(pair, "verified", a[key]["verified"] and e[key]["verified"]))

          Map.has_key?(e, key) ->
            Map.put(acc, key, Model.deep_copy(e[key]))

          true ->
            acc
        end
      end)

    domain_keys = ordered_domain_merge(Map.get(a, "domainRefs", []), Map.get(e, "domainRefs", []))

    merged =
      if domain_keys != %{} do
        keys = Map.get(domain_keys, :order)
        refs = Enum.map(keys, fn key -> Map.get(domain_keys, :items)[key] end)
        Map.put(merged, "domainRefs", refs)
      else
        merged
      end

    links = ordered_link_merge(Map.get(a, "causalLinks", []) ++ Map.get(e, "causalLinks", []))

    merged =
      if links != [] do
        Map.put(merged, "causalLinks", links)
      else
        merged
      end

    Model.validate_snapshot!(merged)
  end

  defp ordered_domain_merge(a_refs, e_refs) do
    initial = Enum.reduce(a_refs, {[], %{}}, fn ref, {order, items} ->
      key = Model.ref_key(ref)
      if Map.has_key?(items, key), do: {order, items}, else: {order ++ [key], Map.put(items, key, Model.deep_copy(ref))}
    end)

    {order, items} =
      Enum.reduce(e_refs, initial, fn ref, {order, items} ->
        key = Model.ref_key(ref)

        if Map.has_key?(items, key) do
          existing = items[key]
          updated = Map.put(existing, "verified", existing["verified"] or ref["verified"])
          {order, Map.put(items, key, updated)}
        else
          {order ++ [key], Map.put(items, key, Model.deep_copy(ref))}
        end
      end)

    if order == [], do: %{}, else: %{order: order, items: items}
  end

  defp ordered_link_merge(links) do
    {order, items} =
      Enum.reduce(links, {[], %{}}, fn link, {order, items} ->
        key = Model.link_key(link)

        if Map.has_key?(items, key) do
          {order, Map.put(items, key, Model.deep_copy(link))}
        else
          {order ++ [key], Map.put(items, key, Model.deep_copy(link))}
        end
      end)

    Enum.map(order, fn key -> items[key] end)
  end

  def project(snapshot, include_scope_ref \\ false, include_domain_refs \\ false) do
    snap = Model.validate_snapshot!(snapshot)
    result = %{"specVersion" => Model.spec_version()}

    result =
      Enum.reduce(~w(runId rootRunId parentRunId actionId attemptId sessionId), result, fn key, acc ->
        if Map.has_key?(snap, key), do: Map.put(acc, key, snap[key]), else: acc
      end)

    result =
      Enum.reduce(~w(correlationRef sessionRef processRef checkpointRef), result, fn key, acc ->
        if Map.has_key?(snap, key), do: Map.put(acc, key, Model.project_ref(snap[key])), else: acc
      end)

    result =
      if include_scope_ref and Map.has_key?(snap, "scopeRef") do
        Map.put(result, "scopeRef", Model.project_ref(snap["scopeRef"]))
      else
        result
      end

    result =
      if include_domain_refs and Map.has_key?(snap, "domainRefs") do
        Map.put(result, "domainRefs", Enum.map(snap["domainRefs"], &Model.project_ref/1))
      else
        result
      end

    result =
      if Map.has_key?(snap, "causalLinks") do
        links =
          Enum.map(snap["causalLinks"], fn link ->
            %{"type" => link["type"], "target" => Model.project_ref(link["target"])}
          end)

        Map.put(result, "causalLinks", links)
      else
        result
      end

    result
  end

  defp absent?(value), do: value == nil or value == :null

  defp normalize_optional_map(value) when is_list(value) do
    Map.new(value, fn {key, item} -> {to_string(key), item} end)
  end

  defp normalize_optional_map(value) when is_map(value), do: value
  defp normalize_optional_map(_), do: %{}
end
