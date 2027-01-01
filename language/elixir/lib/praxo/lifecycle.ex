defmodule Praxo.LifecycleEvent do
  @moduledoc "Bounded execution lifecycle start/end observation."

  defstruct kind: "",
            phase: "",
            run_id: "",
            root_run_id: "",
            parent_run_id: "",
            action_id: "",
            attempt_id: "",
            session_id: "",
            at: 0,
            outcome: "",
            error: nil
end

defmodule Praxo.Lifecycle do
  @moduledoc "Core execution lifecycle observation hooks without adapter imports."

  alias Praxo.{ExecutionCorrelation, LifecycleEvent}
  alias Praxo.Candidate.Boundary

  @kinds ["run", "policy", "modelAction", "modelAttempt", "toolAction", "toolAttempt"]
  @phases ["start", "end"]
  @outcomes ["completed", "policy-denied", "failed", "cancelled", "timeout", "unknown"]
  @span_names %{
    "run" => "agent.run",
    "policy" => "policy.evaluate",
    "modelAction" => "model.generate",
    "modelAttempt" => "model.attempt",
    "toolAction" => "tool.invoke",
    "toolAttempt" => "tool.attempt"
  }
  @metrics ["praxo.execution.runs", "praxo.execution.run.duration", "praxo.execution.attempts"]
  @legacy_failure_metric "praxo.execution.failures"

  def kinds, do: @kinds
  def phases, do: @phases
  def outcomes, do: @outcomes
  def span_names, do: @span_names
  def span_name(kind), do: Map.get(@span_names, kind, "execution.unknown")
  def metrics, do: @metrics
  def legacy_failure_metric, do: @legacy_failure_metric
  def mode, do: "lifecycle-v1"
  def legacy_mode, do: "legacy-event-projection"

  def now_ns, do: System.system_time(:nanosecond)

  def has_control?(value) when is_binary(value) do
    value
    |> String.to_charlist()
    |> Enum.any?(fn char -> char < 32 or char == 127 end)
  end

  def has_control?(_), do: false

  def new_event(kind, phase, fields \\ %{}) do
    fields = Map.new(fields, fn {key, value} -> {to_string(key), value} end)

    %LifecycleEvent{
      kind: kind,
      phase: phase,
      run_id: fields["run_id"] || "",
      root_run_id: fields["root_run_id"] || "",
      parent_run_id: fields["parent_run_id"] || "",
      action_id: fields["action_id"] || "",
      attempt_id: fields["attempt_id"] || "",
      session_id: fields["session_id"] || "",
      at: fields["at"] || now_ns(),
      outcome: fields["outcome"] || "",
      error: fields["error"]
    }
  end

  def scope_fields do
    case ExecutionCorrelation.current() do
      %ExecutionCorrelation{} = correlation ->
        %{
          run_id: correlation.run_id || "",
          root_run_id: correlation.root_run_id || correlation.run_id || "",
          parent_run_id: correlation.parent_run_id || "",
          session_id: correlation.session_id || ""
        }

      _ ->
        %{run_id: "", root_run_id: "", parent_run_id: "", session_id: ""}
    end
  end

  def next_attempt_id(action_id, kind) do
    base = if is_binary(action_id) and action_id != "", do: action_id, else: "execution"
    sequence = Process.get(:praxo_lifecycle_sequence, 0) + 1
    Process.put(:praxo_lifecycle_sequence, sequence)
    "#{base}:#{kind}:#{sequence}"
  end

  def tool_action_id(run_id, tool_call) do
    suffix =
      cond do
        is_map(tool_call) and is_binary(Map.get(tool_call, :id)) and Map.get(tool_call, :id) != "" ->
          Map.get(tool_call, :id)

        is_map(tool_call) and is_binary(Map.get(tool_call, "id")) and Map.get(tool_call, "id") != "" ->
          Map.get(tool_call, "id")

        true ->
          Integer.to_string(:erlang.phash2(tool_call))
      end

    "#{run_id}:tool:#{suffix}"
  end

  def observe(nil, _event), do: :ok

  def observe(observer, %LifecycleEvent{} = event) do
    try do
      cond do
        is_function(observer, 1) ->
          observer.(event)

        is_struct(observer) and function_exported?(observer.__struct__, :observe_lifecycle, 2) ->
          observer.__struct__.observe_lifecycle(observer, event)

        is_map(observer) and is_function(Map.get(observer, :observe_lifecycle), 1) ->
          Map.get(observer, :observe_lifecycle).(event)

        is_map(observer) and is_function(Map.get(observer, :observe), 1) ->
          Map.get(observer, :observe).(event)

        is_atom(observer) and function_exported?(observer, :observe_lifecycle, 1) ->
          observer.observe_lifecycle(event)

        true ->
          :ok
      end
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end
  end

  def error_code(nil), do: nil
  def error_code(%{code: code}) when is_binary(code), do: code
  def error_code(%Praxo.Error{code: code}) when is_binary(code), do: code
  def error_code(code) when is_binary(code), do: code
  def error_code(_), do: "EXECUTION_INTERNAL"

  def classify_error(code_or_error, operation \\ "run.execute") do
    code = error_code(code_or_error) || "EXECUTION_INTERNAL"
    known = Boundary.known()
    multi = Boundary.multi()
    fallback = Boundary.fallback()

    case Map.get(known, code) do
      {category, owner} when owner != nil ->
        %{code: code, category: category, operation: owner}

      {category, nil} ->
        if operation in Map.get(multi, code, []) do
          %{code: code, category: category, operation: operation}
        else
          fallback_error(fallback, operation)
        end

      nil ->
        fallback_error(fallback, operation)
    end
  end

  defp fallback_error(fallback, operation) do
    case Map.get(fallback, operation) do
      {code, category} -> %{code: code, category: category, operation: operation}
      nil -> %{code: "EXECUTION_INTERNAL", category: "internal", operation: "run.execute"}
    end
  end

  def outcome_for(nil), do: "completed"

  def outcome_for(code_or_error) do
    case error_code(code_or_error) do
      code when code in ["AGENT_POLICY_DENIED", "AGENT_APPROVAL_DENIED"] -> "policy-denied"
      code when code in ["AGENT_CANCELLED", "AGENT_ABORTED"] -> "cancelled"
      "AGENT_DEADLINE_EXCEEDED" -> "timeout"
      _ -> "failed"
    end
  end

  def classify_outcome(nil, _operation), do: {"completed", nil}

  def classify_outcome(code_or_error, operation) do
    code = error_code(code_or_error) || "EXECUTION_INTERNAL"
    {outcome_for(code), classify_error(code, operation)}
  end
end
