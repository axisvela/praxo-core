       >>source format free
identification division.
program-id. candidate-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "api.cpy".
copy "candidate-state.cpy".
copy "candidate.cpy".
copy "correlation.cpy".
01 test-name pic x(64).
01 failures binary-long value 0.
procedure division.
    perform test-gov01
    perform test-gov02
    perform test-gov03
    perform test-gov04
    perform test-gov05
    perform test-gov06
    perform test-classification
    perform test-streaming
    perform test-correlation
    perform test-default-preserved
    if failures = 0
        display "PASS: 10 native COBOL candidate cases"
        move 0 to return-code
    else
        display "FAIL: " failures " candidate assertions"
        move 1 to return-code
    end-if
    goback.

reset-case.
    initialize px-options px-session px-prompt px-result
    initialize px-candidate-controls px-candidate-failure
    move low-values to px-user-data
    move 0 to cs-corr-slot
    move 0 to cs-corr-count(1) cs-corr-count(2) cs-corr-count(3)
        cs-corr-count(4) cs-corr-count(5) cs-corr-count(6)
    initialize cs-corr(1) cs-corr(2) cs-corr(3)
        cs-corr(4) cs-corr(5) cs-corr(6)
    move 0 to cs-model-count cs-tool-count cs-policy-count
    move 0 to cs-cancel cs-deny cs-mode cs-widen cs-mutate-options
    move 0 to cs-tool-fail cs-event-fail cs-stream-fail
    move 0 to cs-event-count cs-stream-count
    move spaces to cs-last-tool
    set cs-options-pointer to address of px-options
    set cs-controls-pointer to address of px-candidate-controls
    move "cand-model" to px-model-program
    move "cand-tool" to px-tool-program
    move "cand-policy" to px-policy-program
    move "cand-event" to px-event-program
    move "cand-stream" to px-stream-program
    move "cand-cancel" to px-cancel-program
    move 8 to px-max-steps
    move "hello" to px-prompt-text
    move 5 to px-prompt-length
    move 0 to px-cand-scope-provided px-cand-scope-count
    move 0 to px-cand-allow-no-policy px-cand-allow-all-tools
    move 0 to px-cand-registered-count
    move 0 to px-cand-require-stream
    move 1 to px-cand-model-streams.

run-candidate.
    initialize px-result px-candidate-failure
    call "praxo-run-candidate" using px-options px-candidate-controls
        px-session px-prompt px-result px-candidate-failure px-user-data
    end-call.

fail-case.
    add 1 to failures
    display "FAIL: " trim(test-name)
        " code=" trim(px-cand-code)
        " category=" trim(px-cand-category)
        " operation=" trim(px-cand-operation)
        " cause=" trim(px-cand-cause).

test-gov01.
    perform reset-case
    move "gov01 missing policy" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-scope-provided
    perform run-candidate
    if px-cand-code not = "AGENT_POLICY_REQUIRED"
        or px-cand-category not = "configuration"
        or px-cand-operation not = "run.validate"
        or cs-model-count not = 0
        or cs-tool-count not = 0
        or cs-policy-count not = 0
        or cs-event-count not = 0
        or cs-stream-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "gov01 require overrides optout" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-require-policy
    move 1 to px-cand-scope-provided
    perform run-candidate
    if px-cand-code not = "AGENT_POLICY_REQUIRED"
        or cs-model-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "gov01 optout allows" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    perform run-candidate
    if px-result-error not = spaces
        or px-result-output not = "hello"
        or cs-model-count not = 1
        perform fail-case
    end-if.

test-gov02.
    perform reset-case
    move "gov02 omitted scope" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    perform run-candidate
    if px-cand-code not = "AGENT_TOOL_SCOPE_REQUIRED"
        or px-cand-category not = "configuration"
        or px-cand-operation not = "run.validate"
        or cs-model-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "gov02 empty scope answer" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    perform run-candidate
    if px-result-error not = spaces
        or px-result-output not = "hello"
        perform fail-case
    end-if
    perform reset-case
    move "gov02 require accepts explicit scope" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    move 1 to px-require-tool-scope
    perform run-candidate
    if px-result-error not = spaces
        or px-result-output not = "hello"
        or cs-tool-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "gov02 empty scope denies" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    move 1 to cs-mode
    perform run-candidate
    if px-cand-code not = "AGENT_TOOL_NOT_ALLOWED"
        or px-cand-category not = "governance"
        or px-cand-operation not = "tool.authorize"
        or cs-tool-count not = 0
        perform fail-case
    end-if.

