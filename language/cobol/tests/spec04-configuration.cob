       >>source format free
identification division.
program-id. spec04-configuration-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json.cpy" replacing leading ==s04j-== by ==s04j-==.
copy "spec04-json.cpy" replacing leading ==s04j-== by ==fj-==.
copy "spec04-json-out.cpy".
copy "spec04-text.cpy".
copy "contract04.cpy".
01 px-c04-user-data pic x(4096).
01 px-c04-ud-view redefines px-c04-user-data.
   05 px-c04-ud-ptr usage pointer.
copy "spec04-hostctx.cpy".
copy "contract04-sha256.cpy".
01 ws-base04 pic x(32768).
01 ws-base04-len binary-long.
01 ws-mcp04 pic x(32768).
01 ws-mcp04-len binary-long.
01 ws-extra-total binary-long value 0.
01 ws-extra-pass binary-long value 0.
01 ws-extra-fail binary-long value 0.
01 ws-rev1 pic x(64).
01 ws-rev2 pic x(64).
01 ws-tmp-text pic x(32768).
01 ws-tmp-len binary-long.
01 ws-sha-ok pic 9.
01 ws-ms-old occurs 5 times pic x(32).
01 ws-ms-new occurs 5 times pic x(32).
01 ws-spec-root pic x(1024).
01 ws-i binary-long.
01 ws-j binary-long.
01 ws-cases-node binary-long.
01 ws-case-node binary-long.
01 ws-exp-arr binary-long.
01 ws-exp-node binary-long.
01 ws-cases-count binary-long.
01 ws-doc-node binary-long.
01 ws-doc-cases-node binary-long.
01 ws-doc-cases-count binary-long.
01 ws-valid pic 9.
01 ws-host-allow pic 9.
01 ws-req-flag pic 9.
01 ws-assembled pic 9.
01 ws-diag-ok pic 9.
01 ws-all-case-ok pic 9.
01 ws-matched-diag pic 9.
01 ws-found-diag pic 9.
01 ws-d-loop binary-long.
01 ws-dk binary-long.
01 ws-pass-manifest binary-long value 0.
01 ws-fail-manifest binary-long value 0.
01 ws-pass-scen binary-long value 0.
01 ws-fail-scen binary-long value 0.
01 ws-file-name pic x(256).
01 ws-label pic x(128).
01 ws-exp-stage pic x(16).
01 ws-exp-code pic x(48).
01 ws-decision pic x(32).
01 ws-exp-decision pic x(32).
01 ws-skipped-ok pic 9.
01 ws-skipped-count-exp binary-long.
01 ws-scen-skipped-node binary-long.
01 ws-skip-idx binary-long.
01 ws-exp-skip pic x(64).
01 ws-found-skip pic 9.
01 ws-k binary-long.
procedure division.
    accept ws-spec-root from environment "PRAXO_SPEC_ROOT"
    if function length(function trim(ws-spec-root)) = 0
        move "ROOTSPEC" to ws-spec-root
    end-if

    move "LOAD" to s04j-op
    move spaces to s04j-path
    string function trim(ws-spec-root)
        "/contract-0.4.0/config-manifest.json" delimited size
        into s04j-path end-string
    call "spec04-json" using s04j-context s04j-opts end-call
    if s04j-status not = "OK"
        display "MANIFEST FIXTURE LOAD FAILED: " s04j-status
        goback
    end-if
    move s04j-root to s04j-node
    move "cases" to s04j-key
    move "GET" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-node to ws-cases-node
    move "COUNT" to s04j-op
    move ws-cases-node to s04j-node
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-out-count to ws-cases-count
    display "MANIFEST cases=" ws-cases-count

    perform varying ws-i from 1 by 1 until ws-i > ws-cases-count
        move ws-cases-node to s04j-node
        move ws-i to s04j-index
        move "CHILD" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        move s04j-out-node to ws-case-node

        move ws-case-node to s04j-node
        move "file" to s04j-key
        move "GTEXT" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        move function trim(s04j-out-text) to ws-file-name

        move ws-case-node to s04j-node
        move "valid" to s04j-key move 0 to s04j-index
        move "GBOOL" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        move s04j-bval to ws-valid

        move ws-case-node to s04j-node
        move "hostAllowNoPolicy" to s04j-key move 0 to s04j-index
        move "GBOOL" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        move s04j-bval to ws-host-allow

        move "READ" to fj-op
        move spaces to s04j-path fj-path
    string function trim(ws-spec-root) "/portable-config/"
            ws-file-name delimited by space
            into fj-path end-string
        call "spec04-json" using fj-context fj-opts end-call

        initialize s04t-request
        move fj-src to s04t-in
        move fj-src-len to s04t-in-len
        move '"contractVersion": "0.3.0"' to s04t-old
        move '"contractVersion": "0.4.0"' to s04t-new
        move 1 to s04t-all
        call "spec04-text-replace" using s04t-request s04t-result end-call
        move s04t-out to px-c04-text
        move s04t-out-len to px-c04-text-length

        move px-c04-text to s04t-in
        move px-c04-text-length to s04t-in-len
        move '"contractVersion":"0.3.0"' to s04t-old
        move '"contractVersion":"0.4.0"' to s04t-new
        move 1 to s04t-all
        call "spec04-text-replace" using s04t-request s04t-result end-call

        initialize px-c04-request px-c04-response px-c04-state
        move s04t-out to px-c04-text
        move s04t-out-len to px-c04-text-length
        move "ASSEMBLE" to px-c04-op
        move ws-host-allow to px-c04-allow-no-policy
        move "c04-host-model" to px-c04-model-program
        move "c04-host-tool" to px-c04-tool-program
        move "c04-host-policy" to px-c04-policy-program
        move "c04-mcp-hook" to px-c04-mcp-hook-program
        move "c04-ext-hook" to px-c04-ext-hook-program
        move 1 to px-c04-ext-supported
        move 5000 to px-c04-open-timeout
        move 1000 to px-c04-cleanup-timeout
        perform reset-host-context
        move "matching" to mc-scenario
        perform set-user-data-ptr
        call "praxo-contract04-config" using px-c04-request
            px-c04-response px-c04-state px-c04-user-data end-call

        move px-c04s-assembled to ws-assembled
        move 1 to ws-all-case-ok
        if ws-assembled not = ws-valid
            move 0 to ws-all-case-ok
            display "CASE[" ws-i "] " ws-file-name " VALIDITY expected=" ws-valid " got=" ws-assembled
                " primary=" function trim(px-c04-primary-code)
        end-if
        move ws-case-node to s04j-node
        move "expect" to s04j-key
        move "GET" to s04j-op
        call "spec04-json" using s04j-context s04j-opts end-call
        move s04j-out-node to ws-exp-arr
        move "COUNT" to s04j-op
        move ws-exp-arr to s04j-node
        call "spec04-json" using s04j-context s04j-opts end-call
        perform varying ws-j from 1 by 1 until ws-j > s04j-out-count
            move ws-exp-arr to s04j-node
            move ws-j to s04j-index
            move "CHILD" to s04j-op
            call "spec04-json" using s04j-context s04j-opts end-call
            move s04j-out-node to ws-exp-node
            move ws-exp-node to s04j-node
            move "stage" to s04j-key
            move "GTEXT" to s04j-op
            call "spec04-json" using s04j-context s04j-opts end-call
            move function trim(s04j-out-text) to ws-exp-stage
            move ws-exp-node to s04j-node
            move "code" to s04j-key
            move "GTEXT" to s04j-op
            call "spec04-json" using s04j-context s04j-opts end-call
            move function trim(s04j-out-text) to ws-exp-code
            move 0 to ws-matched-diag
            perform varying ws-d-loop from 1 by 1
                until ws-d-loop > px-c04-diag-count
                if function trim(px-c04-d-stage(ws-d-loop)) = function trim(ws-exp-stage)
                    and function trim(px-c04-d-code(ws-d-loop)) = function trim(ws-exp-code)
                    move 1 to ws-matched-diag
                end-if
            end-perform
            if ws-matched-diag = 0
                move 0 to ws-all-case-ok
                display "CASE[" ws-i "] " ws-file-name " MISSING DIAG "
                    function trim(ws-exp-stage) "/" function trim(ws-exp-code)
            end-if
        end-perform
        if ws-assembled = 1
            move "RUN" to px-c04-op
            move "go" to px-c04-prompt
            move 2 to px-c04-prompt-length
            call "praxo-contract04-config" using px-c04-request
                px-c04-response px-c04-state px-c04-user-data end-call
            if function trim(px-c04-run-error) not = spaces
                or function trim(px-c04-run-output) not = "done"
                move 0 to ws-all-case-ok
                display "CASE[" ws-i "] " ws-file-name " RUN failed err="
                    function trim(px-c04-run-error) " out=" function trim(px-c04-run-output)
            end-if
            move "CLOSE" to px-c04-op
            call "praxo-contract04-config" using px-c04-request
                px-c04-response px-c04-state px-c04-user-data end-call
        end-if
        if ws-all-case-ok = 1
            add 1 to ws-pass-manifest
        else
            add 1 to ws-fail-manifest
            perform print-case-diags
        end-if
    end-perform
    display "MANIFEST SUMMARY pass=" ws-pass-manifest " fail=" ws-fail-manifest

    perform run-scenarios
    display "SCEN SUMMARY pass=" ws-pass-scen " fail=" ws-fail-scen

    perform run-extra-config-tests

    display "SPEC04 config manifest pass=" ws-pass-manifest " fail=" ws-fail-manifest
    if ws-pass-manifest = 40 and ws-fail-manifest = 0
        and ws-pass-scen = 8 and ws-fail-scen = 0
        and ws-extra-fail = 0 and ws-extra-pass = ws-extra-total
        display "SPEC04 configuration suites passed: manifest=" ws-pass-manifest
            " scenarios=" ws-pass-scen " extra=" ws-extra-pass "/" ws-extra-total
        display "SPEC04 CONFIGURATION SUITE PASS token=spec04-config-suite-passed"
        move 0 to return-code
    else
        display "SPEC04 CONFIGURATION SUITE FAIL extra=" ws-extra-pass "/"
            ws-extra-total
        move 1 to return-code
    end-if
    goback.

