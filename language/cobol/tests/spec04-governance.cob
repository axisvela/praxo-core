       >>source format free
identification division.
program-id. spec04-governance-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json.cpy".
copy "spec04-json.cpy" replacing leading ==s04j-== by ==c2j-==.
copy "spec04-json-eq.cpy".
copy "api.cpy".
01 ud-ptr-view redefines px-user-data.
   05 ud-ptr usage pointer.
copy "spec04-govctx.cpy".
01 ws-spec-root pic x(1024).
01 ws-vectors-node binary-long.
01 ws-vec-node binary-long.
01 ws-cur-node binary-long.
01 ws-found-node binary-long.
01 ws-found-flag pic 9.
01 ws-count binary-long.
01 ws-idx binary-long.
01 ws-key pic x(128).
01 ws-str pic x(8192).
01 ws-str-len binary-long.
01 ws-bval pic 9.
01 ws-default-b pic 9.
01 ws-ival binary-long.
01 ws-default-int binary-long.
01 ws-vec-count binary-long.
01 ws-common binary-long value 0.
01 ws-skipped binary-long value 0.
01 ws-failed binary-long value 0.
01 ws-seams-node binary-long.
01 ws-seam-id pic x(64).
01 ws-i binary-long.
01 ws-j binary-long.
01 ws-k binary-long.
01 ws-n binary-long.
01 ws-inner-count binary-long.
01 ws-path pic x(256).
01 ws-seg pic x(64).
01 ws-seg-len binary-long.
01 ws-path-len binary-long.
01 ws-char pic x.
01 ws-tools-arr binary-long.
01 ws-exp-node binary-long.
01 ws-exp-save binary-long.
01 ws-exp-arr binary-long.
01 ws-exp-item binary-long.
01 ws-exp-match pic 9.
01 ws-any-match pic 9.
01 ws-exp-error pic 9.
01 ws-act-err pic 9.
01 ws-needle pic x(256).
01 ws-needle-len binary-long.
01 ws-msg-len binary-long.
01 ws-p binary-long.
01 ws-found-sub pic 9.
01 ws-ap binary-long.
01 ws-buf-str pic x(1024).
01 ws-buf-len binary-long.
01 ws-ch pic x.
01 ws-item-node binary-long.
01 ws-tc-node binary-long.
01 ws-tc-arr binary-long.
01 ws-allow-arr binary-long.
01 ws-deny-arr binary-long.
01 ws-policy-node binary-long.
01 ws-script-node binary-long.
01 ws-seam-ok pic 9.
01 ws-case-ok pic 9.
01 ws-hist-ok pic 9.
01 ws-act-root binary-long.
procedure division.
    accept ws-spec-root from environment "PRAXO_SPEC_ROOT"
    move spaces to s04j-path
    string function trim(ws-spec-root)
        "/contract-0.4.0/governance.json" delimited size into s04j-path end-string
    move "LOAD" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    if s04j-status not = "OK"
        display "SPEC04 GOV FIXTURE LOAD FAILED " s04j-status
        move 1 to return-code
        goback
    end-if

    move s04j-root to ws-cur-node
    move "seams" to ws-key
    perform f-get
    move ws-found-node to ws-seams-node

    move s04j-root to ws-cur-node
    move "vectors" to ws-key
    perform f-get
    move ws-found-node to ws-vectors-node
    move ws-vectors-node to ws-cur-node
    perform f-count
    move ws-count to ws-vec-count

    perform varying ws-i from 1 by 1 until ws-i > ws-vec-count
        move ws-vectors-node to ws-cur-node
        move ws-i to ws-idx
        perform f-child
        move ws-found-node to ws-vec-node
        move ws-vec-node to ws-cur-node
        move "scope" to ws-key
        perform f-gtext
        if function trim(ws-str) = "seam"
            move ws-vec-node to ws-cur-node
            move "requiresSeam" to ws-key
            perform f-gtext
            move function trim(ws-str) to ws-seam-id
            move 0 to ws-seam-ok
            if ws-seams-node > 0
                move ws-seams-node to s04j-node
                move ws-seam-id to s04j-key
                move "GET" to s04j-op
                call "spec04-json" using s04j-context s04j-opts end-call
                if s04j-found = 1
                    move 1 to ws-seam-ok
                end-if
            end-if
            if ws-seam-ok = 1
                add 1 to ws-skipped
            else
                add 1 to ws-failed
                display "SPEC04 GOV seam not declared"
            end-if
        else
            perform run-governance-vector
            add 1 to ws-common
            if ws-case-ok = 0
                add 1 to ws-failed
                move ws-vec-node to ws-cur-node
                move "id" to ws-key
                perform f-gtext
                move ws-str to ws-buf-str
                display "SPEC04 GOV VECTOR FAIL " function trim(ws-buf-str)
                    " code=" function trim(px-result-error)
                    " msg=" function trim(px-result-error-message)
                    " inv=" g-inv-count " out=" function trim(px-result-output)
            end-if
        end-if
    end-perform

    if ws-common = 11 and ws-skipped = 1 and ws-failed = 0
        display "SPEC04 governance common=11 passed; skipped=1 Go-only on-tool-call seam"
        display "SPEC04 GOVERNANCE SUITE PASS token=spec04-gov-suite-passed"
        move 0 to return-code
    else
        display "SPEC04 GOVERNANCE SUITE FAIL common=" ws-common
            " skipped=" ws-skipped " failed=" ws-failed
        move 1 to return-code
    end-if
    goback.

