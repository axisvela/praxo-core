       >>source format free
identification division.
program-id. execution-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "api.cpy".
copy "execution-state.cpy".
copy "candidate.cpy".
copy "execution.cpy".
01 failures binary-long value 0.
01 test-name pic x(64).
01 saved-order occurs 2 times pic x(16).
01 saved-order-count binary-long.
01 i binary-long.
procedure division.
    perform exec01-edit
    perform exec01-hitl
    perform exec02-order
    perform exec03-batch
    perform exec04-precommit
    perform exec04-committed
    perform exec05-precedence
    perform exec06-delivery
    perform err03-certainty
    perform obs01-labels
    if failures = 0
        display "PASS: 10 native COBOL execution-contract cases"
        move 0 to return-code
    else
        display "FAIL: " failures " execution assertions"
        move 1 to return-code
    end-if
    goback.

reset-case.
    initialize px-options px-session px-prompt px-result
    initialize px-candidate-controls px-candidate-failure
    move low-values to px-user-data
    move spaces to ex-event-fail-kind
    move "ex-model" to px-model-program
    move "ex-tool" to px-tool-program
    move "ex-policy" to px-policy-program
    move "ex-event" to px-event-program
    move 8 to px-max-steps
    move "go" to px-prompt-text
    move 2 to px-prompt-length.

run-legacy.
    initialize px-result
    call "praxo-run" using px-options px-session px-prompt px-result
        px-user-data
    end-call.

run-candidate.
    initialize px-result px-candidate-failure
    call "praxo-run-candidate" using px-options px-candidate-controls
        px-session px-prompt px-result px-candidate-failure px-user-data
    end-call.

fail-case.
    add 1 to failures
    display "FAIL: " trim(test-name)
        " code=" trim(px-cand-code)
        " error=" trim(px-result-error).

exec01-edit.
    perform reset-case
    move "EXEC-01 middleware edit" to test-name
    move 1 to ex-mode
    move "ex-before-tool" to px-before-tool-program
    perform run-legacy
    if px-result-error not = spaces
        or ex-model-count not = 2
        or px-result-output(1:5) not = "final"
        or ex-history-call-id not = "edited-id"
        or ex-history-call-name not = "echo2"
        or ex-history-call-input(1:18) not = '{"value":"edited"}'
        or ex-history-tool-call-id not = "edited-id"
        or ex-proposal-id not = "orig"
        or ex-proposal-name not = "echo"
        or ex-proposal-input(1:20) not = '{"value":"original"}'
        perform fail-case
    end-if.

exec01-hitl.
    perform reset-case
    move "EXEC-01 HITL edit" to test-name
    move 2 to ex-mode
    move "ex-interrupt" to px-interrupt-program
    move 1 to px-interrupt-count
    move "echo" to px-interrupt-tools(1)
    perform run-legacy
    if px-result-error not = spaces
        or ex-model-count not = 2
        or ex-history-call-id not = "orig"
        or ex-history-call-name not = "echo"
        or ex-history-call-input(1:18) not = '{"value":"edited"}'
        or ex-history-tool-call-id not = "orig"
        perform fail-case
    end-if.

exec02-order.
    perform reset-case
    move "EXEC-02 stream middleware" to test-name
    move 3 to ex-mode
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    move 2 to px-cand-model-mw-count
    move "ex-mw-outer" to px-cand-model-mw-programs(1)
    move "ex-mw-inner" to px-cand-model-mw-programs(2)
    move "ex-stream" to px-stream-program
    perform run-candidate
    move ex-middleware-count to saved-order-count
    perform varying i from 1 by 1 until i > saved-order-count
        move ex-middleware-order(i) to saved-order(i)
    end-perform
    if px-result-error not = spaces
        or ex-model-count not = 1
        or px-result-output(1:5) not = "plain"
        or saved-order-count not = 2
        or saved-order(1) not = "outer"
        or saved-order(2) not = "inner"
        perform fail-case
    end-if
    perform reset-case
    move "EXEC-02 non-stream middleware" to test-name
    move 3 to ex-mode
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    move 2 to px-cand-model-mw-count
    move "ex-mw-outer" to px-cand-model-mw-programs(1)
    move "ex-mw-inner" to px-cand-model-mw-programs(2)
    perform run-candidate
    if px-result-error not = spaces
        or ex-model-count not = 1
        or ex-middleware-count not = saved-order-count
        or ex-middleware-order(1) not = saved-order(1)
        or ex-middleware-order(2) not = saved-order(2)
        perform fail-case
    end-if.

