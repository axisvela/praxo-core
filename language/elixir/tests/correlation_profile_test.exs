defmodule Praxo.CorrelationProfileTests do
  alias Praxo.ExecutionCorrelation, as: C
  alias Praxo.Json

  def run do
    case spec_root() do
      nil ->
        IO.puts("elixir correlation profile tests skipped: fixtures unavailable")
        :ok
      root ->
        directory = Path.join(root, "contract-0.5.0")
        total = run_vectors(directory)
        Code.require_file("correlation_cor_test.exs", __DIR__)
        scenarios = Praxo.CorrelationCorTests.run(directory)
        IO.puts("elixir correlation profile tests passed (#{total} vectors, #{scenarios} cor scenarios)")
    end
  end

  defp spec_root do
    candidates = [System.get_env("PRAXO_SPEC_ROOT"),
                  Path.expand("../../../spec", __DIR__),
                  Path.expand("../../spec", __DIR__),
                  Path.expand("../spec", __DIR__)]
    Enum.find(candidates, fn candidate ->
      candidate not in [nil, ""] and
        File.exists?(Path.join([candidate, "contract-0.5.0", "correlation.json"]))
    end)
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp run_vectors(directory) do
    Enum.reduce(["correlation.json", "propagation.json", "mapping.json"], 0, fn name, total ->
      fixture = directory |> Path.join(name) |> File.read!() |> Json.parse!()
      check(fixture["specVersion"] == "0.5.0", "#{name} specVersion")
      cases = fixture["cases"]
      check(is_list(cases) and cases != [], "#{name} cases")

      Enum.each(cases, fn test_case ->
        actual = execute_case(test_case)
        expected = test_case["expect"]
        check(actual == expected, "#{name}/#{test_case["id"]} expected #{inspect(expected)} got #{inspect(actual)}")
      end)

      total + length(cases)
    end)
  end

  defp execute_case(test_case) do
    op = test_case["op"]
    data = test_case["input"]

    outcome =
      try do
        result = dispatch(op, data)
        {:ok, result}
      rescue
        error in Praxo.Error -> {:error, error}
      end

    case outcome do
      {:ok, result} -> %{"ok" => true, "result" => result}
      {:error, %Praxo.Error{code: code}} -> %{"ok" => false, "code" => code}
    end
  end

  defp dispatch("validate", data),
    do: call(C.validate_snapshot(Map.get(data, "snapshot"), Map.get(data, "untrusted", false)))

  defp dispatch("start_run", data) do
    call(
      C.start_run(
        Map.get(data, "parent"),
        Map.get(data, "run_id"),
        Map.get(data, "session_id"),
        Map.get(data, "host") || %{}
      )
    )
  end

  defp dispatch("start_action", data),
    do: call(C.start_action(Map.get(data, "snapshot"), Map.get(data, "action_id")))

  defp dispatch("start_attempt", data),
    do: call(C.start_attempt(Map.get(data, "snapshot"), Map.get(data, "attempt_id")))

  defp dispatch("authorize_retry", data), do: call(C.authorize_retry(data))

  defp dispatch("resume_run", data) do
    call(
      C.resume_run(
        Map.get(data, "previous"),
        Map.get(data, "new_run_id"),
        Map.get(data, "checkpoint_ref"),
        Map.get(data, "relation", "resume-of"),
        Map.get(data, "host_scope_ref")
      )
    )
  end

  defp dispatch("add_causal_link", data) do
    call(C.add_causal_link(Map.get(data, "snapshot"), Map.get(data, "link"), Map.get(data, "untrusted", false)))
  end

  defp dispatch("add_domain_ref", data) do
    call(C.add_domain_ref(Map.get(data, "snapshot"), Map.get(data, "ref"), Map.get(data, "untrusted", false)))
  end

  defp dispatch("resolve_context", data) do
    call(
      C.resolve_context(
        Map.get(data, "explicit"),
        Map.get(data, "ambient"),
        Map.get(data, "untrusted_explicit", false)
      )
    )
  end

  defp dispatch("project", data) do
    call(
      C.project(
        Map.get(data, "snapshot"),
        %{
          "include_scope_ref" => Map.get(data, "include_scope_ref", false) == true,
          "include_domain_refs" => Map.get(data, "include_domain_refs", false) == true
        }
      )
    )
  end

  defp dispatch("validate_traceparent", data), do: call(C.validate_traceparent(data))

  defp dispatch("validate_tracestate", data), do: call(C.validate_tracestate(data))

  defp dispatch("encode_observation", data), do: call(C.encode_observation(data))

  defp dispatch("decode_observation", data), do: call(C.decode_observation(data))

  defp dispatch("encode_envelope", data), do: call(C.encode_envelope(Map.get(data, "snapshot")))

  defp dispatch("decode_envelope", data), do: call(C.decode_envelope(data))

  defp dispatch("encode_worker", data), do: call(C.encode_worker(Map.get(data, "snapshot")))

  defp dispatch("decode_worker", data), do: call(C.decode_worker(Map.get(data, "payload")))

  defp dispatch("encode_mcp_meta", data), do: call(C.encode_mcp_meta(Map.get(data, "snapshot")))

  defp dispatch("decode_mcp_meta", data), do: call(C.decode_mcp_meta(data))

  defp dispatch("adopt_worker_context", data) do
    call(
      C.adopt_worker_context(
        Map.get(data, "payload"),
        Map.get(data, "local_run_id"),
        Map.get(data, "session_id"),
        Map.get(data, "host_scope_ref")
      )
    )
  end

  defp dispatch("adopt_mcp_context", data) do
    call(
      C.adopt_mcp_context(
        Map.get(data, "meta"),
        Map.get(data, "local_run_id"),
        Map.get(data, "session_id"),
        Map.get(data, "host_scope_ref")
      )
    )
  end

  defp dispatch("map_ref", data) do
    call(C.map_ref(Map.get(data, "product"), Map.get(data, "kind"), Map.get(data, "record"), Map.get(data, "trusted", false)))
  end

  defp dispatch("map_nomivela_evidence", data), do: call(C.map_nomivela_evidence(Map.get(data, "record")))
  defp dispatch("map_eidovela_context", data), do: call(C.map_eidovela_context(Map.get(data, "record"), Map.get(data, "profile")))
  defp dispatch("map_symbivela_record", data), do: call(C.map_symbivela_record(Map.get(data, "record")))
  defp dispatch("map_rheovela_record", data), do: call(C.map_rheovela_record(Map.get(data, "record")))
  defp dispatch("map_aegivela_record", data), do: call(C.map_aegivela_record(Map.get(data, "record")))
  defp dispatch("map_harmovela_envelope", data), do: call(C.map_harmovela_envelope(Map.get(data, "record")))
  defp dispatch("map_ontovela_assertion", data), do: call(C.map_ontovela_assertion(Map.get(data, "record")))
  defp dispatch("map_ontovela_effect", data), do: call(C.map_ontovela_effect(Map.get(data, "record")))
  defp dispatch("map_kelivela_record", data), do: call(C.map_kelivela_record(Map.get(data, "record")))

  defp dispatch(op, _data), do: raise("unknown vector op: #{op}")

  defp call({:ok, value}), do: value
  defp call({:error, %Praxo.Error{} = error}), do: raise(error)

end
