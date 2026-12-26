       >>source format free
identification division.
program-id. praxo-contract04-schema-extra recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-allowed-count binary-long.
01 ws-allowed occurs 12 times pic x(64).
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
01 ws-seen-count binary-long.
01 ws-seen occurs 24 times pic x(128).
01 ws-c1 pic x.
01 ws-min-parts binary-long.
01 ws-dot-count binary-long.
01 ws-last-dot binary-long.
01 ws-stage pic x(16).
01 ws-code pic x(48).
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
    move 1 to ws-parent
    move "extensions" to ws-key perform find-field
    if ws-found = 1
        if px-json-kind(ws-val) not = 'A' perform fail-schema
        else move ws-val to ws-arr perform check-extensions
        end-if
    end-if
    move 1 to ws-parent
    move "mcpServers" to ws-key perform find-field
    if ws-found = 1
        if px-json-kind(ws-val) not = 'A' perform fail-schema
        else move ws-val to ws-arr perform check-mcp
        end-if
    end-if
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
fail-schema.
    move "schema" to ws-stage
    move "CONFIG_SCHEMA_INVALID" to ws-code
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
require-field.
    perform find-in-obj
    if ws-found = 0 perform fail-schema end-if.
nonempty-string.
    if ws-val < 1 or px-json-kind(ws-val) not = 'S'
        or px-json-value-length(ws-val) < 1
        perform fail-schema
    end-if.
allowed-reset.
    move 0 to ws-allowed-count.
allow-name.
    add 1 to ws-allowed-count
    move function trim(ws-key) to ws-allowed(ws-allowed-count).
check-allowed.
    perform varying ws-i from 1 by 1 until ws-i > px-json-count
        if px-json-parent(ws-i) = ws-obj and px-json-kind(ws-i) = 'K'
            move 0 to ws-ok
            perform varying ws-j from 1 by 1 until ws-j > ws-allowed-count
                if function trim(px-json-value(ws-i))
                    = function trim(ws-allowed(ws-j))
                    move 1 to ws-ok
                end-if
            end-perform
            if ws-ok = 0 perform fail-schema end-if
        end-if
    end-perform.
check-versioned-id.
    move 1 to ws-ok
    move 0 to ws-dot-count ws-last-dot
    if ws-len < 4 move 0 to ws-ok end-if
    if ws-ok = 1
        move ws-str(1:1) to ws-c1
        if ws-c1 < 'a' or ws-c1 > 'z' move 0 to ws-ok end-if
    end-if
    if ws-ok = 1
        perform varying ws-i from 1 by 1 until ws-i > ws-len or ws-ok = 0
            move ws-str(ws-i:1) to ws-c1
            if ws-c1 = '.'
                if ws-i = 1 or ws-str(ws-i - 1:1) = '.'
                    move 0 to ws-ok
                end-if
                add 1 to ws-dot-count
                move ws-i to ws-last-dot
            else
                if not ((ws-c1 >= 'a' and <= 'z')
                    or (ws-c1 >= '0' and <= '9') or ws-c1 = '-')
                    move 0 to ws-ok
                end-if
            end-if
        end-perform
    end-if
    if ws-ok = 1 and ws-dot-count < ws-min-parts move 0 to ws-ok end-if
    if ws-ok = 1 and ws-last-dot > 0
        add 1 to ws-last-dot
        move ws-str(ws-last-dot:1) to ws-c1
        if ws-c1 not = 'v' move 0 to ws-ok end-if
        if ws-last-dot = ws-len move 0 to ws-ok end-if
        if ws-ok = 1
            compute ws-i = ws-last-dot + 1
            perform varying ws-i from ws-i by 1
                until ws-i > ws-len or ws-ok = 0
                move ws-str(ws-i:1) to ws-c1
                if ws-c1 < '0' or ws-c1 > '9' move 0 to ws-ok end-if
            end-perform
        end-if
    end-if.
check-extensions.
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr
            move ws-loop to ws-obj
            if px-json-kind(ws-obj) not = 'O' perform fail-schema
            else
                perform allowed-reset
                move "id" to ws-key perform allow-name
                move "required" to ws-key perform allow-name
                move "config" to ws-key perform allow-name
                perform check-allowed
                move "id" to ws-key perform require-field
                if ws-found = 1
                    if px-json-kind(ws-val) not = 'S' perform fail-schema
                    else
                        move px-json-value-length(ws-val) to ws-len
                        move spaces to ws-str
                        move px-json-value(ws-val)(1:ws-len) to ws-str
                        move 2 to ws-min-parts
                        perform check-versioned-id
                        if ws-ok = 0 perform fail-schema end-if
                    end-if
                end-if
                move "required" to ws-key perform find-in-obj
                if ws-found = 1
                    if px-json-kind(ws-val) not = 'T'
                        and px-json-kind(ws-val) not = 'F'
                        perform fail-schema
                    end-if
                end-if
                move "config" to ws-key perform find-in-obj
                if ws-found = 1
                    if px-json-kind(ws-val) not = 'O' perform fail-schema end-if
                end-if
            end-if
        end-if
    end-perform.
check-mcp.
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr
            move ws-loop to ws-obj
            if px-json-kind(ws-obj) not = 'O' perform fail-schema
            else
                perform allowed-reset
                move "id" to ws-key perform allow-name
                move "transport" to ws-key perform allow-name
                move "required" to ws-key perform allow-name
                move "capabilities" to ws-key perform allow-name
                move "binding" to ws-key perform allow-name
                perform check-allowed
                move "id" to ws-key perform require-field
                if ws-found = 1
                    if px-json-kind(ws-val) not = 'S' perform fail-schema
                    else
                        move px-json-value-length(ws-val) to ws-len
                        move spaces to ws-str
                        move px-json-value(ws-val)(1:ws-len) to ws-str
                        move 1 to ws-min-parts
                        perform check-versioned-id
                        if ws-ok = 0 perform fail-schema end-if
                    end-if
                end-if
                move "transport" to ws-key perform require-field
                if ws-found = 1
                    if px-json-kind(ws-val) not = 'S'
                        or function trim(px-json-value(ws-val)) not = "host-bound"
                        perform fail-schema
                    end-if
                end-if
                move "binding" to ws-key perform require-field
                if ws-found = 1 perform nonempty-string end-if
                move "required" to ws-key perform find-in-obj
                if ws-found = 1
                    if px-json-kind(ws-val) not = 'T'
                        and px-json-kind(ws-val) not = 'F'
                        perform fail-schema
                    end-if
                end-if
                move "capabilities" to ws-key perform find-in-obj
                if ws-found = 1
                    if px-json-kind(ws-val) not = 'A' perform fail-schema
                    else perform check-capabilities
                    end-if
                end-if
            end-if
        end-if
    end-perform.
check-capabilities.
    move 0 to ws-seen-count
    perform varying ws-j from 1 by 1 until ws-j > px-json-count
        if px-json-parent(ws-j) = ws-val
            if px-json-kind(ws-j) not = 'S' perform fail-schema
            else
                move function trim(px-json-value(ws-j)) to ws-key
                if ws-key not = "tools.list" and ws-key not = "tools.call"
                    and ws-key not = "tools.read"
                    perform fail-schema
                end-if
                perform varying ws-k from 1 by 1 until ws-k > ws-seen-count
                    if ws-seen(ws-k) = ws-key perform fail-schema end-if
                end-perform
                add 1 to ws-seen-count
                move ws-key to ws-seen(ws-seen-count)
            end-if
        end-if
    end-perform.
end program praxo-contract04-schema-extra.
