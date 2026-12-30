       >>source format free
identification division.
program-id. behavior-tests.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "api.cpy".
copy "behavior-state.cpy".
copy "correlation.cpy".
01 saved-session.
   copy "history.cpy".
01 failures binary-long value 0.
01 test-name pic x(64).
procedure division.
    perform final-arguments-case
    perform final-name-allowlist-case
    perform final-name-reauthorize-case
    perform unchanged-authorization-case
    perform initial-denial-case
    perform startup-cleanup-case
    perform after-run-continue-case
    perform cleanup-failclosed-case
    perform model-cancellation-case
    perform tool-cancellation-case
    perform stream-callback-case
    perform parallel-batch-case
    perform hitl-case
    perform hitl-mutation-case
    perform correlation-case
    perform correlation-error-case
    perform explicit-denial-case
    perform malformed-policy-case
    perform policy-exception-case
    perform final-policy-denial-case
    perform final-policy-error-case
    perform hitl-final-policy-denial-case
    perform hitl-final-policy-error-case
    if failures = 0
        display "PASS: 23 native COBOL behavior cases"
        move 0 to return-code
    else
        display "FAIL: " failures " behavior assertions"
        move 1 to return-code
    end-if
    goback.
final-arguments-case.
    perform reset-case
    move "final arguments" to test-name
    move 1 to bh-mode
    move "behavior-before-tool" to px-before-tool-program
    perform run-agent
    if px-result-error not = spaces
        or px-result-output not = "done"
        or bh-tool-count not = 1
        or bh-before-tool-count not = 1
        or bh-tool-policy-count not = 2
        or bh-policy-args(1)(1:20) not = '{"value":"original"}'
        or bh-policy-args(2)(1:18) not = '{"value":"edited"}'
        or bh-last-input-length not = 18
        or bh-last-input(1:18) not = '{"value":"edited"}'
        perform fail-case
    end-if.
final-name-allowlist-case.
    perform reset-case
    move "final name allowlist" to test-name
    move 2 to bh-mode
    move "behavior-before-tool" to px-before-tool-program
    move 1 to px-allowed-tool-count
    move "echo" to px-allowed-tools(1)
    perform run-agent
    if px-result-error not = "AGENT_TOOL_NOT_ALLOWED"
        or bh-tool-count not = 0
        or bh-other-count not = 0
        or bh-before-tool-count not = 1
        or bh-tool-policy-count not = 1
        perform fail-case
    end-if.
final-name-reauthorize-case.
    perform reset-case
    move "final name reauthorize" to test-name
    move 3 to bh-mode
    move "behavior-before-tool" to px-before-tool-program
    move 2 to px-allowed-tool-count
    move "echo" to px-allowed-tools(1)
    move "other" to px-allowed-tools(2)
    perform run-agent
    if px-result-error not = spaces
        or px-result-output not = "done"
        or bh-tool-count not = 0
        or bh-other-count not = 1
        or bh-tool-policy-count not = 2
        or bh-policy-names(1)(1:4) not = "echo"
        or bh-policy-names(2)(1:5) not = "other"
        perform fail-case
    end-if.
unchanged-authorization-case.
    perform reset-case
    move "unchanged single authorization" to test-name
    move 4 to bh-mode
    move "behavior-before-tool" to px-before-tool-program
    perform run-agent
    if px-result-error not = spaces
        or px-result-output not = "done"
        or bh-tool-count not = 1
        or bh-before-tool-count not = 1
        or bh-tool-policy-count not = 1
        perform fail-case
    end-if.
initial-denial-case.
    perform reset-case
    move "initial denial" to test-name
    move 5 to bh-mode
    move "behavior-before-tool" to px-before-tool-program
    perform run-agent
    if px-result-error not = "POLICY_ERROR"
        or bh-before-tool-count not = 0
        or bh-tool-count not = 0
        or bh-tool-policy-count not = 1
        perform fail-case
    end-if.
startup-cleanup-case.
    perform reset-case
    move "startup cleanup" to test-name
    move 8 to bh-mode
    move "behavior-before-run" to px-before-run-program
    move "behavior-after-run" to px-after-run-program
    move "behavior-before-run-2" to px-before-run-program-2
    move "behavior-after-run-2" to px-after-run-program-2
    perform run-agent
    if px-result-error not = "STARTUP_FAILED"
        or bh-before-run-count not = 2
        or bh-after-run-count not = 2
        or bh-event-count not = 0
        or bh-model-count not = 0
        perform fail-case
    end-if.