exec03-batch.
    perform reset-case
    move "EXEC-03 batch outcomes" to test-name
    move 4 to ex-mode
    move 1 to ex-tool-fail
    move "ex-observer" to px-cand-tool-observer-program
    move 1 to px-cand-scope-provided
    move 2 to px-cand-scope-count
    move "fail" to px-cand-scope-names(1)
    move 4 to px-cand-scope-lengths(1)
    move "ok" to px-cand-scope-names(2)
    move 2 to px-cand-scope-lengths(2)
    perform run-candidate
    if px-cand-code not = "TOOL_INVOCATION_FAILED"
        or px-cand-operation not = "tool.invoke"
        or px-cand-cause not = "TOOL_BOOM"
        or ex-tool-count not = 2
        or ex-observer-count not = 2
        or ex-observer-name(1) not = "fail"
        or ex-observer-name(2) not = "ok"
        or ex-observer-ok(1) not = 0
        or ex-observer-ok(2) not = 1
        or ex-observer-code(1) not = "TOOL_INVOCATION_FAILED"
        or ex-observer-code(2) not = spaces
        perform fail-case
    end-if.

exec04-precommit.
    perform reset-case
    move "EXEC-04 pre-commit cancel" to test-name
    move 5 to ex-mode
    move 1 to ex-cancel-after
    move "ex-cancel" to px-cancel-program
    move "ex-stream" to px-stream-program
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    perform run-candidate
    if px-cand-code not = "AGENT_CANCELLED"
        or px-cand-category not = "lifecycle"
        or px-cand-operation not = "run.execute"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.failed"
        or ex-stream-count not = 2
        or ex-stream-kind(2) not = "values"
        or ex-stream-step(2) not = 0
        or ex-stream-data-length(2) not = 49
        or ex-stream-data(2)(1:49)
            not = '{"status":"cancelled","reason":"AGENT_CANCELLED"}'
        perform fail-case
    end-if.
    perform reset-case
    move "EXEC-04 cancellation stream delivery failure" to test-name
    move 5 to ex-mode
    move 1 to ex-cancel-after
    move "ex-cancel" to px-cancel-program
    move "ex-stream" to px-stream-program
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    move 1 to ex-stream-fail-projection
    perform run-candidate
    if px-cand-code not = "AGENT_CANCELLED"
        or px-cand-category not = "lifecycle"
        or px-cand-operation not = "run.execute"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.failed"
        or ex-stream-count not = 2
        perform fail-case
    end-if.
    perform reset-case
    move "EXEC-04 post-cleanup cancellation" to test-name
    move 0 to ex-mode
    move 3 to ex-cancel-after
    move "ex-cancel" to px-cancel-program
    move "ex-cleanup" to px-cand-after-run-program
    move "ex-stream" to px-stream-program
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    perform run-candidate
    if px-cand-code not = "AGENT_CANCELLED"
        or px-cand-category not = "lifecycle"
        or px-cand-operation not = "run.execute"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.failed"
        or ex-cleanup-count not = 1
        or ex-stream-count not = 3
        or ex-stream-kind(3) not = "values"
        or ex-stream-step(3) not = 0
        or ex-stream-data-length(3) not = 49
        or ex-stream-data(3)(1:49)
            not = '{"status":"cancelled","reason":"AGENT_CANCELLED"}'
        perform fail-case
    end-if.
    perform reset-case
    move "EXEC-04 legacy pre-commit cancel" to test-name
    move 5 to ex-mode
    move 1 to ex-cancel-after
    move "ex-cancel" to px-cancel-program
    move "ex-stream" to px-stream-program
    perform run-legacy
    if px-result-error not = "AGENT_CANCELLED"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.failed"
        or ex-stream-count not = 2
        or ex-stream-kind(2) not = "values"
        or ex-stream-step(2) not = 0
        or ex-stream-data-length(2) not = 49
        or ex-stream-data(2)(1:49)
            not = '{"status":"cancelled","reason":"AGENT_CANCELLED"}'
        perform fail-case
    end-if.
    perform reset-case
    move "EXEC-04 legacy projection delivery failure" to test-name
    move 5 to ex-mode
    move 1 to ex-cancel-after
    move "ex-cancel" to px-cancel-program
    move "ex-stream" to px-stream-program
    move 1 to ex-stream-fail-projection
    perform run-legacy
    if px-result-error not = "AGENT_CANCELLED"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.failed"
        or ex-stream-count not = 2
        perform fail-case
    end-if.
    perform reset-case
    move "EXEC-04 legacy post-cleanup cancel" to test-name
    move 0 to ex-mode
    move 3 to ex-cancel-after
    move "ex-cancel" to px-cancel-program
    move "ex-cleanup" to px-after-run-program
    move "ex-stream" to px-stream-program
    perform run-legacy
    if px-result-error not = "AGENT_CANCELLED"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.failed"
        or ex-cleanup-count not = 1
        or ex-stream-count not = 3
        or ex-stream-kind(3) not = "values"
        or ex-stream-step(3) not = 0
        or ex-stream-data-length(3) not = 49
        or ex-stream-data(3)(1:49)
            not = '{"status":"cancelled","reason":"AGENT_CANCELLED"}'
        perform fail-case
    end-if.

