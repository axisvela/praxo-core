       >>source format free
identification division.
program-id. spec04-lifecycle-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04.cpy".
copy "contract04-sha256.cpy".
copy "spec04-text.cpy".
copy "spec04-hostctx.cpy".
01 px-c04-user-data pic x(4096).
01 px-c04-ud-view redefines px-c04-user-data.
   05 px-c04-ud-ptr usage pointer.
01 ws-base-json pic x(32768).
01 ws-base-len binary-long.
01 ws-two-json pic x(32768).
01 ws-two-len binary-long.
01 ws-ext-json pic x(32768).
01 ws-ext-len binary-long.
01 ws-auth-json pic x(32768).
01 ws-auth-len binary-long.
01 ws-rev1 pic x(64).
01 ws-rev2 pic x(64).
01 ws-mod-json pic x(32768).
01 ws-mod-len binary-long.
01 ws-checks binary-long value 0.
01 ws-pass binary-long value 0.
01 ws-fail binary-long value 0.
01 ws-check-ok pic 9.
01 ws-label pic x(80).
01 ws-save-count binary-long.
01 ws-i binary-long.
01 ws-l11-err1 pic x(64).
01 ws-l11-err2 pic x(64).
01 ws-l11-tc1 binary-long.
procedure division.
    perform build-json-fixtures

    perform t-l1-unsupported-ext
    perform t-l2-missing-ext-plan
    perform t-l3-partial-open
    perform t-l4-partial-owned-fail
    perform t-l5-cleanup-fail
    perform t-l6-cleanup-incompl
    perform t-l7-borrowed
    perform t-l8-double-close
    perform t-l9-ext-activate
    perform t-l10-revision
    perform t-l11-mcp-no-tool

    display "SPEC04 lifecycle checks pass=" ws-pass " fail=" ws-fail
        " total=" ws-checks
    if ws-checks = 11 and ws-fail = 0 and ws-pass = 11
        display "SPEC04 LIFECYCLE SUITE PASS token=spec04-lifecycle-suite-passed"
        move 0 to return-code
    else
        display "SPEC04 LIFECYCLE SUITE FAIL"
        move 1 to return-code
    end-if
    goback.

build-json-fixtures.
    move spaces to ws-base-json
    string
        '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",' delimited size
        '"agent":{"model":{"adapter":"openai-compatible","model":"m"},' delimited size
        '"governance":{"policy":{"mode":"required","binding":"policy.catalog-read.v1"},' delimited size
        '"toolScope":{"mode":"none"}},"limits":{"maxSteps":4}},' delimited size
        '"mcpServers":[{"id":"calendar.calendar-read.v1","transport":"host-bound",' delimited size
        '"required":true,"capabilities":["tools.list","tools.call"],' delimited size
        '"binding":"calendar.remote.v1"}]}' delimited size
        into ws-base-json end-string
    compute ws-base-len = function length(function trim(ws-base-json))

    move spaces to ws-two-json
    string
        '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",' delimited size
        '"agent":{"model":{"adapter":"openai-compatible","model":"m"},' delimited size
        '"governance":{"policy":{"mode":"required","binding":"policy.catalog-read.v1"},' delimited size
        '"toolScope":{"mode":"none"}},"limits":{"maxSteps":4}},' delimited size
        '"mcpServers":[{"id":"calendar.calendar-read.v1","transport":"host-bound",' delimited size
        '"required":true,"capabilities":["tools.list","tools.call"],' delimited size
        '"binding":"calendar.remote.v1"},' delimited size
        '{"id":"orders.orders-read.v1","transport":"host-bound",' delimited size
        '"required":true,"capabilities":["tools.list"],' delimited size
        '"binding":"orders.remote.v1"}]}' delimited size
        into ws-two-json end-string
    compute ws-two-len = function length(function trim(ws-two-json))

    move spaces to ws-ext-json
    string
        '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",' delimited size
        '"agent":{"model":{"adapter":"openai-compatible","model":"m"},' delimited size
        '"governance":{"policy":{"mode":"required","binding":"policy.catalog-read.v1"},' delimited size
        '"toolScope":{"mode":"none"}},"limits":{"maxSteps":4}},' delimited size
        '"extensions":[{"id":"middleware.pii-redaction.v1","required":true}],' delimited size
        '"mcpServers":[{"id":"calendar.calendar-read.v1","transport":"host-bound",' delimited size
        '"required":true,"capabilities":["tools.list","tools.call"],' delimited size
        '"binding":"calendar.remote.v1"}]}' delimited size
        into ws-ext-json end-string
    compute ws-ext-len = function length(function trim(ws-ext-json))

    move spaces to ws-auth-json
    string
        '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",' delimited size
        '"agent":{"model":{"adapter":"openai-compatible","model":"m"},' delimited size
        '"governance":{"policy":{"mode":"required","binding":"policy.catalog-read.v1"},' delimited size
        '"toolScope":{"mode":"named","names":["catalog.lookup"]}},' delimited size
        '"tools":[{"name":"catalog.lookup","binding":"tool.catalog-lookup.v1"}],' delimited size
        '"limits":{"maxSteps":4}},' delimited size
        '"mcpServers":[{"id":"calendar.calendar-read.v1","transport":"host-bound",' delimited size
        '"required":true,"capabilities":["tools.list","tools.call"],' delimited size
        '"binding":"calendar.remote.v1"}]}' delimited size
        into ws-auth-json end-string
    compute ws-auth-len = function length(function trim(ws-auth-json)).

