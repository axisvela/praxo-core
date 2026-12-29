       >>source format free
identification division.
program-id. praxo-run-candidate recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
copy "callbacks.cpy".
copy "candidate-request.cpy".
copy "effective.cpy".
copy "execution.cpy".
copy "correlation.cpy".
01 ws-runtime-flags.
   05 ws-deadline-entered pic 9.
   05 ws-correlation-entered pic 9.
   05 ws-outcome-recorded pic 9.
   05 ws-attach-candidate pic x(64).
   05 ws-sec-index binary-long.
   05 ws-saved-secondary-count binary-long.
   05 ws-saved-secondary-errors occurs 8 times pic x(64).
01 work-session.
   copy "history.cpy".
01 ws-numbers.
   05 step-limit binary-long.
   05 step-number binary-long.
   05 call-number binary-long.
   05 allowed-index binary-long.
   05 message-number binary-long.
   05 ws-tool-slot binary-long.
   05 token-total pic 9(17) comp-3.
01 tool-allowed-flag pic 9.
01 tool-error-flag pic 9.
01 tool-succeeded pic 9.
01 batch-stop pic 9.
01 cancel-accepted pic 9.
01 terminal-emitted pic 9.
01 cleanup-done pic 9.
01 ws-code pic x(64).
01 ws-boundary pic x(32).
01 ws-status pic x(64).
01 ws-stream-kind pic x(16).
01 model-boundary pic x(32).
01 ws-terminal pic x(32).
01 tool-error-boundary pic x(32).
01 tool-error-code pic x(64).
01 obs-failure.
   05 obs-code pic x(64).
   05 obs-category pic x(32).
   05 obs-operation pic x(32).
   05 obs-cause pic x(64).
   05 obs-preserved pic 9.
   05 obs-secondary-count binary-long.
   05 obs-secondary-errors occurs 8 times pic x(64).
01 obs-record.
   05 obs-call-id pic x(64).
   05 obs-call-name pic x(64).
   05 obs-call-output pic x(2048).
   05 obs-call-output-length binary-long.
   05 obs-call-error-code pic x(64).
   05 obs-call-error-category pic x(32).
   05 obs-call-error-operation pic x(32).
   05 obs-call-error-cause pic x(64).
   05 obs-call-succeeded pic 9.