exec04-committed.
    perform reset-case
    move "EXEC-04 committed completion" to test-name
    move 6 to ex-mode
    move 2 to ex-cancel-after
    move "ex-cancel" to px-cancel-program
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    perform run-candidate
    if px-result-error not = spaces
        or px-result-output(1:4) not = "done"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.completed"
        perform fail-case
    end-if.

exec05-precedence.
    perform reset-case
    move "EXEC-05 primary precedence" to test-name
    move 7 to ex-mode
    move "ex-cleanup" to px-cand-after-run-program
    move 1 to ex-cleanup-fail
    move "run.failed" to ex-event-fail-kind
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    perform run-candidate
    if px-cand-code not = "AGENT_MODEL_FAILED"
        or px-cand-category not = "model"
        or px-cand-operation not = "model.generate"
        or px-cand-cause not = "MODEL_BOOM"
        or ex-cleanup-count not = 1
        or ex-event-count not = 2
        perform fail-case
    end-if.

exec06-delivery.
    perform reset-case
    move "EXEC-06 completion delivery" to test-name
    move 8 to ex-mode
    move "run.completed" to ex-event-fail-kind
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    perform run-candidate
    if px-cand-code not = "SINK_DELIVERY_FAILED"
        or px-cand-category not = "transport"
        or px-cand-operation not = "sink.emit"
        or ex-event-count not = 2
        or ex-event-kind(1) not = "run.started"
        or ex-event-kind(2) not = "run.completed"
        perform fail-case
    end-if.

err03-certainty.
    move "ERR-03 default unknown" to test-name
    initialize px-execution-outcome-request px-execution-outcome
    move "failed" to px-eor-state
    move "AGENT_CANCELLED" to px-eor-reason
    call "praxo-execution-outcome" using px-execution-outcome-request
        px-execution-outcome
    end-call
    if px-out-state not = "failed"
        or px-out-reason not = "AGENT_CANCELLED"
        or px-out-effect-certainty not = "unknown"
        or px-out-retry-authorized not = 0
        perform fail-case
    end-if
    move "ERR-03 verified safe retry" to test-name
    move "committed" to px-eor-certainty
    move 1 to px-eor-effect-verified
    move 1 to px-eor-retry-safe
    call "praxo-execution-outcome" using px-execution-outcome-request
        px-execution-outcome
    end-call
    if px-out-effect-certainty not = "committed"
        or px-out-retry-authorized not = 1
        perform fail-case
    end-if
    move "ERR-03 unknown blocks retry" to test-name
    move "unknown" to px-eor-certainty
    move 1 to px-eor-effect-verified
    move 1 to px-eor-retry-safe
    call "praxo-execution-outcome" using px-execution-outcome-request
        px-execution-outcome
    end-call
    if px-out-effect-certainty not = "unknown"
        or px-out-retry-authorized not = 0
        perform fail-case
    end-if
    move "ERR-03 unverified blocks retry" to test-name
    move "no-effect" to px-eor-certainty
    move 0 to px-eor-effect-verified
    move 1 to px-eor-retry-safe
    call "praxo-execution-outcome" using px-execution-outcome-request
        px-execution-outcome
    end-call
    if px-out-effect-certainty not = "no-effect"
        or px-out-retry-authorized not = 0
        perform fail-case
    end-if
    move "ERR-03 unsafe blocks retry" to test-name
    move "committed" to px-eor-certainty
    move 1 to px-eor-effect-verified
    move 0 to px-eor-retry-safe
    call "praxo-execution-outcome" using px-execution-outcome-request
        px-execution-outcome
    end-call
    if px-out-retry-authorized not = 0
        perform fail-case
    end-if
    move "ERR-03 invalid certainty" to test-name
    move "guaranteed" to px-eor-certainty
    move 1 to px-eor-effect-verified
    move 1 to px-eor-retry-safe
    call "praxo-execution-outcome" using px-execution-outcome-request
        px-execution-outcome
    end-call
    if px-out-effect-certainty not = "unknown"
        or px-out-valid not = 0
        or px-out-retry-authorized not = 0
        perform fail-case
    end-if.

