       01 candidate-state redefines px-user-data.
          05 cs-model-count binary-long.
          05 cs-tool-count binary-long.
          05 cs-policy-count binary-long.
          05 cs-cancel binary-long.
          05 cs-deny binary-long.
          05 cs-mode binary-long.
          05 cs-widen binary-long.
          05 cs-mutate-options binary-long.
          05 cs-tool-fail binary-long.
          05 cs-event-fail binary-long.
          05 cs-stream-fail binary-long.
          05 cs-event-count binary-long.
          05 cs-event-kind occurs 10 times pic x(32).
          05 cs-stream-count binary-long.
          05 cs-last-tool pic x(64).
          05 cs-options-pointer usage pointer.
          05 cs-controls-pointer usage pointer.
          05 cs-corr-slot binary-long.
          05 cs-corr-count occurs 6 times binary-long.
          05 cs-corr occurs 6 times.
             10 cs-corr-run pic x(128).
             10 cs-corr-root pic x(128).
             10 cs-corr-parent pic x(128).
             10 cs-corr-session pic x(128).