linkage section.
copy "inputs.cpy".
copy "candidate.cpy".
procedure division using px-options px-candidate-controls px-session
    px-prompt px-result px-candidate-failure px-user-data.
    initialize px-result px-candidate-failure
    move 0 to terminal-emitted cleanup-done cancel-accepted
    move 0 to ws-deadline-entered ws-correlation-entered ws-outcome-recorded
    call "praxo-candidate-validate" using px-options px-candidate-controls
        px-effective-options px-candidate-failure end-call
    if px-cand-code not = spaces move px-cand-code to px-result-error goback end-if
    initialize work-session
    move px-session to work-session
    if px-message-count of work-session < 0 or px-message-count of work-session > 63
        move spaces to ws-code move "context.prepare" to ws-boundary
        perform classify-status goback end-if
    if px-prompt-length < 0 or > 2048
        move spaces to ws-code move "run.validate" to ws-boundary
        perform classify-status goback end-if
    perform enter-candidate-deadline
    if px-cand-code not = spaces goback end-if
    perform enter-candidate-correlation
    if px-cand-code not = spaces perform leave-candidate-deadline goback end-if
    move px-ef-max-steps to step-limit
    if step-limit <= 0 move 8 to step-limit end-if
    add 1 to px-message-count of work-session
    move px-message-count of work-session to message-number
    initialize px-messages of work-session(message-number)
    move "user" to px-role of work-session(message-number)
    move px-prompt-text to px-content of work-session(message-number)
    move px-prompt-length to px-content-length of work-session(message-number)
    initialize px-event move "run.started" to px-event-kind
    perform emit-event
    if px-cand-code not = spaces perform finalize-candidate-run goback end-if
    initialize px-stream-part
    move "values" to px-stream-kind
    move 0 to px-stream-step
    move px-prompt-text to px-stream-data
    move px-prompt-length to px-stream-data-length
    perform emit-stream
    if px-cand-code not = spaces perform finish-failure goback end-if
    perform varying step-number from 1 by 1 until step-number > step-limit or px-cand-code not = spaces
        perform check-candidate-boundaries
        if px-cand-code not = spaces exit perform end-if
        perform authorize-model
        if px-cand-code not = spaces exit perform end-if
        initialize px-response perform call-model
        if px-cand-code not = spaces exit perform end-if
        perform check-candidate-boundaries
        if px-cand-code not = spaces exit perform end-if
        move step-number to px-result-steps
        if px-answer-length < 0 or > 2048 or px-call-count < 0 or > 8
            or px-input-tokens < 0 or px-output-tokens < 0
            move spaces to ws-code move "model.invalid-response" to ws-boundary
            perform classify-status exit perform end-if
        perform varying call-number from 1 by 1 until call-number > px-call-count
            if px-call-input-length(call-number) < 0 or > 2048
                or px-call-name(call-number) = spaces
                move spaces to ws-code move "model.invalid-response" to ws-boundary
                perform classify-status end-if
        end-perform
        if px-cand-code not = spaces exit perform end-if
        add px-input-tokens to px-result-input-tokens
            on size error move spaces to ws-code move "token-limit" to ws-boundary
                perform classify-status end-add
        add px-output-tokens to px-result-output-tokens
            on size error move spaces to ws-code move "token-limit" to ws-boundary
                perform classify-status end-add
        if px-cand-code not = spaces exit perform end-if
        compute token-total = px-result-input-tokens + px-result-output-tokens
        if px-ef-max-tokens > 0 and token-total > px-ef-max-tokens
            move spaces to ws-code move "token-limit" to ws-boundary
            perform classify-status exit perform end-if
        if px-call-count = 0
            move px-answer to px-result-output
            move px-answer-length to px-result-length
            initialize px-stream-part
            move "messages" to px-stream-kind
            move step-number to px-stream-step
            move px-answer to px-stream-data
            move px-answer-length to px-stream-data-length
            perform emit-stream
            if px-cand-code = spaces perform check-candidate-boundaries end-if
            perform after-run-hooks
            if px-cand-code = spaces perform check-candidate-boundaries end-if
            if px-cand-code = spaces
                initialize px-stream-part
                move "checkpoint" to px-stream-kind
                move step-number to px-stream-step
                move px-result-output to px-stream-data
                move px-result-length to px-stream-data-length
                perform emit-stream end-if
            if px-cand-code = spaces move "run.completed" to ws-terminal
            else move "run.failed" to ws-terminal end-if
            perform emit-terminal perform finalize-candidate-run
            move px-cand-code to px-result-error
            goback
        end-if
        if px-message-count of work-session + 1 + px-call-count > 64
            move spaces to ws-code move "context.prepare" to ws-boundary
            perform classify-status exit perform end-if
        perform append-assistant
        move 0 to batch-stop
        perform varying call-number from 1 by 1 until call-number > px-call-count or batch-stop = 1
            move px-calls(call-number) to px-call
            perform check-candidate-boundaries
            if cancel-accepted = 1 or px-cand-code = "AGENT_DEADLINE_EXCEEDED"
                move 1 to batch-stop exit perform end-if
            perform invoke-tool perform check-candidate-boundaries
            if cancel-accepted = 1 or px-cand-code = "AGENT_DEADLINE_EXCEEDED"
                move 1 to batch-stop end-if
        end-perform
    end-perform
    if px-cand-code = spaces
        move spaces to ws-code move "step-limit" to ws-boundary
        perform classify-status end-if
    perform finish-failure
    goback.
       copy "candidate-execution.cpy".
append-assistant.
    add 1 to px-message-count of work-session
    move px-message-count of work-session to message-number
    initialize px-messages of work-session(message-number)
    move "assistant" to px-role of work-session(message-number)
    move px-answer to px-content of work-session(message-number)
    move px-answer-length to px-content-length of work-session(message-number)
    move px-call-count to px-effective-call-count of work-session
    move px-call-count to px-message-tool-count of work-session(message-number)
    perform varying call-number from 1 by 1 until call-number > px-call-count
        compute ws-tool-slot = (message-number - 1) * 8 + call-number
        move px-call-id(call-number) to px-message-tool-id of work-session(ws-tool-slot)
        move px-call-name(call-number) to px-message-tool-name of work-session(ws-tool-slot)
        move px-call-input(call-number) to px-message-tool-input of work-session(ws-tool-slot)
        move px-call-input-length(call-number) to px-message-tool-input-length of work-session(ws-tool-slot)
        move px-call-id(call-number) to px-effective-call-id of work-session(call-number)
        move px-call-name(call-number) to px-effective-call-name of work-session(call-number)
        move px-call-input(call-number) to px-effective-call-input of work-session(call-number)
        move px-call-input-length(call-number) to px-effective-call-input-length of work-session(call-number)
    end-perform.
call-model.
    move spaces to ws-status model-boundary
    call "praxo-candidate-model-call" using work-session px-response
        px-effective-options px-user-data ws-status model-boundary end-call
    if ws-status not = spaces
        move ws-status to ws-code move model-boundary to ws-boundary
        perform classify-status end-if.