f-get.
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

f-gtext.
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

f-text.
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

f-raw.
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

f-count.
    move 0 to ws-count
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move "COUNT" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-count to ws-count.

f-child.
    move 0 to ws-found-node
    if ws-cur-node <= 0
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move ws-idx to s04j-index
    move "CHILD" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-node to ws-found-node.

f-bool.
    if ws-cur-node <= 0
        move ws-default-b to ws-bval
        exit paragraph
    end-if
    move ws-cur-node to s04j-node
    move ws-key to s04j-key
    move ws-default-b to s04j-index
    move "GBOOL" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-bval to ws-bval.

f-int.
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

split-path.
    move 0 to g-path-count ws-seg-len
    move spaces to ws-seg
    compute ws-path-len = function length(function trim(ws-path))
    perform varying ws-k from 1 by 1 until ws-k > ws-path-len
        move ws-path(ws-k:1) to ws-char
        if ws-char = "."
            if g-path-count < 4
                add 1 to g-path-count
                move ws-seg to g-path-keys(g-path-count)
            end-if
            move spaces to ws-seg
            move 0 to ws-seg-len
        else
            if ws-seg-len < 64
                add 1 to ws-seg-len
                move ws-char to ws-seg(ws-seg-len:1)
            end-if
        end-if
    end-perform
    if ws-seg-len > 0 and g-path-count < 4
        add 1 to g-path-count
        move ws-seg to g-path-keys(g-path-count)
    end-if.

