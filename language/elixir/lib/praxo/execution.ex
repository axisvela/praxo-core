defmodule Praxo.Execution do
  @moduledoc """
  Run-scoped execution deadline helpers, outcome records and local secondary
  error retention.

  Deadlines are expressed in milliseconds using monotonic time. The deadline
  context is process-local and restored after the run scope exits.
  """

  @deadline_context_key :praxo_execution_deadline_context

  def deadline_context do
    Process.get(@deadline_context_key)
  end

  def with_deadline(deadline_ms, fun) when is_number(deadline_ms) and is_function(fun, 0) do
    now = System.monotonic_time(:millisecond)
    context = %{deadline: now + max(0, trunc(deadline_ms)), owned: true}
    with_deadline_context(context, fun)
  end

  def with_deadline_context(nil, fun) when is_function(fun, 0), do: fun.()

  def with_deadline_context(context, fun) when is_map(context) and is_function(fun, 0) do
    previous = Process.get(@deadline_context_key)
    Process.put(@deadline_context_key, context)

    try do
      fun.()
    after
      restore_deadline_context(previous)
    end
  end

  def current_deadline do
    case deadline_context() do
      %{deadline: deadline} -> deadline
      _ -> nil
    end
  end

  def remaining_time do
    case current_deadline() do
      nil -> nil
      deadline -> max(0, deadline - System.monotonic_time(:millisecond))
    end
  end

  def deadline_expired? do
    case current_deadline() do
      nil -> false
      deadline -> System.monotonic_time(:millisecond) >= deadline
    end
  end

  def deadline_owned? do
    case deadline_context() do
      %{owned: true} -> true
      _ -> false
    end
  end

  def resolve_deadline(options) do
    deadline_ms = Map.get(options, :deadline_ms)
    if deadline_ms != nil, do: deadline_ms, else: Map.get(options, :deadline)
  end

  def attach_secondary(primary, secondary) do
    cond do
      secondary == nil or secondary == primary ->
        primary

      is_struct(primary, Praxo.Candidate.Error) ->
        update_secondary(primary, secondary)

      is_struct(primary, Praxo.Error) ->
        update_secondary(primary, secondary)

      is_map(primary) ->
        existing = Map.get(primary, :secondary_errors, [])
        Map.put(primary, :secondary_errors, add_secondary(existing, secondary))

      true ->
        primary
    end
  end

  def secondary_errors(error) do
    cond do
      is_struct(error, Praxo.Candidate.Error) -> error.secondary_errors || []
      is_struct(error, Praxo.Error) -> error.secondary_errors || []
      is_map(error) -> Map.get(error, :secondary_errors, [])
      true -> []
    end
  end

  def states, do: Praxo.Candidate.Outcome.states()
  def effect_certainties, do: Praxo.Candidate.Outcome.effect_certainties()

  def validate_outcome!(%Praxo.OutcomeRecord{} = record) do
    unless is_binary(record.run_id) and String.trim(record.run_id) != "" do
      raise ArgumentError, "execution: outcome run id required"
    end

    unless record.state in states() do
      raise ArgumentError, "execution: invalid state: #{record.state}"
    end

    unless is_binary(record.reason) and String.trim(record.reason) != "" do
      raise ArgumentError, "execution: reason code required"
    end

    unless record.effect_certainty in effect_certainties() do
      raise ArgumentError, "execution: invalid effect certainty"
    end

    if record.retry_authorized == true and record.effect_certainty == "unknown" do
      raise ArgumentError, "execution: retry requires known effect certainty"
    end

    record
  end

  def record_outcome(nil, _record), do: :ok

  def record_outcome(ledger, %Praxo.OutcomeRecord{} = record) do
    validate_outcome!(record)

    result =
      cond do
        is_struct(ledger, Praxo.MemoryOutcomeLedger) ->
          Praxo.MemoryOutcomeLedger.record_outcome(ledger, record)

        is_pid(ledger) ->
          Praxo.MemoryOutcomeLedger.record_outcome(ledger, record)

        is_function(ledger, 1) ->
          ledger.(record)

        is_atom(ledger) ->
          apply(ledger, :record_outcome, [record])

        is_map(ledger) and is_function(Map.get(ledger, :record_outcome), 1) ->
          Map.get(ledger, :record_outcome).(record)

        true ->
          raise ArgumentError, "execution: invalid outcome ledger"
      end

    case result do
      {:error, reason} -> {:error, reason}
      :ok -> :ok
      _ -> :ok
    end
  end

  def record_outcome_safe(nil, _record), do: :ok

  def record_outcome_safe(ledger, %Praxo.OutcomeRecord{} = record) do
    try do
      case record_outcome(ledger, record) do
        :ok -> :ok
        {:error, reason} -> {:error, normalize_ledger_error(reason)}
      end
    rescue
      error -> {:error, error}
    catch
      kind, reason -> {:error, normalize_ledger_error({kind, reason})}
    end
  end

  defp restore_deadline_context(nil) do
    Process.delete(@deadline_context_key)
  end

  defp restore_deadline_context(previous) do
    Process.put(@deadline_context_key, previous)
  end

  defp update_secondary(primary, secondary) do
    existing = Map.get(primary, :secondary_errors, []) || []
    %{primary | secondary_errors: add_secondary(existing, secondary)}
  end

  defp add_secondary(existing, secondary) do
    if Enum.any?(existing, fn item -> item === secondary end) do
      existing
    else
      existing ++ [secondary]
    end
  end

  defp normalize_ledger_error(%{__exception__: true} = error), do: error
  defp normalize_ledger_error(error) when is_binary(error), do: RuntimeError.exception(error)
  defp normalize_ledger_error(error), do: RuntimeError.exception(inspect(error))
