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
