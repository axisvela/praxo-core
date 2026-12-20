       01 px-effective-options.
          05 px-ef-model-program pic x(64).
          05 px-ef-tool-program pic x(64).
          05 px-ef-policy-program pic x(64).
          05 px-ef-event-program pic x(64).
          05 px-ef-stream-program pic x(64).
          05 px-ef-cancel-program pic x(64).
          05 px-ef-after-run-program pic x(64).
          05 px-ef-after-run-program-2 pic x(64).
          05 px-ef-tool-observer pic x(64).
          05 px-ef-max-steps binary-long.
          05 px-ef-max-tokens pic s9(15) comp-3.
          05 px-ef-require-policy pic 9.
          05 px-ef-require-tool-scope pic 9.
          05 px-ef-model-mw-count binary-long.
          05 px-ef-model-mw-programs occurs 4 times pic x(64).
          05 px-ef-scope-count binary-long.
          05 px-ef-scope-names occurs 8 times pic x(64).
          05 px-ef-deadline-ms binary-long.
          05 px-ef-deadline-provided pic 9.
          05 px-ef-outcome-ledger-program pic x(64).
