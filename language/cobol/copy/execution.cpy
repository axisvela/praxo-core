       01 px-execution-outcome-request.
          05 px-eor-state pic x(16).
          05 px-eor-reason pic x(64).
          05 px-eor-certainty pic x(16).
          05 px-eor-effect-verified pic 9.
          05 px-eor-retry-safe pic 9.
       01 px-execution-outcome.
          05 px-out-state pic x(16).
          05 px-out-reason pic x(64).
          05 px-out-effect-certainty pic x(16).
          05 px-out-retry-authorized pic 9.
          05 px-out-valid pic 9.
       01 px-metric-label-request.
          05 px-mlr-label pic x(32).
          05 px-mlr-allowed pic 9.
       01 px-metric-labels.
          05 px-ml-code pic x(64).
          05 px-ml-category pic x(32).
          05 px-ml-operation pic x(32).

       01 px-deadline-request.
          05 px-dlr-op pic x(16).
          05 px-dlr-timeout-ms binary-long.
       01 px-deadline-result.
          05 px-dlr-status pic x(64).
          05 px-dlr-active pic 9.
          05 px-dlr-expired pic 9.
          05 px-dlr-owned pic 9.
          05 px-dlr-remaining-ms binary-long.
          05 px-dlr-current-ms pic s9(17) comp-3.
       01 px-outcome-record.
          05 px-or-run-id pic x(128).
          05 px-or-session-id pic x(128).
          05 px-or-state pic x(16).
          05 px-or-reason pic x(64).
          05 px-or-effect-certainty pic x(16).
          05 px-or-retry-authorized pic 9.
       01 px-outcome-ledger-request.
          05 px-olr-op pic x(16).
          05 px-olr-run-id pic x(128).
          05 px-olr-session-id pic x(128).
          05 px-olr-state pic x(16).
          05 px-olr-reason pic x(64).
          05 px-olr-effect-certainty pic x(16).
          05 px-olr-retry-authorized pic 9.
       01 px-outcome-ledger-result.
          05 px-olr-status pic x(64).
          05 px-olr-valid pic 9.
          05 px-olr-count binary-long.
          05 px-olr-found pic 9.
          05 px-olr-records occurs 16 times.
             10 px-olr-res-run-id pic x(128).
             10 px-olr-res-session-id pic x(128).
             10 px-olr-res-state pic x(16).
             10 px-olr-res-reason pic x(64).
             10 px-olr-res-effect-certainty pic x(16).
             10 px-olr-res-retry-authorized pic 9.
       01 px-secondary-request.
          05 px-sec-primary pic x(64).
          05 px-sec-candidate pic x(64).
          05 px-sec-count binary-long.
          05 px-sec-values occurs 8 times pic x(64).
       01 px-secondary-result.
          05 px-sec-result-count binary-long.
          05 px-sec-result-values occurs 8 times pic x(64).
       01 px-execution-record-request.
          05 px-exr-ledger-program pic x(64).
          05 px-exr-session-id pic x(128).
          05 px-exr-state pic x(16).
          05 px-exr-reason pic x(64).
          05 px-exr-primary pic x(64).
          05 px-exr-secondary-count binary-long.
          05 px-exr-secondary occurs 8 times pic x(64).
       01 px-execution-record-result.
          05 px-exr-run-id pic x(128).
          05 px-exr-status pic x(64).
          05 px-exr-result-count binary-long.
          05 px-exr-result-secondary occurs 8 times pic x(64).
