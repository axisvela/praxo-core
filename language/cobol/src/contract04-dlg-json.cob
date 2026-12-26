       >>source format free
identification division.
program-id. praxo-contract04-dlg-json recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-delegation.cpy" replacing leading ==px-d04-== by ==px-jr-==.
copy "json.cpy".
01 ws-j-parent binary-long.
01 ws-j-key pic x(64).
01 ws-j-val binary-long.
01 ws-j-found pic 9.
01 ws-j-i binary-long.
01 ws-j-arr binary-long.
01 ws-j-count binary-long.
01 ws-j-int binary-long.
01 ws-j-int-ok pic 9.
01 ws-j-numstr pic x(64).
01 ws-j-k binary-long.
01 ws-j-digits pic 9.
01 ws-j-pic-b binary-long.
01 ws-j-keep-tools binary-long.
01 ws-j-keep-deleg binary-long.
01 ws-j-keep-ceil binary-long.
01 ws-j-num-len binary-long.
01 ws-j-pic binary-long.
linkage section.
copy "contract04-dstate.cpy".
copy "contract04-delegation.cpy".
procedure division using px-d04-request px-d04-response px-d04-state.
    initialize px-jr-request px-d04-response
    move spaces to px-d04-status
    move px-d04-config-text to px-json-text
    move px-d04-config-length to px-json-length
    call "praxo-json-parse" using px-json-input px-json-document
        px-json-error end-call
    if px-json-error not = spaces or px-json-kind(1) not = "O"
        move "AGENT_INVALID_OPTIONS" to px-d04-status
        move "invalid" to px-d04-outcome
        goback
    end-if

    move 1 to ws-j-parent
    move "maxDepth" to ws-j-key
    perform find-field
    perform parse-int-node
    if ws-j-int-ok = 0
        perform fail-json-init
        goback
    end-if
    move ws-j-int to px-jr-max-depth

    move 1 to ws-j-parent
    move "limits" to ws-j-key
    perform find-field
    if ws-j-found = 0 or px-json-kind(ws-j-val) not = "O"
        perform fail-json-init
        goback
    end-if
    move 0 to ws-j-count
    perform varying ws-j-i from 1 by 1 until ws-j-i > px-json-count
        if px-json-parent(ws-j-i) = ws-j-val and px-json-kind(ws-j-i) = "K"
            add 1 to ws-j-count
        end-if
    end-perform
    if ws-j-count not = 3
        perform fail-json-init
        goback
    end-if
    move ws-j-val to ws-j-arr
    move "childRuns" to ws-j-key
    move ws-j-arr to ws-j-parent
    perform find-field
    perform parse-int-node
    if ws-j-int-ok = 0
        perform fail-json-init
        goback
    end-if
    move ws-j-int to px-jr-limit-child
    move ws-j-arr to ws-j-parent
    move "modelCalls" to ws-j-key
    perform find-field
    perform parse-int-node
    if ws-j-int-ok = 0
        perform fail-json-init
        goback
    end-if
    move ws-j-int to px-jr-limit-model
    move ws-j-arr to ws-j-parent
    move "toolCalls" to ws-j-key
    perform find-field
    perform parse-int-node
    if ws-j-int-ok = 0
        perform fail-json-init
        goback
    end-if
    move ws-j-int to px-jr-limit-tool

    move 1 to ws-j-parent
    move "tools" to ws-j-key
    perform read-string-array
    move ws-j-count to px-jr-tools-count
    move ws-j-arr to ws-j-keep-tools
    perform extract-tools-arr

    move 1 to ws-j-parent
    move "delegable" to ws-j-key
    perform read-string-array
    move ws-j-arr to ws-j-keep-deleg
    move ws-j-count to px-jr-delegable-count
    perform extract-deleg-arr

    move 1 to ws-j-parent
    move "ceiling" to ws-j-key
    perform read-string-array
    move ws-j-arr to ws-j-keep-ceil
    move ws-j-count to px-jr-ceiling-count
    perform extract-ceil-arr

    move 1 to ws-j-parent
    move "deniedTools" to ws-j-key
    perform find-field
    move 0 to px-jr-denied-count
    if ws-j-found = 1 and px-json-kind(ws-j-val) = "A"
        move ws-j-val to ws-j-arr
        move 0 to ws-j-count
        perform varying ws-j-i from 1 by 1 until ws-j-i > px-json-count
            if px-json-parent(ws-j-i) = ws-j-arr and px-json-kind(ws-j-i) = "S"
                add 1 to ws-j-count
                if ws-j-count <= 8
                    move px-json-value(ws-j-i) to px-jr-denied(ws-j-count)
                end-if
            end-if
        end-perform
        move ws-j-count to px-jr-denied-count
    end-if
    move 1 to ws-j-parent
    move "policyError" to ws-j-key
    perform find-field
    move 0 to px-jr-policy-error
    if ws-j-found = 1 and px-json-kind(ws-j-val) = "T"
        move 1 to px-jr-policy-error
    end-if

    move 1 to px-jr-max-depth-valid
    move 1 to px-jr-limits-valid
    move "INIT" to px-jr-op
    call "praxo-contract04-dlg-tree" using px-jr-request
        px-d04-response px-d04-state end-call
    if px-d04-outcome = "initialized"
        move spaces to px-d04-status
    end-if
    goback.

