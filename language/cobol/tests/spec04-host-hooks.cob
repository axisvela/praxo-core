       >>source format free
identification division.
program-id. c04-host-model recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-m redefines px-user-data.
   05 ud-ptr-m usage pointer.
copy "spec04-hostctx.cpy".
procedure division using px-session px-response px-user-data px-status.
    initialize px-response
    move spaces to px-status
    if ud-ptr-m = null
        move "NO_CTX" to px-status
        goback
    end-if
    set address of s04h-context to ud-ptr-m
    add 1 to hm-model-calls hm-model-seq
    if hm-mode = 1 and hm-model-seq = 1
        move 1 to px-call-count
        move "hc1" to px-call-id(1)
        move hm-tool-name to px-call-name(1)
        move '{"text":"hello"}' to px-call-input(1)
        move 16 to px-call-input-length(1)
        move 0 to px-answer-length
        move spaces to px-answer
        goback
    end-if
    move "done" to px-answer
    move 4 to px-answer-length
    move 0 to px-call-count
    goback.
end program c04-host-model.

identification division.
program-id. c04-host-tool recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-t redefines px-user-data.
   05 ud-ptr-t usage pointer.
copy "spec04-hostctx.cpy".
procedure division using px-call px-tool-result px-user-data px-status.
    set address of s04h-context to ud-ptr-t
    add 1 to hm-tool-calls hm-tool-effects
    move px-tool-name to hm-last-tool
    move "ok" to px-tool-output
    move 2 to px-tool-output-length
    move spaces to px-status
    goback.
end program c04-host-tool.

identification division.
program-id. c04-host-policy recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "api.cpy".
01 ud-p redefines px-user-data.
   05 ud-ptr-p usage pointer.
copy "spec04-hostctx.cpy".
procedure division using px-action px-user-data px-status.
    set address of s04h-context to ud-ptr-p
    move spaces to px-status
    if hm-policy-deny = 1 and px-action-kind = "tool.invoke"
        move "AGENT_POLICY_DENIED" to px-status
    end-if
    goback.
end program c04-host-policy.

identification division.
program-id. c04-mcp-hook recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-tr-tail pic x(64).
linkage section.
copy "contract04-hook.cpy".
01 ud-block pic x(4096).
01 ud-bv redefines ud-block.
   05 ud-ptr usage pointer.
copy "spec04-hostctx.cpy".
procedure division using px-c04-hook-request px-c04-hook-response
    ud-block.
    set address of s04h-context to ud-ptr
    move spaces to px-c04hr-status
    move 1 to px-c04hr-found
    move mc-owned-default to px-c04hr-owned
    move 1 to px-c04hr-resource
    if px-c04h-op = "mcp-plan"
        perform plan-mcp
        goback
    end-if
    if px-c04h-op = "mcp-open"
        add 1 to hc-open-count
        move spaces to ws-tr-tail
        string "open:" delimited size function trim(px-c04h-id)
            delimited size into ws-tr-tail end-string
        perform add-trace
        if function trim(px-c04h-id) = function trim(hc-fail-open-id)
            and function trim(hc-fail-open-id) not = spaces
            move "OPEN_FAIL" to px-c04hr-status
            move hc-fail-partial-owned to px-c04hr-owned
        end-if
        goback
    end-if
    if px-c04h-op = "mcp-close"
        add 1 to hc-close-count
        move spaces to ws-tr-tail
        string "close:" delimited size function trim(px-c04h-id)
            delimited size into ws-tr-tail end-string
        perform add-trace
        if hc-fail-close > 0
            move "CLOSE_FAIL" to px-c04hr-status
            if hc-fail-close = 2
                move "CLEANUP-INCOMPLETE" to px-c04hr-status
            end-if
        end-if
        goback
    end-if
    goback.

plan-mcp.
    if function trim(mc-scenario) = "absent"
        move 0 to px-c04hr-found
        exit paragraph
    end-if
    move px-c04h-id to px-c04hr-server-id
    if function trim(mc-scenario) = "mismatched"
        move "mcp.other.v1" to px-c04hr-binding-id
    else
        move px-c04h-binding to px-c04hr-binding-id
    end-if
    if function trim(mc-scenario) = "missing-capability"
        move 1 to px-c04hr-cap-count
        move "tools.list" to px-c04hr-caps(1)
    else
        move 3 to px-c04hr-cap-count
        move "tools.list" to px-c04hr-caps(1)
        move "tools.call" to px-c04hr-caps(2)
        move "tools.read" to px-c04hr-caps(3)
    end-if.

add-trace.
    if hc-trace-count < 32
        add 1 to hc-trace-count
        move ws-tr-tail to hc-trace(hc-trace-count)
    end-if.
end program c04-mcp-hook.

identification division.
program-id. c04-ext-hook recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-ex-tail pic x(64).
linkage section.
copy "contract04-hook.cpy".
01 ud-block pic x(4096).
01 ud-bv redefines ud-block.
   05 ud-ptr usage pointer.
copy "spec04-hostctx.cpy".
procedure division using px-c04-hook-request px-c04-hook-response
    ud-block.
    set address of s04h-context to ud-ptr
    move spaces to px-c04hr-status
    move 1 to px-c04hr-found
    move 1 to px-c04hr-owned
    move 1 to px-c04hr-resource
    if px-c04h-op = "ext-plan"
        add 1 to hc-ext-plan-count
        if hc-ext-plan-missing = 1
            move 0 to px-c04hr-found
        end-if
        goback
    end-if
    if px-c04h-op = "ext-verify"
        goback
    end-if
    if px-c04h-op = "ext-install"
        add 1 to hc-ext-install-count
        move spaces to ws-ex-tail
        string "ext-install:" delimited size function trim(px-c04h-id)
            delimited size into ws-ex-tail end-string
        perform add-ext-trace
        goback
    end-if
    if px-c04h-op = "ext-activate"
        add 1 to hc-ext-activate-count
        if hc-fail-activate = 1
            move "ACTIVATE_FAIL" to px-c04hr-status
        end-if
        goback
    end-if
    if px-c04h-op = "ext-cleanup"
        add 1 to hc-ext-cleanup-count
        move spaces to ws-ex-tail
        string "ext-cleanup:" delimited size function trim(px-c04h-id)
            delimited size into ws-ex-tail end-string
        perform add-ext-trace
        goback
    end-if
    goback.

add-ext-trace.
    if hc-trace-count < 32
        add 1 to hc-trace-count
        move ws-ex-tail to hc-trace(hc-trace-count)
    end-if.
end program c04-ext-hook.