run-governance-vector.
    initialize s04g-context
    initialize px-options px-session px-prompt px-result px-user-data

    move ws-vec-node to ws-cur-node
    move "tools" to ws-key
    perform f-get
    move ws-found-node to ws-tools-arr
    move ws-tools-arr to ws-cur-node
    perform f-count
    move ws-count to px-allowed-tool-count
    perform varying ws-j from 1 by 1 until ws-j > px-allowed-tool-count
        move ws-tools-arr to ws-cur-node
        move ws-j to ws-idx
        perform f-child
        move ws-found-node to ws-cur-node
        perform f-text
        move ws-str to px-allowed-tools(ws-j)
    end-perform

    move ws-vec-node to ws-cur-node
    move "script" to ws-key
    perform f-get
    move ws-found-node to ws-script-node
    move ws-script-node to ws-cur-node
    perform f-count
    move ws-count to g-script-count
    perform varying ws-j from 1 by 1 until ws-j > g-script-count
        move ws-script-node to ws-cur-node
        move ws-j to ws-idx
        perform f-child
        move ws-found-node to ws-item-node
        move ws-item-node to ws-cur-node
        move "content" to ws-key
        perform f-gtext
        move ws-str to gs-content(ws-j)
        move ws-str-len to gs-content-len(ws-j)
        move ws-item-node to ws-cur-node
        move "inputTokens" to ws-key
        move 0 to ws-default-int
        perform f-int
        move ws-ival to gs-in-tok(ws-j)
        move ws-item-node to ws-cur-node
        move "outputTokens" to ws-key
        move 0 to ws-default-int
        perform f-int
        move ws-ival to gs-out-tok(ws-j)
        move ws-item-node to ws-cur-node
        move "toolCalls" to ws-key
        perform f-get
        move ws-found-node to ws-tc-arr
        if ws-tc-arr > 0
            move ws-tc-arr to ws-cur-node
            perform f-count
            move ws-count to gs-call-count(ws-j)
            move ws-count to ws-inner-count
            perform varying ws-k from 1 by 1 until ws-k > ws-inner-count
                move ws-tc-arr to ws-cur-node
                move ws-k to ws-idx
                perform f-child
                move ws-found-node to ws-tc-node
                move ws-tc-node to ws-cur-node
                move "id" to ws-key
                perform f-gtext
                move ws-str to gc-id(ws-j ws-k)
                move ws-tc-node to ws-cur-node
                move "name" to ws-key
                perform f-gtext
                move ws-str to gc-name(ws-j ws-k)
                move ws-tc-node to ws-cur-node
                move "arguments" to ws-key
                perform f-get
                move ws-found-node to ws-cur-node
                perform f-raw
                move ws-str to gc-args(ws-j ws-k)
                move ws-str-len to gc-args-len(ws-j ws-k)
            end-perform
        end-if
    end-perform

    move ws-vec-node to ws-cur-node
    move "policy" to ws-key
    perform f-get
    move ws-found-node to ws-policy-node
    if ws-policy-node > 0
        move ws-policy-node to ws-cur-node
        move "denyTools" to ws-key
        perform f-get
        move ws-found-node to ws-deny-arr
        if ws-deny-arr > 0
            move ws-deny-arr to ws-cur-node
            perform f-count
            move ws-count to g-deny-count
            move ws-count to ws-inner-count
            perform varying ws-k from 1 by 1 until ws-k > ws-inner-count
                move ws-deny-arr to ws-cur-node
                move ws-k to ws-idx
                perform f-child
                move ws-found-node to ws-cur-node
                perform f-text
                move ws-str to g-deny-tools(ws-k)
            end-perform
        end-if
        move ws-policy-node to ws-cur-node
        move "allowValues" to ws-key
        perform f-get
        move ws-found-node to ws-allow-arr
        if ws-allow-arr > 0
            move ws-allow-arr to ws-cur-node
            perform f-count
            move ws-count to g-allow-count
            move ws-count to ws-inner-count
            perform varying ws-k from 1 by 1 until ws-k > ws-inner-count
                move ws-allow-arr to ws-cur-node
                move ws-k to ws-idx
                perform f-child
                move ws-found-node to ws-cur-node
                perform f-text
                move ws-str to g-allow-values(ws-k)
            end-perform
        end-if
        move ws-policy-node to ws-cur-node
        move "allowNestedPath" to ws-key
        perform f-gtext
        move ws-str to ws-path
        if ws-found-flag = 0
            move ws-policy-node to ws-cur-node
            move "allowArgument" to ws-key
            perform f-gtext
            move ws-str to ws-path
        end-if
        perform split-path
    end-if

    move ws-vec-node to ws-cur-node
    move "policyErrorOnTool" to ws-key
    perform f-gtext
    move ws-str to g-error-tool

    move ws-vec-node to ws-cur-node
    move "beforeToolPatch" to ws-key
    perform f-get
    if ws-found-flag = 1 and s04j-kind(ws-found-node) = "O"
        move ws-found-node to ws-cur-node
        perform f-raw
        move ws-str to g-patch
        move ws-str-len to g-patch-len
    end-if
    move ws-vec-node to ws-cur-node
    move "beforeToolDeepPatch" to ws-key
    perform f-get
    if ws-found-flag = 1 and s04j-kind(ws-found-node) = "O"
        move ws-found-node to ws-cur-node
        perform f-raw
        move ws-str to g-deep-patch
        move ws-str-len to g-deep-patch-len
    end-if
    move ws-vec-node to ws-cur-node
    move "beforeToolRename" to ws-key
    perform f-gtext
    move ws-str to g-rename

    move ws-vec-node to ws-cur-node
    move "interruptTool" to ws-key
    perform f-gtext
    move ws-str to g-interrupt-tool
    if function trim(g-interrupt-tool) not = spaces
        move 1 to px-interrupt-count
        move g-interrupt-tool to px-interrupt-tools(1)
        move "s04g-interrupt" to px-interrupt-program
        move ws-vec-node to ws-cur-node
        move "interrupt" to ws-key
        perform f-gtext
        move ws-str to g-interrupt-mode
        move ws-vec-node to ws-cur-node
        move "interruptArguments" to ws-key
        perform f-get
        move ws-found-node to ws-cur-node
        perform f-raw
        move ws-str to g-interrupt-args
        move ws-str-len to g-interrupt-args-len
        move ws-vec-node to ws-cur-node
        move "approvalCallbackPatch" to ws-key
        perform f-get
        if ws-found-flag = 1 and s04j-kind(ws-found-node) = "O"
            move ws-found-node to ws-cur-node
            perform f-raw
            move ws-str to g-cb-patch
            move ws-str-len to g-cb-patch-len
        end-if
    end-if

    move ws-vec-node to ws-cur-node
    move "maxSteps" to ws-key
    move 8 to ws-default-int
    perform f-int
    move ws-ival to px-max-steps

    move "s04g-model" to px-model-program
    move "s04g-tool" to px-tool-program
    move "s04g-policy" to px-policy-program
    move "s04g-event" to px-event-program
    move 1 to px-require-policy
    move 1 to px-require-tool-scope
    if g-patch-len > 0 or g-deep-patch-len > 0
        or function trim(g-rename) not = spaces
        move "s04g-before-tool" to px-before-tool-program
    end-if
    move "go" to px-prompt-text
    move 2 to px-prompt-length
    initialize px-user-data
    set ud-ptr to address of s04g-context
    call "praxo-run" using px-options px-session px-prompt px-result
        px-user-data end-call

    move ws-vec-node to ws-cur-node
    move "expect" to ws-key
    perform f-get
    move ws-found-node to ws-exp-save
    move ws-exp-save to ws-cur-node
    move "acceptedOutcomes" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-exp-arr
        move ws-exp-arr to ws-cur-node
        perform f-count
        move ws-count to ws-inner-count
        move 0 to ws-any-match
        perform varying ws-j from 1 by 1 until ws-j > ws-inner-count
            move ws-exp-arr to ws-cur-node
            move ws-j to ws-idx
            perform f-child
            move ws-found-node to ws-exp-node
            perform check-expect-node
            if ws-exp-match = 1
                move 1 to ws-any-match
            end-if
        end-perform
        move ws-any-match to ws-case-ok
    else
        move ws-exp-save to ws-exp-node
        perform check-expect-node
        move ws-exp-match to ws-case-ok
    end-if

    if px-result-error = spaces and g-inv-count > 0
        perform check-history
        if ws-hist-ok = 0
            move 0 to ws-case-ok
        end-if
    end-if.

