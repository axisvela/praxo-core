       >>source format free
identification division.
program-id. spec04-dlg-agent-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "api.cpy".
copy "contract04-dstate.cpy".
copy "contract04-delegation.cpy".
copy "spec04-dlgctx.cpy".
01 s04d-ctx-ptr usage pointer.
01 ws-i-depth binary-long.
01 ws-i-lc binary-long.
01 ws-i-lm binary-long.
01 ws-i-lt binary-long.
01 ws-i-tools-count binary-long.
01 ws-i-tools occurs 8 times pic x(64).
01 ws-i-tprogs occurs 8 times pic x(64).
01 ws-i-del-count binary-long.
01 ws-i-del occurs 8 times pic x(64).
01 ws-i-ceil-count binary-long.
01 ws-i-ceil occurs 8 times pic x(64).
01 ws-i-root-policy pic x(64).
01 ws-l-parent pic x(64).
01 ws-l-id pic x(64).
01 ws-l-tcount binary-long.
01 ws-l-tools occurs 8 times pic x(64).
01 ws-l-model pic x(64).
01 ws-l-cpol pic x(64).
01 ws-l-int-prog pic x(64).
01 ws-l-int-count binary-long.
01 ws-l-int-tools occurs 8 times pic x(64).
01 ws-r-task-ok pic 9.
01 ws-r-task-idx binary-long.
01 ws-r-task-state pic x(16).
01 ws-r-task-done pic 9.
01 ws-r-error pic x(64).
01 ws-r-output pic x(2048).
01 ws-last-task-idx binary-long.
01 ws-q-state1 pic x(16).
01 ws-q-state2 pic x(16).
01 ws-group-ok pic 9.
01 ws-group-idx binary-long value 0.
01 ws-pass-groups binary-long value 0.
01 ws-fail-groups binary-long value 0.
01 ws-tests binary-long value 0.
01 ws-accepted binary-long.
01 ws-refused binary-long.
01 ws-loop-i binary-long.
01 ws-save-eff binary-long.
01 ws-adm-out pic x(64).
01 ws-consumed-save binary-long.
01 ws-reject-code pic x(64).
procedure division.
    initialize s04d-context
    set s04d-ctx-ptr to address of s04d-context

    perform group-one
    perform group-two
    perform group-three
    perform group-four
    perform group-five
    perform group-six
    perform group-seven
    perform group-eight
    perform group-nine
    perform group-ten
    perform group-eleven
    perform group-twelve
    perform group-thirteen

    display "SPEC04 real Agent delegation tests=" ws-tests
        " pass=" ws-pass-groups " fail=" ws-fail-groups
        " admitted=4 denied=20 (documented native serial admission)"
    if ws-tests = 13 and ws-fail-groups = 0
        display "SPEC04 DELEGATION AGENT SUITE PASS token=spec04-dlg-agent-passed"
        move 0 to return-code
    else
        display "SPEC04 DELEGATION AGENT SUITE FAIL"
        move 1 to return-code
    end-if
    goback.

reset-context.
    initialize s04d-context
    set s04d-ctx-ptr to address of s04d-context
    move 1 to d-script-mode
    move "ok" to d-static-content
    move "done" to d-final-text
    move "read" to d-tool-name-to-call
    move '{"text":"hello"}' to d-tool-args
    compute d-tool-args-len = function length(function trim(d-tool-args))
    move "root" to d-cancel-root-id
    move spaces to d-observed-state
    move 0 to d-observed-done
    set d-mgr-state-ptr to address of px-d04-state.

default-tool-inputs.
    move 1 to ws-i-tools-count
    move "read" to ws-i-tools(1)
    move "s04d-tool-read" to ws-i-tprogs(1)
    move 1 to ws-i-del-count
    move "read" to ws-i-del(1)
    move 2 to ws-i-ceil-count
    move "read" to ws-i-ceil(1)
    move "write" to ws-i-ceil(2)
    move spaces to ws-i-root-policy.

