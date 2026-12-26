       >>source format free
identification division.
program-id. praxo-contract04-preflight recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "contract04-hook.cpy".
01 ws-i binary-long.
01 ws-loop binary-long.
01 ws-j binary-long.
01 ws-obj binary-long.
01 ws-arr binary-long.
01 ws-val binary-long.
01 ws-found binary-long.
01 ws-parent binary-long.
01 ws-key pic x(64).
01 ws-len binary-long.
01 ws-str pic x(1024).
01 ws-stage pic x(16).
01 ws-code pic x(48).
01 ws-required pic 9.
01 ws-borrowed pic 9.
01 ws-skipped pic 9.
01 ws-ok pic 9.
01 ws-mode pic x(16).
01 ws-binding pic x(64).
01 ws-hook-program pic x(64).
01 ws-mcp-id pic x(64).
01 ws-mcp-binding pic x(64).
01 ws-cap-arr binary-long.
01 ws-cap-ok pic 9.
01 ws-cap-found pic 9.
01 ws-cap-i binary-long.
01 ws-cap-j binary-long.
01 ws-gov-obj binary-long.
01 ws-tool-count binary-long.
01 ws-tool-name occurs 8 times pic x(64).
local-storage section.
copy "json.cpy".
linkage section.
copy "contract04.cpy".
01 px-c04-user-data pic x(4096).
procedure division using px-c04-request px-c04-response
    px-c04-state px-c04-user-data.
    move px-c04-text to px-json-text
    move px-c04-text-length to px-json-length
    call "praxo-json-parse" using px-json-input px-json-document
        px-json-error end-call
    move px-c04-tool-program to px-c04s-tool-program
    move px-c04-model-program to px-c04s-model-program
    move px-c04-policy-program to px-c04s-policy-program
    move px-c04-ext-hook-program to px-c04s-ext-hook-program
    move px-c04-mcp-hook-program to px-c04s-mcp-hook-program
    move 8 to px-c04s-max-steps
    perform preflight-mcp
    if px-c04-primary-code not = spaces goback end-if
    perform preflight-requirements
    if px-c04-primary-code not = spaces goback end-if
    perform preflight-extensions
    if px-c04-primary-code not = spaces goback end-if
    perform preflight-bindings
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
find-field.
    move 0 to ws-found ws-val
    perform varying ws-i from 1 by 1
        until ws-i > px-json-count or ws-found = 1
        if px-json-parent(ws-i) = ws-parent
            and px-json-kind(ws-i) = 'K'
            and function trim(px-json-value(ws-i)) = function trim(ws-key)
            move 1 to ws-found
            compute ws-val = ws-i + 1
        end-if
    end-perform.
find-in-obj.
    move ws-obj to ws-parent
    perform find-field.
call-hook.
    initialize px-c04-hook-request px-c04-hook-response
    move ws-stage to px-c04h-op
    move ws-str(1:64) to px-c04h-id
    move ws-code to px-c04h-binding
    move 1 to px-c04hr-owned
    move 1 to px-c04hr-found
    if ws-hook-program not = spaces
        move spaces to px-c04hr-status
        call ws-hook-program using px-c04-hook-request
            px-c04-hook-response px-c04-user-data
            on exception move "FAIL" to px-c04hr-status
        end-call
    end-if.