obs01-labels.
    move "OBS-01 allowed label" to test-name
    move "code" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 1 perform fail-case end-if
    move "category" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 1 perform fail-case end-if
    move "operation" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 1 perform fail-case end-if
    move "OBS-01 rejects correlation" to test-name
    move "run_id" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 0 perform fail-case end-if
    move "session_id" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 0 perform fail-case end-if
    move "message" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 0 perform fail-case end-if
    move "tool_name" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 0 perform fail-case end-if
    move "url" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 0 perform fail-case end-if
    move "arguments" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 0 perform fail-case end-if
    move "cause" to px-mlr-label
    call "praxo-execution-metric-label" using px-metric-label-request
    end-call
    if px-mlr-allowed not = 0 perform fail-case end-if
    move "OBS-01 projection" to test-name
    initialize px-candidate-failure px-metric-labels
    move "AGENT_MODEL_FAILED" to px-cand-code
    move "model" to px-cand-category
    move "model.generate" to px-cand-operation
    call "praxo-execution-metric-labels" using px-candidate-failure
        px-metric-labels
    end-call
    if px-ml-code not = "AGENT_MODEL_FAILED"
        or px-ml-category not = "model"
        or px-ml-operation not = "model.generate"
        perform fail-case
    end-if.
end program execution-tests.

identification division.
program-id. ex-model recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 idx binary-long.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-session px-response px-user-data px-status.
    add 1 to ex-model-count
    if ex-mode = 1 or ex-mode = 2
        if ex-model-count = 1
            move spaces to px-answer
            move 0 to px-answer-length
            move 1 to px-call-count
            move "orig" to px-call-id(1)
            move "echo" to px-call-name(1)
            move '{"value":"original"}' to px-call-input(1)
            move 20 to px-call-input-length(1)
            move "orig" to ex-proposal-id
            move "echo" to ex-proposal-name
            move '{"value":"original"}' to ex-proposal-input
            move 20 to ex-proposal-input-length
        else
            perform capture-history
            move "final" to px-answer
            move 5 to px-answer-length
        end-if
    else
        if ex-mode = 3
            move "plain" to px-answer
            move 5 to px-answer-length
        else
            if ex-mode = 4
                if ex-model-count = 1
                    move spaces to px-answer
                    move 0 to px-answer-length
                    move 2 to px-call-count
                    move "one" to px-call-id(1)
                    move "fail" to px-call-name(1)
                    move '{}' to px-call-input(1)
                    move 2 to px-call-input-length(1)
                    move "two" to px-call-id(2)
                    move "ok" to px-call-name(2)
                    move '{}' to px-call-input(2)
                    move 2 to px-call-input-length(2)
                end-if
            else
                if ex-mode = 7
                    move "MODEL_BOOM" to px-status
                else
                    move "done" to px-answer
                    move 4 to px-answer-length
                end-if
            end-if
        end-if
    end-if
    goback.
capture-history.
    move spaces to ex-history-call-id ex-history-call-name
        ex-history-call-input ex-history-tool-call-id
    move 0 to ex-history-call-input-length
    if px-effective-call-count of px-session > 0
        move px-effective-call-id of px-session(1)
            to ex-history-call-id
        move px-effective-call-name of px-session(1)
            to ex-history-call-name
        move px-effective-call-input of px-session(1)
            to ex-history-call-input
        move px-effective-call-input-length of px-session(1)
            to ex-history-call-input-length
    end-if
    perform varying idx from 1 by 1
        until idx > px-message-count of px-session
        if px-role of px-session(idx) = "tool"
            move px-message-call-id of px-session(idx)
                to ex-history-tool-call-id
        end-if
    end-perform.
end program ex-model.

identification division.
program-id. ex-tool recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    add 1 to ex-tool-count
    if ex-tool-fail = 1 and px-tool-name = "fail"
        move "TOOL_BOOM" to px-status
    else
        move px-tool-input to px-tool-output
        move px-tool-input-length to px-tool-output-length
    end-if
    goback.
end program ex-tool.

