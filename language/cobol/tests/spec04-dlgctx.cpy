       01 s04d-context.
          05 d-model-a-calls binary-long.
          05 d-model-b-calls binary-long.
          05 d-model-c-calls binary-long.
          05 d-model-seq binary-long.
          05 d-tool-read-calls binary-long.
          05 d-tool-orig-calls binary-long.
          05 d-tool-repl-calls binary-long.
          05 d-inner-exec-count binary-long.
          05 d-inner-fail-model pic 9.
          05 d-cancel-on-model pic 9.
          05 d-cancel-root-id pic x(64).
          05 d-observed-state pic x(16).
          05 d-observed-done pic 9.
          05 d-mgr-state-ptr usage pointer.
          05 d-script-mode binary-long.
          05 d-static-content pic x(128).
          05 d-final-text pic x(128).
          05 d-tool-name-to-call pic x(64).
          05 d-tool-args pic x(512).
          05 d-tool-args-len binary-long.
