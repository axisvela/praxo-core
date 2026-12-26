       >>source format free
identification division.
program-id. praxo-contract04-dlg-model recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-delegation.cpy".
01 ud-inner-buf pic x(4096).
01 ud-inner-view redefines ud-inner-buf.
   05 ud-inner-ptr usage pointer.
linkage section.
copy "api.cpy".
01 ud-rc-view redefines px-user-data.
   05 ud-rc-ptr usage pointer.
copy "contract04-dstate.cpy".
procedure division using px-session px-response px-user-data px-status.
    set address of px-d04-run-context to ud-rc-ptr
    set address of px-d04-state to px-d04-c-state
    set ud-inner-ptr to px-d04-c-ud-ptr
    initialize px-d04-request
    move "CALL" to px-d04-op
    move px-d04-n-id(px-d04-c-node) to px-d04-parent-id
    move "modelCalls" to px-d04-unit
    move ud-inner-buf to px-d04-policy-ud
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    if px-d04-outcome = "dispatched"
        call px-d04-c-model-program using px-session px-response
            ud-inner-buf px-status end-call
        goback
    end-if
    initialize px-response
    evaluate function trim(px-d04-outcome)
        when "budget-denied"
            move "AGENT_MODEL_CALL_LIMIT" to px-status
        when "policy-denied"
            move "AGENT_POLICY_DENIED" to px-status
        when "policy-error"
            move "POLICY_ERROR" to px-status
        when "cancelled"
            move "AGENT_CANCELLED" to px-status
        when other
            move "AGENT_INVALID_OPTIONS" to px-status
    end-evaluate
    goback.
end program praxo-contract04-dlg-model.
