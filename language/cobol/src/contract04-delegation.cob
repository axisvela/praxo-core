       >>source format free
identification division.
program-id. praxo-contract04-delegation recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-delegation.cpy" replacing leading ==px-d04-== by ==px-dl-==.
01 ws-f-key pic x(64).
01 ws-f-unit pic x(16).
01 ws-f-tool pic x(64).
01 ws-f-core-out pic x(64).
01 ws-f-node binary-long.
01 ws-f-slot binary-long.
01 ws-f-i binary-long.
01 ws-f-j binary-long.
01 ws-f-hold binary-long.
01 ws-f-limit binary-long.
01 ws-f-cons binary-long.
01 ws-f-avail pic 9.
01 ws-f-num pic Z(15)9.
01 ws-f-txt pic x(24).
01 ws-f-num-ed pic Z(15)9.
01 ws-f-node-save binary-long.
linkage section.
copy "contract04-dstate.cpy".
copy "contract04-delegation.cpy".
procedure division using px-d04-request px-d04-response px-d04-state.
    move spaces to px-d04-outcome px-d04-status
    evaluate px-d04-op
        when "INIT" perform call-tree
        when "ADMIT" perform call-tree
        when "CANCEL" perform call-tree
        when "INIT-JSON"
            call "praxo-contract04-dlg-json" using
                px-d04-request px-d04-response px-d04-state end-call
        when "ROOT"
            move 1 to px-d04-node-index
            move 0 to px-d04-depth
            move "root" to px-d04-outcome
        when "AUTHORIZE"
            call "praxo-contract04-dlg-auth" using px-d04-request
                px-d04-response px-d04-state end-call
        when "RESERVE"
            move px-d04-request to px-dl-request
            perform reserve-core
            move ws-f-core-out to px-d04-outcome
        when "DISPATCH"
            move px-d04-request to px-dl-request
            perform dispatch-core
            move ws-f-core-out to px-d04-outcome
        when "RELEASE"
            move px-d04-request to px-dl-request
            perform release-core
            move ws-f-core-out to px-d04-outcome
        when "CALL"
            move px-d04-request to px-dl-request
            perform call-core
            move ws-f-core-out to px-d04-outcome
        when other move "AGENT_INVALID_OPTIONS" to px-d04-status
    end-evaluate
    perform fill-totals
    goback.

fill-totals.
    move px-d04-s-manager-id to px-d04-manager-id
    move px-d04-s-consumed-child to px-d04-consumed-child
    move px-d04-s-consumed-model to px-d04-consumed-model
    move px-d04-s-consumed-tool to px-d04-consumed-tool
    move px-d04-s-effects to px-d04-effects.

call-tree.
    call "praxo-contract04-dlg-tree" using px-d04-request
        px-d04-response px-d04-state end-call.

unit-limits.
    move 0 to ws-f-limit ws-f-cons
    if function trim(ws-f-unit) = "childRuns"
        move px-d04-s-limit-child to ws-f-limit
        move px-d04-s-consumed-child to ws-f-cons
    else
        if function trim(ws-f-unit) = "modelCalls"
            move px-d04-s-limit-model to ws-f-limit
            move px-d04-s-consumed-model to ws-f-cons
        else
            if function trim(ws-f-unit) = "toolCalls"
                move px-d04-s-limit-tool to ws-f-limit
                move px-d04-s-consumed-tool to ws-f-cons
            end-if
        end-if
    end-if.

available-unit.
    move 0 to ws-f-hold
    perform varying ws-f-j from 1 by 1 until ws-f-j > px-d04-s-res-count
        if px-d04-r-active(ws-f-j) = 1
            and function trim(px-d04-r-unit(ws-f-j)) = function trim(ws-f-unit)
            add 1 to ws-f-hold
        end-if
    end-perform
    perform unit-limits
    move 0 to ws-f-avail
    if ws-f-cons + ws-f-hold < ws-f-limit
        move 1 to ws-f-avail
    end-if.

auth-slot.
    move spaces to px-dl-op
    move "AUTHORIZE" to px-dl-op
    move px-d04-n-id(ws-f-node) to px-dl-parent-id
    move ws-f-unit to px-dl-unit
    move ws-f-tool to px-dl-tool
    call "praxo-contract04-dlg-auth" using px-dl-request
        px-dl-response px-d04-state end-call
    move px-dl-outcome to ws-f-core-out.

