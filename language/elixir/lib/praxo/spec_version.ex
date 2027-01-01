defmodule Praxo do
  @moduledoc "PRAXO-CORE (praxocore) Elixir runtime version and bound SPEC_VERSION."

  @spec_version "0.5.0"
  @version "0.27.1"

  def spec_version, do: @spec_version

  def version, do: @version

  def current_correlation, do: Praxo.ExecutionCorrelation.current()
end
