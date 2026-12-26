       >>source format free
identification division.
program-id. spec04-json-eq recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 ls-a-count binary-long.
01 ls-b-count binary-long.
01 ls-i binary-long.
01 ls-j binary-long.
01 ls-seen binary-long.
01 ls-child-a binary-long.
01 ls-child-b binary-long.
01 ls-found binary-long.
01 ls-tok-len binary-long.
01 ls-key-off binary-long.
01 ls-key-len binary-long.
01 ls-node-a-keep binary-long.
01 ls-node-b-keep binary-long.
01 ls-kind pic x.
01 ls-sub-request.
   05 ls-sub-a binary-long.
   05 ls-sub-b binary-long.
01 ls-sub-result.
   05 ls-sub-ok pic 9.
linkage section.
copy "spec04-json.cpy" replacing leading ==s04j-== by ==s04qa-==.
copy "spec04-json.cpy" replacing leading ==s04j-== by ==s04qb-==.
copy "spec04-json-eq.cpy".
procedure division using s04qa-context s04qb-context
    s04j-eq-request s04j-eq-result.
    move 0 to s04j-eq-ok
    move s04j-eqa-node to ls-node-a-keep
    move s04j-eqb-node to ls-node-b-keep
    if ls-node-a-keep < 1 or ls-node-a-keep > s04qa-count
        or ls-node-b-keep < 1 or ls-node-b-keep > s04qb-count
        goback
    end-if
    move s04qa-kind(ls-node-a-keep) to ls-kind
    if ls-kind not = s04qb-kind(ls-node-b-keep)
        goback
    end-if
    evaluate ls-kind
        when "O"
            perform count-a
            perform count-b
            if ls-a-count not = ls-b-count
                goback
            end-if
            perform varying ls-i from 1 by 1 until ls-i > ls-a-count
                perform child-a-at-i
                perform find-child-in-b
                if ls-found = 0
                    goback
                end-if
                move ls-child-a to ls-sub-a
                move ls-child-b to ls-sub-b
                perform recurse-pair
                if ls-sub-ok not = 1
                    goback
                end-if
            end-perform
            move 1 to s04j-eq-ok
        when "A"
            perform count-a
            perform count-b
            if ls-a-count not = ls-b-count
                goback
            end-if
            perform varying ls-i from 1 by 1 until ls-i > ls-a-count
                perform child-a-at-i
                perform child-b-at-i
                move ls-child-a to ls-sub-a
                move ls-child-b to ls-sub-b
                perform recurse-pair
                if ls-sub-ok not = 1
                    goback
                end-if
            end-perform
            move 1 to s04j-eq-ok
        when "S"
            if s04qa-val-len(ls-node-a-keep) = s04qb-val-len(ls-node-b-keep)
                if s04qa-val-len(ls-node-a-keep) = 0
                    move 1 to s04j-eq-ok
                else
                    if s04qa-pool(s04qa-val-off(ls-node-a-keep):s04qa-val-len(ls-node-a-keep))
                        = s04qb-pool(s04qb-val-off(ls-node-b-keep):s04qb-val-len(ls-node-b-keep))
                        move 1 to s04j-eq-ok
                    end-if
                end-if
            end-if
        when "N"
            if function numval(s04qa-pool(s04qa-val-off(ls-node-a-keep):s04qa-val-len(ls-node-a-keep)))
                = function numval(s04qb-pool(s04qb-val-off(ls-node-b-keep):s04qb-val-len(ls-node-b-keep)))
                move 1 to s04j-eq-ok
            end-if
        when "T"
            move 1 to s04j-eq-ok
        when "F"
            move 1 to s04j-eq-ok
        when "Z"
            move 1 to s04j-eq-ok
    end-evaluate
    goback.

recurse-pair.
    call "spec04-json-eq" using s04qa-context s04qb-context
        ls-sub-request ls-sub-result end-call.

count-a.
    move 0 to ls-a-count
    perform varying ls-j from 1 by 1 until ls-j > s04qa-count
        if s04qa-parent(ls-j) = ls-node-a-keep
            add 1 to ls-a-count
        end-if
    end-perform.

count-b.
    move 0 to ls-b-count
    perform varying ls-j from 1 by 1 until ls-j > s04qb-count
        if s04qb-parent(ls-j) = ls-node-b-keep
            add 1 to ls-b-count
        end-if
    end-perform.

child-a-at-i.
    move 0 to ls-seen
    perform varying ls-j from 1 by 1 until ls-j > s04qa-count
        if s04qa-parent(ls-j) = ls-node-a-keep
            add 1 to ls-seen
            if ls-seen = ls-i
                move ls-j to ls-child-a
                exit perform
            end-if
        end-if
    end-perform.

child-b-at-i.
    move 0 to ls-seen
    perform varying ls-j from 1 by 1 until ls-j > s04qb-count
        if s04qb-parent(ls-j) = ls-node-b-keep
            add 1 to ls-seen
            if ls-seen = ls-i
                move ls-j to ls-child-b
                exit perform
            end-if
        end-if
    end-perform.

find-child-in-b.
    move 0 to ls-found
    move s04qa-key-off(ls-child-a) to ls-key-off
    move s04qa-key-len(ls-child-a) to ls-key-len
    perform varying ls-j from 1 by 1 until ls-j > s04qb-count or ls-found = 1
        if s04qb-parent(ls-j) = s04j-eqb-node
            if s04qb-key-len(ls-j) = ls-key-len
                if ls-key-len = 0
                    move ls-j to ls-child-b
                    move 1 to ls-found
                else
                    if s04qa-pool(ls-key-off:ls-key-len)
                        = s04qb-pool(s04qb-key-off(ls-j):ls-key-len)
                        move ls-j to ls-child-b
                        move 1 to ls-found
                    end-if
                end-if
            end-if
        end-if
    end-perform.
end program spec04-json-eq.
