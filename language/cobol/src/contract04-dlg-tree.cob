       >>source format free
identification division.
program-id. praxo-contract04-dlg-tree recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-next-manager-id binary-long value 100.
01 ws-num-ed pic Z(15)9.
01 ws-num-txt pic x(24).
01 ws-t-i binary-long.
01 ws-t-j binary-long.
01 ws-t-k binary-long.
01 ws-t-chk binary-long.
01 ws-t-loop binary-long.
01 ws-t-flag pic 9.
01 ws-t-found-node binary-long.
01 ws-t-p binary-long.
01 ws-t-c binary-long.
01 ws-t-hold binary-long.
01 ws-t-pass binary-long.
01 ws-t-changed pic 9.
01 ws-t-str pic x(64).
01 ws-t-cand pic x(64).
linkage section.
copy "contract04-dstate.cpy".
copy "contract04-delegation.cpy".
procedure division using px-d04-request px-d04-response px-d04-state.
    move spaces to px-d04-outcome px-d04-status
    evaluate px-d04-op
        when "INIT" perform do-init
        when "ADMIT" perform do-admit
        when "CANCEL" perform do-cancel
        when other move "AGENT_INVALID_OPTIONS" to px-d04-status
    end-evaluate
    goback.

find-node.
    move 0 to ws-t-found-node
    move ws-t-str to ws-t-str
    perform varying ws-t-chk from 1 by 1 until ws-t-chk > px-d04-s-node-count
        if function trim(px-d04-n-id(ws-t-chk)) = function trim(ws-t-str)
            move ws-t-chk to ws-t-found-node
            exit perform
        end-if
    end-perform.

num-to-str.
    move px-d04-s-sequence to ws-num-ed
    move function trim(ws-num-ed) to ws-num-txt.

do-init.
    move 1 to ws-t-flag
    if px-d04-max-depth < 0 or px-d04-max-depth > 2147483647
        move 0 to ws-t-flag
    end-if
    if px-d04-limit-child < 0 or px-d04-limit-model < 0
        or px-d04-limit-tool < 0
        move 0 to ws-t-flag
    end-if
    if ws-t-flag = 0
        initialize px-d04-state
        move "AGENT_INVALID_OPTIONS" to px-d04-status
        move "AGENT_INVALID_OPTIONS" to px-d04-run-error
        move "invalid" to px-d04-outcome
        exit paragraph
    end-if
    initialize px-d04-state
    add 1 to ws-next-manager-id
    move ws-next-manager-id to px-d04-s-manager-id
    move px-d04-max-depth to px-d04-s-max-depth
    move px-d04-limit-child to px-d04-s-limit-child
    move px-d04-limit-model to px-d04-s-limit-model
    move px-d04-limit-tool to px-d04-s-limit-tool
    move 1 to px-d04-s-initialized
    move 1 to px-d04-s-node-count
    move "root" to px-d04-n-id(1)
    move 0 to px-d04-n-parent(1) px-d04-n-depth(1) px-d04-n-tool-count(1)
        px-d04-n-delegable-count(1) px-d04-n-denied-count(1)
        px-d04-n-cancelled(1) px-d04-n-policy-error(1) px-d04-n-policy-count(1)
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-tools-count
        move px-d04-tools(ws-t-i) to ws-t-str
        perform ceiling-has
        if ws-t-flag = 1
            move 0 to ws-t-flag
            perform root-tool-dup-check
            if ws-t-flag = 0 and px-d04-n-tool-count(1) < 8
                add 1 to px-d04-n-tool-count(1)
                move ws-t-str to px-d04-n-tools(1 px-d04-n-tool-count(1))
            end-if
        end-if
    end-perform
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-delegable-count
        if ws-t-i <= 8
            move px-d04-delegable(ws-t-i) to px-d04-n-delegable(1 ws-t-i)
        end-if
    end-perform
    move px-d04-delegable-count to px-d04-n-delegable-count(1)
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-denied-count
        if ws-t-i <= 8
            move px-d04-denied(ws-t-i) to px-d04-n-denied(1 ws-t-i)
        end-if
    end-perform
    move px-d04-denied-count to px-d04-n-denied-count(1)
    move px-d04-policy-error to px-d04-n-policy-error(1)
    if function trim(px-d04-root-policy-program) not = spaces
        move 1 to px-d04-n-policy-count(1)
        move px-d04-root-policy-program to px-d04-n-policies(1 1)
    end-if
    perform build-frozen
    move "initialized" to px-d04-outcome
    move 1 to px-d04-node-index.