after-run-continue-case.
    perform reset-case
    move "after-run continue" to test-name
    move 6 to bh-mode
    move "behavior-after-run" to px-after-run-program
    move "behavior-after-run-2" to px-after-run-program-2
    perform run-agent
    if px-result-error not = "TEST_MODEL_FAILURE"
        or bh-after-run-count not = 2
        or bh-event-count not = 2
        or bh-event-types(1) not = "run.started"
        or bh-event-types(2) not = "run.failed"
        perform fail-case
    end-if.
cleanup-failclosed-case.
    perform reset-case
    move "cleanup fail closed" to test-name
    move 7 to bh-mode
    move "behavior-after-run" to px-after-run-program
    move "behavior-after-run-2" to px-after-run-program-2
    perform run-agent
    if px-result-error not = "CLEANUP_FAILED"
        or bh-after-run-count not = 2
        or bh-event-count not = 2
        or bh-event-types(1) not = "run.started"
        or bh-event-types(2) not = "run.failed"
        perform fail-case
    end-if.
model-cancellation-case.
    perform reset-case
    move "model cancellation" to test-name
    move 10 to bh-mode
    move "behavior-after-run" to px-after-run-program
    perform run-agent
    if px-result-error not = "AGENT_CANCELLED"
        or bh-model-count not = 1
        or bh-tool-count not = 0
        or bh-after-run-count not = 1
        or bh-event-count not = 2
        or bh-event-types(1) not = "run.started"
        or bh-event-types(2) not = "run.failed"
        perform fail-case
    end-if.
tool-cancellation-case.
    perform reset-case
    move "tool cancellation" to test-name
    move 11 to bh-mode
    move "behavior-after-run" to px-after-run-program
    perform run-agent
    if px-result-error not = "AGENT_CANCELLED"
        or bh-model-count not = 1
        or bh-tool-count not = 1
        or bh-after-run-count not = 1
        or bh-event-count not = 3
        or bh-event-types(1) not = "run.started"
        or bh-event-types(2) not = "tool.call"
        or bh-event-types(3) not = "run.failed"
        perform fail-case
    end-if.
stream-callback-case.
    perform reset-case
    move "stream callback" to test-name
    move 12 to bh-mode
    move "behavior-stream" to px-stream-program
    move "behavior-after-run" to px-after-run-program
    perform run-agent
    if px-result-error not = "STREAM_FAILED"
        or bh-stream-count not = 2
        or bh-after-run-count not = 1
        or bh-event-count not = 2
        or bh-event-types(1) not = "run.started"
        or bh-event-types(2) not = "run.failed"
        perform fail-case
    end-if.
hitl-case.
    perform reset-case
    move "hitl edit" to test-name
    move 14 to bh-mode
    move "behavior-interrupt" to px-interrupt-program
    move 1 to px-interrupt-count
    move "echo" to px-interrupt-tools(1)
    perform run-agent
    if px-result-error not = spaces
        or px-result-output not = "done"
        or bh-tool-count not = 1
        or bh-tool-policy-count not = 2
        or bh-last-input-length not = 18
        or bh-last-input(1:18) not = '{"value":"edited"}'
        perform fail-case
    end-if.
hitl-mutation-case.
    perform reset-case
    move "hitl mutation" to test-name
    move 14 to bh-mode
    move "behavior-interrupt-mutate" to px-interrupt-program
    move 1 to px-interrupt-count
    move "echo" to px-interrupt-tools(1)
    perform run-agent
    if px-result-error not = "AGENT_APPROVAL_DENIED"
        or bh-tool-count not = 0
        perform fail-case
    end-if.

parallel-batch-case.
    perform reset-case
    move "parallel batch" to test-name
    move 13 to bh-mode
    move "behavior-batch" to px-tool-batch-program
    move 2 to px-max-parallel-tools
    perform run-agent
    if px-result-error not = spaces
        or px-result-output not = "done"
        or bh-batch-count not = 1
        or bh-batch-max not = 2
        or bh-batch-tool-count not = 2
        or bh-tool-count not = 0
        or bh-batch-last-name not = "other"
        or bh-event-count not = 4
        or bh-event-types(1) not = "run.started"
        or bh-event-types(2) not = "tool.call"
        or bh-event-types(3) not = "tool.call"
        or bh-event-types(4) not = "run.completed"
        perform fail-case
    end-if.
