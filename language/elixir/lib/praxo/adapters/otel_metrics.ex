defmodule Praxo.OtelMetrics do
  @moduledoc "OpenTelemetry OTLP/HTTP failure metric projection with bounded labels."

  defstruct endpoint: "http://127.0.0.1:4318/v1/metrics",
            service_name: "praxo-core",
            transport: nil

  def new(opts \\ []) do
    %__MODULE__{
      endpoint: Keyword.get(opts, :endpoint, "http://127.0.0.1:4318/v1/metrics"),
      service_name: Keyword.get(opts, :service_name, "praxo-core"),
      transport: Keyword.get(opts, :transport)
    }
  end

  def record_failure(%__MODULE__{} = metrics, labels) when is_map(labels) do
    bounded = validate_labels(labels)
    nanos = System.system_time(:nanosecond)
    stamp = Integer.to_string(nanos)

    attributes = [
      attribute("code", bounded["code"]),
      attribute("category", bounded["category"]),
      attribute("operation", bounded["operation"])
    ]

    payload = %{
      "resourceMetrics" => [
        %{
          "resource" => %{
            "attributes" => [attribute("service.name", metrics.service_name)]
          },
          "scopeMetrics" => [
            %{
              "scope" => %{"name" => "praxo-core"},
              "metrics" => [
                %{
                  "name" => "praxo.execution.failures",
                  "description" => "Execution failures with bounded classification labels",
                  "unit" => "{failure}",
                  "sum" => %{
                    "dataPoints" => [
                      %{
                        "attributes" => attributes,
                        "startTimeUnixNano" => stamp,
                        "timeUnixNano" => stamp,
                        "asInt" => "1"
                      }
                    ],
                    "aggregationTemporality" => 2,
                    "isMonotonic" => true
                  }
                }
              ]
            }
          ]
        }
      ]
    }

    request = %{
      method: "POST",
      url: metrics.endpoint,
      headers: %{"content-type" => "application/json"},
      body: Praxo.Json.encode(payload)
    }

    case send_request(metrics, request) do
      {:ok, status, _body} when status in 200..299 ->
        metrics

      {:ok, status, body} ->
        bounded_body =
          (body || "")
          |> to_string()
          |> String.slice(0, 512)
          |> String.trim()

        raise Praxo.Error,
          code: "OTEL_HTTP",
          message: "otel: HTTP #{status}: #{bounded_body}"

      {:error, reason} ->
        raise Praxo.Error,
          code: "OTEL_HTTP",
          message: "otel: #{inspect(reason)}"
    end
  end

  def record_failure(%__MODULE__{}, _labels) do
    raise ArgumentError, "execution: metric labels must be a map"
  end

  defp validate_labels(labels) do
    allowed = ["code", "category", "operation"]

    Enum.each(Map.keys(labels), fn key ->
      unless key in allowed do
        raise ArgumentError, "execution: unbounded metric label: #{key}"
      end
    end)

    Enum.reduce(allowed, %{}, fn field, acc ->
      case Map.fetch(labels, field) do
        {:ok, value} when is_binary(value) and value != "" ->
          Map.put(acc, field, value)

        _ ->
          raise ArgumentError, "execution: missing metric label: #{field}"
      end
    end)
  end

  defp attribute(key, value) do
    %{"key" => key, "value" => %{"stringValue" => to_string(value)}}
  end

  defp send_request(%{transport: transport}, request) when is_function(transport, 1) do
    transport.(request)
  end

  defp send_request(_metrics, request) do
    :inets.start()
    :ssl.start()

    headers =
      Enum.map(request.headers, fn {key, value} ->
        {String.to_charlist(key), String.to_charlist(value)}
      end)

    case :httpc.request(
           :post,
           {String.to_charlist(request.url), headers, ~c"application/json", request.body},
           [timeout: 30_000, connect_timeout: 30_000, autoredirect: false],
           [body_format: :binary, max_body_size: 16 * 1024 * 1024]
         ) do
      {:ok, {{_, status, _}, _, body}} -> {:ok, status, body}
      {:error, reason} -> {:error, reason}
    end
  end
end