test-gov03.
    perform reset-case
    move "gov03 all registered allows" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-allow-all-tools
    move 1 to px-cand-registered-count
    move "echo" to px-cand-registered-names(1)
    move 1 to cs-mode
    perform run-candidate
    if px-result-error not = spaces or cs-tool-count not = 1
        perform fail-case
    end-if
    perform reset-case
    move "gov03 later registration no widen" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-allow-all-tools
    move 1 to px-cand-registered-count
    move "echo" to px-cand-registered-names(1)
    move 3 to cs-mode
    move 1 to cs-widen
    perform run-candidate
    if px-cand-code not = "AGENT_TOOL_NOT_ALLOWED"
        or px-cand-operation not = "tool.authorize"
        or cs-tool-count not = 0
        perform fail-case
    end-if.

test-gov04.
    perform reset-case
    move "gov04 frozen tool program" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move 1 to cs-mode
    move 1 to cs-mutate-options
    perform run-candidate
    if px-result-error not = spaces
        or cs-tool-count not = 1
        or cs-last-tool not = "echo"
        perform fail-case
    end-if
    perform reset-case
    move "gov04 retained policy enforced" to test-name
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move 1 to cs-mode
    move 2 to cs-mutate-options
    move 1 to cs-deny
    perform run-candidate
    if px-cand-code not = "AGENT_POLICY_DENIED"
        or px-cand-operation not = "policy.authorize"
        or cs-tool-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "gov04 retained scope frozen" to test-name
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move 3 to cs-mode
    move 2 to cs-widen
    perform run-candidate
    if px-cand-code not = "AGENT_TOOL_NOT_ALLOWED"
        or px-cand-operation not = "tool.authorize"
        or cs-tool-count not = 0
        perform fail-case
    end-if
    move 0 to px-cand-scope-provided
    perform run-candidate
    if px-cand-code not = "AGENT_TOOL_SCOPE_REQUIRED"
        perform fail-case
    end-if.

test-gov05.
    perform reset-case
    move "gov05 policy denial under all tools" to test-name
    move 1 to px-cand-allow-all-tools
    move 1 to px-cand-registered-count
    move "echo" to px-cand-registered-names(1)
    move 1 to cs-mode
    move 1 to cs-deny
    perform run-candidate
    if px-cand-code not = "AGENT_POLICY_DENIED"
        or px-cand-category not = "governance"
        or px-cand-operation not = "policy.authorize"
        or cs-tool-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "gov05 optout does not disable scope" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    perform run-candidate
    if px-cand-code not = "AGENT_TOOL_SCOPE_REQUIRED"
        perform fail-case
    end-if
    perform reset-case
    move "gov05 require not defeated by all tools" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-allow-all-tools
    move 1 to px-require-tool-scope
    move 1 to px-cand-registered-count
    move "echo" to px-cand-registered-names(1)
    perform run-candidate
    if px-cand-code not = "AGENT_TOOL_SCOPE_REQUIRED"
        or cs-model-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "gov05 cancel still enforced" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-allow-all-tools
    move 1 to cs-cancel
    perform run-candidate
    if px-cand-code not = "AGENT_CANCELLED"
        or px-cand-operation not = "run.execute"
        or cs-model-count not = 0
        perform fail-case
    end-if.

test-gov06.
    perform reset-case
    move "gov06 tool program replacement isolated" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move 1 to cs-mode
    move 3 to cs-mutate-options
    perform run-candidate
    if px-result-error not = spaces
        or px-result-output not = "done"
        or cs-tool-count not = 1
        or cs-last-tool not = "echo"
        perform fail-case
    end-if
    perform reset-case
    move "gov06 registered list replacement isolated" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-allow-all-tools
    move 1 to px-cand-registered-count
    move "echo" to px-cand-registered-names(1)
    move 1 to cs-mode
    move 4 to cs-mutate-options
    perform run-candidate
    if px-result-error not = spaces
        or px-result-output not = "done"
        or cs-tool-count not = 1
        or cs-last-tool not = "echo"
        perform fail-case
    end-if.