correlation-case.
    perform reset-case
    move "correlation nested linkage" to test-name
    move 20 to bh-mode
    move "parent-session" to px-session-id of px-session
    move "behavior-before-run" to px-before-run-program
    move "behavior-after-run" to px-after-run-program
    perform run-agent
    if px-result-error not = spaces or px-result-output not = "done"
        or bh-tool-count not = 1
        or bh-corr-count(1) < 1 or bh-corr-count(2) < 1
        or bh-corr-count(3) < 1 or bh-corr-count(4) < 1
        or bh-corr-count(5) < 1 or bh-corr-count(6) < 2
        perform fail-case
    end-if
    if function trim(px-result-run-id) = spaces
        or function trim(bh-corr-run(1)) not = function trim(px-result-run-id)
        or function trim(bh-corr-root(1)) not = function trim(px-result-run-id)
        or function trim(bh-corr-parent(1)) not = spaces
        or function trim(bh-corr-session(1)) not = "parent-session"
        or function trim(bh-corr-run(2)) not = function trim(px-result-run-id)
        or function trim(bh-corr-root(2)) not = function trim(px-result-run-id)
        or function trim(bh-corr-parent(2)) not = spaces
        or function trim(bh-corr-session(2)) not = "parent-session"
        or function trim(bh-corr-run(4)) not = function trim(px-result-run-id)
        or function trim(bh-corr-session(4)) not = "parent-session"
        or function trim(bh-corr-run(5)) not = function trim(px-result-run-id)
        or function trim(bh-corr-root(5)) not = function trim(px-result-run-id)
        or function trim(bh-corr-session(5)) not = "parent-session"
        or function trim(bh-corr-run(6)) not = function trim(px-result-run-id)
        or function trim(bh-corr-session(6)) not = "parent-session"
        perform fail-case
    end-if
    if function trim(bh-corr-run(3)) = spaces
        or function trim(bh-corr-run(3)) = function trim(px-result-run-id)
        or function trim(bh-corr-root(3)) not = function trim(px-result-run-id)
        or function trim(bh-corr-parent(3)) not = function trim(px-result-run-id)
        or function trim(bh-corr-session(3)) not = "child-session"
        perform fail-case
    end-if
    perform check-correlation-inactive.
correlation-error-case.
    perform reset-case
    move "correlation restored after error" to test-name
    move 21 to bh-mode
    move "error-session" to px-session-id of px-session
    perform run-agent
    if px-result-error not = "TEST_MODEL_FAILURE"
        or bh-corr-count(7) < 1
        or function trim(bh-corr-run(7)) = spaces
        or function trim(bh-corr-run(7)) not = function trim(px-result-run-id)
        or function trim(bh-corr-parent(7)) not = spaces
        or function trim(bh-corr-session(7)) not = "error-session"
        perform fail-case
    end-if
    perform check-correlation-inactive.
explicit-denial-case.
    perform reset-case
    move "explicit policy denial" to test-name
    move 22 to bh-mode
    perform run-agent
    if px-result-error not = "AGENT_POLICY_DENIED"
        or bh-model-count not = 0
        or bh-tool-count not = 0
        or bh-event-count not = 2
        or bh-event-types(2) not = "run.failed"
        perform fail-case
    end-if.
malformed-policy-case.
    perform reset-case
    move "malformed policy status" to test-name
    move 23 to bh-mode
    perform run-agent
    if px-result-error not = "POLICY_ERROR"
        or bh-model-count not = 0
        or bh-tool-count not = 0
        perform fail-case
    end-if.
policy-exception-case.
    perform reset-case
    move "policy hook exception" to test-name
    move "missing-policy-program" to px-policy-program
    perform run-agent
    if px-result-error not = "POLICY_ERROR"
        or bh-model-count not = 0
        or bh-tool-count not = 0
        or bh-event-count not = 2
        or bh-event-types(2) not = "run.failed"
        perform fail-case
    end-if.
