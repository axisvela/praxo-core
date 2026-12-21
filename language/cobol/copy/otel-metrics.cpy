       01 px-otel-metrics-request.
          05 px-otel-metrics-transport pic x(64).
          05 px-otel-metrics-endpoint pic x(512).
          05 px-otel-metrics-service-name pic x(128).
          05 px-otel-metrics-nanos pic 9(19).
          05 px-otel-metrics-label-count binary-long.
          05 px-otel-metrics-labels occurs 16 times.
             10 px-otel-metrics-label-key pic x(64).
             10 px-otel-metrics-label-value pic x(128).
       01 px-otel-metrics-result.
          05 px-otel-metrics-output pic x(16384).
          05 px-otel-metrics-output-length binary-long.
          05 px-otel-metrics-error-body pic x(512).
          05 px-otel-metrics-err-length binary-long.
