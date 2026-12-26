       01 s04h-context.
          05 hm-mode binary-long.
          05 hm-tool-name pic x(64).
          05 hm-policy-deny pic 9.
          05 hm-model-calls binary-long.
          05 hm-model-seq binary-long.
          05 hm-tool-calls binary-long.
          05 hm-tool-effects binary-long.
          05 hm-last-tool pic x(64).
          05 mc-scenario pic x(32).
          05 mc-owned-default binary-long.
          05 mc-cap-count binary-long.
          05 mc-caps occurs 8 times pic x(32).
          05 hc-trace-count binary-long.
          05 hc-trace occurs 32 times pic x(64).
          05 hc-open-count binary-long.
          05 hc-close-count binary-long.
          05 hc-ext-plan-count binary-long.
          05 hc-ext-install-count binary-long.
          05 hc-ext-activate-count binary-long.
          05 hc-ext-cleanup-count binary-long.
          05 hc-fail-open-id pic x(64).
          05 hc-fail-partial-owned pic 9.
          05 hc-fail-close pic 9.
          05 hc-ext-plan-missing pic 9.
          05 hc-fail-activate pic 9.