print-case-diags.
    perform varying ws-k from 1 by 1 until ws-k > px-c04-diag-count
        if ws-k <= 4
            display "   diag " ws-k " " function trim(px-c04-d-stage(ws-k))
                "/" function trim(px-c04-d-code(ws-k))
        end-if
    end-perform.

run-scenarios.
    move "LOAD" to fj-op
    move spaces to fj-path
    string function trim(ws-spec-root)
        "/contract-0.4.0/configuration.json" delimited size
        into fj-path end-string
    call "spec04-json" using fj-context fj-opts end-call
    move fj-status to ws-exp-code
    move fj-root to fj-node
    move "document" to fj-key
    move "GET" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    move fj-out-node to ws-doc-node
    move "GET" to fj-op
    move fj-root to fj-node
    move "cases" to fj-key
    call "spec04-json" using fj-context fj-opts end-call
    move fj-out-node to ws-doc-cases-node
    move "COUNT" to fj-op
    move ws-doc-cases-node to fj-node
    call "spec04-json" using fj-context fj-opts end-call
    move fj-out-count to ws-doc-cases-count
    perform varying ws-i from 1 by 1 until ws-i > ws-doc-cases-count
        perform run-one-scenario
    end-perform.

run-one-scenario.
    move ws-doc-cases-node to fj-node
    move ws-i to fj-index
    move "CHILD" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    move fj-out-node to ws-case-node

    move 0 to s04jo-length
    move "SER" to s04jo-op
    move ws-doc-node to s04jo-node-a
    call "spec04-json-out" using fj-context s04jo-opts end-call

    move ws-case-node to fj-node
    move "required" to fj-key move 1 to fj-index
    move "GBOOL" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    move fj-bval to ws-req-flag
    if fj-found = 1 and ws-req-flag = 0
        move s04jo-text to s04t-in
        move s04jo-length to s04t-in-len
        move '"mcpServers":[{"id":"catalog.v1"' to s04t-old
        move '"mcpServers":[{"id":"catalog.v1","required":false' to s04t-new
        move 0 to s04t-all
        call "spec04-text-replace" using s04t-request s04t-result end-call
        move s04t-out to s04jo-text
        move s04t-out-len to s04jo-length
    end-if

    move ws-case-node to fj-node
    move "inlineCommand" to fj-key
    move "GET" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    if fj-found = 1
        move s04jo-text to s04t-in
        move s04jo-length to s04t-in-len
        move '"binding":"mcp.catalog.v1"' to s04t-old
        move '"binding":"mcp.catalog.v1","command":"not-executable"' to s04t-new
        move 0 to s04t-all
        call "spec04-text-replace" using s04t-request s04t-result end-call
        move s04t-out to s04jo-text
        move s04t-out-len to s04jo-length
    end-if

    initialize px-c04-request px-c04-response px-c04-state
    move s04jo-text to px-c04-text
    move s04jo-length to px-c04-text-length
    move "ASSEMBLE" to px-c04-op
    move "c04-host-model" to px-c04-model-program
    move "c04-host-tool" to px-c04-tool-program
    move "c04-host-policy" to px-c04-policy-program
    move "c04-mcp-hook" to px-c04-mcp-hook-program
    move "c04-ext-hook" to px-c04-ext-hook-program
    move 1 to px-c04-ext-supported
    move 5000 to px-c04-open-timeout
    move 1000 to px-c04-cleanup-timeout

    move ws-case-node to fj-node
    move "bindings" to fj-key
    move "GTEXT" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    perform reset-host-context
    move function trim(fj-out-text) to mc-scenario
    perform set-user-data-ptr

    move 0 to px-c04-host-caps-provided
    move ws-case-node to fj-node
    move "hostCapabilities" to fj-key
    move "GET" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    if fj-found = 1
        move 1 to px-c04-host-caps-provided
        move 0 to px-c04-host-cap-count
    end-if

    move spaces to px-c04-installed-contract
    move ws-case-node to fj-node
    move "installedContract" to fj-key
    move "GTEXT" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    if fj-found = 1
        move function trim(fj-out-text) to px-c04-installed-contract
    end-if

    call "praxo-contract04-config" using px-c04-request
        px-c04-response px-c04-state px-c04-user-data end-call
    move spaces to ws-decision
    if px-c04s-assembled = 1
        move "accepted" to ws-decision
    else
        move px-c04-primary-code to ws-exp-code
        if ws-exp-code = "CONFIG_SCHEMA_INVALID"
            or px-c04-primary-stage = "parse" or px-c04-primary-stage = "schema"
            move "schema-denied" to ws-decision
        else
            if ws-exp-code = "CONFIG_CONTRACT_UNSUPPORTED"
                move "contract-denied" to ws-decision
            else
                if ws-exp-code = "CONFIG_CAPABILITY_UNSUPPORTED"
                    move "capability-denied" to ws-decision
                else
                    move "binding-denied" to ws-decision
                end-if
            end-if
        end-if
    end-if

    move ws-case-node to fj-node
    move "expect" to fj-key
    move "GET" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    move fj-out-node to ws-exp-node
    move ws-exp-node to fj-node
    move "decision" to fj-key
    move "GTEXT" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    move function trim(fj-out-text) to ws-exp-decision

    move 1 to ws-all-case-ok
    if ws-decision not = ws-exp-decision
        move 0 to ws-all-case-ok
    end-if
    move ws-exp-node to fj-node
    move "skipped" to fj-key
    move "GET" to fj-op
    call "spec04-json" using fj-context fj-opts end-call
    move fj-out-node to ws-scen-skipped-node
    move "COUNT" to fj-op
    move ws-scen-skipped-node to fj-node
    call "spec04-json" using fj-context fj-opts end-call
    move fj-out-count to ws-skipped-count-exp
    if px-c04-skipped-mcp-count not = ws-skipped-count-exp
        move 0 to ws-all-case-ok
    else
        move 1 to ws-skipped-ok
        perform varying ws-skip-idx from 1 by 1
            until ws-skip-idx > ws-skipped-count-exp
            move ws-scen-skipped-node to fj-node
            move ws-skip-idx to fj-index
            move "CHILD" to fj-op
            call "spec04-json" using fj-context fj-opts end-call
            move fj-out-node to fj-node
            move "TEXT" to fj-op
            call "spec04-json" using fj-context fj-opts end-call
            move function trim(fj-out-text) to ws-exp-skip
            if function trim(px-c04-skipped-mcp(ws-skip-idx))
                not = function trim(ws-exp-skip)
                move 0 to ws-skipped-ok
            end-if
        end-perform
        if ws-skipped-ok = 0
            move 0 to ws-all-case-ok
        end-if
    end-if
    if ws-all-case-ok = 1
        add 1 to ws-pass-scen
    else
        add 1 to ws-fail-scen
        move ws-case-node to fj-node
        move "id" to fj-key
        move "GTEXT" to fj-op
        call "spec04-json" using fj-context fj-opts end-call
        display "SCEN FAIL " function trim(fj-out-text)
            " exp=" function trim(ws-exp-decision) "/" ws-skipped-count-exp
            " got=" function trim(ws-decision) "/" px-c04-skipped-mcp-count
            " primary=" function trim(px-c04-primary-code)
            " stage=" function trim(px-c04-primary-stage)
    end-if.


