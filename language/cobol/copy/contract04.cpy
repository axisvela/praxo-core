       01 px-c04-request.
          05 px-c04-op pic x(16).
          05 px-c04-text pic x(32768).
          05 px-c04-text-length binary-long.
          05 px-c04-allow-no-policy pic 9.
          05 px-c04-installed-contract pic x(16).
          05 px-c04-expected-contract pic x(16).
          05 px-c04-max-steps-ceiling binary-long.
          05 px-c04-model-program pic x(64).
          05 px-c04-tool-program pic x(64).
          05 px-c04-policy-program pic x(64).
          05 px-c04-host-caps-provided pic 9.
          05 px-c04-host-cap-count binary-long.
          05 px-c04-host-caps occurs 8 times pic x(64).
          05 px-c04-mcp-mode pic x(16).
          05 px-c04-mcp-hook-program pic x(64).
          05 px-c04-mcp-borrowed-count binary-long.
          05 px-c04-mcp-borrowed occurs 8 times pic x(64).
          05 px-c04-ext-supported pic 9.
          05 px-c04-ext-hook-program pic x(64).
          05 px-c04-open-timeout binary-long.
          05 px-c04-cleanup-timeout binary-long.
          05 px-c04-prompt pic x(2048).
          05 px-c04-prompt-length binary-long.
       01 px-c04-response.
          05 px-c04-status pic x(64).
          05 px-c04-primary-code pic x(48).
          05 px-c04-primary-stage pic x(16).
          05 px-c04-diag-count binary-long.
          05 px-c04-diags occurs 16 times.
             10 px-c04-d-stage pic x(16).
             10 px-c04-d-code pic x(48).
          05 px-c04-cleanup-count binary-long.
          05 px-c04-cleanup occurs 16 times.
             10 px-c04-cl-stage pic x(16).
             10 px-c04-cl-code pic x(48).
          05 px-c04-skipped-mcp-count binary-long.
          05 px-c04-skipped-mcp occurs 8 times pic x(64).
          05 px-c04-skipped-ext-count binary-long.
          05 px-c04-skipped-ext occurs 8 times pic x(64).
          05 px-c04-mcp-count binary-long.
          05 px-c04-mcp-open-count binary-long.
          05 px-c04-ext-count binary-long.
          05 px-c04-ext-active-count binary-long.
          05 px-c04-revision pic x(64).
          05 px-c04-digest pic x(64).
          05 px-c04-scope-mode pic x(16).
          05 px-c04-scope-count binary-long.
          05 px-c04-scope-names occurs 8 times pic x(64).
          05 px-c04-max-steps binary-long.
          05 px-c04-policy-present pic 9.
          05 px-c04-model-resolved pic x(64).
          05 px-c04-policy-resolved pic x(64).
          05 px-c04-tool-count binary-long.
          05 px-c04-tools occurs 8 times pic x(64).
          05 px-c04-run-error pic x(64).
          05 px-c04-run-output pic x(2048).
          05 px-c04-run-steps binary-long.
       01 px-c04-state.
          05 px-c04s-assembled pic 9.
          05 px-c04s-closed pic 9.
          05 px-c04s-primary-code pic x(48).
          05 px-c04s-revision pic x(64).
          05 px-c04s-digest pic x(64).
          05 px-c04s-model-program pic x(64).
          05 px-c04s-tool-program pic x(64).
          05 px-c04s-policy-program pic x(64).
          05 px-c04s-policy-present pic 9.
          05 px-c04s-allow-no-policy pic 9.
          05 px-c04s-scope-mode pic x(16).
          05 px-c04s-scope-count binary-long.
          05 px-c04s-scope-names occurs 8 times pic x(64).
          05 px-c04s-max-steps binary-long.
          05 px-c04s-tool-count binary-long.
          05 px-c04s-tool-names occurs 8 times pic x(64).
          05 px-c04s-mcp-hook-program pic x(64).
          05 px-c04s-ext-hook-program pic x(64).
          05 px-c04s-mcp-count binary-long.
          05 px-c04s-mcp occurs 8 times.
             10 px-c04s-mcp-id pic x(64).
             10 px-c04s-mcp-binding pic x(64).
             10 px-c04s-mcp-owned pic 9.
             10 px-c04s-mcp-closed pic 9.
             10 px-c04s-mcp-opened pic 9.
          05 px-c04s-ext-count binary-long.
          05 px-c04s-ext occurs 8 times.
             10 px-c04s-ext-id pic x(64).
             10 px-c04s-ext-installed pic 9.
             10 px-c04s-ext-cleaned pic 9.
          05 px-c04s-cleanup-count binary-long.
          05 px-c04s-cleanup occurs 16 times.
             10 px-c04s-cl-stage pic x(16).
             10 px-c04s-cl-code pic x(48).
       01 px-c04-hook-state.
          05 px-c04-hook-trace-count binary-long.
          05 px-c04-hook-trace occurs 32 times pic x(64).
          05 px-c04-hook-open-count binary-long.
          05 px-c04-hook-close-count binary-long.
          05 px-c04-hook-ext-install-count binary-long.
          05 px-c04-hook-ext-activate-count binary-long.
          05 px-c04-hook-ext-cleanup-count binary-long.