final-policy-denial-case.
    perform reset-case
    move "middleware final policy denial" to test-name
    move 24 to bh-mode
    move "behavior-before-tool" to px-before-tool-program
    perform run-agent
    if px-result-error not = "AGENT_POLICY_DENIED"
        or bh-tool-count not = 0
        or bh-tool-policy-count not = 2
        or bh-before-tool-count not = 1
        perform fail-case
    end-if.
final-policy-error-case.
    perform reset-case
    move "middleware final policy error" to test-name
    move 25 to bh-mode
    move "behavior-before-tool" to px-before-tool-program
    perform run-agent
    if px-result-error not = "POLICY_ERROR"
        or bh-tool-count not = 0
        or bh-tool-policy-count not = 2
        or bh-before-tool-count not = 1
        perform fail-case
    end-if.
hitl-final-policy-denial-case.
    perform reset-case
    move "hitl final policy denial" to test-name
    move 26 to bh-mode
    move "behavior-interrupt" to px-interrupt-program
    move 1 to px-interrupt-count
    move "echo" to px-interrupt-tools(1)
    perform run-agent
    if px-result-error not = "AGENT_POLICY_DENIED"
        or bh-tool-count not = 0
        or bh-tool-policy-count not = 2
        perform fail-case
    end-if.
hitl-final-policy-error-case.
    perform reset-case
    move "hitl final policy error" to test-name
    move 27 to bh-mode
    move "behavior-interrupt" to px-interrupt-program
    move 1 to px-interrupt-count
    move "echo" to px-interrupt-tools(1)
    perform run-agent
    if px-result-error not = "POLICY_ERROR"
        or bh-tool-count not = 0
        or bh-tool-policy-count not = 2
        perform fail-case
    end-if.
check-correlation-inactive.
    initialize px-correlation-request px-correlation-result
    move "current" to px-corr-op
    call "praxo-execution-correlation" using px-correlation-request
        px-correlation-result
    end-call
    if px-corr-active not = 0 or px-corr-status not = spaces
        or function trim(px-corr-run-id) not = spaces
        perform fail-case
    end-if.
reset-case.
    initialize px-options px-session px-prompt px-result
    move low-values to px-user-data
    move "behavior-model" to px-model-program
    move "behavior-tool" to px-tool-program
    move "behavior-policy" to px-policy-program
    move "behavior-events" to px-event-program
    move "behavior-cancel" to px-cancel-program
    move 8 to px-max-steps
    move "go" to px-prompt-text
    move 2 to px-prompt-length.
run-agent.
    move px-session to saved-session
    call "praxo-run" using px-options px-session px-prompt
        px-result px-user-data
    if px-session not = saved-session
        perform fail-case
    end-if.
fail-case.
    add 1 to failures
    display "FAIL: " trim(test-name)
        " error=" trim(px-result-error).
end program behavior-tests.