check-history.
    move 1 to ws-hist-ok
    if g-hist-count not = g-inv-count
        move 0 to ws-hist-ok
        exit paragraph
    end-if
    perform varying ws-k from 1 by 1 until ws-k > g-inv-count
        if function trim(g-hist-names(ws-k))
            not = function trim(g-inv-names(ws-k))
            move 0 to ws-hist-ok
        end-if
        if g-hist-args-len(ws-k) not = g-inv-args-len(ws-k)
            move 0 to ws-hist-ok
        else
            if g-inv-args-len(ws-k) > 0
                if g-hist-args(ws-k)(1:g-inv-args-len(ws-k))
                    not = g-inv-args(ws-k)(1:g-inv-args-len(ws-k))
                    move 0 to ws-hist-ok
                end-if
            end-if
        end-if
    end-perform.

check-expect-node.
    move 1 to ws-exp-match
    move ws-exp-node to ws-cur-node
    move "error" to ws-key
    move 0 to ws-default-b
    perform f-bool
    move ws-bval to ws-exp-error
    if px-result-error = spaces
        move 0 to ws-act-err
    else
        move 1 to ws-act-err
    end-if
    if ws-exp-error not = ws-act-err
        move 0 to ws-exp-match
        exit paragraph
    end-if

    move ws-exp-node to ws-cur-node
    move "errorCode" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-cur-node
        perform f-text
        if function trim(ws-str) not = function trim(px-result-error)
            move 0 to ws-exp-match
            exit paragraph
        end-if
    end-if

    move ws-exp-node to ws-cur-node
    move "errorContains" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-cur-node
        perform f-text
        move ws-str to ws-needle
        compute ws-needle-len = function length(function trim(ws-needle))
        compute ws-msg-len = function length(
            function trim(px-result-error-message))
        move 0 to ws-found-sub
        if ws-needle-len > 0 and ws-msg-len >= ws-needle-len
            perform varying ws-p from 1 by 1
                until ws-p > ws-msg-len - ws-needle-len + 1
                    or ws-found-sub = 1
                if px-result-error-message(ws-p:ws-needle-len)
                    = ws-needle(1:ws-needle-len)
                    move 1 to ws-found-sub
                end-if
            end-perform
        end-if
        if ws-found-sub = 0
            move 0 to ws-exp-match
            exit paragraph
        end-if
    end-if

    move ws-exp-node to ws-cur-node
    move "output" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-cur-node
        perform f-text
        if ws-str-len not = px-result-length
            move 0 to ws-exp-match
            exit paragraph
        else
            if ws-str-len > 0
                if ws-str(1:ws-str-len) not = px-result-output(1:ws-str-len)
                    move 0 to ws-exp-match
                    exit paragraph
                end-if
            end-if
        end-if
    end-if

    move ws-exp-node to ws-cur-node
    move "toolInvocations" to ws-key
    move -1 to ws-default-int
    perform f-int
    if ws-ival >= 0 and ws-ival not = g-inv-count
        move 0 to ws-exp-match
        exit paragraph
    end-if

    move ws-exp-node to ws-cur-node
    move "events" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-idx
        perform build-events-json
        move ws-idx to s04j-eqa-node
        move c2j-root to s04j-eqb-node
        call "spec04-json-eq" using s04j-context c2j-context
            s04j-eq-request s04j-eq-result end-call
        if s04j-eq-ok not = 1
            move 0 to ws-exp-match
            exit paragraph
        end-if
    end-if

    move ws-exp-node to ws-cur-node
    move "invokedArguments" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-idx
        perform build-invargs-json
        move ws-idx to s04j-eqa-node
        move c2j-root to s04j-eqb-node
        call "spec04-json-eq" using s04j-context c2j-context
            s04j-eq-request s04j-eq-result end-call
        if s04j-eq-ok not = 1
            move 0 to ws-exp-match
            exit paragraph
        end-if
    end-if

    move ws-exp-node to ws-cur-node
    move "invokedToolNames" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-idx
        perform build-invnames-json
        move ws-idx to s04j-eqa-node
        move c2j-root to s04j-eqb-node
        call "spec04-json-eq" using s04j-context c2j-context
            s04j-eq-request s04j-eq-result end-call
        if s04j-eq-ok not = 1
            move 0 to ws-exp-match
            exit paragraph
        end-if
    end-if

    move ws-exp-node to ws-cur-node
    move "lastAuthorizedToolName" to ws-key
    perform f-get
    if ws-found-flag = 1
        move ws-found-node to ws-cur-node
        perform f-text
        if function trim(ws-str) not = function trim(g-last-authorized)
            move 0 to ws-exp-match
            exit paragraph
        end-if
    end-if.