init-manager.
    initialize px-d04-request px-d04-response
    move "INIT" to px-d04-op
    move ws-i-depth to px-d04-max-depth
    move 1 to px-d04-max-depth-valid px-d04-limits-valid
    move ws-i-lc to px-d04-limit-child
    move ws-i-lm to px-d04-limit-model
    move ws-i-lt to px-d04-limit-tool
    move ws-i-tools-count to px-d04-tools-count
    perform varying ws-loop-i from 1 by 1 until ws-loop-i > 8
        if ws-loop-i <= ws-i-tools-count
            move ws-i-tools(ws-loop-i) to px-d04-tools(ws-loop-i)
            move ws-i-tprogs(ws-loop-i) to px-d04-tool-programs(ws-loop-i)
        end-if
        if ws-loop-i <= ws-i-del-count
            move ws-i-del(ws-loop-i) to px-d04-delegable(ws-loop-i)
        end-if
        if ws-loop-i <= ws-i-ceil-count
            move ws-i-ceil(ws-loop-i) to px-d04-ceiling(ws-loop-i)
        end-if
    end-perform
    move ws-i-del-count to px-d04-delegable-count
    move ws-i-ceil-count to px-d04-ceiling-count
    move ws-i-tools-count to px-d04-tool-programs-count
    move ws-i-root-policy to px-d04-root-policy-program
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call.


launch-child.
    initialize px-d04-request px-d04-response
    move "LAUNCH" to px-d04-op
    move ws-l-parent to px-d04-parent-id
    move ws-l-id to px-d04-id
    move ws-l-tcount to px-d04-step-tool-count
    perform varying ws-loop-i from 1 by 1 until ws-loop-i > 8
        if ws-loop-i <= ws-l-tcount
            move ws-l-tools(ws-loop-i) to px-d04-step-tools(ws-loop-i)
        end-if
        if ws-loop-i <= ws-l-int-count
            move ws-l-int-tools(ws-loop-i) to px-d04-interrupt-tools(ws-loop-i)
        end-if
    end-perform
    move ws-l-model to px-d04-model-program
    move ws-l-cpol to px-d04-child-policy-program
    move ws-l-int-prog to px-d04-interrupt-program
    move ws-l-int-count to px-d04-interrupt-count
    set px-d04-inner-ud-ptr to s04d-ctx-ptr
    move "go" to px-d04-prompt
    move 2 to px-d04-prompt-length
    call "praxo-contract04-dlg-agent" using px-d04-request
        px-d04-response px-d04-state end-call
    move px-d04-task-ok to ws-r-task-ok
    move px-d04-task-index-out to ws-r-task-idx
    move px-d04-task-index-out to ws-last-task-idx
    move px-d04-task-state to ws-r-task-state
    move px-d04-task-done to ws-r-task-done
    move px-d04-run-error to ws-r-error
    move px-d04-run-output to ws-r-output.

default-launch-inputs.
    move "root" to ws-l-parent
    move spaces to ws-l-id
    move 1 to ws-l-tcount
    move "read" to ws-l-tools(1)
    move "s04d-model-a" to ws-l-model
    move spaces to ws-l-cpol
    move spaces to ws-l-int-prog
    move 0 to ws-l-int-count.

query-task.
    initialize px-d04-request px-d04-response
    move "TASK" to px-d04-op
    move ws-last-task-idx to px-d04-task-index
    call "praxo-contract04-dlg-agent" using px-d04-request
        px-d04-response px-d04-state end-call
    move px-d04-task-state to ws-r-task-state
    move px-d04-task-done to ws-r-task-done
    move px-d04-run-error to ws-r-error
    move px-d04-run-output to ws-r-output.

boundary-admit-write.
    initialize px-d04-request px-d04-response
    move "ADMIT" to px-d04-op
    move "root" to px-d04-parent-id
    move 1 to px-d04-step-tool-count
    move "write" to px-d04-step-tools(1)
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    move px-d04-outcome to ws-adm-out.

start-group.
    add 1 to ws-group-idx
    add 1 to ws-tests
    move 1 to ws-group-ok.

end-group.
    if ws-group-ok = 1
        add 1 to ws-pass-groups
    else
        add 1 to ws-fail-groups
        display "REAL AGENT GROUP FAIL #" ws-group-idx
    end-if.