preflight-mcp.
    move 1 to ws-parent
    move "mcpServers" to ws-key perform find-field
    if ws-found = 0 or px-json-kind(ws-val) not = 'A' exit paragraph end-if
    move ws-val to ws-arr
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr
            move ws-loop to ws-obj
            move "id" to ws-key perform find-in-obj
            if ws-found = 0 or px-json-kind(ws-val) not = 'S'
                exit perform
            end-if
            move function trim(px-json-value(ws-val)) to ws-mcp-id
            move "binding" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'S'
                move function trim(px-json-value(ws-val)) to ws-mcp-binding
            else
                move spaces to ws-mcp-binding
            end-if
            move "required" to ws-key perform find-in-obj
            move 1 to ws-required
            if ws-found = 1 and px-json-kind(ws-val) = 'F'
                move 0 to ws-required
            end-if

            perform call-mcp-planner
            if px-c04hr-status not = spaces
                move "binding" to ws-stage
                move "CONFIG_BINDING_UNRESOLVED" to ws-code
                perform add-diag
                exit perform
            end-if
            if px-c04hr-found = 0
                if ws-required = 1
                    move "binding" to ws-stage
                    move "CONFIG_BINDING_UNRESOLVED" to ws-code
                    perform add-diag
                    exit perform
                else
                    if px-c04-skipped-mcp-count < 8
                        add 1 to px-c04-skipped-mcp-count
                        move ws-mcp-id to px-c04-skipped-mcp(
                            px-c04-skipped-mcp-count)
                    end-if
                    exit perform cycle
                end-if
            end-if
            if function trim(px-c04hr-server-id) not = function trim(ws-mcp-id)
                or function trim(px-c04hr-binding-id) not = function trim(ws-mcp-binding)
                move "binding" to ws-stage
                move "CONFIG_BINDING_UNRESOLVED" to ws-code
                perform add-diag
                exit perform
            end-if
            move "capabilities" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'A'
                move ws-val to ws-cap-arr
                perform check-server-caps
                if ws-cap-ok = 0
                    move "binding" to ws-stage
                    move "CONFIG_BINDING_UNRESOLVED" to ws-code
                    perform add-diag
                    exit perform
                end-if
            end-if
            if px-c04s-mcp-count < 8
                move 0 to ws-borrowed
                if px-c04hr-owned = 0
                    move 1 to ws-borrowed
                end-if
                perform varying ws-j from 1 by 1
                    until ws-j > px-c04-mcp-borrowed-count
                    if function trim(px-c04-mcp-borrowed(ws-j)) = ws-mcp-id
                        move 1 to ws-borrowed
                    end-if
                end-perform
                add 1 to px-c04s-mcp-count
                move ws-mcp-id to px-c04s-mcp-id(px-c04s-mcp-count)
                move ws-mcp-binding to px-c04s-mcp-binding(px-c04s-mcp-count)
                if ws-borrowed = 1
                    move 0 to px-c04s-mcp-owned(px-c04s-mcp-count)
                else
                    move 1 to px-c04s-mcp-owned(px-c04s-mcp-count)
                end-if
                move 0 to px-c04s-mcp-closed(px-c04s-mcp-count)
                move 0 to px-c04s-mcp-opened(px-c04s-mcp-count)
            end-if
        end-if
    end-perform.

call-mcp-planner.
    initialize px-c04-hook-request px-c04-hook-response
    move "mcp-plan" to px-c04h-op
    move ws-mcp-id to px-c04h-id
    move ws-mcp-binding to px-c04h-binding
    move 0 to px-c04hr-found
    move 1 to px-c04hr-owned
    move spaces to px-c04hr-status
    if px-c04-mcp-hook-program not = spaces
        call px-c04-mcp-hook-program using px-c04-hook-request
            px-c04-hook-response px-c04-user-data
            on exception move "HOOK_FAIL" to px-c04hr-status
        end-call
    end-if.

check-server-caps.
    move 1 to ws-cap-ok
    perform varying ws-cap-i from 1 by 1 until ws-cap-i > px-json-count
        if px-json-parent(ws-cap-i) = ws-cap-arr
            if px-json-kind(ws-cap-i) = 'S'
                move 0 to ws-cap-found
                perform varying ws-cap-j from 1 by 1
                    until ws-cap-j > px-c04hr-cap-count
                    if function trim(px-c04hr-caps(ws-cap-j))
                        = function trim(px-json-value(ws-cap-i))
                        move 1 to ws-cap-found
                    end-if
                end-perform
                if ws-cap-found = 0
                    move 0 to ws-cap-ok
                end-if
            end-if
        end-if
    end-perform.

preflight-requirements.
    move 1 to ws-parent
    move "agent" to ws-key perform find-field
    if ws-found = 0 or px-json-kind(ws-val) not = 'O' exit paragraph end-if
    move ws-val to ws-obj
    move "requirements" to ws-key perform find-in-obj
    if ws-found = 0 or px-json-kind(ws-val) not = 'A' exit paragraph end-if
    move ws-val to ws-arr
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr and px-json-kind(ws-loop) = 'S'
            move function trim(px-json-value(ws-loop)) to ws-key
            move 0 to ws-ok
            if px-c04-host-caps-provided = 1
                perform varying ws-j from 1 by 1
                    until ws-j > px-c04-host-cap-count
                    if function trim(px-c04-host-caps(ws-j))
                        = function trim(ws-key)
                        move 1 to ws-ok
                    end-if
                end-perform
            else
                if function trim(ws-key) = "final-tool-reauthorization"
                    move 1 to ws-ok
                end-if
            end-if
            if ws-ok = 0
                move "semantics" to ws-stage
                move "CONFIG_CAPABILITY_UNSUPPORTED" to ws-code
                perform add-diag
                exit perform
            end-if
        end-if
    end-perform.