after-run-hooks.
    if cleanup-done = 1 exit paragraph end-if
    move 1 to cleanup-done
    if px-ef-after-run-program not = spaces
        move spaces to ws-status
        call px-ef-after-run-program using px-result px-user-data ws-status
            on exception move "CLEANUP_FAILURE" to ws-status
        end-call
        perform account-cleanup-error
    end-if
    if px-ef-after-run-program-2 not = spaces
        move spaces to ws-status
        call px-ef-after-run-program-2 using px-result px-user-data ws-status
            on exception move "CLEANUP_FAILURE" to ws-status
        end-call
        perform account-cleanup-error
    end-if.
account-cleanup-error.
    if ws-status = spaces exit paragraph end-if
    if px-cand-code = spaces
        move ws-status to ws-code
        move "run.cleanup" to ws-boundary
        perform classify-status
    else
        move ws-status to ws-attach-candidate
        perform attach-candidate-secondary
    end-if.
finish-failure.
    perform after-run-hooks
    move "run.failed" to ws-terminal
    perform emit-terminal
    perform finalize-candidate-run
    move px-cand-code to px-result-error.
emit-terminal.
    if terminal-emitted = 1 exit paragraph end-if
    move 1 to terminal-emitted
    if ws-terminal = "run.failed"
        perform emit-cancellation-projection
    end-if
    initialize px-event
    move ws-terminal to px-event-kind
    perform emit-event.
check-cancelled.
    if px-ef-cancel-program = spaces exit paragraph end-if
    initialize px-action move "run.check" to px-action-kind
    move spaces to ws-status
    call px-ef-cancel-program using px-action px-user-data ws-status
        on exception move "AGENT_CANCELLED" to ws-status end-call
    if ws-status not = spaces
        move ws-status to ws-code move "cancel" to ws-boundary
        move 1 to cancel-accepted perform classify-status end-if.
authorize-model.
    if px-ef-policy-program = spaces exit paragraph end-if
    initialize px-action move "model.generate" to px-action-kind
    perform call-policy.
authorize-tool.
    if px-ef-policy-program = spaces exit paragraph end-if
    initialize px-action
    move "tool.invoke" to px-action-kind
    move px-tool-name to px-action-tool
    move px-tool-input to px-action-input
    move px-tool-input-length to px-action-input-length
    perform call-policy.
call-policy.
    move spaces to ws-status
    call px-ef-policy-program using px-action px-user-data ws-status
        on exception move "POLICY_FAILURE" to ws-status end-call
    if ws-status not = spaces
        move ws-status to ws-code move "policy.authorize" to ws-boundary
        perform classify-status end-if.
check-tool-allowed.
    move 0 to tool-allowed-flag
    if px-ef-scope-count <= 0 exit paragraph end-if
    perform varying allowed-index from 1 by 1 until allowed-index > px-ef-scope-count
        if function trim(px-ef-scope-names(allowed-index)) = function trim(px-tool-name)
            move 1 to tool-allowed-flag exit perform end-if
    end-perform.
invoke-tool.
    move 0 to tool-error-flag tool-succeeded
    move spaces to tool-error-boundary tool-error-code ws-status
    perform check-tool-allowed
    if tool-allowed-flag = 0
        move spaces to ws-code move "tool.authorize" to ws-boundary
        perform classify-status perform record-tool-error exit paragraph end-if
    perform authorize-tool
    if ws-status not = spaces perform record-tool-error exit paragraph end-if
    if px-tool-name = spaces or px-tool-input-length < 0 or > 2048
        move spaces to ws-code move "tool.validate" to ws-boundary
        perform classify-status perform record-tool-error exit paragraph end-if
    perform check-tool-allowed
    if tool-allowed-flag = 0
        move spaces to ws-code move "tool.authorize" to ws-boundary
        perform classify-status perform record-tool-error exit paragraph end-if
    if px-ef-tool-program = spaces
        move spaces to ws-code move "tool.resolve" to ws-boundary
        perform classify-status perform record-tool-error exit paragraph end-if
    initialize px-event move "tool.call" to px-event-kind
    move px-tool-name to px-event-tool
    perform emit-event
    if ws-status not = spaces perform record-tool-error exit paragraph end-if
    move "tasks" to ws-stream-kind
    perform emit-tool-projection
    initialize px-tool-result
    move spaces to ws-status
    call px-ef-tool-program using px-call px-tool-result px-user-data ws-status
        on exception move "TOOL_FAILURE" to ws-status end-call
    if ws-status not = spaces
        move ws-status to ws-code move "tool.invoke" to ws-boundary
        perform classify-status
        move "tasks" to ws-stream-kind
        perform emit-tool-projection perform observe-tool perform record-tool-error
        exit paragraph end-if
    perform check-candidate-boundaries
    if px-cand-code = "AGENT_DEADLINE_EXCEEDED"
        move "tasks" to ws-stream-kind
        perform emit-tool-projection
        exit paragraph
    end-if
    if px-tool-output-length < 0 or > 2048
        move spaces to ws-code move "tool.result" to ws-boundary
        perform classify-status
        move "tasks" to ws-stream-kind
        perform emit-tool-projection perform observe-tool perform record-tool-error
        exit paragraph end-if
    move "tasks" to ws-stream-kind
    perform emit-tool-projection
    add 1 to px-message-count of work-session
    move px-message-count of work-session to message-number
    initialize px-messages of work-session(message-number)
    move "tool" to px-role of work-session(message-number)
    move px-tool-output to px-content of work-session(message-number)
    move px-tool-output-length to px-content-length of work-session(message-number)
    move px-tool-id to px-message-call-id of work-session(message-number)
    move 1 to tool-succeeded
    move "updates" to ws-stream-kind
    perform emit-tool-projection
    perform observe-tool.