group-one.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 2 to ws-i-lc
    move 4 to ws-i-lm
    move 2 to ws-i-lt
    perform init-manager
    perform default-launch-inputs
    move "c1" to ws-l-id
    perform launch-child
    if ws-r-task-ok not = 1 or ws-r-task-state not = "completed" or ws-r-error not = spaces
        move 0 to ws-group-ok
    end-if
    perform query-task
    if ws-r-task-state not = "completed" or ws-r-task-done not = 1
        move 0 to ws-group-ok
    end-if
    if px-d04-s-consumed-child not = 1 or px-d04-s-consumed-model not = 2
        or px-d04-s-consumed-tool not = 1 or d-tool-read-calls not = 1
        move 0 to ws-group-ok
    end-if
    move "c1" to ws-l-parent
    move spaces to ws-l-id
    move 0 to d-model-seq
    perform launch-child
    if ws-r-task-state not = "completed" or px-d04-s-consumed-child not = 2
        or px-d04-s-consumed-model not = 4 or px-d04-s-consumed-tool not = 2
        or d-tool-read-calls not = 2
        move 0 to ws-group-ok
    end-if
    perform default-launch-inputs
    move "s04d-model-b" to ws-l-model
    perform launch-child
    if ws-r-task-ok not = 0 or ws-r-error not = "AGENT_INVALID_OPTIONS"
        or d-model-b-calls not = 0 or d-inner-exec-count not = 2
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-two.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 3 to ws-i-lc
    move 2 to ws-i-lm
    move 4 to ws-i-lt
    perform init-manager
    perform default-launch-inputs
    perform launch-child
    if ws-r-task-state not = "completed"
        move 0 to ws-group-ok
    end-if
    perform default-launch-inputs
    move "s04d-model-b" to ws-l-model
    move 2 to d-script-mode
    move "no" to d-static-content
    perform launch-child
    if ws-r-task-state not = "failed" or ws-r-error not = "AGENT_MODEL_CALL_LIMIT"
        or d-model-b-calls not = 0
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-three.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 10 to ws-i-lm
    move 1 to ws-i-lt
    perform init-manager
    perform default-launch-inputs
    perform launch-child
    if ws-r-task-state not = "completed" or d-tool-read-calls not = 1
        move 0 to ws-group-ok
    end-if
    move d-inner-exec-count to ws-save-eff
    perform default-launch-inputs
    move 0 to d-model-seq
    perform launch-child
    if ws-r-task-state not = "failed" or ws-r-error not = "AGENT_TOOL_CALL_LIMIT"
        or d-inner-exec-count not = ws-save-eff or d-tool-read-calls not = 1
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-four.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    move "s04d-pol-deny" to ws-i-root-policy
    perform init-manager
    perform default-launch-inputs
    move "s04d-pol-allow" to ws-l-cpol
    perform launch-child
    if ws-r-task-state not = "failed" or ws-r-error not = "AGENT_POLICY_DENIED"
        or d-inner-exec-count not = 0
        move 0 to ws-group-ok
    end-if
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    move "s04d-pol-error" to ws-i-root-policy
    perform init-manager
    perform default-launch-inputs
    move "s04d-pol-allow" to ws-l-cpol
    perform launch-child
    if ws-r-task-state not = "failed" or ws-r-error not = "POLICY_ERROR"
        or d-inner-exec-count not = 0
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-five.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 6 to ws-i-lc
    move 12 to ws-i-lm
    move 4 to ws-i-lt
    perform init-manager
    perform default-launch-inputs
    move "s04d-pol-deny-read" to ws-l-cpol
    perform launch-child
    if ws-r-task-state not = "failed"
        move 0 to ws-group-ok
    end-if
    perform default-launch-inputs
    move 0 to ws-l-tcount
    move 2 to d-script-mode
    move "empty" to d-static-content
    perform launch-child
    if ws-r-task-state not = "completed" or function trim(ws-r-output) not = "empty"
        move 0 to ws-group-ok
    end-if
    perform boundary-admit-write
    if ws-adm-out not = "scope-denied"
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-six.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move "s04d-tool-orig" to ws-i-tprogs(1)
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    perform init-manager
    perform default-launch-inputs
    perform launch-child
    if ws-r-task-state not = "completed" or d-tool-orig-calls not = 1
        or d-tool-repl-calls not = 0 or d-tool-read-calls not = 0
        move 0 to ws-group-ok
    end-if
    perform boundary-admit-write
    if ws-adm-out not = "scope-denied"
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-seven.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 2 to ws-i-lc
    move 1 to ws-i-lm
    move 0 to ws-i-lt
    perform init-manager
    perform default-launch-inputs
    move 0 to ws-l-tcount
    move 1 to d-inner-fail-model
    perform launch-child
    if ws-r-task-state not = "failed" or d-model-a-calls not = 1
        move 0 to ws-group-ok
    end-if
    move 0 to d-inner-fail-model
    perform default-launch-inputs
    move 0 to ws-l-tcount
    move "s04d-model-b" to ws-l-model
    perform launch-child
    if ws-r-task-state not = "failed" or d-model-b-calls not = 0
        or px-d04-s-consumed-model not = 1 or d-model-a-calls not = 1
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-eight.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    move "s04d-pol-text" to ws-i-root-policy
    perform init-manager
    perform default-launch-inputs
    move "s04d-int-edit" to ws-l-int-prog
    move 1 to ws-l-int-count
    move "read" to ws-l-int-tools(1)
    perform launch-child
    if ws-r-task-state not = "failed" or ws-r-error not = "AGENT_POLICY_DENIED"
        or px-d04-s-consumed-tool not = 0 or d-inner-exec-count not = 0
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-nine.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    perform init-manager
    initialize px-d04-request px-d04-response
    move "PAUSE" to px-d04-op
    call "praxo-contract04-dlg-agent" using px-d04-request
        px-d04-response px-d04-state end-call
    perform default-launch-inputs
    perform launch-child
    if ws-r-task-ok not = 1 or function trim(ws-r-task-state) not = "queued"
        or ws-r-task-done not = 0 or d-model-a-calls not = 0
        move 0 to ws-group-ok
    end-if
    initialize px-d04-request px-d04-response
    move "CANCEL" to px-d04-op
    move "root" to px-d04-parent-id
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    perform query-task
    if ws-r-task-state not = "cancelled" or ws-r-task-done not = 1
        or ws-r-error not = "AGENT_CANCELLED" or ws-r-output not = spaces
        move 0 to ws-group-ok
    end-if
    initialize px-d04-request px-d04-response
    move "RESUME" to px-d04-op
    call "praxo-contract04-dlg-agent" using px-d04-request
        px-d04-response px-d04-state end-call
    perform query-task
    if ws-r-task-state not = "cancelled" or d-model-a-calls not = 0
        or px-d04-s-consumed-child not = 1
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-ten.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    perform init-manager
    move 2 to d-script-mode
    move "remote completed" to d-static-content
    move 1 to d-cancel-on-model
    move "root" to d-cancel-root-id
    set d-mgr-state-ptr to address of px-d04-state
    perform default-launch-inputs
    move 0 to ws-l-tcount
    perform launch-child
    if ws-r-task-state not = "cancelled" or px-d04-s-consumed-model not = 1
        or ws-r-error not = "AGENT_CANCELLED" or ws-r-output not = spaces
        or function trim(d-observed-state) not = "running"
        or d-observed-done not = 0
        move 0 to ws-group-ok
    end-if
    perform query-task
    move ws-r-task-state to ws-q-state1
    perform query-task
    move ws-r-task-state to ws-q-state2
    if ws-q-state1 not = "cancelled" or ws-q-state2 not = "cancelled"
        or px-d04-s-consumed-model not = 1 or ws-r-task-done not = 1
        or ws-r-error not = "AGENT_CANCELLED" or ws-r-output not = spaces
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-eleven.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 1 to ws-i-depth
    move 4 to ws-i-lc
    move 16 to ws-i-lm
    move 4 to ws-i-lt
    perform init-manager
    initialize px-d04-request px-d04-response
    move "PAUSE" to px-d04-op
    call "praxo-contract04-dlg-agent" using px-d04-request
        px-d04-response px-d04-state end-call
    move 0 to ws-accepted ws-refused
    perform varying ws-consumed-save from 1 by 1 until ws-consumed-save > 24
        perform default-launch-inputs
        move 0 to ws-l-tcount
        move 2 to d-script-mode
        move "ok" to d-static-content
        perform launch-child
        if ws-r-task-ok = 1
            add 1 to ws-accepted
        else
            add 1 to ws-refused
            if ws-r-error not = "AGENT_INVALID_OPTIONS"
                move 0 to ws-group-ok
            end-if
        end-if
    end-perform
    if ws-accepted not = 4 or ws-refused not = 20
        move 0 to ws-group-ok
    end-if
    move 0 to d-model-a-calls
    initialize px-d04-request px-d04-response
    move "RESUME" to px-d04-op
    call "praxo-contract04-dlg-agent" using px-d04-request
        px-d04-response px-d04-state end-call
    if d-model-a-calls not = 4 or px-d04-s-consumed-child not = 4
        or px-d04-s-consumed-model not = 4
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-twelve.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    perform init-manager
    perform default-launch-inputs
    move "term-ok" to ws-l-id
    perform launch-child
    if ws-r-task-state not = "completed" or ws-r-task-done not = 1
        move 0 to ws-group-ok
    end-if
    initialize px-d04-request px-d04-response
    move "CANCEL" to px-d04-op
    move "term-ok" to px-d04-parent-id
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    perform query-task
    if ws-r-task-state not = "completed" or ws-r-task-done not = 1
        or ws-r-error not = spaces
        move 0 to ws-group-ok
    end-if
    perform default-launch-inputs
    move "term-fail" to ws-l-id
    move 1 to d-inner-fail-model
    perform launch-child
    if ws-r-task-state not = "failed" or ws-r-error not = "MODEL_BOOM"
        move 0 to ws-group-ok
    end-if
    initialize px-d04-request px-d04-response
    move "CANCEL" to px-d04-op
    move "term-fail" to px-d04-parent-id
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    perform query-task
    if ws-r-task-state not = "failed" or ws-r-task-done not = 1
        or ws-r-error not = "MODEL_BOOM"
        or ws-r-output not = spaces
        move 0 to ws-group-ok
    end-if
    perform end-group.

