       >>source format free
identification division.
program-id. praxo-contract04-config recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "api.cpy".
copy "contract04-sha256.cpy".
copy "candidate.cpy".
01 px-c04-lifecycle-request.
   05 px-c04l-op pic x(16).
01 ws-i binary-long.
01 ws-str pic x(1024).
01 ws-stage pic x(16).
01 ws-code pic x(48).
01 ws-revision-buffer pic x(64).
01 ws-digest-buffer pic x(64).
linkage section.
copy "contract04.cpy".
01 px-c04-user-data pic x(4096).
procedure division using px-c04-request px-c04-response
    px-c04-state px-c04-user-data.
    initialize px-c04-response
    evaluate px-c04-op
        when "VALIDATE"
            call "praxo-contract04-validate" using px-c04-request
                px-c04-response end-call
            goback
        when "ASSEMBLE" perform assemble
        when "RUN" perform run-handle
        when "CLOSE" perform close-handle
        when other
            move "AGENT_INVALID_OPTIONS" to px-c04-status
    end-evaluate
    goback.
add-diag.
    if px-c04-diag-count < 16
        add 1 to px-c04-diag-count
        move ws-stage to px-c04-d-stage(px-c04-diag-count)
        move ws-code to px-c04-d-code(px-c04-diag-count)
        if px-c04-primary-code = spaces
            move ws-stage to px-c04-primary-stage
            move ws-code to px-c04-primary-code
        end-if
    end-if.
call-lifecycle.
    call "praxo-contract04-lifecycle" using
        px-c04-lifecycle-request px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call.
fail-assemble.
    if px-c04-primary-code = spaces and px-c04-diag-count > 0
        move px-c04-d-code(1) to px-c04-primary-code
        move px-c04-d-stage(1) to px-c04-primary-stage
    end-if
    move px-c04-primary-code to px-c04-status
    move px-c04-status to px-c04s-primary-code
    move 0 to px-c04s-assembled
    goback.
compute-digest.
    move spaces to px-c04-sha-request
    move px-c04-text to px-c04-sha-in
    move px-c04-text-length to px-c04-sha-in-len
    call "praxo-contract04-sha256" using px-c04-sha-request
        px-c04-sha-response end-call
    move px-c04-sha-hex to ws-revision-buffer
    call "praxo-contract04-sha256" using px-c04-sha-request
        px-c04-sha-response end-call
    move px-c04-sha-hex to ws-digest-buffer.

assemble.
    initialize px-c04-state
    move 0 to px-c04s-assembled px-c04s-closed
    move "0.4.0" to px-c04-expected-contract
    call "praxo-contract04-validate" using px-c04-request
        px-c04-response end-call
    if px-c04-diag-count > 0
        perform fail-assemble
    end-if
    move px-c04-installed-contract to ws-str
    if function trim(ws-str) = spaces
        move "0.4.0" to ws-str
    end-if
    if function trim(ws-str) not = "0.4.0"
        move "semantics" to ws-stage
        move "CONFIG_CONTRACT_UNSUPPORTED" to ws-code
        perform add-diag
        perform fail-assemble
    end-if
    if px-c04-open-timeout < 0 or px-c04-cleanup-timeout < 0
        move "binding" to ws-stage
        move "CONFIG_BINDING_UNRESOLVED" to ws-code
        perform add-diag
        perform fail-assemble
    end-if
    call "praxo-contract04-preflight" using px-c04-request
        px-c04-response px-c04-state px-c04-user-data end-call
    if px-c04-primary-code not = spaces
        perform fail-assemble
    end-if
    move "OPEN" to px-c04l-op
    perform call-lifecycle
    if px-c04-primary-code not = spaces
        move "CLEANUP" to px-c04l-op
        perform call-lifecycle
        perform fail-assemble
    end-if
    move "INSTALL" to px-c04l-op
    perform call-lifecycle
    if px-c04-primary-code not = spaces
        move "CLEANUP" to px-c04l-op
        perform call-lifecycle
        perform fail-assemble
    end-if
    perform compute-digest
    move ws-revision-buffer to px-c04-revision px-c04s-revision
    move ws-digest-buffer to px-c04-digest px-c04s-digest
    move 1 to px-c04s-assembled
    move 0 to px-c04s-closed
    move spaces to px-c04-status
    move spaces to px-c04s-primary-code.
run-handle.
    initialize px-options px-session px-prompt px-result
    initialize px-candidate-controls px-candidate-failure
    if px-c04s-assembled not = 1 or px-c04s-closed = 1
        move "AGENT_INVALID_OPTIONS" to px-c04-status
        move "AGENT_INVALID_OPTIONS" to px-c04-run-error
        goback
    end-if
    move px-c04s-model-program to px-model-program
    move px-c04s-tool-program to px-tool-program
    move px-c04s-policy-program to px-policy-program
    move px-c04s-max-steps to px-max-steps
    move 1 to px-cand-scope-provided
    move px-c04s-scope-count to px-cand-scope-count
    perform varying ws-i from 1 by 1 until ws-i > px-c04s-scope-count
        move px-c04s-scope-names(ws-i) to px-cand-scope-names(ws-i)
        compute px-cand-scope-lengths(ws-i) = function length(
            function trim(px-c04s-scope-names(ws-i)))
    end-perform
    move 0 to px-cand-allow-all-tools
    if px-c04s-policy-present = 1
        move 0 to px-cand-allow-no-policy
        move 1 to px-require-policy
    else
        move 1 to px-cand-allow-no-policy
        move spaces to px-policy-program
    end-if
    move px-c04-prompt to px-prompt-text
    move px-c04-prompt-length to px-prompt-length
    call "praxo-run-candidate" using px-options px-candidate-controls
        px-session px-prompt px-result px-candidate-failure
        px-c04-user-data
    end-call
    if px-cand-code not = spaces
        move px-cand-code to px-c04-run-error
    else
        move px-result-error to px-c04-run-error
    end-if
    move px-result-output to px-c04-run-output
    move px-result-steps to px-c04-run-steps.
close-handle.
    if px-c04s-assembled not = 1
        move "AGENT_INVALID_OPTIONS" to px-c04-status
        goback
    end-if
    if px-c04s-closed = 1
        perform copy-cached-cleanup
        goback
    end-if
    move "CLEANUP" to px-c04l-op
    perform call-lifecycle
    move 1 to px-c04s-closed
    move px-c04-cleanup-count to px-c04s-cleanup-count
    perform varying ws-i from 1 by 1 until ws-i > px-c04-cleanup-count
        move px-c04-cl-stage(ws-i) to px-c04s-cl-stage(ws-i)
        move px-c04-cl-code(ws-i) to px-c04s-cl-code(ws-i)
    end-perform.
copy-cached-cleanup.
    move px-c04s-cleanup-count to px-c04-cleanup-count
    perform varying ws-i from 1 by 1 until ws-i > px-c04s-cleanup-count
        move px-c04s-cl-stage(ws-i) to px-c04-cl-stage(ws-i)
        move px-c04s-cl-code(ws-i) to px-c04-cl-code(ws-i)
    end-perform.
end program praxo-contract04-config.
