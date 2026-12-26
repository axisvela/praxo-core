       >>source format free
identification division.
program-id. spec04-text-replace recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 ls-in-pos binary-long.
01 ls-out-len binary-long.
01 ls-old-len binary-long.
01 ls-new-len binary-long.
01 ls-rem binary-long.
01 ls-in-len binary-long.
01 ls-match pic 9.
01 ls-ch pic x.
linkage section.
copy "spec04-text.cpy".
procedure division using s04t-request s04t-result.
    initialize s04t-result
    move "OK" to s04t-status
    compute ls-in-len = s04t-in-len
    move 512 to ls-old-len
    perform until ls-old-len = 0 or s04t-old(ls-old-len:1) not = space
        subtract 1 from ls-old-len
    end-perform
    move 512 to ls-new-len
    perform until ls-new-len = 0 or s04t-new(ls-new-len:1) not = space
        subtract 1 from ls-new-len
    end-perform
    if ls-in-len < 0 or ls-in-len > 32768 or ls-old-len < 1
        move "BAD_INPUT" to s04t-status
        goback
    end-if
    move 1 to ls-in-pos
    move 0 to ls-out-len
    perform until ls-in-pos > ls-in-len
        move 0 to ls-match
        if ls-in-pos + ls-old-len - 1 <= ls-in-len
            if s04t-in(ls-in-pos:ls-old-len) = s04t-old(1:ls-old-len)
                move 1 to ls-match
            end-if
        end-if
        if ls-match = 1
            if ls-new-len > 0
                if ls-out-len + ls-new-len > 32768
                    move "TOO_LARGE" to s04t-status
                    goback
                end-if
                move s04t-new(1:ls-new-len)
                    to s04t-out(ls-out-len + 1:ls-new-len)
                add ls-new-len to ls-out-len
            end-if
            add ls-old-len to ls-in-pos
            add 1 to s04t-count
            if s04t-all = 0
                compute ls-rem = ls-in-len - ls-in-pos + 1
                if ls-rem > 0
                    if ls-out-len + ls-rem > 32768
                        move "TOO_LARGE" to s04t-status
                        goback
                    end-if
                    move s04t-in(ls-in-pos:ls-rem)
                        to s04t-out(ls-out-len + 1:ls-rem)
                    add ls-rem to ls-out-len
                end-if
                move ls-in-len to ls-in-pos
                add 1 to ls-in-pos
            end-if
        else
            if ls-out-len >= 32768
                move "TOO_LARGE" to s04t-status
                goback
            end-if
            move s04t-in(ls-in-pos:1) to ls-ch
            add 1 to ls-out-len
            move ls-ch to s04t-out(ls-out-len:1)
            add 1 to ls-in-pos
        end-if
    end-perform
    move ls-out-len to s04t-out-len
    goback.
end program spec04-text-replace.
