       01 px-d04-state.
          05 px-d04-s-manager-id binary-long.
          05 px-d04-s-max-depth binary-long.
          05 px-d04-s-limit-child binary-long.
          05 px-d04-s-limit-model binary-long.
          05 px-d04-s-limit-tool binary-long.
          05 px-d04-s-consumed-child binary-long.
          05 px-d04-s-consumed-model binary-long.
          05 px-d04-s-consumed-tool binary-long.
          05 px-d04-s-effects binary-long.
          05 px-d04-s-sequence binary-long.
          05 px-d04-s-paused pic 9.
          05 px-d04-s-initialized pic 9.
          05 px-d04-s-node-count binary-long.
          05 px-d04-s-nodes occurs 64 times.
             10 px-d04-n-id pic x(64).
             10 px-d04-n-parent binary-long.
             10 px-d04-n-depth binary-long.
             10 px-d04-n-tool-count binary-long.
             10 px-d04-n-tools occurs 8 times pic x(64).
             10 px-d04-n-delegable-count binary-long.
             10 px-d04-n-delegable occurs 8 times pic x(64).
             10 px-d04-n-denied-count binary-long.
             10 px-d04-n-denied occurs 8 times pic x(64).
             10 px-d04-n-cancelled pic 9.
             10 px-d04-n-policy-error pic 9.
             10 px-d04-n-policy-count binary-long.
             10 px-d04-n-policies occurs 4 times pic x(64).
          05 px-d04-s-res-count binary-long.
          05 px-d04-s-res occurs 128 times.
             10 px-d04-r-id pic x(64).
             10 px-d04-r-active pic 9.
             10 px-d04-r-node binary-long.
             10 px-d04-r-unit pic x(16).
             10 px-d04-r-tool pic x(64).
          05 px-d04-s-used-res-count binary-long.
          05 px-d04-s-used-res occurs 128 times pic x(64).
          05 px-d04-s-frozen-tool-count binary-long.
          05 px-d04-s-frozen-tools occurs 8 times.
             10 px-d04-ft-name pic x(64).
             10 px-d04-ft-program pic x(64).
          05 px-d04-s-task-count binary-long.
          05 px-d04-s-tasks occurs 32 times.
             10 px-d04-t-node binary-long.
             10 px-d04-t-state pic x(16).
             10 px-d04-t-error pic x(64).
             10 px-d04-t-output pic x(2048).
             10 px-d04-t-output-length binary-long.
             10 px-d04-t-done pic 9.
             10 px-d04-t-model-program pic x(64).
             10 px-d04-t-interrupt-program pic x(64).
             10 px-d04-t-interrupt-count binary-long.
             10 px-d04-t-interrupt-tools occurs 8 times pic x(64).
             10 px-d04-t-ud-ptr usage pointer.
          05 px-d04-s-tasks-run binary-long.
          05 px-d04-s-tasks-refused binary-long.
       01 px-d04-run-context.
          05 px-d04-c-state usage pointer.
          05 px-d04-c-node binary-long.
          05 px-d04-c-model-program pic x(64).
          05 px-d04-c-tool-count binary-long.
          05 px-d04-c-tool-names occurs 8 times pic x(64).
          05 px-d04-c-tool-programs occurs 8 times pic x(64).
          05 px-d04-c-ud-ptr usage pointer.
