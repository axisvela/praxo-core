       01 execution-state redefines px-user-data.
          05 ex-mode binary-long.
          05 ex-model-count binary-long.
          05 ex-tool-count binary-long.
          05 ex-policy-count binary-long.
          05 ex-cancel-after binary-long.
          05 ex-cancel-flag binary-long.
          05 ex-middleware-count binary-long.
          05 ex-middleware-order occurs 8 times pic x(16).
          05 ex-tool-fail binary-long.
          05 ex-observer-count binary-long.
          05 ex-observer-name occurs 4 times pic x(16).
          05 ex-observer-ok occurs 4 times pic 9.
          05 ex-observer-code occurs 4 times pic x(64).
          05 ex-cleanup-count binary-long.
          05 ex-cleanup-fail binary-long.
          05 ex-event-count binary-long.
          05 ex-event-kind occurs 10 times pic x(32).
          05 ex-event-fail-kind pic x(32).
          05 ex-stream-count binary-long.
          05 ex-stream-kind occurs 8 times pic x(16).
          05 ex-stream-step occurs 8 times binary-long.
          05 ex-stream-data occurs 8 times pic x(128).
          05 ex-stream-data-length occurs 8 times binary-long.
          05 ex-stream-fail-projection binary-long.
          05 ex-subject-count binary-long.
          05 ex-subject occurs 8 times pic x(16).
          05 ex-history-call-id pic x(64).
          05 ex-history-call-name pic x(64).
          05 ex-history-call-input pic x(128).
          05 ex-history-call-input-length binary-long.
          05 ex-history-tool-call-id pic x(64).
          05 ex-proposal-id pic x(64).
          05 ex-proposal-name pic x(64).
          05 ex-proposal-input pic x(128).
          05 ex-proposal-input-length binary-long.
