       >>source format free
identification division.
program-id. praxo-pattern-engine.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "pattern-workspace.cpy".
local-storage section.
01 dec-src pic x(8192).
01 dec-len binary-long.
01 dec-pos binary-long.
01 dec-mode pic 9.
01 dec-error pic 9.
01 dec-count binary-long.
01 dec-b1 binary-long.
01 dec-b2 binary-long.
01 dec-b3 binary-long.
01 dec-b4 binary-long.
01 dec-cp binary-long.
linkage section.
copy "pattern.cpy".
procedure division using px-pattern-request px-pattern-result.
    initialize px-pattern-result
    move spaces to px-pat-error
    if px-pat-pattern-length < 0 or > 4096
        or px-pat-text-length < 0 or > 8192
        or px-pat-pattern-length * px-pat-text-length > 4194304
        move "SCHEMA_PATTERN_UNSUPPORTED" to px-pat-error
        goback
    end-if
    move 0 to pw-status pw-matched
    move px-pat-pattern to dec-src
    move px-pat-pattern-length to dec-len
    move 1 to dec-mode
    perform decode-utf8
    move dec-count to pw-pat-count
    if dec-error = 1
        move "SCHEMA_PATTERN_UNSUPPORTED" to px-pat-error
        goback
    end-if
    move px-pat-text to dec-src
    move px-pat-text-length to dec-len
    move 2 to dec-mode
    perform decode-utf8
    move dec-count to pw-txt-count
    if dec-error = 1
        move "SCHEMA_PATTERN_UNSUPPORTED" to px-pat-error
        goback
    end-if
    move 0 to pw-node-count pw-pool-used pw-la-node pw-lvl
    call "praxo-pattern-parse" using pw-workspace
    if pw-status not = 0
        move "SCHEMA_PATTERN_UNSUPPORTED" to px-pat-error
        goback
    end-if
    call "praxo-pattern-compile" using pw-workspace
    if pw-status not = 0
        move "SCHEMA_PATTERN_UNSUPPORTED" to px-pat-error
        goback
    end-if
    call "praxo-pattern-match" using pw-workspace
    if pw-status not = 0
        move "SCHEMA_PATTERN_UNSUPPORTED" to px-pat-error
        goback
    end-if
    move pw-matched to px-pat-matched
    goback.
decode-utf8.
    move 1 to dec-pos
    move 0 to dec-count dec-error
    perform until dec-pos > dec-len or dec-error = 1
        compute dec-b1 = function ord(dec-src(dec-pos:1)) - 1
        evaluate true
            when dec-b1 < 128
                move dec-b1 to dec-cp
                add 1 to dec-pos
            when dec-b1 >= 194 and <= 223
                if dec-pos + 1 > dec-len
                    move 1 to dec-error
                else
                    compute dec-b2 = function ord(
                        dec-src(dec-pos + 1:1)) - 1
                    if dec-b2 < 128 or > 191
                        move 1 to dec-error
                    else
                        compute dec-cp = (dec-b1 - 192) * 64
                            + dec-b2 - 128
                        add 2 to dec-pos
                    end-if
                end-if
            when dec-b1 >= 224 and <= 239
                if dec-pos + 2 > dec-len
                    move 1 to dec-error
                else
                    compute dec-b2 = function ord(
                        dec-src(dec-pos + 1:1)) - 1
                    compute dec-b3 = function ord(
                        dec-src(dec-pos + 2:1)) - 1
                    if dec-b2 < 128 or > 191
                        or dec-b3 < 128 or > 191
                        move 1 to dec-error
                    else
                        if dec-b1 = 224 and dec-b2 < 160
                            move 1 to dec-error
                        end-if
                        if dec-b1 = 237 and dec-b2 > 159
                            move 1 to dec-error
                        end-if
                        if dec-error = 0
                            compute dec-cp = (dec-b1 - 224) * 4096
                                + (dec-b2 - 128) * 64
                                + dec-b3 - 128
                            add 3 to dec-pos
                        end-if
                    end-if
                end-if
            when dec-b1 >= 240 and <= 244
                if dec-pos + 3 > dec-len
                    move 1 to dec-error
                else
                    compute dec-b2 = function ord(
                        dec-src(dec-pos + 1:1)) - 1
                    compute dec-b3 = function ord(
                        dec-src(dec-pos + 2:1)) - 1
                    compute dec-b4 = function ord(
                        dec-src(dec-pos + 3:1)) - 1
                    if dec-b2 < 128 or > 191
                        or dec-b3 < 128 or > 191
                        or dec-b4 < 128 or > 191
                        move 1 to dec-error
                    else
                        if dec-b1 = 240 and dec-b2 < 144
                            move 1 to dec-error
                        end-if
                        if dec-b1 = 244 and dec-b2 > 143
                            move 1 to dec-error
                        end-if
                        if dec-error = 0
                            compute dec-cp = (dec-b1 - 240) * 262144
                                + (dec-b2 - 128) * 4096
                                + (dec-b3 - 128) * 64
                                + dec-b4 - 128
                            add 4 to dec-pos
                        end-if
                    end-if
                end-if
            when other
                move 1 to dec-error
        end-evaluate
        if dec-error = 0
            add 1 to dec-count
            if dec-mode = 1
                if dec-count > 4096
                    move 1 to dec-error
                else
                    move dec-cp to pw-pat-cp(dec-count)
                end-if
            else
                if dec-count > 8192
                    move 1 to dec-error
                else
                    move dec-cp to pw-txt-cp(dec-count)
                end-if
            end-if
        end-if
    end-perform.
end program praxo-pattern-engine.
