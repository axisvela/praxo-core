       >>source format free
identification division.
program-id. praxo-pattern-parse.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 idx binary-long.
01 pat-n binary-long.
01 cur-cp binary-long.
01 j binary-long.
01 k binary-long.
01 tmp binary-long.
01 cur-node binary-long.
01 app-node binary-long.
01 q-child binary-long.
01 q-min binary-long.
01 q-max binary-long.
01 esc-in pic 9.
01 esc-type pic 9.
01 esc-single pic 9.
01 esc-cp binary-long.
01 esc-na pic 9.
01 esc-neg pic 9.
01 esc-start binary-long.
01 esc-count binary-long.
01 esc-bit pic 9 occurs 256 times.
01 cls-closed pic 9.
01 cls-neg pic 9.
01 cls-content pic 9.
01 cls-na pic 9.
01 cls-start binary-long.
01 cls-count binary-long.
01 cls-bit pic 9 occurs 256 times.
01 prev-single pic 9.
01 prev-cp binary-long.
01 low-cp binary-long.
01 high-cp binary-long.
01 pa-low binary-long.
01 pa-high binary-long.
01 in-bit pic 9 occurs 256 times.
01 in-na pic 9.
01 ov-result pic 9.
01 bit-low binary-long.
01 bit-high binary-long.
01 hex-char binary-long.
01 hex-val binary-long.
linkage section.
copy "pattern-workspace.cpy".
procedure division using pw-workspace.
main-parse.
    move 0 to pw-status
    move 1 to idx
    move pw-pat-count to pat-n
    move 1 to pw-lvl
    perform init-level
    perform until idx > pat-n or pw-status not = 0
        move pw-pat-cp(idx) to cur-cp
        evaluate true
            when cur-cp = 92
                perform flush-last
                move 0 to esc-in
                perform parse-escape
                if pw-status = 0
                    if esc-type = 3 or esc-type = 4
                        perform make-boundary-atom
                    else
                        perform make-escape-atom
                    end-if
                end-if
            when cur-cp = 91
                perform flush-last
                perform parse-class
                if pw-status = 0 perform make-class-atom end-if
            when cur-cp = 40
                perform open-group
            when cur-cp = 41
                perform close-group
            when cur-cp = 124
                perform do-alternate
            when cur-cp = 94
                perform flush-last
                perform append-anchor
                if pw-status = 0 add 1 to idx end-if
            when cur-cp = 36
                perform flush-last
                perform append-anchor-end
                if pw-status = 0 add 1 to idx end-if
            when cur-cp = 46
                perform flush-last
                perform make-dot-atom
            when cur-cp = 42 or 43 or 63
                perform simple-quantifier
            when cur-cp = 123
                perform brace-quantifier
            when cur-cp = 93
                move 1 to pw-status
            when other
                perform flush-last
                perform make-literal-atom
        end-evaluate
    end-perform
    if pw-status = 0
        perform flush-last
        if pw-lvl not = 1
            move 1 to pw-status
        else
            perform finish-level
            move cur-node to pw-root
        end-if
    end-if
    goback.
copy "pattern-parse-ops.cpy".
copy "pattern-parse-syntax.cpy".
end program praxo-pattern-parse.