ceiling-has.
    move 0 to ws-t-flag
    perform varying ws-t-j from 1 by 1 until ws-t-j > px-d04-ceiling-count
        if function trim(px-d04-ceiling(ws-t-j)) = function trim(ws-t-str)
            move 1 to ws-t-flag
            exit perform
        end-if
    end-perform.

root-tool-dup-check.
    perform varying ws-t-k from 1 by 1 until ws-t-k > px-d04-n-tool-count(1)
        if function trim(px-d04-n-tools(1 ws-t-k)) = function trim(ws-t-str)
            move 1 to ws-t-flag
            exit perform
        end-if
    end-perform.

build-frozen.
    move 0 to px-d04-s-frozen-tool-count
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-n-tool-count(1)
        move 0 to ws-t-k
        perform varying ws-t-j from 1 by 1 until ws-t-j > px-d04-tools-count
            if function trim(px-d04-tools(ws-t-j))
                = function trim(px-d04-n-tools(1 ws-t-i))
                move ws-t-j to ws-t-k
                exit perform
            end-if
        end-perform
        if ws-t-k > 0 and px-d04-s-frozen-tool-count < 8
            add 1 to px-d04-s-frozen-tool-count
            move px-d04-n-tools(1 ws-t-i) to px-d04-ft-name(px-d04-s-frozen-tool-count)
            move px-d04-tool-programs(ws-t-k) to px-d04-ft-program(px-d04-s-frozen-tool-count)
        end-if
    end-perform.

do-admit.
    move 0 to px-d04-node-index
    if px-d04-reset-flag = 1
        move "reset-denied" to px-d04-outcome
        exit paragraph
    end-if
    move px-d04-parent-id to ws-t-str
    perform find-node
    move ws-t-found-node to ws-t-p
    if ws-t-p = 0
        move "parent-denied" to px-d04-outcome
        exit paragraph
    end-if
    if px-d04-n-cancelled(ws-t-p) = 1
        move "cancelled" to px-d04-outcome
        exit paragraph
    end-if
    move px-d04-id to ws-t-cand
    if function trim(ws-t-cand) = spaces
        perform gen-id
    else
        move ws-t-cand to ws-t-str
        perform find-node
        if ws-t-found-node > 0
            move "identity-denied" to px-d04-outcome
            exit paragraph
        end-if
    end-if
    if px-d04-n-depth(ws-t-p) + 1 > px-d04-s-max-depth
        move "depth-denied" to px-d04-outcome
        exit paragraph
    end-if
    if px-d04-step-tool-count < 0 or px-d04-step-tool-count > 8
        move "scope-denied" to px-d04-outcome
        exit paragraph
    end-if
    perform admit-scope-check
    if ws-t-flag = 0
        move "scope-denied" to px-d04-outcome
        exit paragraph
    end-if
    perform child-budget-avail
    if ws-t-flag = 0
        move "budget-denied" to px-d04-outcome
        exit paragraph
    end-if
    if px-d04-s-node-count >= 64
        move "budget-denied" to px-d04-outcome
        exit paragraph
    end-if
    add 1 to px-d04-s-consumed-child
    add 1 to px-d04-s-node-count
    move px-d04-s-node-count to ws-t-c
    move ws-t-cand to px-d04-n-id(ws-t-c)
    move ws-t-p to px-d04-n-parent(ws-t-c)
    compute px-d04-n-depth(ws-t-c) = px-d04-n-depth(ws-t-p) + 1
    move 0 to px-d04-n-tool-count(ws-t-c) px-d04-n-delegable-count(ws-t-c)
        px-d04-n-denied-count(ws-t-c) px-d04-n-cancelled(ws-t-c)
        px-d04-n-policy-count(ws-t-c)
    move px-d04-n-policy-error(ws-t-p) to px-d04-n-policy-error(ws-t-c)
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-step-tool-count
        move px-d04-step-tools(ws-t-i) to ws-t-str
        move 0 to ws-t-flag
        perform child-tool-dup-check
        if ws-t-flag = 0 and px-d04-n-tool-count(ws-t-c) < 8
            add 1 to px-d04-n-tool-count(ws-t-c)
            move ws-t-str to px-d04-n-tools(ws-t-c px-d04-n-tool-count(ws-t-c))
        end-if
    end-perform
    perform build-child-lists
    move ws-t-c to px-d04-node-index
    move px-d04-n-depth(ws-t-c) to px-d04-depth
    move "admitted" to px-d04-outcome.