reset-host-context.
    initialize s04h-context
    move 1 to mc-owned-default
    move "matching" to mc-scenario
    perform set-user-data-ptr.

set-user-data-ptr.
    set px-c04-ud-ptr to address of s04h-context.

prep-base-texts.
    move spaces to s04j-path
    string function trim(ws-spec-root) "/portable-config/example.catalog-read.json"
        delimited size into s04j-path end-string
    move "READ" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-src to s04t-in
    move s04j-src-len to s04t-in-len
    move '"contractVersion": "0.3.0"' to s04t-old
    move '"contractVersion": "0.4.0"' to s04t-new
    move 1 to s04t-all
    call "spec04-text-replace" using s04t-request s04t-result end-call
    move s04t-out to ws-base04
    move s04t-out-len to ws-base04-len

    move spaces to s04j-path
    string function trim(ws-spec-root) "/portable-config/valid/with-mcp-servers.json"
        delimited size into s04j-path end-string
    move "READ" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    move s04j-src to s04t-in
    move s04j-src-len to s04t-in-len
    move '"contractVersion": "0.3.0"' to s04t-old
    move '"contractVersion": "0.4.0"' to s04t-new
    move 1 to s04t-all
    call "spec04-text-replace" using s04t-request s04t-result end-call
    move s04t-out to ws-mcp04
    move s04t-out-len to ws-mcp04-len.

