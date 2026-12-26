       >>source format free
identification division.
program-id. praxo-contract04-lifecycle recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-hook.cpy".
01 ws-i binary-long.
01 ws-idx binary-long.
01 ws-str pic x(1024).
01 ws-stage pic x(16).
01 ws-code pic x(48).
01 ws-hook-program pic x(64).
01 ws-target pic x(64).
linkage section.
copy "contract04.cpy".
01 px-c04-lifecycle-request.
   05 px-c04l-op pic x(16).
01 px-c04-user-data pic x(4096).
procedure division using px-c04-lifecycle-request px-c04-request
    px-c04-response px-c04-state px-c04-user-data.
    evaluate px-c04l-op
        when "OPEN" perform open-resources
        when "INSTALL" perform install-extensions
        when "CLEANUP" perform cleanup-resources
        when other continue
    end-evaluate
    goback.
add-diag.
    if px-c04-diag-count < 16
        add 1 to px-c04-diag-count
        move ws-stage to px-c04-d-stage(px-c04-diag-count)
        move ws-code to px-c04-d-code(px-c04-diag-count)
        if px-c04-primary-code = spaces
            move ws-stage to px-c04-primary-stage
            move ws-code to px-c04-primary-code
        end-if
    end-if.
add-cleanup.
    if px-c04-cleanup-count < 16
        add 1 to px-c04-cleanup-count
        move ws-stage to px-c04-cl-stage(px-c04-cleanup-count)
        move ws-code to px-c04-cl-code(px-c04-cleanup-count)
    end-if.
call-hook.
    initialize px-c04-hook-request px-c04-hook-response
    move ws-stage to px-c04h-op
    move ws-target to px-c04h-id
    move ws-code to px-c04h-binding
    move ws-idx to px-c04h-index
    move 1 to px-c04hr-owned px-c04hr-found
    if ws-hook-program not = spaces
        move spaces to px-c04hr-status
        call ws-hook-program using px-c04-hook-request
            px-c04-hook-response px-c04-user-data
            on exception move "FAIL" to px-c04hr-status
        end-call
    end-if.
open-resources.
    move px-c04s-mcp-hook-program to ws-hook-program
    perform varying ws-idx from 1 by 1
        until ws-idx > px-c04s-mcp-count
            or px-c04-primary-code not = spaces
        if px-c04s-mcp-owned(ws-idx) = 1
            move "mcp-open" to ws-stage
            move spaces to ws-code
            move px-c04s-mcp-id(ws-idx) to ws-target
            move px-c04s-mcp-binding(ws-idx) to ws-code
            perform call-hook
            if px-c04hr-status not = spaces
                move "binding" to ws-stage
                move "CONFIG_BINDING_UNRESOLVED" to ws-code
                perform add-diag
                if px-c04hr-owned not = 1
                    move 0 to px-c04s-mcp-owned(ws-idx)
                    move 0 to px-c04s-mcp-opened(ws-idx)
                else
                    move 1 to px-c04s-mcp-opened(ws-idx)
                end-if
            else
                move 1 to px-c04s-mcp-opened(ws-idx)
                add 1 to px-c04-mcp-open-count
            end-if
        end-if
    end-perform.
install-extensions.
    move px-c04s-ext-hook-program to ws-hook-program
    perform varying ws-idx from 1 by 1
        until ws-idx > px-c04s-ext-count
            or px-c04-primary-code not = spaces
        move "ext-install" to ws-stage
        move spaces to ws-code
        move px-c04s-ext-id(ws-idx) to ws-target
        perform call-hook
        if px-c04hr-status not = spaces
            move "binding" to ws-stage
            move "CONFIG_EXTENSION_UNRESOLVED" to ws-code
            perform add-diag
        else
            move 1 to px-c04s-ext-installed(ws-idx)
            move "ext-activate" to ws-stage
            move spaces to ws-code
            perform call-hook
            if px-c04hr-status not = spaces
                move "binding" to ws-stage
                move "CONFIG_EXTENSION_UNRESOLVED" to ws-code
                perform add-diag
            else
                add 1 to px-c04-ext-active-count
            end-if
        end-if
    end-perform.
cleanup-resources.
    move px-c04s-ext-hook-program to ws-hook-program
    perform varying ws-idx from px-c04s-ext-count by -1
        until ws-idx < 1
        if px-c04s-ext-installed(ws-idx) = 1
            and px-c04s-ext-cleaned(ws-idx) = 0
            move 1 to px-c04s-ext-cleaned(ws-idx)
            move "ext-cleanup" to ws-stage
            move spaces to ws-code
            move px-c04s-ext-id(ws-idx) to ws-target
            perform call-hook
            perform check-close-status
        end-if
    end-perform
    move px-c04s-mcp-hook-program to ws-hook-program
    perform varying ws-idx from px-c04s-mcp-count by -1
        until ws-idx < 1
        if px-c04s-mcp-owned(ws-idx) = 1
            and px-c04s-mcp-opened(ws-idx) = 1
            and px-c04s-mcp-closed(ws-idx) = 0
            move 1 to px-c04s-mcp-closed(ws-idx)
            move "mcp-close" to ws-stage
            move spaces to ws-code
            move px-c04s-mcp-id(ws-idx) to ws-target
            move px-c04s-mcp-binding(ws-idx) to ws-code
            perform call-hook
            perform check-close-status
        end-if
    end-perform.
check-close-status.
    move "binding" to ws-stage
    if px-c04hr-status = "CLEANUP-INCOMPLETE"
        move "CONFIG_CLEANUP_INCOMPLETE" to ws-code
        perform add-cleanup
    else
        if px-c04hr-status not = spaces
            move "CONFIG_CLEANUP_FAILED" to ws-code
            perform add-cleanup
        end-if
    end-if.
end program praxo-contract04-lifecycle.