gen-id.
    move 1 to ws-t-loop
    perform until ws-t-loop = 0
        add 1 to px-d04-s-sequence
        perform num-to-str
        move spaces to ws-t-cand
        string "child-" delimited size
            function trim(ws-num-txt) delimited size into ws-t-cand end-string
        move ws-t-cand to ws-t-str
        perform find-node
        if ws-t-found-node = 0
            move 0 to ws-t-loop
        end-if
    end-perform.

admit-scope-check.
    move 1 to ws-t-flag
    perform varying ws-t-i from 1 by 1
        until ws-t-i > px-d04-step-tool-count or ws-t-flag = 0
        move px-d04-step-tools(ws-t-i) to ws-t-str
        move 0 to ws-t-j
        perform parent-tool-has
        if ws-t-j = 1
            perform parent-delegable-has
        end-if
        if ws-t-j = 0
            move 0 to ws-t-flag
        end-if
    end-perform.

parent-tool-has.
    perform varying ws-t-chk from 1 by 1 until ws-t-chk > px-d04-n-tool-count(ws-t-p)
        if function trim(px-d04-n-tools(ws-t-p ws-t-chk)) = function trim(ws-t-str)
            move 1 to ws-t-j
            exit perform
        end-if
    end-perform.

parent-delegable-has.
    move 0 to ws-t-j
    perform varying ws-t-chk from 1 by 1 until ws-t-chk > px-d04-n-delegable-count(ws-t-p)
        if function trim(px-d04-n-delegable(ws-t-p ws-t-chk)) = function trim(ws-t-str)
            move 1 to ws-t-j
            exit perform
        end-if
    end-perform.

child-tool-dup-check.
    perform varying ws-t-chk from 1 by 1 until ws-t-chk > px-d04-n-tool-count(ws-t-c)
        if function trim(px-d04-n-tools(ws-t-c ws-t-chk)) = function trim(ws-t-str)
            move 1 to ws-t-flag
            exit perform
        end-if
    end-perform.

child-budget-avail.
    move 0 to ws-t-hold
    perform varying ws-t-k from 1 by 1 until ws-t-k > px-d04-s-res-count
        if px-d04-r-active(ws-t-k) = 1
            and function trim(px-d04-r-unit(ws-t-k)) = "childRuns"
            add 1 to ws-t-hold
        end-if
    end-perform
    move 0 to ws-t-flag
    if px-d04-s-consumed-child + ws-t-hold < px-d04-s-limit-child
        move 1 to ws-t-flag
    end-if.

append-child-denied.
    move 0 to ws-t-flag
    perform varying ws-t-k from 1 by 1 until ws-t-k > px-d04-n-denied-count(ws-t-c)
        if function trim(px-d04-n-denied(ws-t-c ws-t-k)) = function trim(ws-t-str)
            move 1 to ws-t-flag
            exit perform
        end-if
    end-perform
    if ws-t-flag = 0 and px-d04-n-denied-count(ws-t-c) < 8
        add 1 to px-d04-n-denied-count(ws-t-c)
        move ws-t-str to px-d04-n-denied(ws-t-c px-d04-n-denied-count(ws-t-c))
    end-if.