group-thirteen.
    perform start-group
    perform reset-context
    perform default-tool-inputs
    move 2 to ws-i-depth
    move 4 to ws-i-lc
    move 8 to ws-i-lm
    move 4 to ws-i-lt
    move "s04d-pol-malformed" to ws-i-root-policy
    perform init-manager
    perform default-launch-inputs
    move "s04d-pol-allow" to ws-l-cpol
    perform launch-child
    if ws-r-task-state not = "failed" or ws-r-error not = "POLICY_ERROR"
        or d-inner-exec-count not = 0 or px-d04-s-consumed-tool not = 0
        move 0 to ws-group-ok
    end-if
    perform end-group.

end program spec04-dlg-agent-tests.

identification division.
program-id. s04d-model-core recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-delegation.cpy".
linkage section.
copy "api.cpy".
01 ud-view redefines px-user-data.
   05 ud-ptr usage pointer.
copy "contract04-dstate.cpy".
copy "spec04-dlgctx.cpy".
01 s04d-sel-item binary-long.
procedure division using px-session px-response px-user-data px-status
    s04d-sel-item.
    set address of s04d-context to ud-ptr
    if s04d-sel-item = 1 add 1 to d-model-a-calls end-if
    if s04d-sel-item = 2 add 1 to d-model-b-calls end-if
    if s04d-sel-item = 3 add 1 to d-model-c-calls end-if
    if d-inner-fail-model = 1
        move "MODEL_BOOM" to px-status
        goback
    end-if
    if d-cancel-on-model = 1
        set address of px-d04-state to d-mgr-state-ptr
        initialize px-d04-request px-d04-response
        move "CANCEL" to px-d04-op
        move d-cancel-root-id to px-d04-parent-id
        call "praxo-contract04-delegation" using px-d04-request
            px-d04-response px-d04-state end-call
        move px-d04-t-state(px-d04-s-task-count) to d-observed-state
        move px-d04-t-done(px-d04-s-task-count) to d-observed-done
        move 0 to d-cancel-on-model
    end-if
    add 1 to d-model-seq
    initialize px-response
    move spaces to px-status
    if d-script-mode = 2
        move d-static-content to px-answer
        compute px-answer-length = function length(function trim(d-static-content))
        move 0 to px-call-count
        goback
    end-if
    if d-model-seq = 1
        move 1 to px-call-count
        move "c1" to px-call-id(1)
        move d-tool-name-to-call to px-call-name(1)
        move d-tool-args to px-call-input(1)
        move d-tool-args-len to px-call-input-length(1)
        move 0 to px-answer-length
        move spaces to px-answer
    else
        move d-final-text to px-answer
        compute px-answer-length = function length(function trim(d-final-text))
        move 0 to px-call-count
    end-if
    goback.
