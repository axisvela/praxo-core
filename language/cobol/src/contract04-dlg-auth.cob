       >>source format free
identification division.
program-id. praxo-contract04-dlg-auth recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "callbacks.cpy".
01 ws-a-node binary-long.
01 ws-a-i binary-long.
01 ws-a-chk binary-long.
01 ws-a-flag pic 9.
01 ws-a-found pic 9.
01 ws-a-unit pic x(16).
01 ws-a-tool pic x(64).
01 ws-a-tool-clean pic x(64).
01 ws-a-tool-trim pic x(64).
01 ws-a-out pic x(64).
linkage section.
copy "contract04-dstate.cpy".
copy "contract04-delegation.cpy".
procedure division using px-d04-request px-d04-response px-d04-state.
    move spaces to px-d04-outcome px-d04-status
    move 0 to ws-a-node
    perform varying ws-a-i from 1 by 1 until ws-a-i > px-d04-s-node-count
        if function trim(px-d04-n-id(ws-a-i)) = function trim(px-d04-parent-id)
            move ws-a-i to ws-a-node
            exit perform
        end-if
    end-perform
    perform authorize-node
    if ws-a-out = spaces
        move "allowed" to px-d04-outcome
    else
        move ws-a-out to px-d04-outcome
    end-if
    goback.

needle-in-tools.
    move 0 to ws-a-flag
    perform varying ws-a-chk from 1 by 1
        until ws-a-chk > px-d04-n-tool-count(ws-a-node)
        if function trim(px-d04-n-tools(ws-a-node ws-a-chk)) = ws-a-tool-trim
            move 1 to ws-a-flag
            exit perform
        end-if
    end-perform.

needle-in-denied.
    move 0 to ws-a-flag
    perform varying ws-a-chk from 1 by 1
        until ws-a-chk > px-d04-n-denied-count(ws-a-node)
        if function trim(px-d04-n-denied(ws-a-node ws-a-chk)) = ws-a-tool-trim
            move 1 to ws-a-flag
            exit perform
        end-if
    end-perform.

authorize-node.
    move spaces to ws-a-out
    move px-d04-tool to ws-a-tool-clean
    move function trim(px-d04-tool) to ws-a-tool-trim
    move ws-a-tool-trim to ws-a-tool-clean
    if ws-a-node < 1 or ws-a-node > px-d04-s-node-count
        move "parent-denied" to ws-a-out
        exit paragraph
    end-if
    if px-d04-n-cancelled(ws-a-node) = 1
        move "cancelled" to ws-a-out
        exit paragraph
    end-if
    move function trim(px-d04-unit) to ws-a-unit
    if ws-a-unit not = "modelCalls" and ws-a-unit not = "toolCalls"
        move "unit-denied" to ws-a-out
        exit paragraph
    end-if
    if ws-a-unit = "toolCalls"
        perform needle-in-tools
        if ws-a-flag = 0
            move "scope-denied" to ws-a-out
            exit paragraph
        end-if
    end-if
    if px-d04-n-policy-error(ws-a-node) = 1
        move "policy-error" to ws-a-out
        exit paragraph
    end-if
    if ws-a-unit = "toolCalls"
        perform needle-in-denied
        if ws-a-flag = 1
            move "policy-denied" to ws-a-out
            exit paragraph
        end-if
    end-if
    perform check-policies.

check-policies.
    perform varying ws-a-i from 1 by 1
        until ws-a-i > px-d04-n-policy-count(ws-a-node)
            or ws-a-out not = spaces
        if function trim(px-d04-n-policies(ws-a-node ws-a-i)) not = spaces
            initialize px-action px-status
            move "model.generate" to px-action-kind
            if ws-a-unit = "toolCalls"
                move "tool.invoke" to px-action-kind
            end-if
            move ws-a-tool-clean to px-action-tool
            move px-d04-action-input to px-action-input
            move px-d04-action-input-length to px-action-input-length
            call px-d04-n-policies(ws-a-node ws-a-i)
                using px-action px-d04-policy-ud px-status
                on exception move "POLICY_ERROR" to px-status
            end-call
            if px-status not = spaces
                if function trim(px-status) = "POLICY_ERROR"
                    or function trim(px-status) = "POLICY_FAILURE"
                    move "policy-error" to ws-a-out
                else
                    move "policy-denied" to ws-a-out
                end-if
            end-if
        end-if
    end-perform.

end program praxo-contract04-dlg-auth.
