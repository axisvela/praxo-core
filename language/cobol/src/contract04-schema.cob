       >>source format free
identification division.
program-id. praxo-contract04-schema recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-allowed-count binary-long.
01 ws-allowed occurs 32 times pic x(64).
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
01 ws-num binary-long.
01 ws-min binary-long.
01 ws-saved binary-long.
01 ws-save-agent binary-long.
01 ws-save-model binary-long.
01 ws-save-gov binary-long.
01 ws-ok pic 9.
01 ws-count binary-long.
01 ws-seen-count binary-long.
01 ws-seen occurs 24 times pic x(128).
01 ws-seen-length occurs 24 times binary-long.
01 ws-c1 pic x.
01 ws-min-parts binary-long.
01 ws-dot-count binary-long.
01 ws-part-start binary-long.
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
    perform schema-root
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
nonempty-string.
    if ws-val < 1 or px-json-kind(ws-val) not = 'S'
        or px-json-value-length(ws-val) < 1
        perform fail-schema
    end-if.
portable-int.
    move 1 to ws-ok
    if ws-val < 1 or px-json-kind(ws-val) not = 'N'
        move 0 to ws-ok
    else
        move px-json-value-length(ws-val) to ws-len
        if ws-len > 10 move 0 to ws-ok end-if
        move spaces to ws-str
        move px-json-value(ws-val)(1:ws-len) to ws-str
        move 0 to ws-num
        perform varying ws-i from 1 by 1 until ws-i > ws-len or ws-ok = 0
            move ws-str(ws-i:1) to ws-c1
            if ws-i = 1 and ws-c1 = '-'
                continue
            else
                if ws-c1 >= '0' and <= '9'
                    compute ws-num = ws-num * 10
                        + function ord(ws-c1) - 49
                    if ws-num > 2147483647 move 0 to ws-ok end-if
                else
                    move 0 to ws-ok
                end-if
            end-if
        end-perform
        if ws-len = 0 or ws-str(ws-len:1) = '-' move 0 to ws-ok end-if
        if ws-ok = 1 and ws-str(1:1) = '-' move -1 to ws-num end-if
        if ws-ok = 1 and (ws-num < ws-min or ws-num > 2147483647)
            move 0 to ws-ok
        end-if
    end-if
    if ws-ok = 0 perform fail-schema end-if.
is-semver.
    move 1 to ws-ok
    move 0 to ws-count
    perform varying ws-i from 1 by 1 until ws-i > ws-len
        move ws-str(ws-i:1) to ws-c1
        if ws-c1 = '.'
            if ws-i = 1 or ws-str(ws-i - 1:1) = '.'
                move 0 to ws-ok
            end-if
            add 1 to ws-count
        else
            if ws-c1 < '0' or ws-c1 > '9' move 0 to ws-ok end-if
        end-if
    end-perform
    if ws-count not = 2 or ws-str(ws-len:1) = '.' move 0 to ws-ok end-if.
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
schema-root.
    move 1 to ws-obj
    perform allowed-reset
    move "apiVersion" to ws-key perform allow-name
    move "contractVersion" to ws-key perform allow-name
    move "agent" to ws-key perform allow-name
    move "extensions" to ws-key perform allow-name
    move "mcpServers" to ws-key perform allow-name
    perform check-allowed
    move "apiVersion" to ws-key perform require-field
    if ws-found = 1
        if px-json-kind(ws-val) not = 'S'
            or function trim(px-json-value(ws-val)) not = "praxo.config/v1"
            perform fail-schema
        end-if
    end-if
    move "contractVersion" to ws-key perform require-field
    if ws-found = 1
        if px-json-kind(ws-val) not = 'S'
            perform fail-schema
        else
            move px-json-value-length(ws-val) to ws-len
            move spaces to ws-str
            move px-json-value(ws-val)(1:ws-len) to ws-str
            perform is-semver
            if ws-ok = 0 perform fail-schema end-if
        end-if
    end-if
    move "agent" to ws-key perform require-field
    if ws-found = 1
        if px-json-kind(ws-val) not = 'O' perform fail-schema
        else move ws-val to ws-obj perform check-agent
        end-if
    end-if.
