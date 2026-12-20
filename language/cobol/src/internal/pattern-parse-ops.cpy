init-level.
    move 1 to pw-g-null(pw-lvl)
    move 0 to pw-g-any(pw-lvl) pw-g-alt(pw-lvl)
        pw-g-amb(pw-lvl) pw-g-var(pw-lvl) pw-g-inner(pw-lvl)
        pw-g-ovct(pw-lvl)
    move 0 to pw-gs-fna(pw-lvl) pw-gs-bna(pw-lvl)
        pw-gs-ana(pw-lvl) pw-gs-vna(pw-lvl)
    perform varying j from 1 by 1 until j > 256
        move 0 to pw-gs-first-bit(pw-lvl, j)
            pw-gs-branch-bit(pw-lvl, j)
            pw-gs-all-bit(pw-lvl, j)
            pw-gs-active-bit(pw-lvl, j)
    end-perform
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 6 to pw-node-kind(cur-node)
    move 1 to pw-g-brcnt(pw-lvl)
    move cur-node to pw-g-firstbr(pw-lvl)
        pw-g-curbr(pw-lvl)
    move 0 to pw-g-tail(pw-lvl).
alloc-node.
    if pw-status not = 0 exit paragraph end-if
    add 1 to pw-node-count
    if pw-node-count > 8192
        move 1 to pw-status
        exit paragraph
    end-if
    move pw-node-count to cur-node
    move 0 to pw-node-kind(cur-node) pw-node-a(cur-node)
        pw-node-next(cur-node) pw-node-min(cur-node)
        pw-node-max(cur-node).
pool-add.
    if pw-status not = 0 exit paragraph end-if
    if pw-pool-used >= 16384
        move 1 to pw-status
        exit paragraph
    end-if
    add 1 to pw-pool-used
    move pa-low to pw-pool-low(pw-pool-used)
    move pa-high to pw-pool-high(pw-pool-used).
append-node.
    if pw-status not = 0 exit paragraph end-if
    move 0 to pw-node-next(app-node)
    if pw-g-tail(pw-lvl) = 0
        move app-node to pw-node-a(pw-g-curbr(pw-lvl))
    else
        move app-node to pw-node-next(pw-g-tail(pw-lvl))
    end-if
    move app-node to pw-g-tail(pw-lvl).
clear-la.
    move 0 to pw-la-cna pw-la-fna pw-la-null pw-la-var
        pw-la-inner pw-la-ambig pw-la-group pw-la-ana pw-la-act
    perform varying j from 1 by 1 until j > 256
        move 0 to pw-la-cbit(j) pw-la-fbit(j) pw-la-abit(j)
    end-perform.
copy-in-first.
    move pw-la-fna to in-na
    perform varying j from 1 by 1 until j > 256
        move pw-la-fbit(j) to in-bit(j)
    end-perform.
copy-in-c.
    move pw-la-cna to in-na
    perform varying j from 1 by 1 until j > 256
        move pw-la-cbit(j) to in-bit(j)
    end-perform.
ov-first-in.
    move 0 to ov-result
    if pw-gs-fna(pw-lvl) = 1 and in-na = 1
        move 1 to ov-result
        exit paragraph
    end-if
    perform varying j from 1 by 1 until j > 256
        if pw-gs-first-bit(pw-lvl, j) = 1 and in-bit(j) = 1
            move 1 to ov-result
            exit perform
        end-if
    end-perform.
ov-branch-in.
    move 0 to ov-result
    if pw-gs-bna(pw-lvl) = 1 and in-na = 1
        move 1 to ov-result
        exit paragraph
    end-if
    perform varying j from 1 by 1 until j > 256
        if pw-gs-branch-bit(pw-lvl, j) = 1 and in-bit(j) = 1
            move 1 to ov-result
            exit perform
        end-if
    end-perform.
ov-active-in.
    move 0 to ov-result
    if pw-gs-vna(pw-lvl) = 1 and in-na = 1
        move 1 to ov-result
        exit paragraph
    end-if
    perform varying j from 1 by 1 until j > 256
        if pw-gs-active-bit(pw-lvl, j) = 1 and in-bit(j) = 1
            move 1 to ov-result
            exit perform
        end-if
    end-perform.
