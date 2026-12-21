defmodule Praxo.PiiRedactedSink do
  defstruct target: nil, redactor: nil

  def new(target, redactor \\ nil) do
    %__MODULE__{target: target, redactor: redactor}
  end

  def redact(event, redactor \\ nil) do
    case Map.get(event, :data) do
      data when data in [nil, :null] ->
        event

      data ->
        redact =
          if is_function(redactor, 1) do
            redactor
          else
            &Praxo.Middleware.redact_value/1
          end

        %{event | data: Praxo.Middleware.redact_event_value(data, redact)}
    end
  end
end