check-agent.
    move ws-obj to ws-save-agent
    perform allowed-reset
    move "model" to ws-key perform allow-name
    move "governance" to ws-key perform allow-name
    move "tools" to ws-key perform allow-name
    move "limits" to ws-key perform allow-name
    move "requirements" to ws-key perform allow-name
    perform check-allowed
    move "model" to ws-key perform require-field
    if ws-found = 1
        if px-json-kind(ws-val) not = 'O' perform fail-schema
        else move ws-val to ws-obj perform check-model
        end-if
    end-if
    move ws-save-agent to ws-obj
    move "governance" to ws-key perform find-in-obj
    if ws-found = 1
        if px-json-kind(ws-val) not = 'O' perform fail-schema
        else move ws-val to ws-obj perform check-governance
        end-if
    end-if
    move ws-save-agent to ws-obj
    move "tools" to ws-key perform find-in-obj
    if ws-found = 1 perform check-tools end-if
    move ws-save-agent to ws-obj
    move "limits" to ws-key perform find-in-obj
    if ws-found = 1
        if px-json-kind(ws-val) not = 'O' perform fail-schema
        else
            move ws-val to ws-obj
            perform allowed-reset
            move "maxSteps" to ws-key perform allow-name
            perform check-allowed
            move "maxSteps" to ws-key perform find-in-obj
            if ws-found = 1
                move 1 to ws-min
                perform portable-int
            end-if
        end-if
    end-if
    move ws-save-agent to ws-obj
    move "requirements" to ws-key perform find-in-obj
    if ws-found = 1
        if px-json-kind(ws-val) not = 'A' perform fail-schema
        else move ws-val to ws-arr perform check-requirements
        end-if
    end-if.
check-model.
    move ws-obj to ws-save-model
    perform allowed-reset
    move "adapter" to ws-key perform allow-name
    move "model" to ws-key perform allow-name
    move "baseUrl" to ws-key perform allow-name
    move "credentials" to ws-key perform allow-name
    move "timeoutMs" to ws-key perform allow-name
    perform check-allowed
    move "adapter" to ws-key perform require-field
    if ws-found = 1 perform nonempty-string end-if
    move "model" to ws-key perform require-field
    if ws-found = 1 perform nonempty-string end-if
    move ws-save-model to ws-obj
    move "baseUrl" to ws-key perform find-in-obj
    if ws-found = 1
        if px-json-kind(ws-val) not = 'S'
            or px-json-value-length(ws-val) < 8
            perform fail-schema
        else
            move px-json-value-length(ws-val) to ws-len
            move spaces to ws-str
            move px-json-value(ws-val)(1:ws-len) to ws-str
            if ws-str(1:7) not = "http://"
                and ws-str(1:8) not = "https://"
                perform fail-schema
            end-if
        end-if
    end-if
    move ws-save-model to ws-obj
    move "credentials" to ws-key perform find-in-obj
    if ws-found = 1
        if px-json-kind(ws-val) not = 'O' perform fail-schema
        else
            move ws-val to ws-obj
            perform allowed-reset
            move "apiKeyEnv" to ws-key perform allow-name
            perform check-allowed
            move "apiKeyEnv" to ws-key perform require-field
            if ws-found = 1 perform nonempty-string end-if
        end-if
    end-if
    move ws-save-model to ws-obj
    move "timeoutMs" to ws-key perform find-in-obj
    if ws-found = 1
        move 1 to ws-min
        perform portable-int
    end-if.
check-governance.
    move ws-obj to ws-save-gov
    perform allowed-reset
    move "policy" to ws-key perform allow-name
    move "toolScope" to ws-key perform allow-name
    perform check-allowed
    move "toolScope" to ws-key perform require-field
    if ws-found = 1
        if px-json-kind(ws-val) not = 'O' perform fail-schema
        else move ws-val to ws-obj perform check-scope
        end-if
    end-if
    move ws-save-gov to ws-obj
    move "policy" to ws-key perform find-in-obj
    if ws-found = 1
        if px-json-kind(ws-val) not = 'O' perform fail-schema
        else move ws-val to ws-obj perform check-policy
        end-if
    end-if.
check-policy.
    perform allowed-reset
    move "mode" to ws-key perform allow-name
    move "binding" to ws-key perform allow-name
    perform check-allowed
    move "mode" to ws-key perform require-field
    move 0 to ws-ok
    if ws-found = 1
        if px-json-kind(ws-val) = 'S'
            if function trim(px-json-value(ws-val)) = "required"
                or function trim(px-json-value(ws-val)) = "none"
                move 1 to ws-ok
            end-if
        end-if
    end-if
    if ws-ok = 0 perform fail-schema end-if
    move "mode" to ws-key perform find-in-obj
    if ws-found = 1 move px-json-value(ws-val) to ws-str
    else move spaces to ws-str
    end-if
    move "binding" to ws-key perform find-in-obj
    if ws-found = 1 perform nonempty-string end-if
    if function trim(ws-str) = "required"
        move "binding" to ws-key perform require-field
    else
        move "binding" to ws-key perform find-in-obj
        if ws-found = 1 perform fail-schema end-if
    end-if.
