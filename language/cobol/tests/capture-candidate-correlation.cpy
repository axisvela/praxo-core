capture-candidate-correlation.
    initialize px-correlation-request px-correlation-result
    move "current" to px-corr-op
    call "praxo-execution-correlation" using px-correlation-request
        px-correlation-result
    end-call
    move px-corr-run-id to cs-corr-run(cs-corr-slot)
    move px-corr-root-run-id to cs-corr-root(cs-corr-slot)
    move px-corr-parent-run-id to cs-corr-parent(cs-corr-slot)
    move px-corr-session-id to cs-corr-session(cs-corr-slot)
    add 1 to cs-corr-count(cs-corr-slot).