build-child-lists.
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-n-tool-count(ws-t-c)
        move px-d04-n-tools(ws-t-c ws-t-i) to ws-t-str
        perform parent-delegable-has-child
        if ws-t-j = 1 and px-d04-n-delegable-count(ws-t-c) < 8
            add 1 to px-d04-n-delegable-count(ws-t-c)
            move ws-t-str to px-d04-n-delegable(ws-t-c px-d04-n-delegable-count(ws-t-c))
        end-if
    end-perform
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-n-denied-count(ws-t-p)
        move px-d04-n-denied(ws-t-p ws-t-i) to ws-t-str
        perform append-child-denied
    end-perform
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-step-denied-count
        move px-d04-step-denied(ws-t-i) to ws-t-str
        perform append-child-denied
    end-perform
    perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-n-policy-count(ws-t-p)
        if px-d04-n-policy-count(ws-t-c) < 4
            add 1 to px-d04-n-policy-count(ws-t-c)
            move px-d04-n-policies(ws-t-p ws-t-i)
                to px-d04-n-policies(ws-t-c px-d04-n-policy-count(ws-t-c))
        end-if
    end-perform
    if function trim(px-d04-child-policy-program) not = spaces
        and px-d04-n-policy-count(ws-t-c) < 4
        add 1 to px-d04-n-policy-count(ws-t-c)
        move px-d04-child-policy-program
            to px-d04-n-policies(ws-t-c px-d04-n-policy-count(ws-t-c))
    end-if.

parent-delegable-has-child.
    move 0 to ws-t-j
    perform varying ws-t-chk from 1 by 1 until ws-t-chk > px-d04-n-delegable-count(ws-t-p)
        if function trim(px-d04-n-delegable(ws-t-p ws-t-chk)) = function trim(ws-t-str)
            move 1 to ws-t-j
            exit perform
        end-if
    end-perform.

do-cancel.
    move px-d04-parent-id to ws-t-str
    perform find-node
    if ws-t-found-node = 0
        move "parent-denied" to px-d04-outcome
        exit paragraph
    end-if
    move 1 to px-d04-n-cancelled(ws-t-found-node)
    perform varying ws-t-pass from 1 by 1 until ws-t-pass > px-d04-s-node-count
        move 0 to ws-t-changed
        perform varying ws-t-i from 1 by 1 until ws-t-i > px-d04-s-node-count
            if px-d04-n-parent(ws-t-i) > 0
                and px-d04-n-cancelled(px-d04-n-parent(ws-t-i)) = 1
                and px-d04-n-cancelled(ws-t-i) = 0
                move 1 to px-d04-n-cancelled(ws-t-i) ws-t-changed
            end-if
        end-perform
        if ws-t-changed = 0
            exit perform
        end-if
    end-perform
    perform varying ws-t-j from 1 by 1 until ws-t-j > px-d04-s-task-count
        if px-d04-t-done(ws-t-j) = 0
            and function trim(px-d04-t-state(ws-t-j)) = "queued"
            move px-d04-t-node(ws-t-j) to ws-t-c
            if ws-t-c >= 1 and ws-t-c <= px-d04-s-node-count
                if px-d04-n-cancelled(ws-t-c) = 1
                    move "cancelled" to px-d04-t-state(ws-t-j)
                    move "AGENT_CANCELLED" to px-d04-t-error(ws-t-j)
                    move spaces to px-d04-t-output(ws-t-j)
                    move 0 to px-d04-t-output-length(ws-t-j)
                    move 1 to px-d04-t-done(ws-t-j)
                end-if
            end-if
        end-if
    end-perform
    perform varying ws-t-j from 1 by 1 until ws-t-j > px-d04-s-res-count
        if px-d04-r-active(ws-t-j) = 1
            and px-d04-n-cancelled(px-d04-r-node(ws-t-j)) = 1
            move 0 to px-d04-r-active(ws-t-j)
        end-if
    end-perform
    move "cancelled" to px-d04-outcome.

end program praxo-contract04-dlg-tree.
