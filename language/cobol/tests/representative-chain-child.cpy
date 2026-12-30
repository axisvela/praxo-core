       01 ch-options.
          05 ch-model-program pic x(64).
          05 ch-tool-program pic x(64).
          05 ch-policy-program pic x(64).
          05 ch-require-policy pic 9.
          05 ch-event-program pic x(64).
          05 ch-max-steps binary-long.
          05 ch-max-tokens pic s9(15) comp-3.
          05 ch-before-run-program pic x(64).
          05 ch-before-run-program-2 pic x(64).
          05 ch-before-tool-program pic x(64).
          05 ch-after-run-program pic x(64).
          05 ch-after-run-program-2 pic x(64).
          05 ch-cancel-program pic x(64).
          05 ch-stream-program pic x(64).
          05 ch-tool-batch-program pic x(64).
          05 ch-max-parallel-tools binary-long.
          05 ch-allowed-tool-count binary-long.
          05 ch-allowed-tools occurs 8 times pic x(64).
          05 ch-require-tool-scope pic 9.
          05 ch-interrupt-program pic x(64).
          05 ch-interrupt-count binary-long.
          05 ch-interrupt-tools occurs 8 times pic x(64).
          05 ch-deadline-ms binary-long.
          05 ch-deadline-provided pic 9.
          05 ch-outcome-ledger-program pic x(64).
       01 ch-session.
          copy "history.cpy" replacing leading ==px-== by ==ch-==.
       01 ch-prompt.
          05 ch-prompt-text pic x(2048).
          05 ch-prompt-length binary-long.
       01 ch-result.
          05 ch-result-output pic x(2048).
          05 ch-result-length binary-long.
          05 ch-result-steps binary-long.
          05 ch-result-input-tokens pic s9(15) comp-3.
          05 ch-result-output-tokens pic s9(15) comp-3.
          05 ch-result-error pic x(64).
          05 ch-result-secondary-count binary-long.
          05 ch-result-secondary-errors occurs 8 times pic x(64).
          05 ch-result-error-message pic x(256).
          05 ch-result-run-id pic x(128).