preflight-extensions.
    move 1 to ws-parent
    move "extensions" to ws-key perform find-field
    if ws-found = 0 or px-json-kind(ws-val) not = 'A' exit paragraph end-if
    move ws-val to ws-arr
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr
            move ws-loop to ws-obj
            move "id" to ws-key perform find-in-obj
            if ws-found = 0 or px-json-kind(ws-val) not = 'S'
                exit perform
            end-if
            move function trim(px-json-value(ws-val)) to ws-str
            move "required" to ws-key perform find-in-obj
            move 1 to ws-required
            if ws-found = 1 and px-json-kind(ws-val) = 'F'
                move 0 to ws-required
            end-if
            move 0 to ws-skipped
            if px-c04-ext-supported = 0
                if ws-required = 1
                    move "semantics" to ws-stage
                    move "CONFIG_EXTENSION_UNSUPPORTED" to ws-code
                    perform add-diag
                else
                    move 1 to ws-skipped
                end-if
            else
                move px-c04-ext-hook-program to ws-hook-program
                move "ext-plan" to ws-stage
                move spaces to ws-code
                perform call-hook
                if px-c04hr-found = 0 and px-c04hr-status = spaces
                    if ws-required = 1
                        move "semantics" to ws-stage
                        move "CONFIG_EXTENSION_UNSUPPORTED" to ws-code
                        perform add-diag
                    else
                        move 1 to ws-skipped
                    end-if
                else
                    if px-c04hr-status not = spaces
                        move "binding" to ws-stage
                        move "CONFIG_EXTENSION_UNRESOLVED" to ws-code
                        perform add-diag
                    else
                        move "ext-verify" to ws-stage
                        move spaces to ws-code
                        perform call-hook
                        if px-c04hr-status not = spaces
                            move "binding" to ws-stage
                            move "CONFIG_EXTENSION_UNRESOLVED"
                                to ws-code
                            perform add-diag
                        end-if
                    end-if
                end-if
            end-if
            if px-c04-primary-code not = spaces exit perform end-if
            if ws-skipped = 1
                add 1 to px-c04-skipped-ext-count
                move ws-str to px-c04-skipped-ext(
                    px-c04-skipped-ext-count)
            else
                add 1 to px-c04s-ext-count
                move ws-str to px-c04s-ext-id(px-c04s-ext-count)
                move 0 to px-c04s-ext-installed(px-c04s-ext-count)
                move 0 to px-c04s-ext-cleaned(px-c04s-ext-count)
            end-if
        end-if
    end-perform.
