       >>source format free
identification division.
program-id. praxo-contract04-dlg-agent recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-delegation.cpy" replacing leading ==px-d04-== by ==px-da-==.
copy "api.cpy".
01 ag-ud-view redefines px-user-data.
   05 ag-ud-ptr usage pointer.
copy "contract04-dstate.cpy" replacing leading ==px-d04-== by ==px-dr-==.
01 ws-ag-i binary-long.
01 ws-ag-j binary-long.
01 ws-ag-k binary-long.
01 ws-ag-tidx binary-long.
01 ws-ag-node binary-long.
01 ws-ag-found binary-long.
01 ws-tmp-outcome pic x(64).
linkage section.
copy "contract04-delegation.cpy".
copy "contract04-dstate.cpy".
procedure division using px-d04-request px-d04-response px-d04-state.
    initialize px-d04-response
    evaluate px-d04-op
        when "PAUSE"
            move 1 to px-d04-s-paused
            move "paused" to px-d04-outcome
        when "RESUME"
            move 0 to px-d04-s-paused
            perform resume-tasks
            move "resumed" to px-d04-outcome
        when "LAUNCH"
            perform do-launch
        when "TASK"
            move px-d04-task-index to ws-ag-tidx
            perform load-task-response
        when other
            move "AGENT_INVALID_OPTIONS" to px-d04-status
            move "AGENT_INVALID_OPTIONS" to px-d04-run-error
    end-evaluate
    perform fill-totals
    goback.

fill-totals.
    move px-d04-s-manager-id to px-d04-manager-id
    move px-d04-s-consumed-child to px-d04-consumed-child
    move px-d04-s-consumed-model to px-d04-consumed-model
    move px-d04-s-consumed-tool to px-d04-consumed-tool
    move px-d04-s-effects to px-d04-effects.

resume-tasks.
    perform varying ws-ag-i from 1 by 1 until ws-ag-i > px-d04-s-task-count
        if function trim(px-d04-t-state(ws-ag-i)) = "queued"
            and px-d04-t-done(ws-ag-i) = 0
            move ws-ag-i to ws-ag-tidx
            perform execute-task
        end-if
    end-perform.

do-launch.
    move 0 to px-d04-task-ok
    initialize px-da-request px-da-response
    move px-d04-request to px-da-request
    move "ADMIT" to px-da-op
    call "praxo-contract04-delegation" using px-da-request
        px-da-response px-d04-state end-call
    if function trim(px-da-outcome) not = "admitted"
        add 1 to px-d04-s-tasks-refused
        evaluate function trim(px-da-outcome)
            when "cancelled"
                move "AGENT_CANCELLED" to px-d04-run-error
            when "scope-denied"
                move "AGENT_TOOL_NOT_ALLOWED" to px-d04-run-error
            when other
                move "AGENT_INVALID_OPTIONS" to px-d04-run-error
        end-evaluate
        move px-da-outcome to px-d04-outcome
        exit paragraph
    end-if
    if px-d04-s-task-count >= 32
        add 1 to px-d04-s-tasks-refused
        move "AGENT_INVALID_OPTIONS" to px-d04-run-error
        move "budget-denied" to px-d04-outcome
        exit paragraph
    end-if
    add 1 to px-d04-s-task-count
    move px-d04-s-task-count to ws-ag-tidx
    move ws-ag-tidx to px-d04-task-index-out
    move 1 to px-d04-task-ok
    move px-da-node-index to px-d04-t-node(ws-ag-tidx)
    move "queued" to px-d04-t-state(ws-ag-tidx)
    move 0 to px-d04-t-done(ws-ag-tidx)
    move spaces to px-d04-t-error(ws-ag-tidx)
    move spaces to px-d04-t-output(ws-ag-tidx)
    move 0 to px-d04-t-output-length(ws-ag-tidx)
    move px-d04-model-program to px-d04-t-model-program(ws-ag-tidx)
    move px-d04-interrupt-program to px-d04-t-interrupt-program(ws-ag-tidx)
    move px-d04-interrupt-count to px-d04-t-interrupt-count(ws-ag-tidx)
    move 0 to px-d04-t-interrupt-count(ws-ag-tidx)
    if px-d04-interrupt-program not = spaces
        move px-d04-interrupt-count to px-d04-t-interrupt-count(ws-ag-tidx)
    end-if
    perform varying ws-ag-j from 1 by 1 until ws-ag-j > 8
        if ws-ag-j <= px-d04-t-interrupt-count(ws-ag-tidx)
            move px-d04-interrupt-tools(ws-ag-j)
                to px-d04-t-interrupt-tools(ws-ag-tidx ws-ag-j)
        end-if
    end-perform
    set px-d04-t-ud-ptr(ws-ag-tidx) to px-d04-inner-ud-ptr
    if px-d04-s-paused = 0
        perform execute-task
    end-if
    perform load-task-response.

load-task-response.
    if ws-ag-tidx < 1 or ws-ag-tidx > px-d04-s-task-count
        move 0 to px-d04-task-ok
        move "invalid" to px-d04-task-state
        exit paragraph
    end-if
    move px-d04-t-state(ws-ag-tidx) to px-d04-task-state
    move px-d04-t-state(ws-ag-tidx) to px-d04-outcome
    move px-d04-t-done(ws-ag-tidx) to px-d04-task-done
    move px-d04-t-error(ws-ag-tidx) to px-d04-run-error
    move px-d04-t-output(ws-ag-tidx) to px-d04-run-output
    move ws-ag-tidx to px-d04-task-index-out.

