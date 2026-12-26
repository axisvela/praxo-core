       >>source format free
identification division.
program-id. praxo-contract04-parse recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-i binary-long.
01 ws-j binary-long.
01 ws-k binary-long.
01 ws-code binary-long.
01 ws-extra binary-long.
01 ws-bad pic 9.
01 ws-pos binary-long.
01 ws-depth binary-long.
01 ws-in-string pic 9.
01 ws-escape pic 9.
01 ws-root-end binary-long.
01 ws-trailing pic 9.
01 ws-exp binary-long.
01 ws-exp-digits binary-long.
01 ws-exp-neg pic 9.
01 ws-digit-count binary-long.
01 ws-c1 pic x.
01 ws-token pic x(64).
01 ws-token-length binary-long.
01 ws-expect-cont pic 9.
local-storage section.
copy "json.cpy".
linkage section.
copy "contract04.cpy".
procedure division using px-c04-request px-c04-response.
    initialize px-c04-response
    move spaces to px-json-error
    if px-c04-text-length < 1 or px-c04-text-length > 32768
        move "parse" to px-c04-d-stage(1)
        move "CONFIG_JSON_TOO_LARGE" to px-c04-d-code(1)
        move 1 to px-c04-diag-count
        move "CONFIG_JSON_TOO_LARGE" to px-c04-primary-code
        move "parse" to px-c04-primary-stage
        goback
    end-if
    perform validate-utf8
    if ws-bad = 1
        move 1 to px-c04-diag-count
        move "parse" to px-c04-d-stage(1)
        move "CONFIG_JSON_INVALID_UTF8" to px-c04-d-code(1)
        move "CONFIG_JSON_INVALID_UTF8" to px-c04-primary-code
        move "parse" to px-c04-primary-stage
        goback
    end-if
    move px-c04-text to px-json-text
    move px-c04-text-length to px-json-length
    call "praxo-json-parse" using px-json-input px-json-document
        px-json-error
    end-call
    if px-json-error not = spaces
        perform check-trailing
        if ws-trailing = 1
            move "CONFIG_JSON_TRAILING" to px-c04-d-code(1)
            move 1 to px-c04-diag-count
            move "CONFIG_JSON_TRAILING" to px-c04-primary-code
            move "parse" to px-c04-primary-stage
            move "parse" to px-c04-d-stage(1)
        else
            perform parse-fail
        end-if
        goback
    end-if
    if px-json-count < 1 or px-json-kind(1) not = 'O'
        move 1 to px-c04-diag-count
        move "parse" to px-c04-d-stage(1)
        move "CONFIG_JSON_NOT_OBJECT" to px-c04-d-code(1)
        move "CONFIG_JSON_NOT_OBJECT" to px-c04-primary-code
        move "parse" to px-c04-primary-stage
        goback
    end-if
    perform check-numbers
    if ws-bad = 1
        perform parse-fail
        goback
    end-if
    perform check-duplicates
    if ws-bad = 1
        move 1 to px-c04-diag-count
        move "parse" to px-c04-d-stage(1)
        move "CONFIG_JSON_DUPLICATE_KEY" to px-c04-d-code(1)
        move "CONFIG_JSON_DUPLICATE_KEY" to px-c04-primary-code
        move "parse" to px-c04-primary-stage
        goback
    end-if
    move spaces to px-c04-status
    goback.
validate-utf8.
    move 0 to ws-bad ws-i
    perform until ws-i >= px-c04-text-length or ws-bad = 1
        add 1 to ws-i
        move px-c04-text(ws-i:1) to ws-c1
        compute ws-code = function ord(ws-c1) - 1
        if ws-code < 128 exit perform cycle end-if
        if ws-code >= 194 and <= 223
            move 1 to ws-extra
        else
            if ws-code >= 224 and <= 239
                move 2 to ws-extra
            else
                if ws-code >= 240 and <= 244
                    move 3 to ws-extra
                else
                    move 1 to ws-bad
                    exit perform
                end-if
            end-if
        end-if
        perform varying ws-k from 1 by 1 until ws-k > ws-extra
            or ws-bad = 1
            if ws-i + ws-k > px-c04-text-length
                move 1 to ws-bad
                exit perform
            end-if
            move px-c04-text(ws-i + ws-k:1) to ws-c1
            compute ws-code = function ord(ws-c1) - 1
            if ws-code < 128 or ws-code > 191
                move 1 to ws-bad
            end-if
        end-perform
        add ws-extra to ws-i
    end-perform.
