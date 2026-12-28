defmodule Praxo.ExecutionCorrelation do
  defstruct run_id: "", root_run_id: "", parent_run_id: "", session_id: ""

  def current do
    Process.get(:praxo_execution_correlation)
  end
end
