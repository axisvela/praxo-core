defmodule Praxo.Candidate.Outcome do
  @moduledoc """
  Execution outcome with state, reason and effect certainty kept separate.

  Effect certainty defaults to `unknown`. No code alone proves zero effects or
  authorizes retry; retry requires both a verified effect and explicit retry
  safety.
  """

  @states ["succeeded", "failed", "cancelled"]
  @certainties ["committed", "no-effect", "unknown"]

  defstruct state: "failed",
            reason: nil,
            effect_certainty: "unknown",
            retry_authorized: false

  def states, do: @states
  def effect_certainties, do: @certainties

  def new(opts \\ []) do
    state = Keyword.get(opts, :state, "failed")
    certainty = Keyword.get(opts, :effect_certainty, "unknown")
    reason = Keyword.get(opts, :reason)

    validate_state!(state)
    validate_certainty!(certainty)

    retry_authorized =
      Keyword.get(opts, :effect_verified, false) == true and
        Keyword.get(opts, :retry_safe, false) == true and
        certainty != "unknown"

    %__MODULE__{
      state: state,
      reason: reason,
      effect_certainty: certainty,
      retry_authorized: retry_authorized
    }
  end

  def from_error(%Praxo.Candidate.Error{} = error, opts \\ []) do
    new(Keyword.merge([state: "failed", reason: error.code], opts))
  end

  defp validate_state!(state) do
    unless state in @states do
      raise ArgumentError, "invalid execution state: #{inspect(state)}"
    end
  end

  defp validate_certainty!(certainty) do
    unless certainty in @certainties do
      raise ArgumentError, "invalid effect certainty: #{inspect(certainty)}"
    end
  end
end

defmodule Praxo.Candidate.Metrics do
  @moduledoc """
  Bounded metric labels for execution failures.

  Only `code`, `category` and `operation` are accepted. Correlation identifiers,
  messages, tool names, URLs, arguments and causes are rejected.
  """

  @fields ["code", "category", "operation"]

  def fields, do: @fields

  def labels(code, category, operation, extra \\ %{}) do
    extra = extra || %{}

    Enum.each(Map.keys(extra), fn key ->
      name = to_string(key)

      unless name in @fields do
        raise ArgumentError, "invalid metric label: #{name}"
      end
    end)

    base = %{"code" => code, "category" => category, "operation" => operation}

    Enum.reduce(extra, base, fn {key, value}, acc ->
      Map.put(acc, to_string(key), value)
    end)
  end

  def from_error(%Praxo.Candidate.Error{} = error, extra \\ %{}) do
    labels(error.code, error.category, error.operation, extra)
  end
end