emit-c2j.
    if ws-ap < 65530
        add 1 to ws-ap
        move ws-ch to c2j-src(ws-ap:1)
    end-if.

emit-c2j-quote-str.
    move '"' to ws-ch
    perform emit-c2j
    perform varying ws-k from 1 by 1 until ws-k > ws-buf-len
        move ws-buf-str(ws-k:1) to ws-ch
        perform emit-c2j
    end-perform
    move '"' to ws-ch
    perform emit-c2j.

emit-c2j-comma-sep.
    if ws-p > 1
        move ',' to ws-ch
        perform emit-c2j
    end-if.

build-events-json.
    move 0 to ws-ap
    move '[' to ws-ch
    perform emit-c2j
    perform varying ws-p from 1 by 1 until ws-p > g-ev-count
        perform emit-c2j-comma-sep
        move g-ev-kinds(ws-p) to ws-buf-str
        move 32 to ws-buf-len
        perform trim-buf-len
        perform emit-c2j-quote-str
    end-perform
    move ']' to ws-ch
    perform emit-c2j
    move ws-ap to c2j-src-len
    move "PARSE" to c2j-op
    call "spec04-json" using c2j-context c2j-opts end-call.

build-invnames-json.
    move 0 to ws-ap
    move '[' to ws-ch
    perform emit-c2j
    perform varying ws-p from 1 by 1 until ws-p > g-inv-count
        perform emit-c2j-comma-sep
        move g-inv-names(ws-p) to ws-buf-str
        move 64 to ws-buf-len
        perform trim-buf-len
        perform emit-c2j-quote-str
    end-perform
    move ']' to ws-ch
    perform emit-c2j
    move ws-ap to c2j-src-len
    move "PARSE" to c2j-op
    call "spec04-json" using c2j-context c2j-opts end-call.

