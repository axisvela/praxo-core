defmodule Praxo.Contract04.Agent do
  alias Praxo.Candidate.{Options, Runner}

  def new(model, attributes \\ []) do
    struct!(Options, Keyword.put(attributes, :model, model))
  end

  def all_registered(%Options{} = options), do: Options.all_registered_tools(options)

  def run(%Options{} = options, session, prompt), do: Runner.run(options, session, prompt)
end