reset-host.
    initialize s04h-context
    move 1 to mc-owned-default
    move "matching" to mc-scenario
    perform set-ud-ptr.

set-ud-ptr.
    set px-c04-ud-ptr to address of s04h-context.

fill-lc-request.
    initialize px-c04-request px-c04-response px-c04-state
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
    perform set-ud-ptr.

record-check.
    add 1 to ws-checks
    if ws-check-ok = 1
        add 1 to ws-pass
    else
        add 1 to ws-fail
        display "LIFECYCLE FAIL " function trim(ws-label)
            " primary=" function trim(px-c04-primary-code)
            " status=" function trim(px-c04-status)
            " runerr=" function trim(px-c04-run-error)
            " open=" hc-open-count " close=" hc-close-count
            " trace=" hc-trace-count " cleanups=" px-c04-cleanup-count
    end-if.

run-assemble-op.
    call "praxo-contract04-config" using px-c04-request px-c04-response
        px-c04-state px-c04-user-data end-call.

t-l1-unsupported-ext.
    perform reset-host
    perform fill-lc-request
    move ws-ext-json to px-c04-text
    move ws-ext-len to px-c04-text-length
    move 0 to px-c04-ext-supported
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 0
        or px-c04-primary-code not = "CONFIG_EXTENSION_UNSUPPORTED"
        or hc-open-count not = 0 or hc-ext-install-count not = 0
        or hc-ext-activate-count not = 0 or hc-close-count not = 0
        move 0 to ws-check-ok
    end-if
    move "L1 unsupported extension preflight before open" to ws-label
    perform record-check.

t-l2-missing-ext-plan.
    perform reset-host
    perform fill-lc-request
    move 1 to hc-ext-plan-missing
    move ws-ext-json to px-c04-text
    move ws-ext-len to px-c04-text-length
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 0
        or px-c04-primary-code not = "CONFIG_EXTENSION_UNSUPPORTED"
        or hc-open-count not = 0 or hc-ext-install-count not = 0
        or hc-ext-activate-count not = 0 or hc-close-count not = 0
        move 0 to ws-check-ok
    end-if
    move "L2 required extension plan missing preflight before open" to ws-label
    perform record-check.

t-l3-partial-open.
    perform reset-host
    perform fill-lc-request
    move ws-two-json to px-c04-text
    move ws-two-len to px-c04-text-length
    move "orders.orders-read.v1" to hc-fail-open-id
    move 0 to hc-fail-partial-owned
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 0
        or px-c04-primary-code not = "CONFIG_BINDING_UNRESOLVED"
        or px-c04-status not = "CONFIG_BINDING_UNRESOLVED"
        or hc-open-count not = 2 or hc-close-count not = 1
        or hc-trace-count not = 3 or px-c04-cleanup-count not = 0
        move 0 to ws-check-ok
    end-if
    if function trim(hc-trace(1)) not = "open:calendar.calendar-read.v1"
        or function trim(hc-trace(2)) not = "open:orders.orders-read.v1"
        or function trim(hc-trace(3)) not = "close:calendar.calendar-read.v1"
        move 0 to ws-check-ok
        display "  L3 trace1=" function trim(hc-trace(1))
            " t2=" function trim(hc-trace(2)) " t3=" function trim(hc-trace(3))
    end-if
    move "L3 partial owned open rollback trace order" to ws-label
    perform record-check.

t-l4-partial-owned-fail.
    perform reset-host
    perform fill-lc-request
    move ws-two-json to px-c04-text
    move ws-two-len to px-c04-text-length
    move "orders.orders-read.v1" to hc-fail-open-id
    move 1 to hc-fail-partial-owned
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 0
        or px-c04-primary-code not = "CONFIG_BINDING_UNRESOLVED"
        or hc-open-count not = 2 or hc-close-count not = 2
        or hc-trace-count not = 4
        move 0 to ws-check-ok
    end-if
    if function trim(hc-trace(3)) not = "close:orders.orders-read.v1"
        or function trim(hc-trace(4)) not = "close:calendar.calendar-read.v1"
        move 0 to ws-check-ok
    end-if
    move "L4 partial-owned failed open closed in rollback" to ws-label
    perform record-check.