build-invargs-json.
    move 0 to ws-ap
    move '[' to ws-ch
    perform emit-c2j
    perform varying ws-p from 1 by 1 until ws-p > g-inv-count
        perform emit-c2j-comma-sep
        move g-inv-args(ws-p) to ws-buf-str
        move g-inv-args-len(ws-p) to ws-buf-len
        perform varying ws-k from 1 by 1 until ws-k > ws-buf-len
            move ws-buf-str(ws-k:1) to ws-ch
            perform emit-c2j
        end-perform
    end-perform
    move ']' to ws-ch
    perform emit-c2j
    move ws-ap to c2j-src-len
    move "PARSE" to c2j-op
    call "spec04-json" using c2j-context c2j-opts end-call.

trim-buf-len.
    perform until ws-buf-len = 0 or ws-buf-str(ws-buf-len:1) not = space
        subtract 1 from ws-buf-len
    end-perform.

end program spec04-governance-tests.

identification division.
program-id. s04g-model recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 lm-i binary-long.
01 lm-idx binary-long.
01 lm-count binary-long.
linkage section.
copy "api.cpy".
01 ud-lm redefines px-user-data.
   05 ud-ptr-lm usage pointer.
copy "spec04-govctx.cpy".
procedure division using px-session px-response px-user-data px-status.
    set address of s04g-context to ud-ptr-lm
    move px-effective-call-count to g-hist-count
    if g-hist-count < 0 or g-hist-count > 8
        move 0 to g-hist-count
    end-if
    perform varying lm-i from 1 by 1 until lm-i > g-hist-count
        move px-effective-call-name(lm-i) to g-hist-names(lm-i)
        move px-effective-call-input-length(lm-i)
            to g-hist-args-len(lm-i)
        move px-effective-call-input(lm-i) to g-hist-args(lm-i)
    end-perform
    add 1 to g-script-pos
    if g-script-pos > g-script-count
        move "TEST_SCRIPT_EXHAUSTED" to px-status
        goback
    end-if
    move g-script-pos to lm-idx
    initialize px-response
    move gs-content(lm-idx) to px-answer
    move gs-content-len(lm-idx) to px-answer-length
    move gs-in-tok(lm-idx) to px-input-tokens
    move gs-out-tok(lm-idx) to px-output-tokens
    move gs-call-count(lm-idx) to px-call-count
    perform varying lm-i from 1 by 1 until lm-i > px-call-count
        move gc-id(lm-idx lm-i) to px-call-id(lm-i)
        move gc-name(lm-idx lm-i) to px-call-name(lm-i)
        move gc-args(lm-idx lm-i) to px-call-input(lm-i)
        move gc-args-len(lm-idx lm-i) to px-call-input-length(lm-i)
    end-perform
    move spaces to px-status
    goback.