test-classification.
    perform reset-case
    move "classify model failure" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 2 to cs-mode
    perform run-candidate
    if px-cand-code not = "AGENT_MODEL_FAILED"
        or px-cand-category not = "model"
        or px-cand-operation not = "model.generate"
        or px-cand-cause not = "MODEL_BOOM"
        perform fail-case
    end-if
    initialize px-candidate-projection
    call "praxo-candidate-project" using px-candidate-failure
        px-candidate-projection
    end-call
    if px-proj-code not = "AGENT_MODEL_FAILED"
        or px-proj-category not = "model"
        or px-proj-operation not = "model.generate"
        perform fail-case
    end-if
    perform reset-case
    move "classify policy failure" to test-name
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move 1 to cs-mode
    move 2 to cs-deny
    perform run-candidate
    if px-cand-code not = "AGENT_POLICY_FAILED"
        or px-cand-category not = "governance"
        or px-cand-operation not = "policy.authorize"
        or px-cand-cause not = "POLICY_BOOM"
        or cs-tool-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "classify policy exception" to test-name
    move "missing-policy-program" to px-policy-program
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move 1 to cs-mode
    perform run-candidate
    if px-cand-code not = "AGENT_POLICY_FAILED"
        or px-cand-category not = "governance"
        or px-cand-operation not = "policy.authorize"
        or cs-model-count not = 0
        or cs-tool-count not = 0
        perform fail-case
    end-if
    perform reset-case
    move "classify tool failure" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move 1 to cs-mode
    move 1 to cs-tool-fail
    perform run-candidate
    if px-cand-code not = "TOOL_INVOCATION_FAILED"
        or px-cand-category not = "tool"
        or px-cand-operation not = "tool.invoke"
        or px-cand-cause not = "TOOL_BOOM"
        perform fail-case
    end-if
    perform reset-case
    move "classify sink failure" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 1 to cs-event-fail
    perform run-candidate
    if px-cand-code not = "SINK_DELIVERY_FAILED"
        or px-cand-category not = "transport"
        or px-cand-operation not = "sink.emit"
        perform fail-case
    end-if.

test-streaming.
    perform reset-case
    move "stream unsupported" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 1 to px-cand-require-stream
    move 0 to px-cand-model-streams
    perform run-candidate
    if px-cand-code not = "MODEL_OPERATION_UNSUPPORTED"
        or px-cand-category not = "model"
        or px-cand-operation not = "model.stream"
        perform fail-case
    end-if
    perform reset-case
    move "stream provider failure" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 1 to px-cand-require-stream
    move 1 to px-cand-model-streams
    move 4 to cs-mode
    perform run-candidate
    if px-cand-code not = "MODEL_STREAM"
        or px-cand-category not = "model"
        or px-cand-operation not = "model.stream"
        perform fail-case
    end-if
    perform reset-case
    move "stream delivery failure" to test-name
    move spaces to px-policy-program
    move 1 to px-cand-allow-no-policy
    move 1 to px-cand-scope-provided
    move 1 to px-cand-require-stream
    move 1 to px-cand-model-streams
    move 1 to cs-stream-fail
    perform run-candidate
    if px-cand-code not = "STREAM_DELIVERY_FAILED"
        or px-cand-category not = "transport"
        or px-cand-operation not = "stream.deliver"
        perform fail-case
    end-if.

