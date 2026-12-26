       >>source format free
identification division.
program-id. spec04-delegation-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json.cpy".
copy "spec04-json-out.cpy".
copy "spec04-json-merge.cpy".
copy "contract04-dstate.cpy".
copy "contract04-delegation.cpy".
01 ws-spec-root pic x(1024).
01 ws-cases-node binary-long.
01 ws-case-node binary-long.
01 ws-root-node binary-long.
01 ws-steps-node binary-long.
01 ws-step-node binary-long.
01 ws-cur-node binary-long.
01 ws-found-node binary-long.
01 ws-found-flag pic 9.
01 ws-count binary-long.
01 ws-idx binary-long.
01 ws-key pic x(128).
01 ws-str pic x(8192).
01 ws-str-len binary-long.
01 ws-ival binary-long.
01 ws-default-int binary-long.
01 ws-i binary-long.
01 ws-j binary-long.
01 ws-k binary-long.
01 ws-step-count binary-long.
01 ws-cases-count binary-long.
01 ws-traces-ok binary-long value 0.
01 ws-traces-fail binary-long value 0.
01 ws-total-steps binary-long value 0.
01 ws-case-ok pic 9.
01 ws-step-ok pic 9.
01 ws-op pic x(16).
01 ws-exp pic x(64).
01 ws-arr-node binary-long.
01 ws-inner-count binary-long.
01 ws-exp-root binary-long.
01 ws-cons-node binary-long.
01 ws-reset-binary binary-long.
01 ws-str-list occurs 8 times pic x(64).
01 ws-str-list-count binary-long.
01 ws-rk-table occurs 6 pic x(16).
01 ws-case-id pic x(64).
01 ws-root-json pic x(8192).
01 ws-base-json pic x(8192).
01 ws-base-json-len binary-long.
01 ws-root-json-len binary-long.
01 ws-cfg-len binary-long.
01 ws-neg-pass binary-long value 0.
01 ws-neg-one-ok pic 9.
01 ws-neg-fail binary-long value 0.
procedure division.
    move "depth" to ws-rk-table(1)
    move "maxDepth" to ws-rk-table(2)
    move "limits" to ws-rk-table(3)
    move "ledger" to ws-rk-table(4)
    move "allowNoPolicy" to ws-rk-table(5)
    move "policy" to ws-rk-table(6)

    accept ws-spec-root from environment "PRAXO_SPEC_ROOT"
    move spaces to s04j-path
    string function trim(ws-spec-root)
        "/contract-0.4.0/delegation.json" delimited size into s04j-path end-string
    move "LOAD" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    if s04j-status not = "OK"
        display "DELEG FIXTURE LOAD FAILED " s04j-status
        move 1 to return-code
        goback
    end-if

    move s04j-root to ws-cur-node
    move "root" to ws-key
    perform d-get
    move ws-found-node to ws-root-node
    move ws-root-node to s04j-out-node
    move 0 to s04jo-length
    move "SER" to s04jo-op
    move ws-root-node to s04jo-node-a
    call "spec04-json-out" using s04j-context s04jo-opts end-call
    move s04jo-text to ws-base-json
    move s04jo-length to ws-base-json-len

    move s04j-root to ws-cur-node
    move "cases" to ws-key
    perform d-get
    move ws-found-node to ws-cases-node
    move ws-cases-node to ws-cur-node
    perform d-count
    move ws-count to ws-cases-count

    perform varying ws-i from 1 by 1 until ws-i > ws-cases-count
        move ws-cases-node to ws-cur-node
        move ws-i to ws-idx
        perform d-child
        move ws-found-node to ws-case-node
        move ws-case-node to ws-cur-node
        move "id" to ws-key
        perform d-gtext
        move ws-str to ws-case-id

        perform build-merged-root-config
        initialize px-d04-request px-d04-response
        move ws-root-json to px-d04-config-text
        move ws-root-json-len to px-d04-config-length
        move "INIT-JSON" to px-d04-op
        call "praxo-contract04-delegation" using px-d04-request
            px-d04-response px-d04-state end-call
        if px-d04-status not = spaces or px-d04-outcome not = "initialized"
            move 0 to ws-case-ok
            display "DELEG INIT FAILED case=" function trim(ws-case-id)
                " st=" function trim(px-d04-status) " out=" function trim(px-d04-outcome)
        else
            move 1 to ws-case-ok
        end-if

        move ws-case-node to ws-cur-node
        move "steps" to ws-key
        perform d-get
        move ws-found-node to ws-steps-node
        move ws-steps-node to ws-cur-node
        perform d-count
        move ws-count to ws-step-count
        add ws-step-count to ws-total-steps

        perform varying ws-j from 1 by 1 until ws-j > ws-step-count
            move ws-steps-node to ws-cur-node
            move ws-j to ws-idx
            perform d-child
            move ws-found-node to ws-step-node
            perform run-trace-step
            if ws-step-ok = 0
                move 0 to ws-case-ok
            end-if
        end-perform

        perform check-case-expect
        if ws-case-ok = 1
            add 1 to ws-traces-ok
        else
            add 1 to ws-traces-fail
            display "DELEG TRACE FAIL " function trim(ws-case-id)
                " cons=" px-d04-s-consumed-child "," px-d04-s-consumed-model
                "," px-d04-s-consumed-tool " eff=" px-d04-s-effects
        end-if
    end-perform

    perform check-init-negatives

    if ws-traces-ok = 17 and ws-traces-fail = 0 and ws-neg-fail = 0
        display "SPEC04 delegation traces=17 steps=" ws-total-steps " passed"
        display "SPEC04 DELEGATION SUITE PASS token=spec04-del-suite-passed"
        move 0 to return-code
    else
        display "SPEC04 DELEGATION SUITE FAIL traces_ok=" ws-traces-ok
            " traces_fail=" ws-traces-fail " neg_fail=" ws-neg-fail
        move 1 to return-code
    end-if
    goback.