fill-cfg-defaults.
    initialize px-c04-request px-c04-response px-c04-state
    move ws-base04 to px-c04-text
    move ws-base04-len to px-c04-text-length
    move "ASSEMBLE" to px-c04-op
    move "c04-host-model" to px-c04-model-program
    move "c04-host-tool" to px-c04-tool-program
    move "c04-host-policy" to px-c04-policy-program
    move "c04-mcp-hook" to px-c04-mcp-hook-program
    move "c04-ext-hook" to px-c04-ext-hook-program
    move 1 to px-c04-ext-supported
    move 5000 to px-c04-open-timeout
    move 1000 to px-c04-cleanup-timeout
    move "go" to px-c04-prompt
    move 2 to px-c04-prompt-length
    perform set-user-data-ptr.

record-extra.
    add 1 to ws-extra-total
    if ws-sha-ok = 1
        add 1 to ws-extra-pass
    else
        add 1 to ws-extra-fail
        display "CONFIG EXTRA FAIL #" ws-extra-total
            " code=" function trim(px-c04-primary-code)
            " status=" function trim(px-c04-status)
            " runerr=" function trim(px-c04-run-error)
    end-if.

has-diag-code.
    move 0 to ws-sha-ok
    perform varying ws-dk from 1 by 1 until ws-dk > px-c04-diag-count
        if function trim(px-c04-d-code(ws-dk)) = function trim(ws-exp-code)
            move 1 to ws-sha-ok
        end-if
    end-perform.

