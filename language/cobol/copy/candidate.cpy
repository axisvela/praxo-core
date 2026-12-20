       01 px-candidate-controls.
          05 px-cand-scope-provided pic 9.
          05 px-cand-scope-count binary-long.
          05 px-cand-scope-names occurs 8 times pic x(64).
          05 px-cand-scope-lengths occurs 8 times binary-long.
          05 px-cand-allow-no-policy pic 9.
          05 px-cand-allow-all-tools pic 9.
          05 px-cand-registered-count binary-long.
          05 px-cand-registered-names occurs 8 times pic x(64).
          05 px-cand-require-stream pic 9.
          05 px-cand-model-streams pic 9.
          05 px-cand-model-mw-count binary-long.
          05 px-cand-model-mw-programs occurs 4 times pic x(64).
          05 px-cand-tool-observer-program pic x(64).
          05 px-cand-after-run-program pic x(64).
          05 px-cand-after-run-program-2 pic x(64).
       01 px-candidate-failure.
          05 px-cand-code pic x(64).
          05 px-cand-category pic x(32).
          05 px-cand-operation pic x(32).
          05 px-cand-cause pic x(64).
          05 px-cand-preserved pic 9.
          05 px-cand-secondary-count binary-long.
          05 px-cand-secondary-errors occurs 8 times pic x(64).
       01 px-candidate-projection.
          05 px-proj-code pic x(64).
          05 px-proj-category pic x(32).
          05 px-proj-operation pic x(32).
       01 px-candidate-tool-observation.
          05 px-obs-call-id pic x(64).
          05 px-obs-call-name pic x(64).
          05 px-obs-output pic x(2048).
          05 px-obs-output-length binary-long.
          05 px-obs-error-code pic x(64).
          05 px-obs-error-category pic x(32).
          05 px-obs-error-operation pic x(32).
          05 px-obs-error-cause pic x(64).
          05 px-obs-succeeded pic 9.
