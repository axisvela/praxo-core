defmodule Praxo.Error do
  defexception code: nil, message: nil, secondary_errors: []

  @impl true
  def message(%{message: message}), do: message

  def secondary_errors(%__MODULE__{secondary_errors: errors}), do: errors || []

  def attach_secondary(%__MODULE__{} = error, secondary) do
    Praxo.Execution.attach_secondary(error, secondary)
  end
end