record-tool-error.
    move 1 to tool-error-flag
    if tool-error-boundary = spaces
        move ws-boundary to tool-error-boundary
    end-if
    if tool-error-code = spaces
        move ws-code to tool-error-code
    end-if.
observe-tool.
    if px-ef-tool-observer = spaces exit paragraph end-if
    initialize obs-record
    move px-tool-id to obs-call-id
    move px-tool-name to obs-call-name
    if tool-succeeded = 1
        move px-tool-output to obs-call-output
        move px-tool-output-length to obs-call-output-length
        move 1 to obs-call-succeeded
    else
        initialize obs-failure
        move ws-code to px-ccr-code
        move ws-boundary to px-ccr-boundary
        call "praxo-candidate-classify"
            using px-candidate-classify-request obs-failure
        end-call
        move obs-code to obs-call-error-code
        move obs-category to obs-call-error-category
        move obs-operation to obs-call-error-operation
        move obs-cause to obs-call-error-cause
    end-if
    call px-ef-tool-observer using obs-record px-user-data
    end-call.
emit-tool-projection.
    if px-ef-stream-program = spaces exit paragraph end-if
    initialize px-stream-part
    move ws-stream-kind to px-stream-kind
    move step-number to px-stream-step
    move px-tool-name to px-stream-data
    move function length(function trim(px-tool-name))
        to px-stream-data-length
    perform emit-stream.
emit-stream.
    if px-ef-stream-program = spaces exit paragraph end-if
    move spaces to ws-status
    call px-ef-stream-program using px-stream-part px-user-data ws-status
        on exception move "STREAM_DELIVERY_FAILURE" to ws-status
    end-call
    if ws-status not = spaces
        if px-cand-code = spaces
            move ws-status to ws-code
            move "stream.deliver" to ws-boundary
            perform classify-status
        else
            move ws-status to ws-attach-candidate
            perform attach-candidate-secondary
        end-if
    end-if.
emit-event.
    if px-ef-event-program = spaces exit paragraph end-if
    move spaces to ws-status
    call px-ef-event-program using px-event px-user-data ws-status
        on exception move "SINK_DELIVERY_FAILURE" to ws-status
    end-call
    if ws-status not = spaces
        if px-cand-code = spaces
            move ws-status to ws-code
            move "sink.emit" to ws-boundary
            perform classify-status
        else
            move ws-status to ws-attach-candidate
            perform attach-candidate-secondary
        end-if
    end-if.
emit-cancellation-projection.
    if px-cand-code not = "AGENT_CANCELLED"
        or px-ef-stream-program = spaces exit paragraph
    end-if
    initialize px-stream-part
    move "values" to px-stream-kind
    move 0 to px-stream-step
    move '{"status":"cancelled","reason":"AGENT_CANCELLED"}'
        to px-stream-data
    move 49 to px-stream-data-length
    move spaces to ws-status
    call px-ef-stream-program using px-stream-part px-user-data ws-status
        on exception continue
    end-call
    if ws-status not = spaces and px-cand-code not = spaces
        move ws-status to ws-attach-candidate
        perform attach-candidate-secondary
    end-if.
classify-status.
    if px-cand-code not = spaces exit paragraph end-if
    move ws-code to px-ccr-code
    move ws-boundary to px-ccr-boundary
    call "praxo-candidate-classify"
        using px-candidate-classify-request px-candidate-failure
    end-call
    move px-cand-code to px-result-error.
end program praxo-run-candidate.