run-extra-config-tests.
    perform prep-base-texts

    *> Legacy 0.3.0 loader accepts 0.3.0 and rejects 0.4.0; 0.4.0 loader rejects 0.3.0
    move spaces to s04j-path
    string function trim(ws-spec-root) "/portable-config/example.catalog-read.json"
        delimited size into s04j-path end-string
    move "READ" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    perform fill-cfg-defaults
    move s04j-src to px-c04-text
    move s04j-src-len to px-c04-text-length
    call "praxo-contract04-legacy" using px-c04-request px-c04-response end-call
    move 1 to ws-sha-ok
    if px-c04-status not = "OK" or px-c04-diag-count not = 0
        move 0 to ws-sha-ok
    end-if
    perform record-extra

    perform fill-cfg-defaults
    call "praxo-contract04-legacy" using px-c04-request px-c04-response end-call
    move "CONFIG_CONTRACT_UNSUPPORTED" to ws-exp-code
    perform has-diag-code.

    perform fill-cfg-defaults
    move s04j-src to px-c04-text
    move s04j-src-len to px-c04-text-length
    move "VALIDATE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move "CONFIG_CONTRACT_UNSUPPORTED" to ws-exp-code
    perform has-diag-code
    perform record-extra.

    perform check-maxsteps-strict
    perform check-size-bound
    perform check-revision-sha
    perform check-run-allow-deny.

