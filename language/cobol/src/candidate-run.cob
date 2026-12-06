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
01 work-session.
   copy "history.cpy".
01 effective-options.
   05 ef-model-program pic x(64).
   05 ef-tool-program pic x(64).
   05 ef-policy-program pic x(64).
   05 ef-event-program pic x(64).
   05 ef-stream-program pic x(64).
   05 ef-cancel-program pic x(64).
   05 ef-max-steps binary-long.
   05 ef-max-tokens pic s9(15) comp-3.
   05 ef-require-policy pic 9.
   05 ef-require-tool-scope pic 9.
01 effective-scope.
   05 ef-scope-count binary-long.
   05 ef-scope-names occurs 8 times pic x(64).
01 ws-numbers.
   05 step-limit binary-long.
   05 step-number binary-long.
   05 call-number binary-long.
   05 allowed-index binary-long.
   05 message-number binary-long.
   05 token-total pic 9(17) comp-3.
01 tool-allowed-flag pic 9.
01 ws-code pic x(64).
01 ws-boundary pic x(32).
01 ws-status pic x(64).
linkage section.
copy "inputs.cpy".
copy "candidate.cpy".
procedure division using px-options px-candidate-controls px-session
    px-prompt px-result px-candidate-failure px-user-data.
    initialize px-result px-candidate-failure
    perform snapshot-effective
    if px-cand-code not = spaces
        move px-cand-code to px-result-error
        goback
    end-if
    initialize work-session
    move px-session to work-session
    if px-message-count of work-session < 0
        or px-message-count of work-session > 63
        move spaces to ws-code
        move "context.prepare" to ws-boundary
        perform classify-status
        goback
    end-if
    if px-prompt-length < 0 or > 2048
        move spaces to ws-code
        move "run.validate" to ws-boundary
        perform classify-status
        goback
    end-if
    move ef-max-steps to step-limit
    if step-limit <= 0 move 8 to step-limit end-if
    add 1 to px-message-count of work-session
    move px-message-count of work-session to message-number
    initialize px-messages of work-session(message-number)
    move "user" to px-role of work-session(message-number)
    move px-prompt-text to px-content of work-session(message-number)
    move px-prompt-length
        to px-content-length of work-session(message-number)
    initialize px-event
    move "run.started" to px-event-kind
    perform emit-event
    if px-cand-code not = spaces goback end-if
    initialize px-stream-part
    move "values" to px-stream-kind
    move 0 to px-stream-step
    move px-prompt-text to px-stream-data
    move px-prompt-length to px-stream-data-length
    perform emit-stream
    if px-cand-code not = spaces goback end-if
    perform varying step-number from 1 by 1
        until step-number > step-limit or px-cand-code not = spaces
        perform check-cancelled
        if px-cand-code not = spaces exit perform end-if
        perform authorize-model
        if px-cand-code not = spaces exit perform end-if
        initialize px-response
        move spaces to ws-status
        call ef-model-program using work-session px-response
            px-user-data ws-status
            on exception move "MODEL_FAILURE" to ws-status
        end-call
        if ws-status not = spaces
            move ws-status to ws-code
            move "model.generate" to ws-boundary
            perform classify-status
            exit perform
        end-if
        perform check-cancelled
        if px-cand-code not = spaces exit perform end-if
        move step-number to px-result-steps
        if px-answer-length < 0 or > 2048
            or px-call-count < 0 or > 8
            or px-input-tokens < 0 or px-output-tokens < 0
            move spaces to ws-code
            move "model.invalid-response" to ws-boundary
            perform classify-status
            exit perform
        end-if
        perform varying call-number from 1 by 1
            until call-number > px-call-count
            if px-call-input-length(call-number) < 0 or > 2048
                or px-call-name(call-number) = spaces
                move spaces to ws-code
                move "model.invalid-response" to ws-boundary
                perform classify-status
            end-if
        end-perform
        if px-cand-code not = spaces exit perform end-if
        add px-input-tokens to px-result-input-tokens
            on size error
                move spaces to ws-code
                move "token-limit" to ws-boundary
                perform classify-status
        end-add
        add px-output-tokens to px-result-output-tokens
            on size error
                move spaces to ws-code
                move "token-limit" to ws-boundary
                perform classify-status
        end-add
        if px-cand-code not = spaces exit perform end-if
        compute token-total = px-result-input-tokens
            + px-result-output-tokens
        if px-max-tokens > 0 and token-total > px-max-tokens
            move spaces to ws-code
            move "token-limit" to ws-boundary
            perform classify-status
            exit perform
        end-if
        if px-call-count = 0
            move px-answer to px-result-output
            move px-answer-length to px-result-length
            initialize px-stream-part
            move "messages" to px-stream-kind
            move step-number to px-stream-step
            move px-answer to px-stream-data
            move px-answer-length to px-stream-data-length
            perform emit-stream
            if px-cand-code = spaces
                initialize px-event
                move "run.completed" to px-event-kind
                perform emit-event
            end-if
            goback
        end-if
        if px-message-count of work-session + 1 + px-call-count > 64
            move spaces to ws-code
            move "context.prepare" to ws-boundary
            perform classify-status
            exit perform
        end-if
        add 1 to px-message-count of work-session
        move px-message-count of work-session to message-number
        initialize px-messages of work-session(message-number)
        move "assistant" to px-role of work-session(message-number)
        move px-answer to px-content of work-session(message-number)
        move px-answer-length
            to px-content-length of work-session(message-number)
        perform varying call-number from 1 by 1
            until call-number > px-call-count
                or px-cand-code not = spaces
            move px-calls(call-number) to px-call
            perform check-cancelled
            if px-cand-code not = spaces exit perform end-if
            perform invoke-tool
            perform check-cancelled
            if px-cand-code not = spaces exit perform end-if
        end-perform
    end-perform
    if px-cand-code = spaces
        move spaces to ws-code
        move "step-limit" to ws-boundary
        perform classify-status
    end-if
    initialize px-event
    move "run.failed" to px-event-kind
    perform emit-event
    move px-cand-code to px-result-error
    goback.