reserve-core.
    move px-dl-unit to ws-f-unit
    move px-dl-tool to ws-f-tool
    move px-dl-reservation to ws-f-key
    perform find-node-idx
    if ws-f-node = 0
        move "parent-denied" to ws-f-core-out
        exit paragraph
    end-if
    perform auth-slot
    if ws-f-core-out not = "allowed"
        exit paragraph
    end-if
    perform key-used
    if ws-f-avail = 1
        move "reservation-denied" to ws-f-core-out
        exit paragraph
    end-if
    perform available-unit
    if ws-f-avail = 0 or px-d04-s-res-count >= 128
        or px-d04-s-used-res-count >= 128
        move "budget-denied" to ws-f-core-out
        exit paragraph
    end-if
    add 1 to px-d04-s-res-count
    move ws-f-key to px-d04-r-id(px-d04-s-res-count)
    move 1 to px-d04-r-active(px-d04-s-res-count)
    move ws-f-node to px-d04-r-node(px-d04-s-res-count)
    move ws-f-unit to px-d04-r-unit(px-d04-s-res-count)
    move ws-f-tool to px-d04-r-tool(px-d04-s-res-count)
    add 1 to px-d04-s-used-res-count
    move ws-f-key to px-d04-s-used-res(px-d04-s-used-res-count)
    move "reserved" to ws-f-core-out.

key-used.
    move 0 to ws-f-avail
    perform varying ws-f-j from 1 by 1 until ws-f-j > px-d04-s-used-res-count
        if function trim(px-d04-s-used-res(ws-f-j)) = function trim(ws-f-key)
            move 1 to ws-f-avail
            exit perform
        end-if
    end-perform.

find-node-idx.
    move 0 to ws-f-node
    perform varying ws-f-i from 1 by 1 until ws-f-i > px-d04-s-node-count
        if function trim(px-d04-n-id(ws-f-i)) = function trim(px-dl-parent-id)
            move ws-f-i to ws-f-node
            exit perform
        end-if
    end-perform.

find-active-slot.
    move 0 to ws-f-slot
    perform varying ws-f-j from 1 by 1 until ws-f-j > px-d04-s-res-count
        if px-d04-r-active(ws-f-j) = 1
            and function trim(px-d04-r-id(ws-f-j)) = function trim(ws-f-key)
            move ws-f-j to ws-f-slot
            exit perform
        end-if
    end-perform.

dispatch-core.
    move px-dl-reservation to ws-f-key
    perform find-active-slot
    if ws-f-slot = 0
        move "reservation-denied" to ws-f-core-out
        exit paragraph
    end-if
    move 0 to px-d04-r-active(ws-f-slot)
    move px-d04-r-node(ws-f-slot) to ws-f-node
    move px-d04-r-unit(ws-f-slot) to ws-f-unit
    move px-d04-r-tool(ws-f-slot) to ws-f-tool
    move ws-f-node to ws-f-node-save
    perform auth-by-index
    if ws-f-core-out not = "allowed"
        exit paragraph
    end-if
    if function trim(ws-f-unit) = "toolCalls"
        add 1 to px-d04-s-consumed-tool px-d04-s-effects
    else
        if function trim(ws-f-unit) = "modelCalls"
            add 1 to px-d04-s-consumed-model
        else
            add 1 to px-d04-s-consumed-child
        end-if
    end-if
    move "dispatched" to ws-f-core-out.

auth-by-index.
    perform auth-slot.

release-core.
    move px-dl-reservation to ws-f-key
    perform find-active-slot
    if ws-f-slot = 0
        move "reservation-denied" to ws-f-core-out
    else
        move 0 to px-d04-r-active(ws-f-slot)
        move "released" to ws-f-core-out
    end-if.

call-core.
    move px-d04-s-used-res-count to ws-f-limit
    move ws-f-limit to ws-f-num-ed
    move function trim(ws-f-num-ed) to ws-f-txt
    move spaces to ws-f-key
    string "call-" delimited size
        function trim(ws-f-txt) delimited size into ws-f-key end-string
    move ws-f-key to px-dl-reservation
    perform reserve-core
    if ws-f-core-out = "reserved"
        move ws-f-key to px-dl-reservation
        perform dispatch-core
    end-if.

end program praxo-contract04-delegation.
