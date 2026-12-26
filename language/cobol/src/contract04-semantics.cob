       >>source format free
identification division.
program-id. praxo-contract04-semantics recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-obj binary-long.
01 ws-arr binary-long.
01 ws-val binary-long.
01 ws-found binary-long.
01 ws-parent binary-long.
01 ws-key pic x(64).
01 ws-i binary-long.
01 ws-loop binary-long.
01 ws-j binary-long.
01 ws-k binary-long.
01 ws-len binary-long.
01 ws-str pic x(256).
01 ws-ok pic 9.
01 ws-declared-count binary-long.
01 ws-declared occurs 24 times pic x(128).
01 ws-declared-length occurs 24 times binary-long.
01 ws-seen-count binary-long.
01 ws-seen occurs 24 times pic x(128).
01 ws-seen-length occurs 24 times binary-long.
01 ws-c1 pic x.
01 ws-stage pic x(16).
01 ws-code pic x(48).
01 ws-allowed-b pic x(16).
local-storage section.
copy "json.cpy".
linkage section.
copy "contract04.cpy".
procedure division using px-c04-request px-c04-response.
    move px-c04-text to px-json-text
    move px-c04-text-length to px-json-length
    call "praxo-json-parse" using px-json-input px-json-document
        px-json-error
    end-call
    if px-json-error not = spaces goback end-if
    perform check-version
    perform check-policy-semantics
    perform check-tool-semantics
    perform check-scope-semantics
    perform check-extension-semantics
    perform check-mcp-semantics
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
add-sem.
    move "semantics" to ws-stage
    perform add-diag.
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
binding-safe.
    move 1 to ws-ok
    if ws-len < 1 or ws-str(1:1) = '.' move 0 to ws-ok end-if
    if ws-ok = 1
        perform varying ws-i from 1 by 1 until ws-i > ws-len or ws-ok = 0
            move ws-str(ws-i:1) to ws-c1
            if ws-c1 = '/' or ws-c1 = space or ws-c1 = x"09"
                or ws-c1 = x"0a" or ws-c1 = x"5c"
                move 0 to ws-ok
            end-if
        end-perform
    end-if.
is-semver.
    move 1 to ws-ok
    move 0 to ws-j
    perform varying ws-i from 1 by 1 until ws-i > ws-len
        move ws-str(ws-i:1) to ws-c1
        if ws-c1 = '.'
            add 1 to ws-j
        else
            if ws-c1 < '0' or ws-c1 > '9' move 0 to ws-ok end-if
        end-if
    end-perform
    if ws-j not = 2 move 0 to ws-ok end-if.
check-version.
    move 1 to ws-parent
    move "contractVersion" to ws-key perform find-field
    if ws-found = 1 and px-json-kind(ws-val) = 'S'
        move px-json-value-length(ws-val) to ws-len
        move spaces to ws-str
        move px-json-value(ws-val)(1:ws-len) to ws-str
        perform is-semver
        if ws-ok = 1
            move px-c04-expected-contract to ws-allowed-b
            if function trim(ws-allowed-b) = spaces
                move "0.4.0" to ws-allowed-b
            end-if
            if function trim(ws-str) not = function trim(ws-allowed-b)
                move "CONFIG_CONTRACT_UNSUPPORTED" to ws-code
                perform add-sem
            end-if
        end-if
    end-if.
check-policy-semantics.
    move 1 to ws-parent
    move "agent" to ws-key perform find-field
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-obj
    else
        move 1 to ws-obj
    end-if
    move "governance" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-obj
    end-if
    move "policy" to ws-key perform find-in-obj
    if ws-found = 0
        move "CONFIG_POLICY_REQUIRED" to ws-code
        perform add-sem
    else
        move ws-val to ws-obj
        move "mode" to ws-key perform find-in-obj
        if ws-found = 1 and px-json-kind(ws-val) = 'S'
            if function trim(px-json-value(ws-val)) = "none"
                and px-c04-allow-no-policy not = 1
                move "CONFIG_POLICY_NOT_PERMITTED" to ws-code
                perform add-sem
            end-if
        end-if
        move "binding" to ws-key perform find-in-obj
        if ws-found = 1 and px-json-kind(ws-val) = 'S'
            move px-json-value-length(ws-val) to ws-len
            move spaces to ws-str
            move px-json-value(ws-val)(1:ws-len) to ws-str
            perform binding-safe
            if ws-ok = 0
                move "CONFIG_BINDING_INVALID" to ws-code
                perform add-sem
            end-if
        end-if
    end-if.
