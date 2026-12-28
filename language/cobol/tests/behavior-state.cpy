       01 behavior-state redefines px-user-data.
          05 bh-mode binary-long.
          05 bh-model-count binary-long.
          05 bh-tool-count binary-long.
          05 bh-other-count binary-long.
          05 bh-before-run-count binary-long.
          05 bh-after-run-count binary-long.
          05 bh-before-tool-count binary-long.
          05 bh-tool-policy-count binary-long.
          05 bh-event-count binary-long.
          05 bh-order-count binary-long.
          05 bh-cancel binary-long.
          05 bh-stream-count binary-long.
          05 bh-batch-count binary-long.
          05 bh-batch-max binary-long.
          05 bh-batch-tool-count binary-long.
          05 bh-batch-last-name pic x(64).
          05 bh-last-input-length binary-long.
          05 bh-last-name pic x(64).
          05 bh-last-input pic x(256).
          05 bh-order occurs 16 times pic x(32).
          05 bh-event-types occurs 16 times pic x(32).
          05 bh-policy-names occurs 4 times pic x(64).
          05 bh-policy-args occurs 4 times pic x(64).
          05 bh-corr-slot binary-long.
          05 bh-corr-count occurs 7 times binary-long.
          05 bh-corr occurs 7 times.
             10 bh-corr-run pic x(64).
             10 bh-corr-root pic x(64).
             10 bh-corr-parent pic x(64).
             10 bh-corr-session pic x(64).
