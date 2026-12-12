       01 px-pc-request.
          05 px-pc-operation pic x(8).
          05 px-pc-text pic x(32768).
          05 px-pc-text-length binary-long.
          05 px-pc-known-program pic x(32).
          05 px-pc-tool-name pic x(256).
       01 px-pc-response.
          05 px-pc-status binary-long.
          05 px-pc-code pic x(32).
          05 px-pc-path pic x(64).
          05 px-pc-local-id pic x(256).
          05 px-pc-app-name pic x(256).
          05 px-pc-app-description pic x(512).
          05 px-pc-model-id pic x(256).
          05 px-pc-log-level pic x(32).
          05 px-pc-profile-mode pic x(32).
          05 px-pc-profile-effort pic x(32).
          05 px-pc-tool-count binary-long.
          05 px-pc-tool occurs 64 times pic x(256).
          05 px-pc-allowed pic x.