snapshot-effective.
    move px-model-program to ef-model-program
    move px-tool-program to ef-tool-program
    move px-policy-program to ef-policy-program
    move px-event-program to ef-event-program
    move px-stream-program to ef-stream-program
    move px-cancel-program to ef-cancel-program
    move px-max-steps to ef-max-steps
    move px-max-tokens to ef-max-tokens
    move px-require-policy to ef-require-policy
    move px-require-tool-scope to ef-require-tool-scope
    move 0 to ef-scope-count
    if ef-model-program = spaces
        move spaces to ws-code
        move "run.validate.model" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    if ef-policy-program = spaces
        if px-cand-allow-no-policy not = 1
            or ef-require-policy = 1
            move spaces to ws-code
            move "run.validate.policy" to ws-boundary
            perform classify-status
            exit paragraph
        end-if
    end-if
    if px-cand-scope-provided = 1 and px-cand-allow-all-tools = 1
        move spaces to ws-code
        move "run.validate" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    if px-cand-scope-provided = 1
        if px-cand-scope-count < 0 or > 8
            move spaces to ws-code
            move "run.validate" to ws-boundary
            perform classify-status
            exit paragraph
        end-if
        perform varying allowed-index from 1 by 1
            until allowed-index > px-cand-scope-count
            if px-cand-scope-lengths(allowed-index) < 1
                or px-cand-scope-lengths(allowed-index) > 64
                move spaces to ws-code
                move "run.validate" to ws-boundary
                perform classify-status
                exit paragraph
            end-if
        end-perform
        move px-cand-scope-count to ef-scope-count
        perform varying allowed-index from 1 by 1
            until allowed-index > px-cand-scope-count
            move px-cand-scope-names(allowed-index)
                to ef-scope-names(allowed-index)
        end-perform
    else
        if px-cand-allow-all-tools not = 1
            or ef-require-tool-scope = 1
            move spaces to ws-code
            move "run.validate.scope" to ws-boundary
            perform classify-status
            exit paragraph
        end-if
        if px-cand-registered-count < 0 or > 8
            move spaces to ws-code
            move "run.validate" to ws-boundary
            perform classify-status
            exit paragraph
        end-if
        move px-cand-registered-count to ef-scope-count
        perform varying allowed-index from 1 by 1
            until allowed-index > px-cand-registered-count
            move px-cand-registered-names(allowed-index)
                to ef-scope-names(allowed-index)
        end-perform
    end-if
    if px-cand-require-stream = 1 and px-cand-model-streams not = 1
        move spaces to ws-code
        move "model.unsupported" to ws-boundary
        perform classify-status
        exit paragraph
    end-if.