check-maxsteps-strict.
    move '"maxSteps": 8' to ws-ms-old(1)
    move '"maxSteps": true' to ws-ms-new(1)
    move '"maxSteps": 8' to ws-ms-old(2)
    move '"maxSteps": 0' to ws-ms-new(2)
    move '"maxSteps": 8' to ws-ms-old(3)
    move '"maxSteps": -1' to ws-ms-new(3)
    move '"maxSteps": 8' to ws-ms-old(4)
    move '"maxSteps": 1.5' to ws-ms-new(4)
    move '"maxSteps": 8' to ws-ms-old(5)
    move '"maxSteps": 2147483648' to ws-ms-new(5)
    perform varying ws-k from 1 by 1 until ws-k > 5
        move ws-base04 to s04t-in
        move ws-base04-len to s04t-in-len
        move ws-ms-old(ws-k) to s04t-old
        move ws-ms-new(ws-k) to s04t-new
        move 1 to s04t-all
        call "spec04-text-replace" using s04t-request s04t-result end-call
        perform fill-cfg-defaults
        move s04t-out to px-c04-text
        move s04t-out-len to px-c04-text-length
        call "praxo-contract04-config" using px-c04-request px-c04-response
            px-c04-state px-c04-user-data end-call
        move "CONFIG_SCHEMA_INVALID" to ws-exp-code
        perform has-diag-code
        if px-c04s-assembled = 1
            move 0 to ws-sha-ok
        end-if
        perform record-extra
    end-perform
    move ws-base04 to s04t-in
    move ws-base04-len to s04t-in-len
    move '"maxSteps": 8' to s04t-old
    move '"maxSteps": 16' to s04t-new
    move 1 to s04t-all
    call "spec04-text-replace" using s04t-request s04t-result end-call
    perform fill-cfg-defaults
    move s04t-out to px-c04-text
    move s04t-out-len to px-c04-text-length
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move 1 to ws-sha-ok
    if px-c04s-assembled not = 1 or px-c04-max-steps not = 16
        move 0 to ws-sha-ok
    end-if
    perform record-extra
    move "CLOSE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call.

