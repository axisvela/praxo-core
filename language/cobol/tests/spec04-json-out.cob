       >>source format free
identification division.
program-id. spec04-json-out recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 ls-i binary-long.
01 ls-m binary-long.
01 ls-k binary-long.
01 ls-pc binary-long.
01 ls-found binary-long.
01 ls-first pic 9.
01 ls-b-off binary-long.
01 ls-b-len binary-long.
01 ls-hex pic x(16) value "0123456789abcdef".
01 ls-ch pic x.
01 ls-word pic x(8).
01 ls-byte binary-long.
01 ls-hi binary-long.
01 ls-lo binary-long.
01 ls-base-keep binary-long.
01 ls-patch-keep binary-long.
01 ls-op-keep pic x(16).
linkage section.
copy "spec04-json.cpy".
copy "spec04-json-out.cpy".
procedure division using s04j-context s04jo-opts.
    if s04jo-op = "SER"
        perform ser-node
    else
        if s04jo-op = "MERGE"
            perform merge-node
        end-if
    end-if
    goback.

emit-ch.
    if s04jo-length < 32768
        add 1 to s04jo-length
        move ls-ch to s04jo-text(s04jo-length:1)
    end-if.

emit-literal.
    perform varying ls-k from 1 by 1 until ls-k > ls-b-len
        move ls-word(ls-k:1) to ls-ch
        perform emit-ch
    end-perform.

emit-pool-raw.
    perform varying ls-k from 0 by 1 until ls-k >= ls-b-len
        move s04j-pool(ls-b-off + ls-k:1) to ls-ch
        perform emit-ch
    end-perform.

emit-escaped.
    perform varying ls-k from 0 by 1 until ls-k >= ls-b-len
        move s04j-pool(ls-b-off + ls-k:1) to ls-ch
        compute ls-byte = function ord(ls-ch) - 1
        if ls-byte = 34
            move '\' to ls-ch
            perform emit-ch
            move '"' to ls-ch
            perform emit-ch
        else
            if ls-byte = 92
                move '\' to ls-ch
                perform emit-ch
                move '\' to ls-ch
                perform emit-ch
            else
                if ls-byte = 10 or ls-byte = 13 or ls-byte = 9
                    or ls-byte = 8 or ls-byte = 12
                    move '\' to ls-ch
                    perform emit-ch
                    if ls-byte = 10
                        move 'n' to ls-ch
                    else
                        if ls-byte = 13
                            move 'r' to ls-ch
                        else
                            if ls-byte = 9
                                move 't' to ls-ch
                            else
                                if ls-byte = 8
                                    move 'b' to ls-ch
                                else
                                    move 'f' to ls-ch
                                end-if
                            end-if
                        end-if
                    end-if
                    perform emit-ch
                else
                    if ls-byte < 32
                        move ls-hex to ls-word
                        move '\' to ls-ch
                        perform emit-ch
                        move 'u' to ls-ch
                        perform emit-ch
                        move '0' to ls-ch
                        perform emit-ch
                        move '0' to ls-ch
                        perform emit-ch
                        compute ls-hi = function integer(ls-byte / 16) + 1
                        compute ls-lo = mod(ls-byte, 16) + 1
                        move ls-hex(ls-hi:1) to ls-ch
                        perform emit-ch
                        move ls-hex(ls-lo:1) to ls-ch
                        perform emit-ch
                    else
                        perform emit-ch
                    end-if
                end-if
            end-if
        end-if
    end-perform.

emit-node-key.
    move s04j-key-off(ls-i) to ls-b-off
    move s04j-key-len(ls-i) to ls-b-len
    move '"' to ls-ch
    perform emit-ch
    perform emit-escaped
    move '"' to ls-ch
    perform emit-ch
    move ':' to ls-ch
    perform emit-ch.

emit-sep.
    if ls-first = 0
        move ',' to ls-ch
        perform emit-ch
    end-if
    move 0 to ls-first.