identification division.
program-id. behavior-model recursive.
data division.
working-storage section.
copy "correlation.cpy".
copy "representative-chain-child.cpy".
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-session px-response px-user-data px-status.
    add 1 to bh-model-count
    if bh-mode = 20 and bh-model-count = 1
        move 1 to bh-corr-slot
        perform capture-correlation
        initialize ch-options ch-session ch-prompt ch-result
        move "behavior-child-model" to ch-model-program
        move 4 to ch-max-steps
        move "child-session" to ch-session-id of ch-session
        move "child" to ch-prompt-text
        move 5 to ch-prompt-length
        call "praxo-run" using ch-options ch-session ch-prompt
            ch-result px-user-data
        end-call
        if ch-result-error not = spaces
            move ch-result-error to px-status
            goback
        end-if
        move 2 to bh-corr-slot
        perform capture-correlation
    end-if
    if bh-mode = 21
        move 7 to bh-corr-slot
        perform capture-correlation
        move "TEST_MODEL_FAILURE" to px-status
        goback
    end-if
    if bh-mode = 6
        move "TEST_MODEL_FAILURE" to px-status
        goback
    end-if
    if bh-mode = 8
        move "MODEL_SHOULD_NOT_RUN" to px-status
        goback
    end-if
    if bh-mode = 10
        move 1 to bh-cancel
    end-if
    if bh-mode = 13 and bh-model-count = 1
        move spaces to px-answer
        move 0 to px-answer-length
        move 2 to px-call-count
        move "c1" to px-call-id(1)
        move "echo" to px-call-name(1)
        move '{"n":1}' to px-call-input(1)
        move 7 to px-call-input-length(1)
        move "c2" to px-call-id(2)
        move "other" to px-call-name(2)
        move '{"n":2}' to px-call-input(2)
        move 7 to px-call-input-length(2)
        goback
    end-if
    if bh-mode = 20 and bh-model-count = 1
        move spaces to px-answer
        move 0 to px-answer-length
        move 1 to px-call-count
        move "c1" to px-call-id(1)
        move "echo" to px-call-name(1)
        move '{}' to px-call-input(1)
        move 2 to px-call-input-length(1)
        goback
    end-if
    if ((bh-mode >= 1 and bh-mode <= 5) or bh-mode = 11 or bh-mode = 14
        or bh-mode = 24 or bh-mode = 25 or bh-mode = 26 or bh-mode = 27)
        and bh-model-count = 1
        move spaces to px-answer
        move 0 to px-answer-length
        move 1 to px-call-count
        move "c1" to px-call-id(1)
        move "echo" to px-call-name(1)
        if bh-mode = 1 or bh-mode = 14
            move '{"value":"original"}' to px-call-input(1)
            move 20 to px-call-input-length(1)
        else
            move '{}' to px-call-input(1)
            move 2 to px-call-input-length(1)
        end-if
        goback
    end-if
    move "done" to px-answer
    move 4 to px-answer-length
    move 0 to px-call-count
    goback.
       copy "capture-correlation.cpy".
end program behavior-model.

identification division.
program-id. behavior-child-model recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-session px-response px-user-data px-status.
    move 3 to bh-corr-slot
    perform capture-correlation
    move "child" to px-answer
    move 5 to px-answer-length
    move 0 to px-call-count
    move 0 to px-input-tokens px-output-tokens
    goback.
       copy "capture-correlation.cpy".
end program behavior-child-model.

identification division.
program-id. behavior-tool recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    if bh-mode = 20
        move 5 to bh-corr-slot
        perform capture-correlation
    end-if
    if px-tool-name = "other"
        add 1 to bh-other-count
    else
        add 1 to bh-tool-count
    end-if
    move px-tool-name to bh-last-name
    move px-tool-input to bh-last-input
    move px-tool-input-length to bh-last-input-length
    move px-tool-input to px-tool-output
    move px-tool-input-length to px-tool-output-length
    if bh-mode = 11
        move 1 to bh-cancel
    end-if
    goback.
       copy "capture-correlation.cpy".
end program behavior-tool.

identification division.
program-id. behavior-policy recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-action px-user-data px-status.
    if bh-mode = 20
        move 4 to bh-corr-slot
        perform capture-correlation
    end-if
    if bh-mode = 22 and px-action-kind = "model.generate"
        move "AGENT_POLICY_DENIED" to px-status
        goback
    end-if
    if bh-mode = 23 and px-action-kind = "model.generate"
        move "POLICY_BOOM" to px-status
        goback
    end-if
    if px-action-kind = "tool.invoke"
        add 1 to bh-tool-policy-count
        if bh-tool-policy-count <= 4
            move px-action-tool
                to bh-policy-names(bh-tool-policy-count)
            move px-action-input
                to bh-policy-args(bh-tool-policy-count)
        end-if
        if bh-mode = 5
            move "DENIED" to px-status
        end-if
        if bh-mode = 24 and bh-tool-policy-count = 2
            move "AGENT_POLICY_DENIED" to px-status
        end-if
        if bh-mode = 25 and bh-tool-policy-count = 2
            move "POLICY_BOOM" to px-status
        end-if
        if bh-mode = 26 and bh-tool-policy-count = 2
            move "AGENT_POLICY_DENIED" to px-status
        end-if
        if bh-mode = 27 and bh-tool-policy-count = 2
            move "POLICY_BOOM" to px-status
        end-if
    end-if
    goback.
       copy "capture-correlation.cpy".
end program behavior-policy.

identification division.
program-id. behavior-events recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-event px-user-data px-status.
    add 1 to bh-event-count
    if bh-event-count <= 16
        move px-event-kind to bh-event-types(bh-event-count)
    end-if
    goback.