t-l5-cleanup-fail.
    perform reset-host
    perform fill-lc-request
    move ws-two-json to px-c04-text
    move ws-two-len to px-c04-text-length
    move "orders.orders-read.v1" to hc-fail-open-id
    move 0 to hc-fail-partial-owned
    move 1 to hc-fail-close
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 0
        or px-c04-primary-code not = "CONFIG_BINDING_UNRESOLVED"
        or px-c04-status not = "CONFIG_BINDING_UNRESOLVED"
        or px-c04-cleanup-count not = 1 or px-c04-diag-count not = 1
        move 0 to ws-check-ok
    end-if
    if function trim(px-c04-cl-code(1)) not = "CONFIG_CLEANUP_FAILED"
        move 0 to ws-check-ok
    end-if
    move "L5 cleanup failure kept without replacing primary" to ws-label
    perform record-check.

t-l6-cleanup-incompl.
    perform reset-host
    perform fill-lc-request
    move ws-base-json to px-c04-text
    move ws-base-len to px-c04-text-length
    perform run-assemble-op
    move 2 to hc-fail-close
    move "CLOSE" to px-c04-op
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-closed not = 1 or hc-close-count not = 1
        or px-c04-cleanup-count not = 1
        or function trim(px-c04-cl-code(1)) not = "CONFIG_CLEANUP_INCOMPLETE"
        or function trim(px-c04s-cl-code(1)) not = "CONFIG_CLEANUP_INCOMPLETE"
        move 0 to ws-check-ok
    end-if
    move "L6 CLEANUP-INCOMPLETE recorded on close" to ws-label
    perform record-check.

t-l7-borrowed.
    perform reset-host
    perform fill-lc-request
    move ws-base-json to px-c04-text
    move ws-base-len to px-c04-text-length
    move 1 to px-c04-mcp-borrowed-count
    move "calendar.calendar-read.v1" to px-c04-mcp-borrowed(1)
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 1 or hc-open-count not = 0
        or px-c04-mcp-open-count not = 0 or px-c04s-mcp-count not = 1
        or px-c04s-mcp-owned(1) not = 0 or px-c04s-mcp-opened(1) not = 0
        move 0 to ws-check-ok
    end-if
    move "RUN" to px-c04-op
    perform run-assemble-op
    if px-c04-run-error not = spaces or px-c04-run-output not = "done"
        or hc-open-count not = 0 or hm-model-calls < 1
        move 0 to ws-check-ok
    end-if
    move "CLOSE" to px-c04-op
    perform run-assemble-op
    if hc-close-count not = 0 or px-c04s-closed not = 1
        move 0 to ws-check-ok
    end-if
    move "L7 borrowed resources never opened or closed" to ws-label
    perform record-check.

t-l8-double-close.
    perform reset-host
    perform fill-lc-request
    move ws-base-json to px-c04-text
    move ws-base-len to px-c04-text-length
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 1 or hc-open-count not = 1
        or px-c04-mcp-open-count not = 1
        move 0 to ws-check-ok
    end-if
    move "CLOSE" to px-c04-op
    perform run-assemble-op
    if hc-close-count not = 1 or px-c04s-closed not = 1
        move 0 to ws-check-ok
    end-if
    move hc-close-count to ws-save-count
    move "CLOSE" to px-c04-op
    perform run-assemble-op
    if hc-close-count not = ws-save-count or hc-trace-count not = 2
        move 0 to ws-check-ok
    end-if
    move "RUN" to px-c04-op
    perform run-assemble-op
    if px-c04-run-error not = "AGENT_INVALID_OPTIONS" or hm-model-calls not = 0
        move 0 to ws-check-ok
    end-if
    move "L8 double CLOSE releases once and closed RUN rejected" to ws-label
    perform record-check.