build-merged-root-config.
    move ws-base-json to ws-root-json
    move ws-base-json-len to ws-root-json-len
    move ws-case-node to ws-cur-node
    move "root" to ws-key
    perform d-get
    if ws-found-flag = 1 and s04j-kind(ws-found-node) = "O"
        move ws-found-node to ws-cur-node
        perform d-raw
        move ws-base-json to s04m-base
        move ws-base-json-len to s04m-base-len
        move ws-str to s04m-patch
        move ws-str-len to s04m-patch-len
        call "spec04-json-merge" using s04m-request s04m-result end-call
        if s04m-ok = 1
            move s04m-out to ws-root-json
            move s04m-out-len to ws-root-json-len
        end-if
    end-if.

d-get.
    move 0 to ws-found-node ws-found-flag
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move ws-key to s04j-key
    move "GET" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-node to ws-found-node
    move s04j-found to ws-found-flag.

d-gtext.
    move spaces to ws-str
    move 0 to ws-str-len ws-found-flag
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move ws-key to s04j-key
    move "GTEXT" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-text to ws-str
    move s04j-out-len to ws-str-len
    move s04j-found to ws-found-flag.

d-text.
    move spaces to ws-str
    move 0 to ws-str-len
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move "TEXT" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-text to ws-str
    move s04j-out-len to ws-str-len.

d-raw.
    move spaces to ws-str
    move 0 to ws-str-len
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move "RAW" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-text to ws-str
    move s04j-out-len to ws-str-len.

d-count.
    move 0 to ws-count
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move "COUNT" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-count to ws-count.

d-child.
    move 0 to ws-found-node
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move ws-idx to s04j-index
    move "CHILD" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-node to ws-found-node.

d-int.
    if ws-cur-node <= 0
        move ws-default-int to ws-ival
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move ws-key to s04j-key
    move ws-default-int to s04j-index
    move "GINT" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-intval to ws-ival.

extract-str-array.
    move 0 to ws-str-list-count
    if ws-arr-node <= 0
        exit paragraph
    end-if
    perform varying ws-k from 1 by 1 until ws-k > 8
        move ws-arr-node to s04j-node
        move ws-k to s04j-index
        move "CHILD" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        if s04j-found = 0
            exit perform
        end-if
        move s04j-out-node to s04j-node
        move "TEXT" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        add 1 to ws-str-list-count
        move s04j-out-text to ws-str-list(ws-str-list-count)
    end-perform.