fail-json-init.
    move "AGENT_INVALID_OPTIONS" to px-d04-status
    move "invalid" to px-d04-outcome.

find-field.
    move 0 to ws-j-found ws-j-val
    perform varying ws-j-i from 1 by 1 until ws-j-i > px-json-count
        if px-json-parent(ws-j-i) = ws-j-parent
            and px-json-kind(ws-j-i) = "K"
            and function trim(px-json-value(ws-j-i)) = function trim(ws-j-key)
            move 1 to ws-j-found
            compute ws-j-val = ws-j-i + 1
            exit perform
        end-if
    end-perform.

parse-int-node.
    move 0 to ws-j-int-ok ws-j-int
    if ws-j-found = 0 or ws-j-val <= 0
        exit paragraph
    end-if
    if px-json-kind(ws-j-val) not = "N"
        exit paragraph
    end-if
    compute ws-j-num-len = px-json-value-length(ws-j-val)
    if ws-j-num-len < 1 or ws-j-num-len > 10
        exit paragraph
    end-if
    move spaces to ws-j-numstr
    move px-json-value(ws-j-val)(1:ws-j-num-len) to ws-j-numstr(1:ws-j-num-len)
    move 1 to ws-j-digits
    perform varying ws-j-k from 1 by 1 until ws-j-k > ws-j-num-len
        if ws-j-numstr(ws-j-k:1) < "0" or ws-j-numstr(ws-j-k:1) > "9"
            move 0 to ws-j-digits
        end-if
    end-perform
    if ws-j-digits = 0
        exit paragraph
    end-if
    compute ws-j-int = function numval(ws-j-numstr(1:ws-j-num-len))
    if ws-j-int < 0 or ws-j-int > 2147483647
        move 0 to ws-j-int
        exit paragraph
    end-if
    move 1 to ws-j-int-ok.

read-string-array.
    perform find-field
    move 0 to ws-j-count
    if ws-j-found = 0 or px-json-kind(ws-j-val) not = "A"
        exit paragraph
    end-if
    move ws-j-val to ws-j-arr
    perform varying ws-j-i from 1 by 1 until ws-j-i > px-json-count
        if px-json-parent(ws-j-i) = ws-j-arr and px-json-kind(ws-j-i) = "S"
            add 1 to ws-j-count
        end-if
    end-perform
    if ws-j-count > 8
        move 8 to ws-j-count
    end-if.

extract-tools-arr.
    move 0 to ws-j-count
    perform varying ws-j-i from 1 by 1 until ws-j-i > px-json-count
        if px-json-parent(ws-j-i) = ws-j-keep-tools
            and px-json-kind(ws-j-i) = "S"
            add 1 to ws-j-count
            if ws-j-count <= 8
                move px-json-value(ws-j-i) to px-jr-tools(ws-j-count)
            end-if
        end-if
    end-perform
    if ws-j-count > 8
        move 8 to ws-j-count
    end-if
    move ws-j-count to px-jr-tools-count.

extract-deleg-arr.
    move 0 to ws-j-count
    perform varying ws-j-i from 1 by 1 until ws-j-i > px-json-count
        if px-json-parent(ws-j-i) = ws-j-keep-deleg
            and px-json-kind(ws-j-i) = "S"
            add 1 to ws-j-count
            if ws-j-count <= 8
                move px-json-value(ws-j-i) to px-jr-delegable(ws-j-count)
            end-if
        end-if
    end-perform
    if ws-j-count > 8
        move 8 to ws-j-count
    end-if
    move ws-j-count to px-jr-delegable-count.

extract-ceil-arr.
    move 0 to ws-j-count
    perform varying ws-j-i from 1 by 1 until ws-j-i > px-json-count
        if px-json-parent(ws-j-i) = ws-j-keep-ceil
            and px-json-kind(ws-j-i) = "S"
            add 1 to ws-j-count
            if ws-j-count <= 8
                move px-json-value(ws-j-i) to px-jr-ceiling(ws-j-count)
            end-if
        end-if
    end-perform
    if ws-j-count > 8
        move 8 to ws-j-count
    end-if
    move ws-j-count to px-jr-ceiling-count.
end program praxo-contract04-dlg-json.