end

defmodule Praxo.OutcomeRecord do
  @moduledoc """
  Bounded terminal execution outcome record.

  `effect_certainty` is one of `committed`, `no-effect` or `unknown`.
  `retry_authorized` defaults to `false` and is rejected when effect certainty
  is `unknown`.
  """

  defstruct run_id: "",
            session_id: "",
            state: "failed",
            reason: nil,
            effect_certainty: "unknown",
            retry_authorized: false

  @type t :: %__MODULE__{
          run_id: String.t(),
          session_id: String.t(),
          state: String.t(),
          reason: String.t() | nil,
          effect_certainty: String.t(),
          retry_authorized: boolean()
        }

  def new(opts \\ []) do
    state = Keyword.get(opts, :state, "failed")
    certainty = Keyword.get(opts, :effect_certainty, "unknown")
    retry_authorized = Keyword.get(opts, :retry_authorized, false)

    record = %__MODULE__{
      run_id: Keyword.get(opts, :run_id, ""),
      session_id: Keyword.get(opts, :session_id, ""),
      state: state,
      reason: Keyword.get(opts, :reason),
      effect_certainty: certainty,
      retry_authorized: retry_authorized == true
    }

    Praxo.Execution.validate_outcome!(record)
  end
end

defmodule Praxo.OutcomeLedger do
  @moduledoc """
  Behaviour for bounded outcome ledgers.

  A ledger implementation records one terminal `Praxo.OutcomeRecord` per run.
  Engine options also accept a one-arity function, a pid returned by
  `Praxo.MemoryOutcomeLedger.new/0`, or a ledger module implementing this
  behaviour.
  """

  @callback record_outcome(Praxo.OutcomeRecord.t()) :: :ok | {:error, term()} | term()
end

defmodule Praxo.MemoryOutcomeLedger do
  @moduledoc """
  Process-backed in-memory outcome ledger with insertion order retention.
  """

  defstruct pid: nil

  def new do
    {:ok, pid} = Elixir.Agent.start_link(fn -> %{records: %{}, order: []} end)
    %__MODULE__{pid: pid}
  end

  def record_outcome(%__MODULE__{pid: pid}, record), do: record_outcome(pid, record)

  def record_outcome(pid, %Praxo.OutcomeRecord{} = record) when is_pid(pid) do
    Praxo.Execution.validate_outcome!(record)

    Elixir.Agent.update(pid, fn state ->
      order =
        if Map.has_key?(state.records, record.run_id) do
          state.order
        else
          state.order ++ [record.run_id]
        end

      %{state | records: Map.put(state.records, record.run_id, record), order: order}
    end)

    :ok
  end

  def load_outcome(%__MODULE__{pid: pid}, run_id), do: load_outcome(pid, run_id)

  def load_outcome(pid, run_id) when is_pid(pid) do
    Elixir.Agent.get(pid, fn state -> Map.get(state.records, run_id) end)
  end

  def all_records(%__MODULE__{pid: pid}), do: all_records(pid)

  def all_records(pid) when is_pid(pid) do
    Elixir.Agent.get(pid, fn state ->
      Enum.map(state.order, fn run_id -> Map.get(state.records, run_id) end)
      |> Enum.reject(&is_nil/1)
    end)
  end

  def stop(%__MODULE__{pid: pid}), do: stop(pid)

  def stop(pid) when is_pid(pid) do
    Elixir.Agent.stop(pid)
  end
end