check-tool-semantics.
    move 0 to ws-declared-count ws-seen-count
    move 1 to ws-parent
    move "agent" to ws-key perform find-field
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-obj
    else
        move 1 to ws-obj
    end-if
    move "tools" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'A'
        move ws-val to ws-arr
        perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
            if px-json-parent(ws-loop) = ws-arr
                move ws-loop to ws-obj
                move "name" to ws-key perform find-in-obj
                if ws-found = 1 and px-json-kind(ws-val) = 'S'
                    move 0 to ws-ok
                    perform varying ws-j from 1 by 1
                        until ws-j > ws-declared-count
                        if ws-declared(ws-j) = px-json-value(ws-val)
                            and ws-declared-length(ws-j)
                                = px-json-value-length(ws-val)
                            move 1 to ws-ok
                        end-if
                    end-perform
                    if ws-ok = 1
                        move "CONFIG_DUPLICATE_TOOL" to ws-code
                        perform add-sem
                    else
                        add 1 to ws-declared-count
                        move px-json-value(ws-val)
                            to ws-declared(ws-declared-count)
                        move px-json-value-length(ws-val)
                            to ws-declared-length(ws-declared-count)
                    end-if
                end-if
                move "binding" to ws-key perform find-in-obj
                if ws-found = 1 and px-json-kind(ws-val) = 'S'
                    move px-json-value-length(ws-val) to ws-len
                    move spaces to ws-str
                    move px-json-value(ws-val)(1:ws-len) to ws-str
                    perform binding-safe
                    if ws-ok = 0
                        move "CONFIG_BINDING_INVALID" to ws-code
                        perform add-sem
                    end-if
                end-if
            end-if
        end-perform
    end-if.
check-scope-semantics.
    move 1 to ws-parent
    move "agent" to ws-key perform find-field
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-obj
    else
        move 1 to ws-obj
    end-if
    move "governance" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-obj
    else
        exit paragraph
    end-if
    move "toolScope" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'O'
        move ws-val to ws-obj
    else
        exit paragraph
    end-if
    move "mode" to ws-key perform find-in-obj
    if ws-found = 0 or px-json-kind(ws-val) not = 'S'
        exit paragraph
    end-if
    if function trim(px-json-value(ws-val)) not = "named" exit paragraph end-if
    move "names" to ws-key perform find-in-obj
    if ws-found = 1 and px-json-kind(ws-val) = 'A'
        move ws-val to ws-arr
        perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
            if px-json-parent(ws-loop) = ws-arr
                if px-json-kind(ws-loop) = 'S'
                    move 0 to ws-ok
                    perform varying ws-j from 1 by 1
                        until ws-j > ws-declared-count
                        if ws-declared(ws-j) = px-json-value(ws-loop)
                            and ws-declared-length(ws-j)
                                = px-json-value-length(ws-loop)
                            move 1 to ws-ok
                        end-if
                    end-perform
                    if ws-ok = 0
                        move "CONFIG_SCOPE_UNKNOWN_TOOL" to ws-code
                        perform add-sem
                    end-if
                end-if
            end-if
        end-perform
    end-if.
check-extension-semantics.
    move 1 to ws-parent
    move "extensions" to ws-key perform find-field
    if ws-found = 0 or px-json-kind(ws-val) not = 'A'
        exit paragraph
    end-if
    move ws-val to ws-arr
    move 0 to ws-seen-count
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr
            move ws-loop to ws-obj
            move "id" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'S'
                move 0 to ws-ok
                perform varying ws-j from 1 by 1 until ws-j > ws-seen-count
                    if ws-seen(ws-j) = px-json-value(ws-val)
                        and ws-seen-length(ws-j) = px-json-value-length(ws-val)
                        move 1 to ws-ok
                    end-if
                end-perform
                if ws-ok = 1
                    move "CONFIG_DUPLICATE_EXTENSION" to ws-code
                    perform add-sem
                else
                    add 1 to ws-seen-count
                    move px-json-value(ws-val) to ws-seen(ws-seen-count)
                    move px-json-value-length(ws-val)
                        to ws-seen-length(ws-seen-count)
                end-if
            end-if
        end-if
    end-perform.
check-mcp-semantics.
    move 1 to ws-parent
    move "mcpServers" to ws-key perform find-field
    if ws-found = 0 or px-json-kind(ws-val) not = 'A'
        exit paragraph
    end-if
    move ws-val to ws-arr
    move 0 to ws-seen-count
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr
            move ws-loop to ws-obj
            move "id" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'S'
                move 0 to ws-ok
                perform varying ws-j from 1 by 1 until ws-j > ws-seen-count
                    if ws-seen(ws-j) = px-json-value(ws-val)
                        and ws-seen-length(ws-j) = px-json-value-length(ws-val)
                        move 1 to ws-ok
                    end-if
                end-perform
                if ws-ok = 1
                    move "CONFIG_DUPLICATE_MCP_SERVER" to ws-code
                    perform add-sem
                else
                    add 1 to ws-seen-count
                    move px-json-value(ws-val) to ws-seen(ws-seen-count)
                    move px-json-value-length(ws-val)
                        to ws-seen-length(ws-seen-count)
                end-if
            end-if
            move "binding" to ws-key perform find-in-obj
            if ws-found = 1 and px-json-kind(ws-val) = 'S'
                and px-json-value-length(ws-val) > 0
                move px-json-value-length(ws-val) to ws-len
                move spaces to ws-str
                move px-json-value(ws-val)(1:ws-len) to ws-str
                perform binding-safe
                if ws-ok = 0
                    move "CONFIG_BINDING_INVALID" to ws-code
                    perform add-sem
                end-if
            end-if
        end-if
    end-perform.
end program praxo-contract04-semantics.
