defmodule Praxo.Spec04.Support do
  def check(true, _), do: :ok
  def check(false, message), do: raise(message)

  def fixture(name) do
    root = System.get_env("PRAXO_SPEC_ROOT") || Path.expand("../../../spec", __DIR__)
    Praxo.Json.parse!(File.read!(Path.join([root, "contract-0.4.0", name])))
  end

  def spec_root, do: System.get_env("PRAXO_SPEC_ROOT") || Path.expand("../../../spec", __DIR__)

  def merge(a, b),
    do: Map.merge(a, b, fn _, x, y -> if is_map(x) and is_map(y), do: merge(x, y), else: y end)

  def script(steps) do
    Enum.map(steps, fn step ->
      calls =
        Enum.map(step["toolCalls"] || [], fn c ->
          Praxo.Models.tool_call(c["id"], c["name"], c["arguments"] || %{})
        end)

      Praxo.Models.response(Praxo.Models.message_assistant(step["content"] || "", calls))
    end)
  end

  def error_code(%{code: code}), do: code
  def error_code(code), do: code
end
