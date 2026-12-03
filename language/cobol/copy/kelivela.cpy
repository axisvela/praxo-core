       01 px-kelivela-options.
          05 px-kelivela-endpoint pic x(512).
          05 px-kelivela-endpoint-length binary-long.
          05 px-kelivela-token pic x(256).
          05 px-kelivela-token-length binary-long.
          05 px-kelivela-template-id pic x(64).
          05 px-kelivela-template-version pic x(64).
          05 px-kelivela-ttl-seconds binary-long.
          05 px-kelivela-cleanup pic x(16).
          05 px-kelivela-transport-program pic x(64).
          05 px-kelivela-operation pic x(16).
          05 px-kelivela-sandbox-id pic x(128).
          05 px-kelivela-sandbox-id-length binary-long.
          05 px-kelivela-path pic x(512).
          05 px-kelivela-path-length binary-long.
          05 px-kelivela-content pic x(16384).
          05 px-kelivela-content-length binary-long.
          05 px-kelivela-command pic x(2048).
          05 px-kelivela-command-length binary-long.
          05 px-kelivela-idempotency-key pic x(128).
          05 px-kelivela-request-key-length binary-long.
          05 px-kelivela-timeout-ms binary-long.
          05 px-kelivela-user-data pic x(4096).
       01 px-kelivela-result.
          05 px-kelivela-output pic x(32768).
          05 px-kelivela-output-length binary-long.
          05 px-kelivela-content-out pic x(16384).
          05 px-kelivela-content-out-length binary-long.
          05 px-kelivela-id-out pic x(128).
          05 px-kelivela-id-out-length binary-long.
