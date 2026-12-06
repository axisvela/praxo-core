defmodule Praxo.ExecutionOutcomeTests do
  alias Praxo.Candidate.{Error, Metrics, Outcome}

  def run do
    test_err03_effect_certainty()
    test_obs01_bounded_metric_labels()
    IO.puts("elixir execution outcome tests passed")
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

  defp test_err03_effect_certainty do
    error = %Error{
      code: "AGENT_CANCELLED",
      category: "lifecycle",
      operation: "run.execute",
      cause: :native,
      message: "AGENT_CANCELLED"
    }

    outcome = Error.outcome(error)
    check(outcome.state == "failed", "outcome state")
    check(outcome.reason == "AGENT_CANCELLED", "outcome reason")
    check(outcome.effect_certainty == "unknown", "cancellation never proves zero effects")
    check(outcome.retry_authorized == false, "cancellation never authorizes retry")

    for code <- ["AGENT_DEADLINE_EXCEEDED", "TOOL_INVOCATION_FAILED", "EXECUTION_INTERNAL"] do
      outcome = Error.outcome(%{error | code: code})
      check(outcome.effect_certainty == "unknown", "#{code} defaults to unknown effects")
      check(outcome.retry_authorized == false, "#{code} does not authorize retry")
    end

    committed =
      Outcome.new(
        state: "succeeded",
        effect_certainty: "committed",
        effect_verified: true,
        retry_safe: true
      )

    check(committed.effect_certainty == "committed", "committed effect certainty")
    check(committed.retry_authorized, "verified safe committed effect authorizes retry")

    no_effect =
      Outcome.new(effect_certainty: "no-effect", effect_verified: true, retry_safe: true)

    check(no_effect.retry_authorized, "verified safe no-effect authorizes retry")

    unknown =
      Outcome.new(effect_certainty: "unknown", effect_verified: true, retry_safe: true)

    check(unknown.retry_authorized == false, "unknown effect certainty never authorizes retry")

    check(check_raises(fn -> Outcome.new(effect_certainty: "zero") end), "invalid certainty rejected")
    check(check_raises(fn -> Outcome.new(state: "maybe") end), "invalid state rejected")
  end

  defp test_obs01_bounded_metric_labels do
    error = %Error{
      code: "TOOL_INVOCATION_FAILED",
      category: "tool",
      operation: "tool.invoke",
      cause: :native,
      message: "credential=do-not-export"
    }

    labels = Error.metric_labels(error)
    check(Enum.sort(Map.keys(labels)) == ["category", "code", "operation"], "metric label allowlist")
    check(labels["code"] == "TOOL_INVOCATION_FAILED", "metric code label")

    for key <- ["run_id", "session_id", "message", "tool", "url", "arguments", "cause"] do
      check(
        check_raises(fn -> Error.metric_labels(error, %{key => "value"}) end),
        "metric label rejects #{key}"
      )
    end

    other = %{error | cause: make_ref(), message: "different"}
    check(Error.metric_labels(error) == Error.metric_labels(other), "unique run data is not a label")

    check(
      Metrics.labels("AGENT_MODEL_FAILED", "model", "model.generate") ==
        %{
          "code" => "AGENT_MODEL_FAILED",
          "category" => "model",
          "operation" => "model.generate"
        },
      "bounded metric labels"
    )

    overridden = Metrics.labels("x", "y", "z", %{operation: "run.execute"})
    check(overridden["operation"] == "run.execute", "allowed label override")
  end
end
