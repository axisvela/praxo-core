       >>source format free
identification division.
program-id. praxo-candidate-validate recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "candidate-request.cpy".
01 ws-code pic x(64).
01 ws-boundary pic x(32).
01 allowed-index binary-long.
linkage section.
copy "inputs.cpy".
copy "candidate.cpy".
copy "effective.cpy".
procedure division using px-options px-candidate-controls
    px-effective-options px-candidate-failure.
    initialize px-candidate-failure px-effective-options
    move px-model-program to px-ef-model-program
    move px-tool-program to px-ef-tool-program
    move px-policy-program to px-ef-policy-program
    move px-event-program to px-ef-event-program
    move px-stream-program to px-ef-stream-program
    move px-cancel-program to px-ef-cancel-program
    move px-max-steps to px-ef-max-steps
    move px-max-tokens to px-ef-max-tokens
    move px-require-policy to px-ef-require-policy
    move px-require-tool-scope to px-ef-require-tool-scope
    move px-cand-tool-observer-program to px-ef-tool-observer
    move px-cand-after-run-program to px-ef-after-run-program
    move px-cand-after-run-program-2 to px-ef-after-run-program-2
    move px-deadline-ms to px-ef-deadline-ms
    move px-deadline-provided to px-ef-deadline-provided
    move px-outcome-ledger-program to px-ef-outcome-ledger-program
    move 0 to px-ef-scope-count
    if px-ef-model-program = spaces
        move spaces to ws-code
        move "run.validate.model" to ws-boundary
        perform classify
        goback
    end-if
    if px-ef-policy-program = spaces
        if px-cand-allow-no-policy not = 1
            or px-ef-require-policy = 1
            move spaces to ws-code
            move "run.validate.policy" to ws-boundary
            perform classify
            goback
        end-if
    end-if
    if px-cand-model-mw-count < 0
        or px-cand-model-mw-count > 4
        move spaces to ws-code
        move "run.validate" to ws-boundary
        perform classify
        goback
    end-if
    move px-cand-model-mw-count
        to px-ef-model-mw-count
    perform varying allowed-index from 1 by 1
        until allowed-index > px-cand-model-mw-count
        if px-cand-model-mw-programs(allowed-index) = spaces
            move spaces to ws-code
            move "run.validate" to ws-boundary
            perform classify
            goback
        end-if
        move px-cand-model-mw-programs(allowed-index)
            to px-ef-model-mw-programs(allowed-index)
    end-perform
    if px-cand-scope-provided = 1 and px-cand-allow-all-tools = 1
        move spaces to ws-code
        move "run.validate" to ws-boundary
        perform classify
        goback
    end-if
    if px-cand-scope-provided = 1
        if px-cand-scope-count < 0 or > 8
            move spaces to ws-code
            move "run.validate" to ws-boundary
            perform classify
            goback
        end-if
        perform varying allowed-index from 1 by 1
            until allowed-index > px-cand-scope-count
            if px-cand-scope-lengths(allowed-index) < 1
                or px-cand-scope-lengths(allowed-index) > 64
                move spaces to ws-code
                move "run.validate" to ws-boundary
                perform classify
                goback
            end-if
        end-perform
        move px-cand-scope-count to px-ef-scope-count
        perform varying allowed-index from 1 by 1
            until allowed-index > px-cand-scope-count
            move px-cand-scope-names(allowed-index)
                to px-ef-scope-names(allowed-index)
        end-perform
    else
        if px-cand-allow-all-tools not = 1
            or px-ef-require-tool-scope = 1
            move spaces to ws-code
            move "run.validate.scope" to ws-boundary
            perform classify
            goback
        end-if
        if px-cand-registered-count < 0 or > 8
            move spaces to ws-code
            move "run.validate" to ws-boundary
            perform classify
            goback
        end-if
        move px-cand-registered-count to px-ef-scope-count
        perform varying allowed-index from 1 by 1
            until allowed-index > px-cand-registered-count
            move px-cand-registered-names(allowed-index)
                to px-ef-scope-names(allowed-index)
        end-perform
    end-if
    if px-cand-require-stream = 1 and px-cand-model-streams not = 1
        move spaces to ws-code
        move "model.unsupported" to ws-boundary
        perform classify
    end-if
    goback.
classify.
    move ws-code to px-ccr-code
    move ws-boundary to px-ccr-boundary
    call "praxo-candidate-classify"
        using px-candidate-classify-request px-candidate-failure
    end-call.
end program praxo-candidate-validate.