ser-node.
    move s04jo-op to ls-op-keep
    move s04jo-node-a to ls-base-keep
    move s04jo-node-b to ls-patch-keep
    evaluate s04j-kind(ls-base-keep)
        when "O"
            move '{' to ls-ch
            perform emit-ch
            move 1 to ls-first
            perform varying ls-i from 1 by 1 until ls-i > s04j-count
                if s04j-parent(ls-i) = ls-base-keep
                    perform emit-sep
                    perform emit-node-key
                    move "SER" to s04jo-op
                    move ls-i to s04jo-node-a
                    call "spec04-json-out" using s04j-context
                        s04jo-opts end-call
                end-if
            end-perform
            move '}' to ls-ch
            perform emit-ch
        when "A"
            move '[' to ls-ch
            perform emit-ch
            move 1 to ls-first
            perform varying ls-i from 1 by 1 until ls-i > s04j-count
                if s04j-parent(ls-i) = ls-base-keep
                    perform emit-sep
                    move "SER" to s04jo-op
                    move ls-i to s04jo-node-a
                    call "spec04-json-out" using s04j-context
                        s04jo-opts end-call
                end-if
            end-perform
            move ']' to ls-ch
            perform emit-ch
        when "S"
            move '"' to ls-ch
            perform emit-ch
            move s04j-val-off(ls-base-keep) to ls-b-off
            move s04j-val-len(ls-base-keep) to ls-b-len
            perform emit-escaped
            move '"' to ls-ch
            perform emit-ch
        when "N"
            move s04j-val-off(ls-base-keep) to ls-b-off
            move s04j-val-len(ls-base-keep) to ls-b-len
            perform emit-pool-raw
        when "T"
            move "true" to ls-word
            move 4 to ls-b-len
            perform emit-literal
        when "F"
            move "false" to ls-word
            move 5 to ls-b-len
            perform emit-literal
        when "Z"
            move "null" to ls-word
            move 4 to ls-b-len
            perform emit-literal
    end-evaluate
    move ls-op-keep to s04jo-op
    move ls-base-keep to s04jo-node-a
    move ls-patch-keep to s04jo-node-b.

merge-node.
    move s04jo-op to ls-op-keep
    move s04jo-node-a to ls-base-keep
    move s04jo-node-b to ls-patch-keep
    if s04j-kind(ls-patch-keep) not = "O"
        move "SER" to s04jo-op
        move ls-patch-keep to s04jo-node-a
        call "spec04-json-out" using s04j-context s04jo-opts end-call
        move ls-op-keep to s04jo-op
        move ls-base-keep to s04jo-node-a
        move ls-patch-keep to s04jo-node-b
        exit paragraph
    end-if
    move '{' to ls-ch
    perform emit-ch
    move 1 to ls-first
    perform varying ls-i from 1 by 1 until ls-i > s04j-count
        if s04j-parent(ls-i) = ls-base-keep
            perform find-patch-for-base
            if not (ls-found = 1 and s04j-kind(ls-pc) = "Z")
                perform emit-sep
                perform emit-node-key
                if ls-found = 1
                    move ls-pc to s04jo-node-b
                    move "MERGE" to s04jo-op
                else
                    move ls-i to s04jo-node-b
                    move "SER" to s04jo-op
                end-if
                move ls-i to s04jo-node-a
                call "spec04-json-out" using s04j-context
                    s04jo-opts end-call
            end-if
        end-if
    end-perform
    perform varying ls-m from 1 by 1 until ls-m > s04j-count
        if s04j-parent(ls-m) = ls-patch-keep
            perform find-base-for-patch
            if ls-found = 0 and s04j-kind(ls-m) not = "Z"
                perform emit-sep
                perform emit-patch-key-m
                move "SER" to s04jo-op
                move ls-m to s04jo-node-a
                call "spec04-json-out" using s04j-context
                    s04jo-opts end-call
            end-if
        end-if
    end-perform
    move '}' to ls-ch
    perform emit-ch
    move ls-op-keep to s04jo-op
    move ls-base-keep to s04jo-node-a
    move ls-patch-keep to s04jo-node-b.

find-patch-for-base.
    move 0 to ls-found
    perform varying ls-k from 1 by 1 until ls-k > s04j-count or ls-found = 1
        if s04j-parent(ls-k) = ls-patch-keep
            if s04j-key-len(ls-k) = s04j-key-len(ls-i)
                if s04j-key-len(ls-k) = 0
                    move ls-k to ls-pc
                    move 1 to ls-found
                else
                    if s04j-pool(s04j-key-off(ls-k):s04j-key-len(ls-k))
                        = s04j-pool(s04j-key-off(ls-i):s04j-key-len(ls-i))
                        move ls-k to ls-pc
                        move 1 to ls-found
                    end-if
                end-if
            end-if
        end-if
    end-perform.

find-base-for-patch.
    move 0 to ls-found
    perform varying ls-k from 1 by 1 until ls-k > s04j-count or ls-found = 1
        if s04j-parent(ls-k) = ls-base-keep
            if s04j-key-len(ls-k) = s04j-key-len(ls-m)
                if s04j-key-len(ls-k) > 0
                    if s04j-pool(s04j-key-off(ls-k):s04j-key-len(ls-k))
                        = s04j-pool(s04j-key-off(ls-m):s04j-key-len(ls-m))
                        move 1 to ls-found
                    end-if
                end-if
            end-if
        end-if
    end-perform.

emit-patch-key-m.
    move s04j-key-off(ls-m) to ls-b-off
    move s04j-key-len(ls-m) to ls-b-len
    move '"' to ls-ch
    perform emit-ch
    perform emit-escaped
    move '"' to ls-ch
    perform emit-ch
    move ':' to ls-ch
    perform emit-ch.

end program spec04-json-out.