end program s04d-model-core.

identification division.
program-id. s04d-model-a recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 lm-sel binary-long value 1.
linkage section.
copy "api.cpy".
procedure division using px-session px-response px-user-data px-status.
    move 1 to lm-sel
    call "s04d-model-core" using px-session px-response px-user-data
        px-status lm-sel end-call
    goback.
end program s04d-model-a.

identification division.
program-id. s04d-model-b recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 lb-sel binary-long value 2.
linkage section.
copy "api.cpy".
procedure division using px-session px-response px-user-data px-status.
    move 2 to lb-sel
    call "s04d-model-core" using px-session px-response px-user-data
        px-status lb-sel end-call
    goback.
end program s04d-model-b.

identification division.
program-id. s04d-tool-read recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-tr redefines px-user-data.
   05 ud-tr-ptr usage pointer.
copy "spec04-dlgctx.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    set address of s04d-context to ud-tr-ptr
    add 1 to d-tool-read-calls d-inner-exec-count
    move "read-ok" to px-tool-output
    move 7 to px-tool-output-length
    move spaces to px-status
    goback.
end program s04d-tool-read.

identification division.
program-id. s04d-tool-orig recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-to redefines px-user-data.
   05 ud-to-ptr usage pointer.
copy "spec04-dlgctx.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    set address of s04d-context to ud-to-ptr
    add 1 to d-tool-orig-calls d-inner-exec-count
    move "orig-ok" to px-tool-output
    move 7 to px-tool-output-length
    move spaces to px-status
    goback.