check-scope.
    perform allowed-reset
    move "mode" to ws-key perform allow-name
    move "names" to ws-key perform allow-name
    perform check-allowed
    move "mode" to ws-key perform require-field
    move 0 to ws-ok
    move spaces to ws-str
    if ws-found = 1
        if px-json-kind(ws-val) = 'S'
            move function trim(px-json-value(ws-val)) to ws-str
            if ws-str = "none" or "named" or "all-registered"
                move 1 to ws-ok
            end-if
        end-if
    end-if
    if ws-ok = 0 perform fail-schema end-if
    move "names" to ws-key perform find-in-obj
    if ws-found = 1
        if px-json-kind(ws-val) not = 'A' perform fail-schema
        else move ws-val to ws-arr perform check-string-array
        end-if
    end-if
    if ws-str = "named"
        move "names" to ws-key perform require-field
    else
        move "names" to ws-key perform find-in-obj
        if ws-found = 1 perform fail-schema end-if
    end-if.
check-string-array.
    move 0 to ws-count ws-seen-count
    perform varying ws-i from 1 by 1 until ws-i > px-json-count
        if px-json-parent(ws-i) = ws-arr
            add 1 to ws-count
            if px-json-kind(ws-i) not = 'S'
                or px-json-value-length(ws-i) < 1
                perform fail-schema
            else
                perform varying ws-j from 1 by 1 until ws-j > ws-seen-count
                    if ws-seen(ws-j) = px-json-value(ws-i)
                        and ws-seen-length(ws-j) = px-json-value-length(ws-i)
                        perform fail-schema
                    end-if
                end-perform
                add 1 to ws-seen-count
                move px-json-value(ws-i) to ws-seen(ws-seen-count)
                move px-json-value-length(ws-i)
                    to ws-seen-length(ws-seen-count)
            end-if
        end-if
    end-perform
    if ws-count = 0 perform fail-schema end-if.
check-tools.
    if px-json-kind(ws-val) not = 'A' perform fail-schema exit paragraph end-if
    move ws-val to ws-arr
    perform varying ws-loop from 1 by 1 until ws-loop > px-json-count
        if px-json-parent(ws-loop) = ws-arr
            move ws-loop to ws-obj
            if px-json-kind(ws-obj) not = 'O' perform fail-schema
            else
                perform allowed-reset
                move "name" to ws-key perform allow-name
                move "binding" to ws-key perform allow-name
                perform check-allowed
                move "name" to ws-key perform require-field
                if ws-found = 1 perform nonempty-string end-if
                move "binding" to ws-key perform require-field
                if ws-found = 1 perform nonempty-string end-if
            end-if
        end-if
    end-perform.

check-requirements.
    move 0 to ws-seen-count
    move ws-arr to ws-parent
    perform varying ws-i from 1 by 1 until ws-i > px-json-count
        if px-json-parent(ws-i) = ws-arr
            if px-json-kind(ws-i) not = 'S' perform fail-schema
            else
                compute ws-len = function length(
                    function trim(px-json-value(ws-i)))
                move px-json-value(ws-i)(1:ws-len) to ws-str
                move 1 to ws-ok
                perform varying ws-j from 1 by 1 until ws-j > ws-len
                    move ws-str(ws-j:1) to ws-c1
                    if ws-j = 1
                        if (ws-c1 < 'a' or ws-c1 > 'z')
                            and (ws-c1 < '0' or ws-c1 > '9')
                            move 0 to ws-ok
                        end-if
                    else
                        if ws-c1 not = '.' and ws-c1 not = '-'
                            and (ws-c1 < 'a' or ws-c1 > 'z')
                            and (ws-c1 < '0' or ws-c1 > '9')
                            move 0 to ws-ok
                        end-if
                    end-if
                end-perform
                if ws-len = 0 or ws-ok = 0 perform fail-schema end-if
                perform varying ws-k from 1 by 1 until ws-k > ws-seen-count
                    if ws-seen(ws-k)(1:ws-len) = ws-str(1:ws-len)
                        perform fail-schema
                    end-if
                end-perform
                add 1 to ws-seen-count
                move ws-str to ws-seen(ws-seen-count)
            end-if
        end-if
    end-perform.
end program praxo-contract04-schema.