check-size-bound.
    perform fill-cfg-defaults
    compute px-c04-text-length = 32769
    move "VALIDATE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move "CONFIG_JSON_TOO_LARGE" to ws-exp-code
    perform has-diag-code
    if px-c04s-assembled = 1
        move 0 to ws-sha-ok
    end-if
    perform record-extra.

check-revision-sha.
    perform reset-host-context
    perform fill-cfg-defaults
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move px-c04-revision to ws-rev1
    move spaces to px-c04-sha-request
    move px-c04-text to px-c04-sha-in
    move px-c04-text-length to px-c04-sha-in-len
    call "praxo-contract04-sha256" using px-c04-sha-request
        px-c04-sha-response end-call
    move 1 to ws-sha-ok
    if px-c04s-assembled not = 1 or function length(function trim(ws-rev1)) not = 64
        or function trim(ws-rev1) not = function trim(px-c04-sha-hex)
        move 0 to ws-sha-ok
    end-if
    perform record-extra
    move "CLOSE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call

    move ws-base04 to s04t-in
    move ws-base04-len to s04t-in-len
    move '"example-model"' to s04t-old
    move '"example-model-2"' to s04t-new
    move 0 to s04t-all
    call "spec04-text-replace" using s04t-request s04t-result end-call
    perform fill-cfg-defaults
    move s04t-out to px-c04-text
    move s04t-out-len to px-c04-text-length
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move px-c04-revision to ws-rev2
    move 1 to ws-sha-ok
    if px-c04s-assembled not = 1 or function trim(ws-rev2) = function trim(ws-rev1)
        move 0 to ws-sha-ok
    end-if
    perform record-extra
    move "CLOSE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call.

check-run-allow-deny.
    *> Allow declared and scoped tool catalog.lookup
    perform reset-host-context
    move 1 to hm-mode
    move "catalog.lookup" to hm-tool-name
    perform fill-cfg-defaults
    move ws-mcp04 to px-c04-text
    move ws-mcp04-len to px-c04-text-length
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move "RUN" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move 1 to ws-sha-ok
    if px-c04s-assembled not = 1 or px-c04-run-error not = spaces
        or hm-tool-effects not = 1 or hm-tool-calls not = 1
        move 0 to ws-sha-ok
    end-if
    perform record-extra
    move "CLOSE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move "RUN" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move 1 to ws-sha-ok
    if px-c04-run-error not = "AGENT_INVALID_OPTIONS"
        move 0 to ws-sha-ok
    end-if
    perform record-extra

    *> Declared MCP server id grants no implicit tool authority
    perform reset-host-context
    move 1 to hm-mode
    move "calendar.calendar-read.v1" to hm-tool-name
    perform fill-cfg-defaults
    move ws-mcp04 to px-c04-text
    move ws-mcp04-len to px-c04-text-length
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move "RUN" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move 1 to ws-sha-ok
    if px-c04s-assembled not = 1 or px-c04-run-error = spaces
        or hm-tool-calls not = 0 or hm-tool-effects not = 0
        move 0 to ws-sha-ok
    end-if
    perform record-extra
    move "CLOSE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call

    *> Policy deny blocks catalog.lookup with zero tool effects
    perform reset-host-context
    move 1 to hm-mode
    move 1 to hm-policy-deny
    move "catalog.lookup" to hm-tool-name
    perform fill-cfg-defaults
    move ws-base04 to px-c04-text
    move ws-base04-len to px-c04-text-length
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move "RUN" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call
    move 1 to ws-sha-ok
    if px-c04-run-error not = "AGENT_POLICY_DENIED"
        or hm-tool-calls not = 0 or hm-tool-effects not = 0
        move 0 to ws-sha-ok
    end-if
    perform record-extra
    move "CLOSE" to px-c04-op
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call.

end program spec04-configuration-tests.
