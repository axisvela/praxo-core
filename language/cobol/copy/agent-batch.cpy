invoke-tool-batch.
    initialize px-tool-batch-request px-tool-batch-result
    move px-call-count to px-tb-count
    move px-max-parallel-tools to px-tb-max-parallel
    if px-tb-max-parallel <= 0 move 1 to px-tb-max-parallel end-if
    perform varying call-number from 1 by 1
        until call-number > px-call-count
            or px-result-error not = spaces
        move px-calls(call-number) to px-call
        perform check-boundaries
        if px-result-error not = spaces exit perform end-if
        perform prepare-batch-call
        if px-result-error not = spaces exit perform end-if
        move px-tool-id to px-tb-call-id(call-number)
        move px-tool-name to px-tb-call-name(call-number)
        move px-tool-input to px-tb-call-input(call-number)
        move px-tool-input-length
            to px-tb-call-input-length(call-number)
        initialize px-event
        move "tool.call" to px-event-kind
        move px-tool-name to px-event-tool
        perform emit-event
        move "tasks" to ws-stream-kind
        perform emit-tool-projection
        if px-result-error not = spaces exit paragraph end-if
    end-perform
    if px-result-error not = spaces exit paragraph end-if
    move spaces to px-tool-batch-status
    call px-tool-batch-program using px-tool-batch-request
        px-tool-batch-result px-user-data px-tool-batch-status
        on exception move "TOOL_NOT_FOUND" to px-tool-batch-status
    end-call
    if px-tool-batch-status not = spaces
        move px-tool-batch-status to px-result-error
        exit paragraph
    end-if
    perform check-boundaries
    if px-result-error not = spaces exit paragraph end-if
    if px-tb-result-count not = px-tb-count
        move "INVALID_REQUEST" to px-result-error
        exit paragraph
    end-if
    perform varying call-number from 1 by 1
        until call-number > px-tb-count
            or px-result-error not = spaces
        move px-tb-call-name(call-number) to px-tool-name
        move "tasks" to ws-stream-kind
        perform emit-tool-projection
        if px-tb-result-id(call-number) not = px-tb-call-id(call-number)
            move "INVALID_REQUEST" to px-result-error
            exit perform
        end-if
        if px-tb-result-error(call-number) not = spaces
            move px-tb-result-error(call-number) to px-result-error
            exit perform
        end-if
        if px-tb-result-output-length(call-number) < 0
            or > 2048
            move "INVALID_REQUEST" to px-result-error
            exit perform
        end-if
        add 1 to px-message-count of work-session
        move px-message-count of work-session to message-number
        initialize px-messages of work-session(message-number)
        move "tool" to px-role of work-session(message-number)
        move px-tb-result-output(call-number)
            to px-content of work-session(message-number)
        move px-tb-result-output-length(call-number)
            to px-content-length of work-session(message-number)
        move px-tb-call-id(call-number)
            to px-message-call-id of work-session(message-number)
        move "updates" to ws-stream-kind
        perform emit-tool-projection
    end-perform.
