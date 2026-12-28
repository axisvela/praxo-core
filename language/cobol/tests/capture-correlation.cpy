capture-correlation.
    initialize px-correlation-request px-correlation-result
    move "current" to px-corr-op
    call "praxo-execution-correlation" using px-correlation-request
        px-correlation-result
    end-call
    move px-corr-run-id to bh-corr-run(bh-corr-slot)
    move px-corr-root-run-id to bh-corr-root(bh-corr-slot)
    move px-corr-parent-run-id to bh-corr-parent(bh-corr-slot)
    move px-corr-session-id to bh-corr-session(bh-corr-slot)
    add 1 to bh-corr-count(bh-corr-slot).
