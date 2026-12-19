defprotocol Praxo.SpecProvider do
  @fallback_to_any true
  def spec(tool)
end

defimpl Praxo.SpecProvider, for: Praxo.Tool do
  def spec(tool) do
    Praxo.Models.tool_spec(tool.name, tool.description, tool.parameters, Map.get(tool, :risk))
  end
end

defimpl Praxo.SpecProvider, for: Any do
  def spec(tool) when is_map(tool) do
    provider = Map.get(tool, :spec)

    cond do
      is_function(provider, 0) ->
        provider.()

      is_function(provider, 1) ->
        provider.(tool)

      true ->
        Praxo.Models.tool_spec(
          Map.get(tool, :name, ""),
          Map.get(tool, :description, ""),
          Map.get(tool, :parameters),
          Map.get(tool, :risk)
        )
    end
  end

  def spec(_tool), do: raise(ArgumentError, "tool must be a map or struct")
end
