       01 px-c04-hook-request.
          05 px-c04h-op pic x(16).
          05 px-c04h-id pic x(64).
          05 px-c04h-binding pic x(64).
          05 px-c04h-index binary-long.
          05 px-c04h-count binary-long.
          05 px-c04h-unit pic x(16).
          05 px-c04h-tool pic x(64).
       01 px-c04-hook-response.
          05 px-c04hr-status pic x(64).
          05 px-c04hr-found pic 9.
          05 px-c04hr-owned pic 9.
          05 px-c04hr-resource binary-long.
          05 px-c04hr-skip pic 9.
          05 px-c04hr-server-id pic x(64).
          05 px-c04hr-binding-id pic x(64).
          05 px-c04hr-cap-count binary-long.
          05 px-c04hr-caps occurs 8 times pic x(32).