end program s04g-model.

identification division.
program-id. s04g-policy recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json.cpy".
01 lp-i binary-long.
01 lp-cur binary-long.
01 lp-ok pic 9.
linkage section.
copy "api.cpy".
01 ud-lp redefines px-user-data.
   05 ud-ptr-lp usage pointer.
copy "spec04-govctx.cpy".
procedure division using px-action px-user-data px-status.
    set address of s04g-context to ud-ptr-lp
    move spaces to px-status
    if px-action-kind not = "tool.invoke"
        goback
    end-if
    move px-action-tool to g-last-authorized
    if function trim(g-error-tool) not = spaces
        and function trim(g-error-tool) = function trim(px-action-tool)
        move "POLICY_ERROR" to px-status
        goback
    end-if
    perform varying lp-i from 1 by 1 until lp-i > g-deny-count
        if function trim(g-deny-tools(lp-i)) = function trim(px-action-tool)
            move "AGENT_POLICY_DENIED" to px-status
            goback
        end-if
    end-perform
    if g-path-count > 0
        move spaces to s04j-src
        move px-action-input to s04j-src
        move px-action-input-length to s04j-src-len
        move "PARSE" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        if s04j-status not = "OK"
            move "AGENT_POLICY_DENIED" to px-status
            goback
        end-if
        move s04j-root to lp-cur
        perform varying lp-i from 1 by 1 until lp-i > g-path-count
            if lp-cur > 0
                move lp-cur to s04j-node
                move g-path-keys(lp-i) to s04j-key
                move "GET" to s04j-op
                call "spec04-json" using s04j-context s04j-opts end-call
                move s04j-out-node to lp-cur
                if s04j-found = 0
                    move 0 to lp-cur
                end-if
            end-if
        end-perform
        if lp-cur <= 0
            move "AGENT_POLICY_DENIED" to px-status
            goback
        end-if
        move lp-cur to s04j-node
        move "TEXT" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        move 0 to lp-ok
        perform varying lp-i from 1 by 1 until lp-i > g-allow-count
            if function trim(g-allow-values(lp-i)) = function trim(s04j-out-text)
                move 1 to lp-ok
            end-if
        end-perform
        if lp-ok = 0
            move "AGENT_POLICY_DENIED" to px-status
        end-if
    end-if
    goback.