parse-fail.
    move 1 to px-c04-diag-count
    move "parse" to px-c04-d-stage(1)
    move "CONFIG_JSON_INVALID" to px-c04-d-code(1)
    move "CONFIG_JSON_INVALID" to px-c04-primary-code
    move "parse" to px-c04-primary-stage.
check-trailing.
    move 0 to ws-trailing ws-root-end ws-depth ws-in-string ws-escape
    move 0 to ws-pos
    if px-c04-text-length > 0
        and (px-c04-text(1:1) = "{" or px-c04-text(1:1) = "[")
        move 1 to ws-pos
        move 1 to ws-in-string
        move 0 to ws-in-string
        perform until ws-pos > px-c04-text-length
            or ws-root-end > 0
            move px-c04-text(ws-pos:1) to ws-c1
            if ws-in-string = 1
                if ws-escape = 1
                    move 0 to ws-escape
                else
                    if ws-c1 = "\"
                        move 1 to ws-escape
                    else
                        if ws-c1 = '"'
                            move 0 to ws-in-string
                        end-if
                    end-if
                end-if
            else
                evaluate ws-c1
                    when '"' move 1 to ws-in-string
                    when '{' add 1 to ws-depth
                    when '[' add 1 to ws-depth
                    when '}' subtract 1 from ws-depth
                    when ']' subtract 1 from ws-depth
                    when other continue
                end-evaluate
                if ws-depth = 0 and (ws-c1 = '}' or ws-c1 = ']')
                    move ws-pos to ws-root-end
                end-if
            end-if
            add 1 to ws-pos
        end-perform
    end-if
    if ws-root-end > 0
        compute ws-pos = ws-root-end + 1
        perform varying ws-pos from ws-pos by 1
            until ws-pos > px-c04-text-length
            move px-c04-text(ws-pos:1) to ws-c1
            if ws-c1 not = space and x"09" and x"0a" and x"0d"
                move 1 to ws-trailing
            end-if
        end-perform.
check-numbers.
    move 0 to ws-bad
    perform varying ws-i from 1 by 1 until ws-i > px-json-count
        or ws-bad = 1
        if px-json-kind(ws-i) not = 'N' exit perform cycle end-if
        move px-json-value-length(ws-i) to ws-token-length
        if ws-token-length > 64
            move 1 to ws-bad
            exit perform
        end-if
        move px-json-value(ws-i)(1:ws-token-length) to ws-token
        move 0 to ws-exp ws-exp-digits ws-exp-neg
        move 0 to ws-digit-count
        perform varying ws-j from 1 by 1 until ws-j > ws-token-length
            move ws-token(ws-j:1) to ws-c1
            if ws-c1 = 'e' or 'E'
                if ws-j < ws-token-length
                    move ws-token(ws-j + 1:1) to ws-c1
                    if ws-c1 = '-'
                        move 1 to ws-exp-neg
                        add 1 to ws-j
                    else
                        if ws-c1 = '+'
                            add 1 to ws-j
                        end-if
                    end-if
                    compute ws-k = ws-j + 1
                    perform varying ws-k from ws-k by 1
                        until ws-k > ws-token-length
                        move ws-token(ws-k:1) to ws-c1
                        if ws-c1 >= '0' and <= '9'
                            compute ws-exp = ws-exp * 10
                                + function ord(ws-c1) - 49
                            add 1 to ws-exp-digits
                            if ws-exp > 9999 move 9999 to ws-exp end-if
                        end-if
                    end-perform
                    if ws-exp-neg = 0 and ws-exp >= 309
                        move 1 to ws-bad
                    end-if
                end-if
                exit perform
            end-if
            if ws-c1 not = '-' and ws-c1 not = '.'
                add 1 to ws-digit-count
            end-if
        end-perform
        if ws-digit-count > 16 move 1 to ws-bad end-if
    end-perform.
check-duplicates.
    move 0 to ws-bad
    perform varying ws-i from 1 by 1 until ws-i > px-json-count
        or ws-bad = 1
        if px-json-kind(ws-i) not = 'K' exit perform cycle end-if
        perform varying ws-j from 1 by 1 until ws-j >= ws-i
            if px-json-kind(ws-j) = 'K'
                and px-json-parent(ws-j) = px-json-parent(ws-i)
                and px-json-value-length(ws-j)
                    = px-json-value-length(ws-i)
                and px-json-value(ws-j)(1:px-json-value-length(ws-i))
                    = px-json-value(ws-i)(1:px-json-value-length(ws-i))
                move 1 to ws-bad
                exit perform
            end-if
        end-perform
    end-perform.
end program praxo-contract04-parse.
