defmodule Praxo.ExecutionRuntimeTests do
  alias Praxo.{Agent, Execution, MemoryOutcomeLedger, Models, OutcomeRecord}
  alias Praxo.Candidate.{Error, Options, Runner}

  def run do
    test_deadline_success_and_ledger()
    test_deadline_expiry_ledger()
    test_nonpositive_deadline_rejected()
    test_cancellation_ledger()
    test_failure_records_classified_reason()
    test_ledger_failure_is_secondary()
    test_after_run_failure_is_secondary()
    test_reporting_failure_is_secondary()
    test_outcome_validation_and_effect_certainty()
    test_secondary_helpers_and_dedupe()
    test_legacy_deadline_and_ledger()
    test_parallel_tool_deadline_propagation()
    test_parallel_tool_deadline_expiry()
    IO.puts("elixir execution runtime tests passed")
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp check_raises(fun) do
    try do
      fun.()
      false
    rescue
      ArgumentError -> true
    end
  end

  defp allow_policy, do: fn _action -> Models.decision(true) end

  defp candidate_options(model, extra) do
    struct(
      %Options{model: model, policy: allow_policy(), allowed_tools: []},
      extra
    )
  end

  defp run_candidate(options, session_id \\ "s1") do
    Runner.run(options, Models.session(session_id), "go")
  end

  defp test_deadline_success_and_ledger do
    parent = self()
    ledger = MemoryOutcomeLedger.new()

    model = fn _request ->
      send(
        parent,
        {:deadline_seen, Execution.remaining_time(), Execution.deadline_owned?(),
         Execution.current_deadline()}
      )

      {:ok, Models.response(Models.message_assistant("done"))}
    end

    {:ok, result, _options} =
      run_candidate(
        candidate_options(model, deadline_ms: 1000, outcome_ledger: ledger)
      )

    check(result.output == "done", "deadline success output")

    receive do
      {:deadline_seen, remaining, owned, current} ->
        check(is_integer(remaining) and remaining > 0, "deadline remaining propagates")
        check(owned == true, "deadline ownership propagates")
        check(is_integer(current), "current deadline propagates")
    after
      1000 -> raise("deadline helper values missing")
    end

    check(not Execution.deadline_expired?(), "deadline context is cleared after success")
    check(Execution.current_deadline() == nil, "current deadline cleared after success")
    check(Execution.deadline_owned?() == false, "deadline ownership cleared after success")

    records = MemoryOutcomeLedger.all_records(ledger)
    check(length(records) == 1, "exactly one success outcome record")

    [record] = records
    check(record.run_id != "", "success record run id")
    check(record.session_id == "s1", "success record session id")
    check(record.state == "succeeded", "success record state")
    check(record.reason == "OK", "success record reason")
    check(record.effect_certainty == "unknown", "success record effect certainty")
    check(record.retry_authorized == false, "success record retry false")
    check(MemoryOutcomeLedger.load_outcome(ledger, record.run_id) == record, "load recorded outcome")
  end

  defp test_deadline_expiry_ledger do
    ledger = MemoryOutcomeLedger.new()

    model = fn _request ->
      Process.sleep(80)
      {:ok, Models.response(Models.message_assistant("late"))}
    end

    {:error, %Error{} = error, _options} =
      run_candidate(
        candidate_options(model, deadline_ms: 10, outcome_ledger: ledger)
      )

    check(error.code == "AGENT_DEADLINE_EXCEEDED", "expired deadline code")

    check(
      Error.projection(error) ==
        %{
          "code" => "AGENT_DEADLINE_EXCEEDED",
          "category" => "lifecycle",
          "operation" => "run.execute"
        },
      "expired deadline classification"
    )

    check(not Execution.deadline_expired?(), "deadline context cleared after expiry")

    [record] = MemoryOutcomeLedger.all_records(ledger)
    check(record.state == "failed", "deadline outcome failed")
    check(record.reason == "AGENT_DEADLINE_EXCEEDED", "deadline outcome reason")
    check(record.effect_certainty == "unknown", "deadline outcome certainty")
    check(record.retry_authorized == false, "deadline outcome retry false")
  end

  defp test_nonpositive_deadline_rejected do
    for deadline_ms <- [0, -5] do
      ref = :atomics.new(1, [])
      ledger = MemoryOutcomeLedger.new()

      model = fn _request ->
        :atomics.add(ref, 1, 1)
        {:ok, Models.response(Models.message_assistant("unexpected"))}
      end

      {:error, %Error{} = error, _options} =
        run_candidate(
          candidate_options(model, deadline_ms: deadline_ms, outcome_ledger: ledger)
        )

      check(error.code == "AGENT_DEADLINE_EXCEEDED", "non-positive deadline rejected")
      check(:atomics.get(ref, 1) == 0, "non-positive deadline never calls model")
      [record] = MemoryOutcomeLedger.all_records(ledger)
      check(record.state == "failed", "non-positive deadline ledger state")
      check(record.reason == "AGENT_DEADLINE_EXCEEDED", "non-positive deadline ledger reason")
    end
  end

  defp test_cancellation_ledger do
    ledger = MemoryOutcomeLedger.new()

    options =
      candidate_options(Agent.static_model("done"),
        cancellation: fn -> true end,
        outcome_ledger: ledger
      )

    {:error, %Error{} = error, _options} = run_candidate(options)
    check(error.code == "AGENT_CANCELLED", "candidate cancellation code")

    [record] = MemoryOutcomeLedger.all_records(ledger)
    check(record.state == "cancelled", "cancellation ledger state")
    check(record.reason == "AGENT_CANCELLED", "cancellation ledger reason")
    check(record.effect_certainty == "unknown", "cancellation ledger certainty")
    check(record.retry_authorized == false, "cancellation ledger retry false")
  end

  defp test_failure_records_classified_reason do
    ledger = MemoryOutcomeLedger.new()
    native = RuntimeError.exception("model failed")

    options =
      candidate_options(fn _request -> raise native end, outcome_ledger: ledger)

    {:error, %Error{} = error, _options} = run_candidate(options)
    check(error.code == "AGENT_MODEL_FAILED", "failure code")
    check(error.cause == native, "failure retains native cause")

    [record] = MemoryOutcomeLedger.all_records(ledger)
    check(record.state == "failed", "failure ledger state")
    check(record.reason == "AGENT_MODEL_FAILED", "failure ledger classified reason")
  end

  defp test_ledger_failure_is_secondary do
    native = RuntimeError.exception("model failed")

    raising_ledger = fn _record -> raise "ledger unavailable" end

    {:error, %Error{} = error, _options} =
      run_candidate(
        candidate_options(fn _request -> raise native end,
          outcome_ledger: raising_ledger
        )
      )

    check(error.code == "AGENT_MODEL_FAILED", "ledger failure preserves primary code")
    check(error.cause == native, "ledger failure preserves primary cause")

    secondary = Execution.secondary_errors(error)
    check(length(secondary) == 1, "ledger failure retained once")
    check(Enum.any?(secondary, &(Exception.message(&1) == "ledger unavailable")),
      "ledger failure retained locally")

    returning_ledger = fn _record -> {:error, "ledger rejected"} end

    {:error, %Error{} = rejected_error, _options} =
      run_candidate(
        candidate_options(fn _request -> raise native end,
          outcome_ledger: returning_ledger
        )
      )

    check(rejected_error.code == "AGENT_MODEL_FAILED", "returning ledger keeps primary")
    check(Enum.any?(Execution.secondary_errors(rejected_error),
      &(Exception.message(&1) == "ledger rejected")), "returning ledger failure retained")
  end

  defp test_after_run_failure_is_secondary do
    native = RuntimeError.exception("model failed")

    options =
      candidate_options(fn _request -> raise native end,
        middleware: [
          %{after_run: fn _result, _error -> raise "cleanup failed" end}
        ]
      )

    {:error, %Error{} = error, _options} = run_candidate(options)
    check(error.code == "AGENT_MODEL_FAILED", "after-run failure keeps primary code")
    check(error.cause == native, "after-run failure keeps primary cause")

    case Execution.secondary_errors(error) do
      [secondary] ->
        check(secondary.code == "MIDDLEWARE_FAILED", "after-run secondary classification")
        check(Exception.message(secondary.cause) == "cleanup failed", "after-run secondary cause")

      other ->
        raise("expected one after-run secondary, got #{inspect(other)}")
    end
  end

  defp test_reporting_failure_is_secondary do
    native = RuntimeError.exception("model failed")

    sink =
      Praxo.HarmovelaSink.new(
        base_url: "http://test.local",
        transport: fn request ->
          if String.contains?(request.body, ~s("type":"run.failed")) do
            raise "report failed"
          else
            {:ok, 200, ""}
          end
        end
      )

    options =
      candidate_options(fn _request -> raise native end, events: sink)

    {:error, %Error{} = error, _options} = run_candidate(options)
    check(error.code == "AGENT_MODEL_FAILED", "report failure keeps primary code")
    check(error.cause == native, "report failure keeps primary cause")
    check(Enum.any?(Execution.secondary_errors(error), &(Map.get(&1, :code) == "SINK_DELIVERY_FAILED")),
      "report failure retained as secondary")
  end

  defp test_outcome_validation_and_effect_certainty do
    record =
      OutcomeRecord.new(
        run_id: "run-1",
        session_id: "s1",
        state: "succeeded",
        reason: "OK"
      )

    check(record.effect_certainty == "unknown", "outcome record defaults unknown certainty")
    check(record.retry_authorized == false, "outcome record defaults retry false")

    check(
      check_raises(fn ->
        OutcomeRecord.new(run_id: "", session_id: "s1", state: "succeeded", reason: "OK")
      end),
      "empty run id rejected"
    )

    check(
      check_raises(fn ->
        OutcomeRecord.new(run_id: "run-1", session_id: "s1", state: "maybe", reason: "OK")
      end),
      "invalid state rejected"
    )

    check(
      check_raises(fn ->
        OutcomeRecord.new(run_id: "run-1", session_id: "s1", state: "failed", reason: "")
      end),
      "empty reason rejected"
    )

    check(
      check_raises(fn ->
        OutcomeRecord.new(
          run_id: "run-1",
          session_id: "s1",
          state: "failed",
          reason: "X",
          effect_certainty: "zero"
        )
      end),
      "invalid effect certainty rejected"
    )

    check(
      check_raises(fn ->
        OutcomeRecord.new(
          run_id: "run-1",
          session_id: "s1",
          state: "failed",
          reason: "X",
          effect_certainty: "unknown",
          retry_authorized: true
        )
      end),
      "retry with unknown effect certainty rejected"
    )

    committed =
      OutcomeRecord.new(
        run_id: "run-2",
        session_id: "s1",
        state: "failed",
        reason: "AGENT_DEADLINE_EXCEEDED",
        effect_certainty: "committed",
        retry_authorized: true
      )

    check(committed.effect_certainty == "committed", "committed effect certainty accepted")
    check(committed.retry_authorized, "known effect certainty can authorize retry")

    no_effect =
      OutcomeRecord.new(
        run_id: "run-3",
        session_id: "s1",
        state: "failed",
        reason: "AGENT_CANCELLED",
        effect_certainty: "no-effect",
        retry_authorized: true
      )

    check(no_effect.effect_certainty == "no-effect", "no-effect certainty accepted")
    check(no_effect.retry_authorized, "no-effect certainty can authorize retry")

    ledger = MemoryOutcomeLedger.new()

    check(
      check_raises(fn ->
        MemoryOutcomeLedger.record_outcome(ledger, %OutcomeRecord{
          run_id: "run-4",
          session_id: "s1",
          state: "failed",
          reason: "X",
          effect_certainty: "unknown",
          retry_authorized: true
        })
      end),
      "ledger rejects invalid outcome record"
    )

    check(MemoryOutcomeLedger.all_records(ledger) == [], "invalid record not stored")
  end

  defp test_secondary_helpers_and_dedupe do
    primary = %Error{
      code: "AGENT_MODEL_FAILED",
      category: "model",
      operation: "model.generate",
      cause: :native,
      message: "AGENT_MODEL_FAILED"
    }

    secondary = RuntimeError.exception("cleanup failed")
    updated = Execution.attach_secondary(primary, secondary)
    updated = Execution.attach_secondary(updated, secondary)

    check(updated.code == primary.code, "secondary attachment keeps primary code")
    check(updated.category == primary.category, "secondary attachment keeps category")
    check(updated.operation == primary.operation, "secondary attachment keeps operation")
    check(updated.cause == primary.cause, "secondary attachment keeps cause")
    check(Execution.secondary_errors(updated) == [secondary], "secondary deduped")
    check(Execution.secondary_errors(primary) == [], "primary not mutated")
    check(Execution.attach_secondary(primary, primary) == primary, "self secondary ignored")
  end

  defp test_legacy_deadline_and_ledger do
    parent = self()
    ledger = MemoryOutcomeLedger.new()

    model = fn _request ->
      send(parent, {:legacy_deadline, Execution.remaining_time(), Execution.deadline_owned?()})
      {:ok, Models.response(Models.message_assistant("done"))}
    end

    options = %{
      Agent.new_agent_options(model)
      | deadline: 1000,
        outcome_ledger: ledger
    }

    {:ok, result, _options} = Agent.run_agent(options, Models.session("s1"), "go")
    check(result.output == "done", "legacy deadline success output")

    receive do
      {:legacy_deadline, remaining, owned} ->
        check(is_integer(remaining) and remaining > 0, "legacy deadline remaining propagates")
        check(owned == true, "legacy deadline ownership propagates")
    after
      1000 -> raise("legacy deadline helper values missing")
    end

    [success_record] = MemoryOutcomeLedger.all_records(ledger)
    check(success_record.state == "succeeded", "legacy success ledger state")
    check(success_record.reason == "OK", "legacy success ledger reason")

    expired_ledger = MemoryOutcomeLedger.new()

    expired_options = %{
      Agent.new_agent_options(fn _request ->
        Process.sleep(60)
        {:ok, Models.response(Models.message_assistant("late"))}
      end)
      | deadline_ms: 10,
        outcome_ledger: expired_ledger
    }

    {:error, "AGENT_DEADLINE_EXCEEDED", _options} =
      Agent.run_agent(expired_options, Models.session("s1"), "go")

    [expired_record] = MemoryOutcomeLedger.all_records(expired_ledger)
    check(expired_record.state == "failed", "legacy deadline ledger state")
    check(expired_record.reason == "AGENT_DEADLINE_EXCEEDED", "legacy deadline ledger reason")
    check(not Execution.deadline_expired?(), "legacy deadline context cleared")

    cancel_ledger = MemoryOutcomeLedger.new()

    cancel_options = %{
      Agent.new_agent_options(Agent.static_model("done"))
      | cancellation: fn -> true end,
        outcome_ledger: cancel_ledger
    }

    {:error, "AGENT_CANCELLED", _options} =
      Agent.run_agent(cancel_options, Models.session("s1"), "go")

    [cancel_record] = MemoryOutcomeLedger.all_records(cancel_ledger)
    check(cancel_record.state == "cancelled", "legacy cancellation ledger state")
    check(cancel_record.reason == "AGENT_CANCELLED", "legacy cancellation ledger reason")

    failure_ledger = MemoryOutcomeLedger.new()

    failure_options = %{
      Agent.new_agent_options(Agent.failing_model())
      | outcome_ledger: failure_ledger
    }

    {:error, "MODEL_ERROR", _options} =
      Agent.run_agent(failure_options, Models.session("s1"), "go")

    [failure_record] = MemoryOutcomeLedger.all_records(failure_ledger)
    check(failure_record.state == "failed", "legacy failure ledger state")
    check(failure_record.reason == "AGENT_MODEL_FAILED", "legacy failure ledger classified reason")
  end

  defp test_parallel_tool_deadline_propagation do
    parent = self()

    tool =
      Agent.new_tool("probe", "", fn _arguments ->
        send(parent, {:tool_deadline, Execution.remaining_time(), Execution.deadline_owned?()})
        "ok"
      end)

    model = fn request ->
      if length(request.messages) == 1 do
        {:ok,
         Models.response(
           Models.message_assistant("", [Models.tool_call("c1", "probe", %{})])
         )}
      else
        {:ok, Models.response(Models.message_assistant("done"))}
      end
    end

    options = %Options{
      model: model,
      policy: allow_policy(),
      tools: [tool],
      allowed_tools: ["probe"],
      max_parallel_tools: 2,
      deadline_ms: 1000
    }

    {:ok, result, _options} = run_candidate(options)
    check(result.output == "done", "parallel tool deadline run completes")

    receive do
      {:tool_deadline, remaining, owned} ->
        check(is_integer(remaining) and remaining > 0, "parallel tool deadline propagates")
        check(owned == true, "parallel tool deadline ownership propagates")
    after
      1000 -> raise("parallel tool deadline values missing")
    end
  end

  defp test_parallel_tool_deadline_expiry do
    ledger = MemoryOutcomeLedger.new()

    tool =
      Agent.new_tool("slow", "", fn _arguments ->
        Process.sleep(200)
        "late"
      end)

    model = fn _request ->
      {:ok,
       Models.response(
         Models.message_assistant("", [Models.tool_call("c1", "slow", %{})])
       )}
    end

    options = %Options{
      model: model,
      policy: allow_policy(),
      tools: [tool],
      allowed_tools: ["slow"],
      max_parallel_tools: 2,
      deadline_ms: 20,
      outcome_ledger: ledger
    }

    {:error, %Error{} = error, _options} = run_candidate(options)
    check(error.code == "AGENT_DEADLINE_EXCEEDED", "parallel tool deadline expiry code")
    [record] = MemoryOutcomeLedger.all_records(ledger)
    check(record.state == "failed", "parallel tool deadline ledger state")
    check(record.reason == "AGENT_DEADLINE_EXCEEDED", "parallel tool deadline ledger reason")
    check(not Execution.deadline_expired?(), "parallel tool deadline context cleared")
  end
end