preflight-bindings.
    move 1 to ws-parent
    move "agent" to ws-key perform find-field
    if ws-found = 0 or px-json-kind(ws-val) not = 'O' exit paragraph end-if
    move ws-val to ws-obj
    move "model" to ws-key perform find-in-obj
    if ws-found = 0 or px-c04-model-program = spaces
        move "binding" to ws-stage
        move "CONFIG_BINDING_UNRESOLVED" to ws-code
        perform add-diag
        exit paragraph
    end-if
    move 0 to px-c04s-policy-present
    move "none" to px-c04s-scope-mode
    move "governance" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-gov-obj
        move ws-gov-obj to ws-obj
        move "policy" to ws-key perform find-in-obj
        if ws-found = 1 and px-json-kind(ws-val) = 'O'
            move ws-val to ws-obj
            move "mode" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'S'
                if function trim(px-json-value(ws-val)) = "required"
                    if px-c04-policy-program = spaces
                        move "binding" to ws-stage
                        move "CONFIG_BINDING_UNRESOLVED" to ws-code
                        perform add-diag
                        exit paragraph
                    end-if
                    move 1 to px-c04s-policy-present
                    move px-c04-policy-program
                        to px-c04s-policy-program
                end-if
            end-if
        end-if
        move ws-gov-obj to ws-obj
        move "toolScope" to ws-key perform find-in-obj
        if ws-found = 1 and px-json-kind(ws-val) = 'O'
            move ws-val to ws-obj
            move "mode" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'S'
                move function trim(px-json-value(ws-val))
                    to px-c04s-scope-mode
            end-if
        end-if
    end-if
    move 0 to px-c04s-scope-count ws-tool-count
    move 1 to ws-parent
    move "agent" to ws-key perform find-field
    move ws-val to ws-obj
    move "tools" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'A'
        move ws-val to ws-arr
        perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
            if px-json-parent(ws-loop) = ws-arr
                move ws-loop to ws-obj
                move "name" to ws-key perform find-in-obj
                if ws-found = 1 and px-json-kind(ws-val) = 'S'
                    add 1 to ws-tool-count
                    move function trim(px-json-value(ws-val))
                        to ws-tool-name(ws-tool-count)
                end-if
            end-if
        end-perform
    end-if
    if ws-tool-count > 0 and px-c04s-tool-program = spaces
        move "binding" to ws-stage
        move "CONFIG_BINDING_UNRESOLVED" to ws-code
        perform add-diag
        exit paragraph
    end-if
    move ws-tool-count to px-c04s-tool-count
    perform varying ws-loop from 1 by 1 until ws-loop > ws-tool-count
        move ws-tool-name(ws-loop) to px-c04s-tool-names(ws-loop)
    end-perform
    if function trim(px-c04s-scope-mode) = "all-registered"
        move ws-tool-count to px-c04s-scope-count
        perform varying ws-loop from 1 by 1 until ws-loop > ws-tool-count
            move ws-tool-name(ws-loop) to px-c04s-scope-names(ws-loop)
        end-perform
    else
        if function trim(px-c04s-scope-mode) = "named"
            move 1 to ws-parent
            move "agent" to ws-key perform find-field
            move ws-val to ws-obj
            move "governance" to ws-key perform find-in-obj
            move ws-val to ws-obj
            move "toolScope" to ws-key perform find-in-obj
            move ws-val to ws-obj
            move "names" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'A'
                move ws-val to ws-arr
                perform varying ws-loop from 1 by 1
                    until ws-loop > px-json-count
                    if px-json-parent(ws-loop) = ws-arr
                        and px-json-kind(ws-loop) = 'S'
                        add 1 to px-c04s-scope-count
                        move function trim(px-json-value(ws-loop))
                            to px-c04s-scope-names(
                                px-c04s-scope-count)
                    end-if
                end-perform
            end-if
        end-if
    end-if
    move px-c04s-scope-mode to px-c04-scope-mode
    move px-c04s-scope-count to px-c04-scope-count
    perform varying ws-loop from 1 by 1 until ws-loop > px-c04s-scope-count
        move px-c04s-scope-names(ws-loop)
            to px-c04-scope-names(ws-loop)
    end-perform
    move px-c04s-policy-present to px-c04-policy-present
    move px-c04s-model-program to px-c04-model-resolved
    move px-c04s-policy-program to px-c04-policy-resolved
    move px-c04s-tool-count to px-c04-tool-count
    perform varying ws-loop from 1 by 1 until ws-loop > px-c04s-tool-count
        move px-c04s-tool-names(ws-loop) to px-c04-tools(ws-loop)
    end-perform
    move 1 to ws-parent
    move "agent" to ws-key perform find-field
    move ws-val to ws-obj
    move "limits" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-obj
        move "maxSteps" to ws-key perform find-in-obj
        if ws-found = 1 and px-json-kind(ws-val) = 'N'
            move function numval(px-json-value(ws-val))
                to px-c04s-max-steps
        end-if
    end-if
    if px-c04-max-steps-ceiling <> 0
        if px-c04-max-steps-ceiling < 1
            move "semantics" to ws-stage
            move "CONFIG_HOST_LIMIT_INVALID" to ws-code
            perform add-diag
        else
            if px-c04s-max-steps > px-c04-max-steps-ceiling
                move "semantics" to ws-stage
                move "CONFIG_LIMIT_EXCEEDS_CEILING" to ws-code
                perform add-diag
            end-if
        end-if
    end-if
    move px-c04s-max-steps to px-c04-max-steps.
end program praxo-contract04-preflight.