end program s04g-policy.

identification division.
program-id. s04g-tool recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-lt redefines px-user-data.
   05 ud-ptr-lt usage pointer.
copy "spec04-govctx.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    set address of s04g-context to ud-ptr-lt
    if g-inv-count < 32
        add 1 to g-inv-count
        move px-tool-name to g-inv-names(g-inv-count)
        move px-tool-input to g-inv-args(g-inv-count)
        move px-tool-input-length to g-inv-args-len(g-inv-count)
    end-if
    move "recorded" to px-tool-output
    move 8 to px-tool-output-length
    move spaces to px-status
    goback.
end program s04g-tool.

identification division.
program-id. s04g-event recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-le redefines px-user-data.
   05 ud-ptr-le usage pointer.
copy "spec04-govctx.cpy".
procedure division using px-event px-user-data px-status.
    set address of s04g-context to ud-ptr-le
    if g-ev-count < 64
        add 1 to g-ev-count
        move px-event-kind to g-ev-kinds(g-ev-count)
    end-if
    move spaces to px-status
    goback.
end program s04g-event.

identification division.
program-id. s04g-before-tool recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json-merge.cpy".
linkage section.
copy "api.cpy".
01 ud-lbt redefines px-user-data.
   05 ud-ptr-lbt usage pointer.
copy "spec04-govctx.cpy".
procedure division using px-call px-user-data px-status.
    set address of s04g-context to ud-ptr-lbt
    move spaces to px-status
    if g-deep-patch-len > 0
        move px-tool-input to s04m-base
        move px-tool-input-length to s04m-base-len
        move g-deep-patch to s04m-patch
        move g-deep-patch-len to s04m-patch-len
        call "spec04-json-merge" using s04m-request s04m-result end-call
        if s04m-ok = 1
            move spaces to px-tool-input
            move s04m-out(1:s04m-out-len) to px-tool-input(1:s04m-out-len)
            move s04m-out-len to px-tool-input-length
        end-if
    else
        if g-patch-len > 0
            move px-tool-input to s04m-base
            move px-tool-input-length to s04m-base-len
            move g-patch to s04m-patch
            move g-patch-len to s04m-patch-len
            call "spec04-json-merge" using s04m-request s04m-result end-call
            if s04m-ok = 1
                move spaces to px-tool-input
                move s04m-out(1:s04m-out-len)
                    to px-tool-input(1:s04m-out-len)
                move s04m-out-len to px-tool-input-length
            end-if
        end-if
    end-if
    if function trim(g-rename) not = spaces
        move g-rename to px-tool-name
    end-if
    goback.
end program s04g-before-tool.

identification division.
program-id. s04g-interrupt recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json-merge.cpy".
linkage section.
copy "api.cpy".
01 ud-li redefines px-user-data.
   05 ud-ptr-li usage pointer.
copy "interrupt.cpy".
copy "spec04-govctx.cpy".
procedure division using px-call px-interrupt px-user-data px-status.
    set address of s04g-context to ud-ptr-li
    move spaces to px-status
    if g-cb-patch-len > 0
        move px-tool-input to s04m-base
        move px-tool-input-length to s04m-base-len
        move g-cb-patch to s04m-patch
        move g-cb-patch-len to s04m-patch-len
        call "spec04-json-merge" using s04m-request s04m-result end-call
        if s04m-ok = 1
            move spaces to px-tool-input
            move s04m-out(1:s04m-out-len) to px-tool-input(1:s04m-out-len)
            move s04m-out-len to px-tool-input-length
        end-if
    end-if
    move g-interrupt-mode to px-interrupt-action
    if function trim(px-interrupt-action) = "edit"
        move g-interrupt-args to px-interrupt-input
        move g-interrupt-args-len to px-interrupt-input-length
    end-if
    goback.
end program s04g-interrupt.