end program behavior-events.

identification division.
program-id. behavior-before-run recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-action px-user-data px-status.
    add 1 to bh-before-run-count
    add 1 to bh-order-count
    if bh-order-count <= 16
        move "before1" to bh-order(bh-order-count)
    end-if
    if bh-mode = 20
        move 6 to bh-corr-slot
        perform capture-correlation
    end-if
    goback.
       copy "capture-correlation.cpy".
end program behavior-before-run.

identification division.
program-id. behavior-before-run-2 recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-action px-user-data px-status.
    add 1 to bh-before-run-count
    add 1 to bh-order-count
    if bh-order-count <= 16
        move "before2" to bh-order(bh-order-count)
    end-if
    if bh-mode = 8
        move "STARTUP_FAILED" to px-status
    end-if
    goback.
end program behavior-before-run-2.

identification division.
program-id. behavior-after-run recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-result px-user-data px-status.
    add 1 to bh-after-run-count
    add 1 to bh-order-count
    if bh-order-count <= 16
        move "after1" to bh-order(bh-order-count)
    end-if
    if bh-mode = 20
        move 6 to bh-corr-slot
        perform capture-correlation
    end-if
    if bh-mode = 6 or bh-mode = 7
        move "CLEANUP_FAILED" to px-status
    end-if
    goback.
       copy "capture-correlation.cpy".
end program behavior-after-run.

identification division.
program-id. behavior-after-run-2 recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-result px-user-data px-status.
    add 1 to bh-after-run-count
    add 1 to bh-order-count
    if bh-order-count <= 16
        move "after2" to bh-order(bh-order-count)
    end-if
    goback.
end program behavior-after-run-2.

identification division.
program-id. behavior-before-tool recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-call px-user-data px-status.
    add 1 to bh-before-tool-count
    if bh-mode = 1 or bh-mode = 24 or bh-mode = 25
        move '{"value":"edited"}' to px-tool-input
        move 18 to px-tool-input-length
    end-if
    if bh-mode = 2 or bh-mode = 3
        move "other" to px-tool-name
    end-if
    goback.
end program behavior-before-tool.

identification division.
program-id. behavior-cancel recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-action px-user-data px-status.
    if bh-cancel = 1
        move "AGENT_CANCELLED" to px-status
    end-if
    goback.
end program behavior-cancel.

identification division.
program-id. behavior-stream recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
procedure division using px-stream-part px-user-data px-status.
    add 1 to bh-stream-count
    if bh-mode = 12 and px-stream-kind = "messages"
        move "STREAM_FAILED" to px-status
    end-if
    goback.
end program behavior-stream.

identification division.
program-id. behavior-batch recursive.
data division.
local-storage section.
01 batch-index binary-long.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
copy "tool-batch.cpy".
procedure division using px-tool-batch-request px-tool-batch-result
    px-user-data px-status.
    add 1 to bh-batch-count
    move px-tb-max-parallel to bh-batch-max
    move px-tb-count to px-tb-result-count
    perform varying batch-index from 1 by 1
        until batch-index > px-tb-count
        move px-tb-call-id(batch-index)
            to px-tb-result-id(batch-index)
        move px-tb-call-input(batch-index)
            to px-tb-result-output(batch-index)
        move px-tb-call-input-length(batch-index)
            to px-tb-result-output-length(batch-index)
        move px-tb-call-name(batch-index)
            to bh-batch-last-name
        add 1 to bh-batch-tool-count
    end-perform
    goback.
end program behavior-batch.

identification division.
program-id. behavior-interrupt recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
copy "interrupt.cpy".
procedure division using px-call px-interrupt px-user-data px-status.
    move "edit" to px-interrupt-action
    move '{"value":"edited"}' to px-interrupt-input
    move 18 to px-interrupt-input-length
    goback.
end program behavior-interrupt.

identification division.
program-id. behavior-interrupt-mutate recursive.
data division.
linkage section.
copy "api.cpy".
copy "behavior-state.cpy".
copy "interrupt.cpy".
procedure division using px-call px-interrupt px-user-data px-status.
    move "approve" to px-interrupt-action
    move '{"value":"blocked"}' to px-tool-input
    move 19 to px-tool-input-length
    goback.
end program behavior-interrupt-mutate.