t-l9-ext-activate.
    perform reset-host
    perform fill-lc-request
    move 1 to hc-fail-activate
    move ws-ext-json to px-c04-text
    move ws-ext-len to px-c04-text-length
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 0
        or px-c04-primary-code not = "CONFIG_EXTENSION_UNRESOLVED"
        or px-c04-status not = "CONFIG_EXTENSION_UNRESOLVED"
        or hc-open-count not = 1 or hc-ext-install-count not = 1
        or hc-ext-activate-count not = 1 or hc-ext-cleanup-count not = 1
        or hc-close-count not = 1 or hc-trace-count not = 4
        move 0 to ws-check-ok
    end-if
    if function trim(hc-trace(1)) not = "open:calendar.calendar-read.v1"
        or function trim(hc-trace(2)) not = "ext-install:middleware.pii-redaction.v1"
        or function trim(hc-trace(3)) not = "ext-cleanup:middleware.pii-redaction.v1"
        or function trim(hc-trace(4)) not = "close:calendar.calendar-read.v1"
        move 0 to ws-check-ok
        display "  L9 trace1=" function trim(hc-trace(1))
            " t2=" function trim(hc-trace(2)) " t3=" function trim(hc-trace(3))
            " t4=" function trim(hc-trace(4))
    end-if
    move "L9 ext activate failure cleans installed ext and MCP" to ws-label
    perform record-check.

t-l10-revision.
    perform reset-host
    perform fill-lc-request
    move ws-base-json to px-c04-text
    move ws-base-len to px-c04-text-length
    perform run-assemble-op
    move px-c04-revision to ws-rev1
    move spaces to px-c04-sha-request
    move ws-base-json to px-c04-sha-in
    move ws-base-len to px-c04-sha-in-len
    call "praxo-contract04-sha256" using px-c04-sha-request
        px-c04-sha-response end-call
    move 1 to ws-check-ok
    if px-c04s-assembled not = 1 or function length(function trim(ws-rev1)) not = 64
        or function trim(ws-rev1) not = function trim(px-c04-sha-hex)
        or function trim(px-c04-digest) not = function trim(ws-rev1)
        or function trim(px-c04s-revision) not = function trim(ws-rev1)
        or function trim(px-c04s-digest) not = function trim(ws-rev1)
        move 0 to ws-check-ok
    end-if
    move "CLOSE" to px-c04-op
    perform run-assemble-op

    move ws-base-json to s04t-in
    move ws-base-len to s04t-in-len
    move '"model":"m"' to s04t-old
    move '"model":"m-rev2"' to s04t-new
    move 0 to s04t-all
    call "spec04-text-replace" using s04t-request s04t-result end-call
    move s04t-out to ws-mod-json
    move s04t-out-len to ws-mod-len
    perform fill-lc-request
    move ws-mod-json to px-c04-text
    move ws-mod-len to px-c04-text-length
    perform run-assemble-op
    move px-c04-revision to ws-rev2
    if px-c04s-assembled not = 1
        or function trim(ws-rev2) = function trim(ws-rev1)
        or function length(function trim(ws-rev2)) not = 64
        move 0 to ws-check-ok
    end-if
    move "CLOSE" to px-c04-op
    perform run-assemble-op
    move "L10 revision pin is SHA-256 and changes on edit" to ws-label
    perform record-check.

t-l11-mcp-no-tool.
    perform reset-host
    move 1 to hm-mode
    move "calendar.calendar-read.v1" to hm-tool-name
    perform fill-lc-request
    move ws-auth-json to px-c04-text
    move ws-auth-len to px-c04-text-length
    perform run-assemble-op
    move "RUN" to px-c04-op
    perform run-assemble-op
    move 1 to ws-check-ok
    if px-c04s-assembled not = 1 or px-c04-run-error = spaces
        or hm-tool-calls not = 0 or hm-tool-effects not = 0
        or hm-last-tool not = spaces
        move 0 to ws-check-ok
    end-if
    move px-c04-run-error to ws-l11-err1
    move hm-tool-calls to ws-l11-tc1
    move "CLOSE" to px-c04-op
    perform run-assemble-op

    perform reset-host
    move 1 to hm-mode
    move "catalog.lookup" to hm-tool-name
    perform fill-lc-request
    move ws-auth-json to px-c04-text
    move ws-auth-len to px-c04-text-length
    perform run-assemble-op
    move "RUN" to px-c04-op
    perform run-assemble-op
    move px-c04-run-error to ws-l11-err2
    if px-c04-run-error not = spaces or hm-tool-calls not = 1
        or hm-tool-effects not = 1
        or function trim(hm-last-tool) not = "catalog.lookup"
        move 0 to ws-check-ok
        display "  L11 first err=" function trim(ws-l11-err1) " tc1=" ws-l11-tc1
            " second err=" function trim(ws-l11-err2) " tc2=" hm-tool-calls
            " eff2=" hm-tool-effects " lt2=" function trim(hm-last-tool)
            " scope=" px-c04s-scope-count " s1=" function trim(px-c04s-scope-names(1))
    end-if
    move "CLOSE" to px-c04-op
    perform run-assemble-op
    move "L11 declared MCP grants no implicit tool authority" to ws-label
    perform record-check.

end program spec04-lifecycle-tests.
