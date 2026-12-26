       >>source format free
identification division.
program-id. praxo-contract04-dlg-cancel recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-rc-view redefines px-user-data.
   05 ud-rc-ptr usage pointer.
copy "contract04-dstate.cpy".
procedure division using px-action px-user-data px-status.
    set address of px-d04-run-context to ud-rc-ptr
    set address of px-d04-state to px-d04-c-state
    move spaces to px-status
    if px-d04-c-node >= 1 and px-d04-c-node <= px-d04-s-node-count
        if px-d04-n-cancelled(px-d04-c-node) = 1
            move "AGENT_CANCELLED" to px-status
        end-if
    end-if
    goback.
end program praxo-contract04-dlg-cancel.