ov-active-f.
    move 0 to ov-result
    if pw-gs-vna(pw-lvl) = 1 and pw-la-fna = 1
        move 1 to ov-result
        exit paragraph
    end-if
    perform varying j from 1 by 1 until j > 256
        if pw-gs-active-bit(pw-lvl, j) = 1 and pw-la-fbit(j) = 1
            move 1 to ov-result
            exit perform
        end-if
    end-perform.
ov-active-a.
    move 0 to ov-result
    if pw-gs-vna(pw-lvl) = 1 and pw-la-ana = 1
        move 1 to ov-result
        exit paragraph
    end-if
    perform varying j from 1 by 1 until j > 256
        if pw-gs-active-bit(pw-lvl, j) = 1 and pw-la-abit(j) = 1
            move 1 to ov-result
            exit perform
        end-if
    end-perform.
union-first-in.
    if in-na = 1 move 1 to pw-gs-fna(pw-lvl) end-if
    perform varying j from 1 by 1 until j > 256
        if in-bit(j) = 1 move 1 to pw-gs-first-bit(pw-lvl, j) end-if
    end-perform.
union-branch-in.
    if in-na = 1 move 1 to pw-gs-bna(pw-lvl) end-if
    perform varying j from 1 by 1 until j > 256
        if in-bit(j) = 1 move 1 to pw-gs-branch-bit(pw-lvl, j) end-if
    end-perform.
union-all-c.
    if pw-la-cna = 1 move 1 to pw-gs-ana(pw-lvl) end-if
    perform varying j from 1 by 1 until j > 256
        if pw-la-cbit(j) = 1
            move 1 to pw-gs-all-bit(pw-lvl, j)
        end-if
    end-perform.
union-active-in.
    if in-na = 1 move 1 to pw-gs-vna(pw-lvl) end-if
    perform varying j from 1 by 1 until j > 256
        if in-bit(j) = 1 move 1 to pw-gs-active-bit(pw-lvl, j) end-if
    end-perform.
union-active-a.
    if pw-la-ana = 1 move 1 to pw-gs-vna(pw-lvl) end-if
    perform varying j from 1 by 1 until j > 256
        if pw-la-abit(j) = 1
            move 1 to pw-gs-active-bit(pw-lvl, j)
        end-if
    end-perform.
union-first-branch.
    if pw-gs-bna(pw-lvl) = 1 move 1 to pw-gs-fna(pw-lvl) end-if
    perform varying j from 1 by 1 until j > 256
        if pw-gs-branch-bit(pw-lvl, j) = 1
            move 1 to pw-gs-first-bit(pw-lvl, j)
        end-if
    end-perform.
clear-branch.
    move 0 to pw-gs-bna(pw-lvl)
    perform varying j from 1 by 1 until j > 256
        move 0 to pw-gs-branch-bit(pw-lvl, j)
    end-perform.
clear-active.
    move 0 to pw-gs-vna(pw-lvl)
    perform varying j from 1 by 1 until j > 256
        move 0 to pw-gs-active-bit(pw-lvl, j)
    end-perform.
copy-active-in.
    move in-na to pw-gs-vna(pw-lvl)
    perform varying j from 1 by 1 until j > 256
        move in-bit(j) to pw-gs-active-bit(pw-lvl, j)
    end-perform.
copy-active-a.
    move pw-la-ana to pw-gs-vna(pw-lvl)
    perform varying j from 1 by 1 until j > 256
        move pw-la-abit(j) to pw-gs-active-bit(pw-lvl, j)
    end-perform.
check-la-active-empty.
    move 1 to ov-result
    if pw-la-ana = 1
        move 0 to ov-result
        exit paragraph
    end-if
    perform varying j from 1 by 1 until j > 256
        if pw-la-abit(j) = 1
            move 0 to ov-result
            exit perform
        end-if
    end-perform.
note-first.
    if pw-g-null(pw-lvl) = 1
        if pw-g-alt(pw-lvl) = 1
            perform ov-first-in
            if ov-result = 1 move 1 to pw-g-amb(pw-lvl) end-if
        end-if
        perform union-branch-in
    end-if.
