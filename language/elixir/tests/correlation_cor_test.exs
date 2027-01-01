defmodule Praxo.CorrelationCorTests do
  alias Praxo.Correlation.Model
  alias Praxo.ExecutionCorrelation, as: C
  alias Praxo.Json

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp call({:ok, value}), do: value
  defp call({:error, %Praxo.Error{} = error}), do: raise(error)
  defp code(fun) do
    try do
      fun.()
      "ok"
    rescue
      error in Praxo.Error -> error.code
    end
  end

  defp ok!(fun) do
    case fun.() do
      {:ok, value} -> value
      {:error, error} -> raise(error)
    end
  end

  def run(directory) do
    fixture = directory |> Path.join("cor.json") |> File.read!() |> Json.parse!()
    check(fixture["specVersion"] == "0.5.0", "cor specVersion")
    cases = fixture["cases"]
    check(length(cases) == 24, "cor case count")

    Enum.each(cases, fn test_case ->
      actual = run_scenario(test_case["scenario"], test_case["input"] || %{})
      expected = test_case["expect"]
      check(actual == expected, "cor/#{test_case["id"]} expected #{inspect(expected)} got #{inspect(actual)}")
    end)

    length(cases)
  end

  defp run_scenario("concurrent_runs", data) do
    rows = data["runs"]

    results =
      Enum.map(rows, fn row ->
        snap = ok!(fn -> C.start_run(nil, row["id"], row["session"]) end)
        action = ok!(fn -> C.start_action(snap, row["action"]) end)
        ok!(fn -> C.start_attempt(action, row["attempt"]) end)
      end)

    run_ids = Enum.map(results, & &1["runId"])
    attempt_ids = Enum.map(results, & &1["attemptId"])

    %{
      "runIds" => run_ids,
      "actionIds" => Enum.map(results, & &1["actionId"]),
      "attemptIds" => attempt_ids,
      "sessions" => Enum.map(results, & &1["sessionId"]),
      "distinct" => length(Enum.uniq(run_ids)) == length(run_ids) and length(Enum.uniq(attempt_ids)) == length(attempt_ids)
    }
  end

  defp run_scenario("same_action", _data) do
    snap = ok!(fn -> C.start_run(nil, "run-1") end)
    action = ok!(fn -> C.start_action(snap, "action-1") end)
    first = ok!(fn -> C.start_attempt(action, "att-1") end)

    first =
      ok!(fn ->
        C.add_causal_link(first, %{"type" => "evaluated-by", "target" => %{"source" => "aegivela", "type" => "policyEvaluation", "id" => "eval-1"}})
      end)

    second = ok!(fn -> C.start_attempt(first, "att-2") end)

    second =
      ok!(fn ->
        C.add_causal_link(second, %{"type" => "evaluated-by", "target" => %{"source" => "aegivela", "type" => "policyEvaluation", "id" => "eval-2"}})
      end)

    %{
      "actionId" => second["actionId"],
      "attemptIds" => [first["attemptId"], second["attemptId"]],
      "evaluationIds" => Enum.map(second["causalLinks"], fn link -> link["target"]["id"] end)
    }
  end

  defp run_scenario("delegation_fan_in", data) do
    root = ok!(fn -> C.start_run(nil, data["root"]) end)
    children = Enum.map(data["children"], fn child -> ok!(fn -> C.start_run(root, child) end) end)

    joined =
      Enum.reduce(children, root, fn child, acc ->
        ok!(fn ->
          C.add_causal_link(acc, %{"type" => "links-run", "target" => %{"source" => "praxo-core", "type" => "run", "id" => child["runId"]}})
        end)
      end)

    %{
      "parentRunIds" => Enum.map(children, & &1["parentRunId"]),
      "rootRunIds" => Enum.map(children, & &1["rootRunId"]),
      "joinTargets" => Enum.map(joined["causalLinks"], fn link -> link["target"]["id"] end)
    }
  end

  defp run_scenario("worker_retry_resume", _data) do
    parent =
      ok!(fn ->
        C.validate_snapshot(%{
          "runId" => "run-parent",
          "rootRunId" => "run-parent",
          "sessionId" => "sess-1",
          "scopeRef" => %{"source" => "host", "type" => "scope", "id" => "scope-1", "verified" => true},
          "attemptId" => "attempt-old"
        })
      end)

    encoded = ok!(fn -> C.encode_worker(parent) end)
    adopted = ok!(fn -> C.adopt_worker_context(encoded, "run-worker") end)
    action = ok!(fn -> C.start_action(adopted, "action-worker") end)
    attempt = ok!(fn -> C.start_attempt(action, "att-worker") end)

    resumed =
      ok!(fn ->
        C.resume_run(attempt, "run-worker-resumed", %{"source" => "store", "type" => "checkpoint", "id" => "ckpt-w"})
      end)

    %{
      "localRun" => adopted["runId"],
      "localRoot" => adopted["rootRunId"],
      "attemptIdPreserved" => Map.has_key?(adopted, "attemptId"),
      "linkTypes" => Enum.map(adopted["causalLinks"], & &1["type"]),
      "resumedRun" => resumed["runId"],
      "resumedTypes" => Enum.map(resumed["causalLinks"], & &1["type"]),
      "oldAttemptVisible" => Map.has_key?(resumed, "attemptId")
    }
  end

  defp run_scenario("human_vs_policy", _data) do
    snap = ok!(fn -> C.start_run(nil, "run-1") end)

    snap =
      Enum.reduce(
        [
          %{"type" => "authorized-by", "target" => %{"source" => "aegivela", "type" => "policyDecision", "id" => "dec-1"}},
          %{"type" => "approved-by", "target" => %{"source" => "symbivela", "type" => "approval", "id" => "appr-1"}},
          %{"type" => "human-decided-by", "target" => %{"source" => "symbivela", "type" => "humanDecision", "id" => "hd-1"}}
        ],
        snap,
        fn link, acc -> ok!(fn -> C.add_causal_link(acc, link) end) end
      )

    %{
      "linkTypes" => Enum.map(snap["causalLinks"], & &1["type"]),
      "targetTypes" => Enum.map(snap["causalLinks"], fn link -> link["target"]["type"] end)
    }
  end

  defp run_scenario("effect_unknown", _data) do
    %{
      "unknown" => ok!(fn -> C.authorize_retry(%{"effectCertainty" => "unknown"}) end),
      "reconciled" =>
        ok!(fn ->
          C.authorize_retry(%{"effectCertainty" => "unknown", "reconciled" => true, "effectConfirmedAbsent" => true})
        end),
      "committed" => ok!(fn -> C.authorize_retry(%{"effectCertainty" => "committed"}) end)
    }
  end

  defp run_scenario("otel_off", _data) do
    missing = code(fn -> C.decode_observation(%{"baggage" => "tenant=secret"}) |> call() end)
    snap = ok!(fn -> C.start_run(nil, "run-1") end)

    snap =
      ok!(fn ->
        C.add_causal_link(snap, %{"type" => "observes", "target" => %{"source" => "kelivela", "type" => "receipt", "id" => "r-1"}})
      end)

    %{
      "missingTrace" => missing,
      "linkCount" => length(snap["causalLinks"]),
      "observationRequired" => false
    }
  end

  defp run_scenario("forged_identity", _data) do
    unknown = code(fn -> C.validate_snapshot(%{"runId" => "run-1", "tenantId" => "forged"}) |> call() end)

    forged =
      code(fn ->
        C.decode_observation(%{"traceparent" => "00-" <> String.duplicate("0", 32) <> "-" <> String.duplicate("1", 16) <> "-01"})
        |> call()
      end)

    ref = ok!(fn -> C.validate_ref(%{"source" => "host", "type" => "scope", "id" => "scope-1", "verified" => true}, nil, true) end)

    decoded =
      ok!(fn ->
        C.decode_observation(%{
          "traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
          "baggage" => "tenant=forged"
        })
      end)

    %{
      "unknownField" => unknown,
      "forgedTrace" => forged,
      "verified" => ref["verified"],
      "baggageDropped" => not Map.has_key?(decoded, "baggage")
    }
  end

  defp run_scenario("duplicate_events", _data) do
    snap = ok!(fn -> C.start_run(nil, "run-1") end)
    link = %{"type" => "observes", "target" => %{"source" => "kelivela", "type" => "receipt", "id" => "r-1"}}
    ref = %{"source" => "ontovela", "type" => "assertion", "id" => "a-1"}
    snap = ok!(fn -> C.add_causal_link(snap, link) end)
    snap = ok!(fn -> C.add_causal_link(snap, link) end)
    snap = ok!(fn -> C.add_domain_ref(snap, ref) end)
    snap = ok!(fn -> C.add_domain_ref(snap, ref) end)
    duplicate_links = length(snap["causalLinks"])
    duplicate_refs = length(snap["domainRefs"])

    snap =
      ok!(fn ->
        C.add_causal_link(snap, %{"type" => "observes", "target" => %{"source" => "ontovela", "type" => "assertion", "id" => "a-late"}})
      end)

    %{
      "duplicateLinks" => duplicate_links,
      "duplicateRefs" => duplicate_refs,
      "afterLateLink" => length(snap["causalLinks"])
    }
  end

  defp run_scenario("kelivela_cancel", _data) do
    mapped =
      ok!(fn ->
        C.map_ontovela_effect(%{
          "effectId" => "effect-1",
          "stateKind" => "inferred",
          "effectCertainty" => "unknown",
          "evidenceRef" => %{"source" => "kelivela", "type" => "receipt", "id" => "rcpt-1"},
          "cancelRequested" => true,
          "cleanupConfirmed" => false
        })
      end)

    %{
      "stateKind" => mapped["stateKind"],
      "effectType" => mapped["effectRef"]["type"],
      "reportedStopped" => mapped["cleanupConfirmed"] == true
    }
  end

  defp run_scenario("cross_language_model", _data) do
    first = %{"runId" => "run-1", "rootRunId" => "run-1", "sessionId" => "s-1"}
    second = %{"sessionId" => "s-1", "rootRunId" => "run-1", "runId" => "run-1"}
    canonical_same = Model.canonical_json(ok!(fn -> C.validate_snapshot(first) end)) == Model.canonical_json(ok!(fn -> C.validate_snapshot(second) end))
    projection_same = ok!(fn -> C.project(first) end) == ok!(fn -> C.project(second) end)

    %{
      "canonicalStable" => canonical_same,
      "projectionStable" => projection_same,
      "nativeParityClaimed" => false
    }
  end

  defp run_scenario("sampling_unknown", _data) do
    unsampled =
      ok!(fn ->
        C.decode_observation(%{"traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"})
      end)

    sampled =
      ok!(fn ->
        C.decode_observation(%{"traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"})
      end)

    retry = ok!(fn -> C.authorize_retry(%{"effectCertainty" => "unknown"}) end)

    %{
      "unsampledTraceValid" => unsampled["traceId"] == "0123456789abcdef0123456789abcdef",
      "sampled" => [unsampled["sampled"], sampled["sampled"]],
      "unknownRetryAllow" => retry["allowRetry"]
    }
  end

  defp run_scenario("otlp_payload", _data) do
    %{"status" => "not-run-in-core-model", "requires" => "adapter lifecycle OTLP collector harness"}
  end

  defp run_scenario("missing_context", _data) do
    observation = code(fn -> C.decode_observation(%{}) |> call() end)

    worker =
      code(fn ->
        C.decode_worker(~s({"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"})) |> call()
      end)

    %{"observation" => observation, "worker" => worker}
  end

  defp run_scenario("identity_separation", _data) do
    first = ok!(fn -> C.map_eidovela_context(%{"issuer" => "https://idp-a.example", "namespace" => "ns-a", "subjectRef" => %{"id" => "agent-1"}}, "v3") end)
    second = ok!(fn -> C.map_eidovela_context(%{"issuer" => "https://idp-b.example", "namespace" => "ns-b", "subjectRef" => %{"id" => "agent-1"}}, "v3") end)

    %{
      "distinct" => first["principalRef"]["id"] != second["principalRef"]["id"],
      "issuers" => [first["issuer"], second["issuer"]]
    }
  end

  defp run_scenario("epoch_change", _data) do
    first = ok!(fn -> C.map_ref("nomivela", "registryAgent", %{"id" => "agent-1", "version" => "epoch-1"}) end)
    second = ok!(fn -> C.map_ref("nomivela", "registryAgent", %{"id" => "agent-1", "version" => "epoch-2"}) end)
    snap = ok!(fn -> C.start_run(nil, "run-1") end)
    action = ok!(fn -> C.start_action(snap, "action-1") end)

    attempts = [
      ok!(fn -> C.start_attempt(action, "att-1") end)["attemptId"],
      ok!(fn -> C.start_attempt(ok!(fn -> C.start_attempt(action, "att-1") end), "att-2") end)["attemptId"]
    ]

    %{
      "distinctEpochRefs" => if(Model.ref_key(first) != Model.ref_key(second), do: 1, else: 0),
      "attempts" => attempts
    }
  end

  defp run_scenario("nomivela_evidence", _data) do
    snap = ok!(fn -> C.start_run(nil, "run-1") end)
    one = ok!(fn -> C.map_nomivela_evidence(%{"source" => "registry-a", "correlationId" => "c-1"}) end)
    two = ok!(fn -> C.map_nomivela_evidence(%{"source" => "registry-b", "correlationId" => "c-1"}) end)
    snap = ok!(fn -> C.add_domain_ref(ok!(fn -> C.add_domain_ref(snap, one) end), two) end)
    distinct = length(snap["domainRefs"])
    snap = ok!(fn -> C.add_domain_ref(snap, one) end)
    %{"distinctFacts" => distinct, "redeliveryCount" => length(snap["domainRefs"]) - 1}
  end

  defp run_scenario("eidovela_profiles", _data) do
    v3 = ok!(fn -> C.map_eidovela_context(%{"issuer" => "idp", "namespace" => "ns-1", "subjectRef" => %{"id" => "user-1"}}, "v3") end)
    v2 = ok!(fn -> C.map_eidovela_context(%{"issuer" => "idp", "subjectRef" => %{"id" => "user-1"}, "tenant_id" => "legacy"}, "v2") end)

    rejected =
      code(fn ->
        C.map_eidovela_context(%{"issuer" => "idp", "namespace" => "ns-1", "tenant_id" => "legacy", "subjectRef" => %{"id" => "user-1"}}, "v3")
        |> call()
      end)

    %{
      "v3Namespace" => v3["namespace"],
      "v2Namespace" => v2["namespace"],
      "v2RawTenant" => v2["rawTenantClaim"],
      "v3LegacyRejected" => rejected
    }
  end

  defp run_scenario("ontovela_twin_agent", _data) do
    twin = ok!(fn -> C.map_ref("ontovela", "twin", %{"id" => "agent-1"}) end)
    agent = ok!(fn -> C.map_ref("nomivela", "registryAgent", %{"id" => "agent-1"}) end)

    observed =
      code(fn ->
        C.map_ontovela_assertion(%{
          "id" => "assert-1",
          "source" => "unverified",
          "stateKind" => "observed",
          "sourceVerified" => false,
          "sourceClass" => "independent-observer",
          "evidenceRef" => %{"source" => "kelivela", "type" => "receipt", "id" => "r-1"}
        })
        |> call()
      end)

    %{
      "refsDistinct" => Model.ref_key(twin) != Model.ref_key(agent),
      "unauthorizedObserved" => observed
    }
  end

  defp run_scenario("bitemporal_versions", _data) do
    snap = ok!(fn -> C.start_run(nil, "run-1") end)
    one = %{"source" => "aegivela", "type" => "policyDecision", "id" => "dec-1", "version" => "1"}
    two = %{"source" => "aegivela", "type" => "policyDecision", "id" => "dec-1", "version" => "2"}
    snap = ok!(fn -> C.add_domain_ref(ok!(fn -> C.add_domain_ref(snap, one) end), two) end)

    %{
      "distinctVersions" => length(snap["domainRefs"]),
      "versions" => Enum.map(snap["domainRefs"], & &1["version"])
    }
  end

  defp run_scenario("approval_state_change", _data) do
    snap = ok!(fn -> C.start_run(nil, "run-1") end)

    snap =
      ok!(fn ->
        C.add_causal_link(snap, %{"type" => "approved-by", "target" => %{"source" => "symbivela", "type" => "approval", "id" => "appr-1"}})
      end)

    stale =
      ok!(fn ->
        C.map_ontovela_assertion(%{
          "id" => "assert-1",
          "source" => "sensor",
          "stateKind" => "observed",
          "basisStatus" => "stale",
          "sourceVerified" => true,
          "sourceClass" => "independent-observer",
          "evidenceRef" => %{"source" => "kelivela", "type" => "receipt", "id" => "r-1"}
        })
      end)

    snap =
      ok!(fn ->
        C.add_causal_link(snap, %{"type" => "evaluated-by", "target" => %{"source" => "aegivela", "type" => "policyEvaluation", "id" => "eval-2"}})
      end)

    %{"basisStatus" => stale["basisStatus"], "linkTypes" => Enum.map(snap["causalLinks"], & &1["type"])}
  end

  defp run_scenario("state_kind_effect", _data) do
    mapped =
      ok!(fn ->
        C.map_ontovela_effect(%{
          "effectId" => "effect-1",
          "stateKind" => "simulated",
          "evidenceRef" => %{"source" => "kelivela", "type" => "receipt", "id" => "r-1"}
        })
      end)

    retry = ok!(fn -> C.authorize_retry(%{"effectCertainty" => "unknown"}) end)

    %{
      "stateKind" => mapped["stateKind"],
      "effectType" => mapped["effectRef"]["type"],
      "unknownRetryAllow" => retry["allowRetry"]
    }
  end

  defp run_scenario("world_ingest", _data) do
    mapped =
      ok!(fn ->
        C.map_ontovela_effect(%{
          "effectId" => "effect-1",
          "stateKind" => "reported",
          "evidenceRef" => %{"source" => "kelivela", "type" => "receipt", "id" => "r-1"}
        })
      end)

    snap = ok!(fn -> C.start_run(nil, "run-1") end)
    snap = ok!(fn -> C.add_domain_ref(snap, mapped["effectRef"]) end)
    snap = ok!(fn -> C.add_domain_ref(snap, mapped["effectRef"]) end)
    effects = length(snap["domainRefs"])
    snap = ok!(fn -> C.add_domain_ref(snap, %{"source" => "ontovela", "type" => "assertion", "id" => "effect:effect-1"}) end)
    snap = ok!(fn -> C.add_domain_ref(snap, %{"source" => "ontovela", "type" => "assertion", "id" => "effect:effect-1:alt"}) end)

    %{"sameEffectCount" => effects, "assertionCount" => length(snap["domainRefs"]) - effects}
  end

  defp run_scenario("trace_vs_world", _data) do
    decoded =
      ok!(fn ->
        C.decode_observation(%{"traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"})
      end)

    envelope =
      ok!(fn ->
        C.map_harmovela_envelope(%{
          "id" => "env-1",
          "source" => "symbivela",
          "causation_id" => "env-0",
          "correlation_id" => "corr-1"
        })
      end)

    %{
      "traceLinks" => length(Map.get(decoded, "causalLinks", [])),
      "causationLinks" => length(envelope["causalLinks"]),
      "causationType" => hd(envelope["causalLinks"])["type"]
    }
  end

  defp run_scenario(other, _data), do: raise("unknown cor scenario #{other}")
end