end program s04d-tool-orig.

identification division.
program-id. s04d-tool-repl recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-tp redefines px-user-data.
   05 ud-tp-ptr usage pointer.
copy "spec04-dlgctx.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    set address of s04d-context to ud-tp-ptr
    add 1 to d-tool-repl-calls d-inner-exec-count
    move "repl-ok" to px-tool-output
    move 7 to px-tool-output-length
    move spaces to px-status
    goback.
end program s04d-tool-repl.

identification division.
program-id. s04d-pol-allow recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
procedure division using px-action px-user-data px-status.
    move spaces to px-status
    goback.
end program s04d-pol-allow.

identification division.
program-id. s04d-pol-deny recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
procedure division using px-action px-user-data px-status.
    move spaces to px-status
    if px-action-kind = "tool.invoke"
        move "AGENT_POLICY_DENIED" to px-status
    end-if
    goback.
end program s04d-pol-deny.

identification division.
program-id. s04d-pol-error recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
procedure division using px-action px-user-data px-status.
    move spaces to px-status
    if px-action-kind = "tool.invoke"
        move "POLICY_ERROR" to px-status
    end-if
    goback.
end program s04d-pol-error.

identification division.
program-id. s04d-pol-malformed recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
procedure division using px-action px-user-data px-status.
    move spaces to px-status
    if px-action-kind = "tool.invoke"
        move "POLICY_BOOM" to px-status
    end-if
    goback.
end program s04d-pol-malformed.

identification division.
program-id. s04d-pol-deny-read recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
procedure division using px-action px-user-data px-status.
    move spaces to px-status
    if px-action-kind = "tool.invoke"
        and function trim(px-action-tool) = "read"
        move "AGENT_POLICY_DENIED" to px-status
    end-if
    goback.
end program s04d-pol-deny-read.

identification division.
program-id. s04d-pol-text recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json.cpy".
linkage section.
copy "api.cpy".
procedure division using px-action px-user-data px-status.
    move spaces to px-status
    if px-action-kind = "tool.invoke"
        move spaces to s04j-src
        move px-action-input to s04j-src
        move px-action-input-length to s04j-src-len
        move "PARSE" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        if s04j-status not = "OK"
            move "AGENT_POLICY_DENIED" to px-status
            goback
        end-if
        move s04j-root to s04j-node
        move "text" to s04j-key
        move "GET" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        if s04j-found = 0
            move "AGENT_POLICY_DENIED" to px-status
            goback
        end-if
        move s04j-out-node to s04j-node
        move "TEXT" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        if function trim(s04j-out-text) not = "hello"
            move "AGENT_POLICY_DENIED" to px-status
        end-if
    end-if
    goback.
end program s04d-pol-text.

identification division.
program-id. s04d-int-edit recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
copy "interrupt.cpy".
procedure division using px-call px-interrupt px-user-data px-status.
    move "edit" to px-interrupt-action
    move '{"text":"changed"}' to px-interrupt-input
    compute px-interrupt-input-length = function length(
        function trim(px-interrupt-input))
    move spaces to px-status
    goback.
end program s04d-int-edit.