add-unquant.
    if pw-status not = 0 exit paragraph end-if
    perform copy-in-first
    perform note-first
    perform union-all-c
    if pw-la-var = 1 move 1 to pw-g-var(pw-lvl) end-if
    if pw-la-group = 1
        perform ov-active-f
        if pw-la-null = 0 and ov-result = 0
            perform copy-active-a
            move pw-la-act to pw-g-ovct(pw-lvl)
        else
            perform ov-active-a
            if ov-result = 1
                perform union-active-a
                if pw-la-act > pw-g-ovct(pw-lvl)
                    move pw-la-act to pw-g-ovct(pw-lvl)
                end-if
            else
                perform check-la-active-empty
                if ov-result = 0
                    perform copy-active-a
                    move pw-la-act to pw-g-ovct(pw-lvl)
                end-if
            end-if
        end-if
        if pw-g-ovct(pw-lvl) > 3
            move 1 to pw-status
            exit paragraph
        end-if
    end-if
    move pw-la-null to pw-g-null(pw-lvl).
add-variable.
    if pw-status not = 0 exit paragraph end-if
    if pw-la-group = 1
        if pw-la-null = 1
            move 1 to pw-status
            exit paragraph
        end-if
        if pw-la-var = 1 and pw-la-inner = 1
            move 1 to pw-status
            exit paragraph
        end-if
        if pw-la-ambig = 1
            move 1 to pw-status
            exit paragraph
        end-if
    end-if
    if pw-la-group = 1 and pw-la-var = 1
        perform copy-in-first
    else
        perform copy-in-c
    end-if
    perform note-first
    perform union-all-c
    move 1 to pw-g-var(pw-lvl)
    perform ov-branch-in
    if ov-result = 1 move 1 to pw-g-inner(pw-lvl) end-if
    if pw-la-group = 1 and pw-la-var = 1
        perform ov-active-in
        if ov-result = 0
            perform clear-active
            move 0 to pw-g-ovct(pw-lvl)
        end-if
    end-if
    perform ov-active-in
    if ov-result = 1
        perform union-active-in
        add 1 to pw-g-ovct(pw-lvl)
    else
        perform copy-active-in
        move 1 to pw-g-ovct(pw-lvl)
    end-if
    if pw-g-ovct(pw-lvl) > 3
        move 1 to pw-status
        exit paragraph
    end-if
    move 0 to pw-g-null(pw-lvl).
close-branch-meta.
    if pw-g-null(pw-lvl) = 1 move 1 to pw-g-any(pw-lvl) end-if
    perform union-first-branch.
finish-level.
    perform close-branch-meta
    if pw-status not = 0 exit paragraph end-if
    if pw-g-brcnt(pw-lvl) = 1
        move pw-g-firstbr(pw-lvl) to cur-node
    else
        perform alloc-node
        if pw-status not = 0 exit paragraph end-if
        move 7 to pw-node-kind(cur-node)
        move pw-g-firstbr(pw-lvl) to pw-node-a(cur-node)
    end-if.
copy-group-to-la.
    perform clear-la
    move pw-gs-ana(pw-lvl) to pw-la-cna
    move pw-gs-fna(pw-lvl) to pw-la-fna
    move pw-gs-vna(pw-lvl) to pw-la-ana
    move pw-g-any(pw-lvl) to pw-la-null
    move pw-g-var(pw-lvl) to pw-la-var
    move pw-g-inner(pw-lvl) to pw-la-inner
    move pw-g-amb(pw-lvl) to pw-la-ambig
    move pw-g-ovct(pw-lvl) to pw-la-act
    move 1 to pw-la-group
    perform varying j from 1 by 1 until j > 256
        move pw-gs-all-bit(pw-lvl, j) to pw-la-cbit(j)
        move pw-gs-first-bit(pw-lvl, j) to pw-la-fbit(j)
        move pw-gs-active-bit(pw-lvl, j) to pw-la-abit(j)
    end-perform.
open-group.
    perform flush-last
    if pw-status not = 0 exit paragraph end-if
    if pw-lvl >= 32
        move 1 to pw-status
        exit paragraph
    end-if
    if idx + 1 <= pat-n and pw-pat-cp(idx + 1) = 63
        if idx + 2 <= pat-n and pw-pat-cp(idx + 2) = 58
            add 3 to idx
        else
            move 1 to pw-status
            exit paragraph
        end-if
    else
        add 1 to idx
    end-if
    add 1 to pw-lvl
    perform init-level.
close-group.
    if pw-status not = 0 exit paragraph end-if
    if pw-lvl <= 1
        move 1 to pw-status
        exit paragraph
    end-if
    perform flush-last
    if pw-status not = 0 exit paragraph end-if
    perform finish-level
    if pw-status not = 0 exit paragraph end-if
    perform copy-group-to-la
    move cur-node to pw-la-node
    subtract 1 from pw-lvl
    add 1 to idx.