run-trace-step.
    move 1 to ws-step-ok
    initialize px-d04-request px-d04-response
    move ws-step-node to ws-cur-node
    move "op" to ws-key
    perform d-gtext
    move function trim(ws-str) to ws-op
    evaluate function trim(ws-op)
        when "launch"
            move "ADMIT" to px-d04-op
            move ws-step-node to ws-cur-node
            move "parent" to ws-key
            perform d-gtext
            move ws-str to px-d04-parent-id
            move ws-step-node to ws-cur-node
            move "id" to ws-key
            perform d-gtext
            move ws-str to px-d04-id
            move ws-step-node to ws-cur-node
            move "tools" to ws-key
            perform d-get
            move ws-found-node to ws-arr-node
            perform extract-str-array
            move ws-str-list-count to px-d04-step-tool-count
            perform varying ws-k from 1 by 1 until ws-k > ws-str-list-count
                move ws-str-list(ws-k) to px-d04-step-tools(ws-k)
            end-perform
            move ws-step-node to ws-cur-node
            move "deniedTools" to ws-key
            perform d-get
            move ws-found-node to ws-arr-node
            perform extract-str-array
            move ws-str-list-count to px-d04-step-denied-count
            perform varying ws-k from 1 by 1 until ws-k > ws-str-list-count
                move ws-str-list(ws-k) to px-d04-step-denied(ws-k)
            end-perform
            move 0 to ws-reset-binary
            perform varying ws-k from 1 by 1 until ws-k > 6
                move ws-step-node to ws-cur-node
                move ws-rk-table(ws-k) to ws-key
                perform d-get
                add ws-found-flag to ws-reset-binary
            end-perform
            if ws-reset-binary > 0
                move 1 to px-d04-reset-flag
            else
                move 0 to px-d04-reset-flag
            end-if
        when "cancel"
            move "CANCEL" to px-d04-op
            move ws-step-node to ws-cur-node
            move "id" to ws-key
            perform d-gtext
            move ws-str to px-d04-parent-id
        when "reserve"
            move "RESERVE" to px-d04-op
            perform fill-call-step-fields
        when "dispatch"
            move "DISPATCH" to px-d04-op
            move ws-step-node to ws-cur-node
            move "reservation" to ws-key
            perform d-gtext
            move ws-str to px-d04-reservation
        when "release"
            move "RELEASE" to px-d04-op
            move ws-step-node to ws-cur-node
            move "reservation" to ws-key
            perform d-gtext
            move ws-str to px-d04-reservation
        when "call"
            move "CALL" to px-d04-op
            perform fill-call-step-fields
        when other
            move 0 to ws-step-ok
            exit paragraph
    end-evaluate
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    move ws-step-node to ws-cur-node
    move "expect" to ws-key
    perform d-gtext
    move ws-str to ws-exp
    if function trim(px-d04-outcome) not = function trim(ws-exp)
        move 0 to ws-step-ok
        if ws-traces-fail < 4
            display "  STEP MISMATCH " function trim(ws-case-id) " #" ws-j
                " op=" function trim(ws-op) " got=" function trim(px-d04-outcome)
                " want=" function trim(ws-exp)
        end-if
    end-if.

fill-call-step-fields.
    move ws-step-node to ws-cur-node
    move "id" to ws-key
    perform d-gtext
    move ws-str to px-d04-parent-id
    move ws-step-node to ws-cur-node
    move "unit" to ws-key
    perform d-gtext
    move ws-str to px-d04-unit
    move ws-step-node to ws-cur-node
    move "tool" to ws-key
    perform d-gtext
    move ws-str to px-d04-tool
    move ws-step-node to ws-cur-node
    move "reservation" to ws-key
    perform d-gtext
    move ws-str to px-d04-reservation.

