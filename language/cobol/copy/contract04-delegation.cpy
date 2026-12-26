       01 px-d04-request.
          05 px-d04-op pic x(16).
          05 px-d04-config-text pic x(8192).
          05 px-d04-config-length binary-long.
          05 px-d04-max-depth binary-long.
          05 px-d04-max-depth-valid binary-long.
          05 px-d04-limit-child binary-long.
          05 px-d04-limit-model binary-long.
          05 px-d04-limit-tool binary-long.
          05 px-d04-limits-valid binary-long.
          05 px-d04-tools-count binary-long.
          05 px-d04-tools occurs 8 times pic x(64).
          05 px-d04-delegable-count binary-long.
          05 px-d04-delegable occurs 8 times pic x(64).
          05 px-d04-ceiling-count binary-long.
          05 px-d04-ceiling occurs 8 times pic x(64).
          05 px-d04-denied-count binary-long.
          05 px-d04-denied occurs 8 times pic x(64).
          05 px-d04-policy-error pic 9.
          05 px-d04-root-policy-program pic x(64).
          05 px-d04-tool-programs-count binary-long.
          05 px-d04-tool-programs occurs 8 times pic x(64).
          05 px-d04-parent-id pic x(64).
          05 px-d04-parent-manager binary-long.
          05 px-d04-id pic x(64).
          05 px-d04-step-tool-count binary-long.
          05 px-d04-step-tools occurs 8 times pic x(64).
          05 px-d04-step-denied-count binary-long.
          05 px-d04-step-denied occurs 8 times pic x(64).
          05 px-d04-unit pic x(16).
          05 px-d04-tool pic x(64).
          05 px-d04-reservation pic x(64).
          05 px-d04-reset-flag pic 9.
          05 px-d04-child-policy-program pic x(64).
          05 px-d04-model-program pic x(64).
          05 px-d04-inner-tool-program pic x(64).
          05 px-d04-prompt pic x(2048).
          05 px-d04-prompt-length binary-long.
          05 px-d04-task-index binary-long.
          05 px-d04-inner-ud-ptr usage pointer.
          05 px-d04-action-input pic x(2048).
          05 px-d04-action-input-length binary-long.
          05 px-d04-policy-ud pic x(4096).
          05 px-d04-interrupt-program pic x(64).
          05 px-d04-interrupt-count binary-long.
          05 px-d04-interrupt-tools occurs 8 times pic x(64).
       01 px-d04-response.
          05 px-d04-status pic x(64).
          05 px-d04-outcome pic x(64).
          05 px-d04-manager-id binary-long.
          05 px-d04-node-index binary-long.
          05 px-d04-depth binary-long.
          05 px-d04-consumed-child binary-long.
          05 px-d04-consumed-model binary-long.
          05 px-d04-consumed-tool binary-long.
          05 px-d04-effects binary-long.
          05 px-d04-run-error pic x(64).
          05 px-d04-run-output pic x(2048).
          05 px-d04-run-steps binary-long.
          05 px-d04-task-index-out binary-long.
          05 px-d04-task-ok pic 9.
          05 px-d04-task-done pic 9.
          05 px-d04-task-state pic x(16).