check-cancelled.
    if ef-cancel-program = spaces exit paragraph end-if
    initialize px-action
    move "run.check" to px-action-kind
    move spaces to ws-status
    call ef-cancel-program using px-action px-user-data ws-status
        on exception move "AGENT_CANCELLED" to ws-status
    end-call
    if ws-status not = spaces
        move ws-status to ws-code
        move "cancel" to ws-boundary
        perform classify-status
    end-if.

authorize-model.
    if ef-policy-program = spaces exit paragraph end-if
    initialize px-action
    move "model.generate" to px-action-kind
    perform call-policy.

authorize-tool.
    if ef-policy-program = spaces exit paragraph end-if
    initialize px-action
    move "tool.invoke" to px-action-kind
    move px-tool-name to px-action-tool
    move px-tool-input to px-action-input
    move px-tool-input-length to px-action-input-length
    perform call-policy.

call-policy.
    move spaces to ws-status
    call ef-policy-program using px-action px-user-data ws-status
        on exception move "POLICY_FAILURE" to ws-status
    end-call
    if ws-status not = spaces
        move ws-status to ws-code
        move "policy.authorize" to ws-boundary
        perform classify-status
    end-if.

check-tool-allowed.
    move 0 to tool-allowed-flag
    if ef-scope-count <= 0 exit paragraph end-if
    perform varying allowed-index from 1 by 1
        until allowed-index > ef-scope-count
        if function trim(ef-scope-names(allowed-index))
            = function trim(px-tool-name)
            move 1 to tool-allowed-flag
            exit perform
        end-if
    end-perform.

invoke-tool.
    perform check-tool-allowed
    if tool-allowed-flag = 0
        move spaces to ws-code
        move "tool.authorize" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    perform authorize-tool
    if px-cand-code not = spaces exit paragraph end-if
    if px-tool-name = spaces
        or px-tool-input-length < 0 or > 2048
        move spaces to ws-code
        move "tool.validate" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    perform check-tool-allowed
    if tool-allowed-flag = 0
        move spaces to ws-code
        move "tool.authorize" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    if ef-tool-program = spaces
        move spaces to ws-code
        move "tool.resolve" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    initialize px-event
    move "tool.call" to px-event-kind
    move px-tool-name to px-event-tool
    perform emit-event
    if px-cand-code not = spaces exit paragraph end-if
    initialize px-tool-result
    move spaces to ws-status
    call ef-tool-program using px-call px-tool-result
        px-user-data ws-status
        on exception move "TOOL_FAILURE" to ws-status
    end-call
    if ws-status not = spaces
        move ws-status to ws-code
        move "tool.invoke" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    if px-tool-output-length < 0 or > 2048
        move spaces to ws-code
        move "tool.result" to ws-boundary
        perform classify-status
        exit paragraph
    end-if
    add 1 to px-message-count of work-session
    move px-message-count of work-session to message-number
    initialize px-messages of work-session(message-number)
    move "tool" to px-role of work-session(message-number)
    move px-tool-output to px-content of work-session(message-number)
    move px-tool-output-length
        to px-content-length of work-session(message-number)
    move px-tool-id
        to px-message-call-id of work-session(message-number).

emit-stream.
    if ef-stream-program = spaces exit paragraph end-if
    move spaces to ws-status
    call ef-stream-program using px-stream-part px-user-data ws-status
        on exception move "STREAM_DELIVERY_FAILURE" to ws-status
    end-call
    if ws-status not = spaces
        move ws-status to ws-code
        move "stream.deliver" to ws-boundary
        perform classify-status
    end-if.

emit-event.
    if ef-event-program = spaces exit paragraph end-if
    move spaces to ws-status
    call ef-event-program using px-event px-user-data ws-status
        on exception move "SINK_DELIVERY_FAILURE" to ws-status
    end-call
    if ws-status not = spaces and px-cand-code = spaces
        move ws-status to ws-code
        move "sink.emit" to ws-boundary
        perform classify-status
    end-if.

classify-status.
    move ws-code to px-ccr-code
    move ws-boundary to px-ccr-boundary
    call "praxo-candidate-classify"
        using px-candidate-classify-request px-candidate-failure
    end-call
    move px-cand-code to px-result-error.
end program praxo-run-candidate.