test-correlation.
    perform reset-case
    move "correlation candidate visibility" to test-name
    move 10 to cs-mode
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move "parent-session" to px-session-id of px-session
    perform run-candidate
    if px-result-error not = spaces or px-result-output not = "done"
        or cs-model-count not = 2 or cs-policy-count < 1
        or cs-tool-count not = 1
        or cs-corr-count(1) < 1 or cs-corr-count(2) < 1
        or cs-corr-count(3) < 1 or cs-corr-count(4) < 1
        or cs-corr-count(5) < 1
        perform fail-case
    end-if
    if function trim(px-result-run-id) = spaces
        or function trim(cs-corr-run(1)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-root(1)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-parent(1)) not = spaces
        or function trim(cs-corr-session(1)) not = "parent-session"
        or function trim(cs-corr-run(2)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-root(2)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-parent(2)) not = spaces
        or function trim(cs-corr-session(2)) not = "parent-session"
        or function trim(cs-corr-run(4)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-root(4)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-parent(4)) not = spaces
        or function trim(cs-corr-session(4)) not = "parent-session"
        or function trim(cs-corr-run(5)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-root(5)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-parent(5)) not = spaces
        or function trim(cs-corr-session(5)) not = "parent-session"
        or function trim(cs-corr-run(3)) = spaces
        or function trim(cs-corr-run(3)) =
            function trim(px-result-run-id)
        or function trim(cs-corr-root(3)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-parent(3)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-session(3)) not = "child-session"
        perform fail-case
    end-if
    perform check-correlation-inactive
    perform reset-case
    move "correlation restored after error" to test-name
    move 11 to cs-mode
    move 1 to px-cand-scope-provided
    move 1 to px-cand-scope-count
    move "echo" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move "error-session" to px-session-id of px-session
    perform run-candidate
    if px-result-error not = "AGENT_MODEL_FAILED"
        or px-cand-code not = "AGENT_MODEL_FAILED"
        or cs-corr-count(6) < 1
        or function trim(cs-corr-run(6)) = spaces
        or function trim(cs-corr-run(6)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-root(6)) not =
            function trim(px-result-run-id)
        or function trim(cs-corr-parent(6)) not = spaces
        or function trim(cs-corr-session(6)) not = "error-session"
        perform fail-case
    end-if
    perform check-correlation-inactive.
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

test-default-preserved.
    perform reset-case
    move "default permissive preserved" to test-name
    move spaces to px-policy-program
    move 0 to px-require-policy px-require-tool-scope
    move 0 to px-allowed-tool-count
    move 0 to cs-mode
    call "praxo-run" using px-options px-session px-prompt
        px-result px-user-data
    end-call
    if px-result-error not = spaces
        or px-result-output not = "hello"
        perform fail-case
    end-if.
end program candidate-tests.

identification division.
program-id. cand-model recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "correlation.cpy".
copy "representative-chain-child.cpy".
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
copy "candidate.cpy".
procedure division using px-session px-response px-user-data px-status.
    add 1 to cs-model-count
    if cs-widen = 1
        set address of px-candidate-controls to cs-controls-pointer
        move 2 to px-cand-registered-count
        move "echo" to px-cand-registered-names(1)
        move "evil" to px-cand-registered-names(2)
    end-if
    if cs-widen = 2
        set address of px-candidate-controls to cs-controls-pointer
        move 2 to px-cand-scope-count
        move "echo" to px-cand-scope-names(1)
        move "evil" to px-cand-scope-names(2)
    end-if
    if cs-mutate-options = 1
        set address of px-options to cs-options-pointer
        move "cand-evil-tool" to px-tool-program
    end-if
    if cs-mutate-options = 2
        set address of px-options to cs-options-pointer
        move spaces to px-policy-program
    end-if
    if cs-mutate-options = 3
        set address of px-options to cs-options-pointer
        move "cand-replacement-tool" to px-tool-program
    end-if
    if cs-mutate-options = 4
        set address of px-options to cs-options-pointer
        move "cand-replacement-tool" to px-tool-program
        set address of px-candidate-controls to cs-controls-pointer
        move "replacement" to px-cand-registered-names(1)
    end-if
    evaluate cs-mode
        when 0
            move "hello" to px-answer
            move 5 to px-answer-length
        when 1
            if cs-model-count = 1
                move 1 to px-call-count
                move "c1" to px-call-id(1)
                move "echo" to px-call-name(1)
                move '{"x":1}' to px-call-input(1)
                move 7 to px-call-input-length(1)
            else
                move "done" to px-answer
                move 4 to px-answer-length
            end-if
        when 2
            move "MODEL_BOOM" to px-status
        when 3
            if cs-model-count = 1
                move 1 to px-call-count
                move "c2" to px-call-id(1)
                move "evil" to px-call-name(1)
                move '{}' to px-call-input(1)
                move 2 to px-call-input-length(1)
            else
                move "done" to px-answer
                move 4 to px-answer-length
            end-if
        when 4
            move "MODEL_STREAM" to px-status
        when 5
            move 9 to px-call-count
        when 10
            if cs-model-count = 1
                move 1 to cs-corr-slot
                perform capture-candidate-correlation
                initialize ch-options ch-session ch-prompt ch-result
                move "cand-child-model" to ch-model-program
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
                move 2 to cs-corr-slot
                perform capture-candidate-correlation
                move spaces to px-answer
                move 0 to px-answer-length
                move 1 to px-call-count
                move "c1" to px-call-id(1)
                move "echo" to px-call-name(1)
                move '{}' to px-call-input(1)
                move 2 to px-call-input-length(1)
            else
                move "done" to px-answer
                move 4 to px-answer-length
            end-if
        when 11
            move 6 to cs-corr-slot
            perform capture-candidate-correlation
            move "MODEL_BOOM" to px-status
    end-evaluate
    goback.
       copy "capture-candidate-correlation.cpy".