identification division.
program-id. ex-policy recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-action px-user-data px-status.
    add 1 to ex-policy-count
    goback.
end program ex-policy.

identification division.
program-id. ex-event recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-event px-user-data px-status.
    add 1 to ex-event-count
    if ex-event-count <= 10
        move px-event-kind to ex-event-kind(ex-event-count)
    end-if
    if px-event-kind = "run.completed" and ex-cancel-after = 2
        move 1 to ex-cancel-flag
    end-if
    if ex-event-fail-kind not = spaces
        and px-event-kind = ex-event-fail-kind
        move "SINK_BOOM" to px-status
    end-if
    goback.
end program ex-event.

identification division.
program-id. ex-stream recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-stream-part px-user-data px-status.
    add 1 to ex-stream-count
    if ex-stream-count <= 8
        move px-stream-kind to ex-stream-kind(ex-stream-count)
        move px-stream-step to ex-stream-step(ex-stream-count)
        move px-stream-data to ex-stream-data(ex-stream-count)
        move px-stream-data-length
            to ex-stream-data-length(ex-stream-count)
    end-if
    if ex-stream-fail-projection = 1
        and px-stream-kind = "values"
        and px-stream-step = 0
        and px-stream-data-length = 49
        and px-stream-data(1:49) =
            '{"status":"cancelled","reason":"AGENT_CANCELLED"}'
        move "STREAM_BOOM" to px-status
    end-if
    goback.
end program ex-stream.

identification division.
program-id. ex-cancel recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-action px-user-data px-status.
    if ex-cancel-after = 1 and ex-model-count >= 1
        move "AGENT_CANCELLED" to px-status
    end-if
    if ex-cancel-after = 2 and ex-cancel-flag = 1
        move "AGENT_CANCELLED" to px-status
    end-if
    if ex-cancel-after = 3 and ex-cancel-flag = 1
        move "AGENT_CANCELLED" to px-status
    end-if
    goback.
end program ex-cancel.

identification division.
program-id. ex-before-tool recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-call px-user-data px-status.
    if px-tool-name = "echo"
        move "edited-id" to px-tool-id
        move "echo2" to px-tool-name
        move '{"value":"edited"}' to px-tool-input
        move 18 to px-tool-input-length
    end-if
    goback.
end program ex-before-tool.

identification division.
program-id. ex-interrupt recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
copy "interrupt.cpy".
procedure division using px-call px-interrupt px-user-data px-status.
    move "edit" to px-interrupt-action
    move '{"value":"edited"}' to px-interrupt-input
    move 18 to px-interrupt-input-length
    goback.
end program ex-interrupt.

identification division.
program-id. ex-mw-outer recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
copy "candidate-middleware.cpy".
01 px-session-record.
   copy "history.cpy".
procedure division using px-session-record px-response
    px-cand-model-mw-request px-user-data px-status.
    if px-cmmr-phase = "before"
        add 1 to ex-middleware-count
        if ex-middleware-count <= 8
            move "outer" to ex-middleware-order(ex-middleware-count)
        end-if
    end-if
    goback.
end program ex-mw-outer.

identification division.
program-id. ex-mw-inner recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
copy "candidate-middleware.cpy".
01 px-session-record.
   copy "history.cpy".
procedure division using px-session-record px-response
    px-cand-model-mw-request px-user-data px-status.
    if px-cmmr-phase = "before"
        add 1 to ex-middleware-count
        if ex-middleware-count <= 8
            move "inner" to ex-middleware-order(ex-middleware-count)
        end-if
    end-if
    goback.
end program ex-mw-inner.

identification division.
program-id. ex-observer recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
copy "candidate.cpy".
procedure division using px-candidate-tool-observation px-user-data.
    add 1 to ex-observer-count
    if ex-observer-count <= 4
        move px-obs-call-name to ex-observer-name(ex-observer-count)
        move px-obs-succeeded to ex-observer-ok(ex-observer-count)
        move px-obs-error-code to ex-observer-code(ex-observer-count)
    end-if
    goback.
end program ex-observer.

identification division.
program-id. ex-cleanup recursive.
data division.
linkage section.
copy "api.cpy".
copy "execution-state.cpy".
procedure division using px-result px-user-data px-status.
    add 1 to ex-cleanup-count
    if ex-cancel-after = 3
        move 1 to ex-cancel-flag
    end-if
    if ex-cleanup-fail = 1
        move "CLEANUP_BOOM" to px-status
    end-if
    goback.
end program ex-cleanup.