check-case-expect.
    if px-d04-s-initialized not = 1
        move 0 to ws-case-ok
        exit paragraph
    end-if
    move ws-case-node to ws-cur-node
    move "expect" to ws-key
    perform d-get
    move ws-found-node to ws-exp-root
    move ws-exp-root to ws-cur-node
    move "effects" to ws-key
    move -1 to ws-default-int
    perform d-int
    if ws-ival not = px-d04-s-effects
        move 0 to ws-case-ok
        display "  EFF MISMATCH " function trim(ws-case-id) " got=" px-d04-s-effects " want=" ws-ival
    end-if
    move ws-exp-root to ws-cur-node
    move "consumed" to ws-key
    perform d-get
    move ws-found-node to ws-cons-node
    move ws-cons-node to ws-cur-node
    move "childRuns" to ws-key
    move -1 to ws-default-int
    perform d-int
    if ws-ival not = px-d04-s-consumed-child
        move 0 to ws-case-ok
        display "  CONS child mismatch " function trim(ws-case-id) " got=" px-d04-s-consumed-child " want=" ws-ival
    end-if
    move ws-cons-node to ws-cur-node
    move "modelCalls" to ws-key
    move -1 to ws-default-int
    perform d-int
    if ws-ival not = px-d04-s-consumed-model
        move 0 to ws-case-ok
        display "  CONS model mismatch " function trim(ws-case-id) " got=" px-d04-s-consumed-model " want=" ws-ival
    end-if
    move ws-cons-node to ws-cur-node
    move "toolCalls" to ws-key
    move -1 to ws-default-int
    perform d-int
    if ws-ival not = px-d04-s-consumed-tool
        move 0 to ws-case-ok
        display "  CONS tool mismatch " function trim(ws-case-id) " got=" px-d04-s-consumed-tool " want=" ws-ival
    end-if.

check-init-negatives.
    perform neg-test-one
    if ws-neg-one-ok = 1 add 1 to ws-neg-pass else add 1 to ws-neg-fail end-if
    perform neg-test-two
    if ws-neg-one-ok = 1 add 1 to ws-neg-pass else add 1 to ws-neg-fail end-if
    perform neg-test-three
    if ws-neg-one-ok = 1 add 1 to ws-neg-pass else add 1 to ws-neg-fail end-if
    perform neg-test-four
    if ws-neg-one-ok = 1 add 1 to ws-neg-pass else add 1 to ws-neg-fail end-if.

neg-test-one.
    initialize px-d04-request px-d04-response px-d04-state
    move '{"tools":["read"],"delegable":["read"],"ceiling":["read"],"limits":{"childRuns":2,"modelCalls":2,"toolCalls":2},"maxDepth":-1}'
        to px-d04-config-text
    compute px-d04-config-length = function length(function trim(px-d04-config-text))
    perform run-neg-check.

neg-test-two.
    initialize px-d04-request px-d04-response px-d04-state
    move '{"tools":["read"],"delegable":["read"],"ceiling":["read"],"limits":{"childRuns":2,"modelCalls":1.5,"toolCalls":2},"maxDepth":1}'
        to px-d04-config-text
    compute px-d04-config-length = function length(function trim(px-d04-config-text))
    perform run-neg-check.

neg-test-three.
    initialize px-d04-request px-d04-response px-d04-state
    move '{"tools":["read"],"delegable":["read"],"ceiling":["read"],"limits":{"childRuns":2,"modelCalls":2},"maxDepth":1}'
        to px-d04-config-text
    compute px-d04-config-length = function length(function trim(px-d04-config-text))
    perform run-neg-check.

neg-test-four.
    initialize px-d04-request px-d04-response px-d04-state
    move '{"tools":["read"],"delegable":["read"],"ceiling":["read"],"limits":{"childRuns":2,"modelCalls":2,"toolCalls":-1},"maxDepth":1}'
        to px-d04-config-text
    compute px-d04-config-length = function length(function trim(px-d04-config-text))
    perform run-neg-check.

run-neg-check.
    move 0 to ws-neg-one-ok
    move "INIT-JSON" to px-d04-op
    call "praxo-contract04-delegation" using px-d04-request
        px-d04-response px-d04-state end-call
    if px-d04-status not = spaces and px-d04-s-initialized = 0
        move 1 to ws-neg-one-ok
    end-if.

end program spec04-delegation-tests.
