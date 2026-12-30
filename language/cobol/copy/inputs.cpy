       01 px-options.
          05 px-model-program pic x(64).
          05 px-tool-program pic x(64).
          05 px-policy-program pic x(64).
          05 px-require-policy pic 9.
          05 px-event-program pic x(64).
          05 px-max-steps binary-long.
          05 px-max-tokens pic s9(15) comp-3.
          05 px-before-run-program pic x(64).
          05 px-before-run-program-2 pic x(64).
          05 px-before-tool-program pic x(64).
          05 px-after-run-program pic x(64).
          05 px-after-run-program-2 pic x(64).
          05 px-cancel-program pic x(64).
          05 px-stream-program pic x(64).
          05 px-tool-batch-program pic x(64).
          05 px-max-parallel-tools binary-long.
          05 px-allowed-tool-count binary-long.
          05 px-allowed-tools occurs 8 times pic x(64).
          05 px-require-tool-scope pic 9.
          05 px-interrupt-program pic x(64).
          05 px-interrupt-count binary-long.
          05 px-interrupt-tools occurs 8 times pic x(64).
          05 px-deadline-ms binary-long.
          05 px-deadline-provided pic 9.
          05 px-outcome-ledger-program pic x(64).
       01 px-session.
          copy "history.cpy".
       01 px-prompt.
          05 px-prompt-text pic x(2048).
          05 px-prompt-length binary-long.
       01 px-result.
          05 px-result-output pic x(2048).
          05 px-result-length binary-long.
          05 px-result-steps binary-long.
          05 px-result-input-tokens pic s9(15) comp-3.
          05 px-result-output-tokens pic s9(15) comp-3.
          05 px-result-error pic x(64).
          05 px-result-secondary-count binary-long.
          05 px-result-secondary-errors occurs 8 times pic x(64).
          05 px-result-error-message pic x(256).
          05 px-result-run-id pic x(128).
       01 px-user-data pic x(4096).