do-alternate.
    perform flush-last
    if pw-status not = 0 exit paragraph end-if
    perform close-branch-meta
    move 1 to pw-g-alt(pw-lvl)
    if pw-g-null(pw-lvl) = 1 move 1 to pw-g-amb(pw-lvl) end-if
    perform clear-branch
    move 1 to pw-g-null(pw-lvl)
    perform clear-active
    move 0 to pw-g-ovct(pw-lvl)
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 6 to pw-node-kind(cur-node)
    move cur-node to pw-node-next(pw-g-curbr(pw-lvl))
    add 1 to pw-g-brcnt(pw-lvl)
    move cur-node to pw-g-curbr(pw-lvl)
    move 0 to pw-g-tail(pw-lvl)
    add 1 to idx.
flush-last.
    if pw-la-node = 0 or pw-status not = 0 exit paragraph end-if
    perform add-unquant
    if pw-status not = 0 exit paragraph end-if
    move pw-la-node to app-node
    perform append-node
    move 0 to pw-la-node.
append-anchor.
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 2 to pw-node-kind(cur-node)
    move cur-node to app-node
    perform append-node.
append-anchor-end.
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 3 to pw-node-kind(cur-node)
    move cur-node to app-node
    perform append-node.
make-boundary-atom.
    perform clear-la
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    if esc-type = 3
        move 4 to pw-node-kind(cur-node)
    else
        move 5 to pw-node-kind(cur-node)
    end-if
    move 1 to pw-la-null
    move cur-node to pw-la-node.
make-escape-atom.
    perform clear-la
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 1 to pw-node-kind(cur-node)
    move esc-start to pw-node-a(cur-node)
    move esc-count to pw-node-min(cur-node)
    move esc-neg to pw-node-max(cur-node)
    move esc-na to pw-la-cna pw-la-fna
    perform varying j from 1 by 1 until j > 256
        move esc-bit(j) to pw-la-cbit(j) pw-la-fbit(j)
    end-perform
    move cur-node to pw-la-node.
make-class-atom.
    perform clear-la
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 1 to pw-node-kind(cur-node)
    move cls-start to pw-node-a(cur-node)
    move cls-count to pw-node-min(cur-node)
    move cls-neg to pw-node-max(cur-node)
    move cls-na to pw-la-cna pw-la-fna
    perform varying j from 1 by 1 until j > 256
        move cls-bit(j) to pw-la-cbit(j) pw-la-fbit(j)
    end-perform
    move cur-node to pw-la-node.
make-literal-atom.
    if pw-status not = 0 exit paragraph end-if
    compute tmp = pw-pool-used + 1
    move cur-cp to pa-low pa-high
    perform pool-add
    if pw-status not = 0 exit paragraph end-if
    perform clear-la
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 1 to pw-node-kind(cur-node)
    move tmp to pw-node-a(cur-node)
    move 1 to pw-node-min(cur-node)
    move 0 to pw-node-max(cur-node)
    if cur-cp <= 255
        compute j = cur-cp + 1
        move 1 to pw-la-cbit(j) pw-la-fbit(j)
    else
        move 1 to pw-la-cna pw-la-fna
    end-if
    move cur-node to pw-la-node
    add 1 to idx.
make-dot-atom.
    if pw-status not = 0 exit paragraph end-if
    if pw-pool-used + 2 > 16384
        move 1 to pw-status
        exit paragraph
    end-if
    compute tmp = pw-pool-used + 1
    move 0 to pa-low
    move 9 to pa-high
    perform pool-add
    move 11 to pa-low
    move 1114111 to pa-high
    perform pool-add
    if pw-status not = 0 exit paragraph end-if
    perform clear-la
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 1 to pw-node-kind(cur-node)
    move tmp to pw-node-a(cur-node)
    move 2 to pw-node-min(cur-node)
    move 0 to pw-node-max(cur-node)
    perform varying j from 1 by 1 until j > 256
        move 1 to pw-la-cbit(j) pw-la-fbit(j)
    end-perform
    move 0 to pw-la-cbit(11) pw-la-fbit(11)
    move 1 to pw-la-cna pw-la-fna
    move cur-node to pw-la-node
    add 1 to idx.