execute-task.
    if ws-ag-tidx < 1 or ws-ag-tidx > px-d04-s-task-count
        exit paragraph
    end-if
    if px-d04-t-done(ws-ag-tidx) = 1
        exit paragraph
    end-if
    move px-d04-t-node(ws-ag-tidx) to ws-ag-node
    if ws-ag-node < 1 or ws-ag-node > px-d04-s-node-count
        move "failed" to px-d04-t-state(ws-ag-tidx)
        move "AGENT_INVALID_OPTIONS" to px-d04-t-error(ws-ag-tidx)
        move 1 to px-d04-t-done(ws-ag-tidx)
        exit paragraph
    end-if
    if px-d04-n-cancelled(ws-ag-node) = 1
        move "cancelled" to px-d04-t-state(ws-ag-tidx)
        move "AGENT_CANCELLED" to px-d04-t-error(ws-ag-tidx)
        move spaces to px-d04-t-output(ws-ag-tidx)
        move 0 to px-d04-t-output-length(ws-ag-tidx)
        move 1 to px-d04-t-done(ws-ag-tidx)
        exit paragraph
    end-if
    move "running" to px-d04-t-state(ws-ag-tidx)
    perform build-run-context
    initialize px-options px-session px-prompt px-result px-user-data
    move "praxo-contract04-dlg-model" to px-model-program
    move "praxo-contract04-dlg-tool" to px-tool-program
    move "praxo-contract04-dlg-gate" to px-policy-program
    move "praxo-contract04-dlg-cancel" to px-cancel-program
    move 1 to px-require-policy
    move 0 to px-require-tool-scope
    move px-d04-n-tool-count(ws-ag-node) to px-allowed-tool-count
    perform varying ws-ag-j from 1 by 1 until ws-ag-j > 8
        if ws-ag-j <= px-allowed-tool-count
            move px-d04-n-tools(ws-ag-node ws-ag-j) to px-allowed-tools(ws-ag-j)
        end-if
    end-perform
    move 8 to px-max-steps
    move px-d04-t-interrupt-count(ws-ag-tidx) to px-interrupt-count
    move px-d04-t-interrupt-program(ws-ag-tidx) to px-interrupt-program
    perform varying ws-ag-j from 1 by 1 until ws-ag-j > 8
        if ws-ag-j <= px-interrupt-count
            move px-d04-t-interrupt-tools(ws-ag-tidx ws-ag-j)
                to px-interrupt-tools(ws-ag-j)
        end-if
    end-perform
    move "go" to px-prompt-text
    move 2 to px-prompt-length
    set ag-ud-ptr to address of px-dr-run-context
    call "praxo-run" using px-options px-session px-prompt px-result
        px-user-data end-call
    move 1 to px-d04-t-done(ws-ag-tidx)
    if px-d04-n-cancelled(ws-ag-node) = 1
        or function trim(px-result-error) = "AGENT_CANCELLED"
        move "cancelled" to px-d04-t-state(ws-ag-tidx)
        move "AGENT_CANCELLED" to px-d04-t-error(ws-ag-tidx)
        move spaces to px-d04-t-output(ws-ag-tidx)
        move 0 to px-d04-t-output-length(ws-ag-tidx)
    else
        move px-result-output to px-d04-t-output(ws-ag-tidx)
        move px-result-length to px-d04-t-output-length(ws-ag-tidx)
        move px-result-error to px-d04-t-error(ws-ag-tidx)
        if px-result-error not = spaces
            move "failed" to px-d04-t-state(ws-ag-tidx)
        else
            move "completed" to px-d04-t-state(ws-ag-tidx)
        end-if
    end-if.

build-run-context.
    initialize px-dr-run-context
    set px-dr-c-state to address of px-d04-state
    move ws-ag-node to px-dr-c-node
    move px-d04-t-model-program(ws-ag-tidx) to px-dr-c-model-program
    set px-dr-c-ud-ptr to px-d04-t-ud-ptr(ws-ag-tidx)
    move 0 to px-dr-c-tool-count
    perform varying ws-ag-j from 1 by 1 until ws-ag-j > px-d04-n-tool-count(ws-ag-node)
        move 0 to ws-ag-found
        perform varying ws-ag-k from 1 by 1 until ws-ag-k > px-d04-s-frozen-tool-count
            if function trim(px-d04-ft-name(ws-ag-k))
                = function trim(px-d04-n-tools(ws-ag-node ws-ag-j))
                move ws-ag-k to ws-ag-found
                exit perform
            end-if
        end-perform
        if ws-ag-found > 0 and px-dr-c-tool-count < 8
            add 1 to px-dr-c-tool-count
            move px-d04-ft-name(ws-ag-found)
                to px-dr-c-tool-names(px-dr-c-tool-count)
            move px-d04-ft-program(ws-ag-found)
                to px-dr-c-tool-programs(px-dr-c-tool-count)
        end-if
    end-perform.

end program praxo-contract04-dlg-agent.
