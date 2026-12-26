       >>source format free
identification division.
program-id. praxo-contract04-dlg-tool recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-delegation.cpy".
01 ud-inner-buf pic x(4096).
01 ud-inner-view redefines ud-inner-buf.
   05 ud-inner-ptr usage pointer.
01 ws-ti binary-long.
01 ws-tool-prog pic x(64).
linkage section.
copy "api.cpy".
01 ud-rc-view redefines px-user-data.
   05 ud-rc-ptr usage pointer.
copy "contract04-dstate.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    set address of px-d04-run-context to ud-rc-ptr
    set address of px-d04-state to px-d04-c-state
    set ud-inner-ptr to px-d04-c-ud-ptr
    initialize px-d04-request
    move "CALL" to px-d04-op
    move px-d04-n-id(px-d04-c-node) to px-d04-parent-id
    move "toolCalls" to px-d04-unit
    move px-tool-name to px-d04-tool
    move px-tool-input to px-d04-action-input
    move px-tool-input-length to px-d04-action-input-length
    move ud-inner-buf to px-d04-policy-ud
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    if px-d04-outcome not = "dispatched"
        initialize px-tool-result
        evaluate function trim(px-d04-outcome)
            when "budget-denied"
                move "AGENT_TOOL_CALL_LIMIT" to px-status
            when "policy-denied"
                move "AGENT_POLICY_DENIED" to px-status
            when "policy-error"
                move "POLICY_ERROR" to px-status
            when "scope-denied"
                move "AGENT_TOOL_NOT_ALLOWED" to px-status
            when "cancelled"
                move "AGENT_CANCELLED" to px-status
            when other
                move "AGENT_INVALID_OPTIONS" to px-status
        end-evaluate
        goback
    end-if
    move spaces to ws-tool-prog
    perform varying ws-ti from 1 by 1 until ws-ti > px-d04-c-tool-count
        if function trim(px-d04-c-tool-names(ws-ti)) = function trim(px-tool-name)
            move px-d04-c-tool-programs(ws-ti) to ws-tool-prog
            exit perform
        end-if
    end-perform
    if ws-tool-prog = spaces
        initialize px-tool-result
        move "TOOL_NOT_FOUND" to px-status
        goback
    end-if
    call ws-tool-prog using px-call px-tool-result ud-inner-buf
        px-status end-call
    goback.
end program praxo-contract04-dlg-tool.