end program cand-model.

identification division.
program-id. cand-child-model recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
procedure division using px-session px-response px-user-data px-status.
    move 3 to cs-corr-slot
    perform capture-candidate-correlation
    move "child" to px-answer
    move 5 to px-answer-length
    move 0 to px-call-count px-input-tokens px-output-tokens
    goback.
       copy "capture-candidate-correlation.cpy".
end program cand-child-model.

identification division.
program-id. cand-tool recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    add 1 to cs-tool-count
    if cs-mode = 10
        move 5 to cs-corr-slot
        perform capture-candidate-correlation
    end-if
    move px-tool-name to cs-last-tool
    if cs-tool-fail = 1
        move "TOOL_BOOM" to px-status
    else
        move px-tool-input to px-tool-output
        move px-tool-input-length to px-tool-output-length
    end-if
    goback.
       copy "capture-candidate-correlation.cpy".
end program cand-tool.

identification division.
program-id. cand-replacement-tool recursive.
data division.
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    add 1 to cs-tool-count
    move "replacement" to cs-last-tool
    move "replacement" to px-tool-output
    move 11 to px-tool-output-length
    goback.
end program cand-replacement-tool.

identification division.
program-id. cand-policy recursive.
data division.
working-storage section.
copy "correlation.cpy".
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
procedure division using px-action px-user-data px-status.
    add 1 to cs-policy-count
    if cs-mode = 10
        move 4 to cs-corr-slot
        perform capture-candidate-correlation
    end-if
    if px-action-kind = "tool.invoke"
        if cs-deny = 1
            move "AGENT_POLICY_DENIED" to px-status
        end-if
        if cs-deny = 2
            move "POLICY_BOOM" to px-status
        end-if
    end-if
    goback.
       copy "capture-candidate-correlation.cpy".
end program cand-policy.

identification division.
program-id. cand-cancel recursive.
data division.
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
procedure division using px-action px-user-data px-status.
    if cs-cancel = 1
        move "AGENT_CANCELLED" to px-status
    end-if
    goback.
end program cand-cancel.

identification division.
program-id. cand-event recursive.
data division.
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
procedure division using px-event px-user-data px-status.
    add 1 to cs-event-count
    if cs-event-count <= 10
        move px-event-kind to cs-event-kind(cs-event-count)
    end-if
    if cs-event-fail = 1 and px-event-kind = "run.started"
        move "SINK_BOOM" to px-status
    end-if
    goback.
end program cand-event.

identification division.
program-id. cand-stream recursive.
data division.
linkage section.
copy "api.cpy".
copy "candidate-state.cpy".
procedure division using px-stream-part px-user-data px-status.
    add 1 to cs-stream-count
    if cs-stream-fail = 1
        move "STREAM_BOOM" to px-status
    end-if
    goback.
end program cand-stream.
