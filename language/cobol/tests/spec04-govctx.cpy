       01 s04g-context.
          05 g-script-count binary-long.
          05 g-script-pos binary-long.
          05 g-script occurs 8 times.
             10 gs-content pic x(256).
             10 gs-content-len binary-long.
             10 gs-in-tok binary-long.
             10 gs-out-tok binary-long.
             10 gs-call-count binary-long.
             10 gs-calls occurs 4 times.
                15 gc-id pic x(32).
                15 gc-name pic x(64).
                15 gc-args pic x(1024).
                15 gc-args-len binary-long.
          05 g-deny-count binary-long.
          05 g-deny-tools occurs 8 times pic x(64).
          05 g-allow-count binary-long.
          05 g-allow-values occurs 8 times pic x(128).
          05 g-path-count binary-long.
          05 g-path-keys occurs 4 times pic x(64).
          05 g-error-tool pic x(64).
          05 g-last-authorized pic x(64).
          05 g-patch pic x(2048).
          05 g-patch-len binary-long.
          05 g-deep-patch pic x(2048).
          05 g-deep-patch-len binary-long.
          05 g-rename pic x(64).
          05 g-interrupt-tool pic x(64).
          05 g-interrupt-mode pic x(16).
          05 g-interrupt-args pic x(1024).
          05 g-interrupt-args-len binary-long.
          05 g-cb-patch pic x(1024).
          05 g-cb-patch-len binary-long.
          05 g-inv-count binary-long.
          05 g-inv-args occurs 32 times pic x(1024).
          05 g-inv-args-len occurs 32 times binary-long.
          05 g-inv-names occurs 32 times pic x(64).
          05 g-ev-count binary-long.
          05 g-ev-kinds occurs 64 times pic x(32).
          05 g-hist-count binary-long.
          05 g-hist-names occurs 8 times pic x(64).
          05 g-hist-args occurs 8 times pic x(1024).
          05 g-hist-args-len occurs 8 times binary-long.
