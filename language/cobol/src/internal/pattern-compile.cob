       >>source format free
identification division.
program-id. praxo-pattern-compile.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 node binary-long.
01 kind binary-long.
01 child binary-long.
01 tsp binary-long.
01 order-n binary-long.
01 order-i binary-long.
01 i binary-long.
01 j binary-long.
01 cnt binary-long.
01 fsp binary-long.
01 state binary-long.
01 exit-state binary-long.
01 split-state binary-long.
01 f-start binary-long.
01 f-end binary-long.
01 f-base binary-long.
01 res-start binary-long.
01 res-end binary-long.
01 res-base binary-long.
01 cl-start binary-long.
01 cl-end binary-long.
01 t-start binary-long.
01 t-end binary-long.
01 t-base binary-long.
01 t-top binary-long.
01 min-count binary-long.
01 max-count binary-long.
01 opt-count binary-long.
01 started pic 9.
01 rel binary-long.
01 rel-len binary-long.
01 old-idx binary-long.
01 new-idx binary-long.
01 new-base binary-long.
01 old-val binary-long.
linkage section.
copy "pattern-workspace.cpy".
procedure division using pw-workspace.
main-compile.
    move 0 to pw-status pw-nfa-used pw-nfa-start pw-nfa-accept
    move 1 to tsp
    move pw-root to pw-tstack(tsp)
    move 0 to order-n fsp
    perform until tsp = 0 or pw-status not = 0
        move pw-tstack(tsp) to node
        subtract 1 from tsp
        if node > 0
            if tsp >= 16384
                move 1 to pw-status
                exit perform
            end-if
            add 1 to tsp
            compute pw-tstack(tsp) = 0 - node
            move pw-node-kind(node) to kind
            if kind = 6 or kind = 7
                move pw-node-a(node) to child
                perform until child = 0 or pw-status not = 0
                    if tsp >= 16384
                        move 1 to pw-status
                        exit perform
                    end-if
                    add 1 to tsp
                    move child to pw-tstack(tsp)
                    move pw-node-next(child) to child
                end-perform
            else
                if kind = 8
                    if tsp >= 16384
                        move 1 to pw-status
                        exit perform
                    end-if
                    add 1 to tsp
                    move pw-node-a(node) to pw-tstack(tsp)
                end-if
            end-if
        else
            add 1 to order-n
            if order-n > 8192
                move 1 to pw-status
                exit perform
            end-if
            compute pw-order(order-n) = 0 - node
        end-if
    end-perform
    if pw-status not = 0 goback end-if
    perform varying order-i from 1 by 1
        until order-i > order-n or pw-status not = 0
        move pw-order(order-i) to node
        move pw-node-kind(node) to kind
        if kind = 1 or kind = 2 or kind = 3 or kind = 4 or kind = 5
            perform new-state
            if pw-status not = 0 exit perform end-if
            move kind to pw-nfa-kind(state)
            if kind = 1
                move pw-node-a(node) to pw-nfa-o2(state)
                compute pw-nfa-ex(state) =
                    pw-node-min(node) * 2 + pw-node-max(node)
            end-if
            move state to res-start res-end res-base
            perform push-frag
        else
            if kind = 6
                perform concat-node
            else
                if kind = 7
                    perform alt-node
                else
                    if kind = 8 perform quant-node end-if
                end-if
            end-if
        end-if
    end-perform
    if pw-status not = 0 goback end-if
    perform pop-frag
    if pw-status not = 0 goback end-if
    perform new-state
    if pw-status not = 0 goback end-if
    move 8 to pw-nfa-kind(state)
    move state to pw-nfa-accept
    move f-start to pw-nfa-start
    move state to pw-nfa-o1(f-end)
    goback.
new-state.
    if pw-status not = 0 exit paragraph end-if
    if pw-nfa-used >= 16384
        move 1 to pw-status
        exit paragraph
    end-if
    add 1 to pw-nfa-used
    move pw-nfa-used to state
    move 0 to pw-nfa-kind(state) pw-nfa-o1(state)
        pw-nfa-o2(state) pw-nfa-ex(state).
pop-frag.
    if fsp <= 0
        move 1 to pw-status
        exit paragraph
    end-if
    move pw-frag-start(fsp) to f-start
    move pw-frag-end(fsp) to f-end
    move pw-frag-base(fsp) to f-base
    subtract 1 from fsp.
push-frag.
    if pw-status not = 0 exit paragraph end-if
    if fsp >= 8192
        move 1 to pw-status
        exit paragraph
    end-if
    add 1 to fsp
    move res-start to pw-frag-start(fsp)
    move res-end to pw-frag-end(fsp)
    move res-base to pw-frag-base(fsp).
concat-node.
    move pw-node-a(node) to child
    move 0 to cnt
    perform until child = 0
        add 1 to cnt
        move pw-node-next(child) to child
    end-perform
    if cnt = 0
        perform new-state
        if pw-status not = 0 exit paragraph end-if
        move 7 to pw-nfa-kind(state)
        move state to res-start res-end res-base
        perform push-frag
        exit paragraph
    end-if
    perform pop-frag
    if pw-status not = 0 exit paragraph end-if
    move f-start to res-start
    move f-end to res-end
    move f-base to res-base
    perform varying j from 2 by 1 until j > cnt
        if pw-status not = 0 exit perform end-if
        perform pop-frag
        if pw-status not = 0 exit perform end-if
        move f-start to pw-nfa-o1(res-end)
        move f-end to res-end
        if f-base < res-base move f-base to res-base end-if
    end-perform
    if pw-status = 0 perform push-frag end-if.
alt-node.
    move pw-node-a(node) to child
    move 0 to cnt
    perform until child = 0
        add 1 to cnt
        move pw-node-next(child) to child
    end-perform
    if cnt < 2
        move 1 to pw-status
        exit paragraph
    end-if
    perform new-state
    if pw-status not = 0 exit paragraph end-if
    move 7 to pw-nfa-kind(state)
    move state to exit-state
    perform pop-frag
    if pw-status not = 0 exit paragraph end-if
    move exit-state to pw-nfa-o1(f-end)
    move f-start to res-start
    move exit-state to res-end
    move f-base to res-base
    perform varying j from 2 by 1 until j > cnt
        if pw-status not = 0 exit perform end-if
        perform pop-frag
        if pw-status not = 0 exit perform end-if
        perform new-state
        if pw-status not = 0 exit perform end-if
        move 6 to pw-nfa-kind(state)
        move state to split-state
        move f-start to pw-nfa-o1(split-state)
        move res-start to pw-nfa-o2(split-state)
        move exit-state to pw-nfa-o1(f-end)
        move split-state to res-start
        if f-base < res-base move f-base to res-base end-if
    end-perform
    if pw-status = 0 perform push-frag end-if.
quant-node.
    perform pop-frag
    if pw-status not = 0 exit paragraph end-if
    move f-start to t-start
    move f-end to t-end
    move f-base to t-base
    move pw-nfa-used to t-top
    move pw-node-min(node) to min-count
    move pw-node-max(node) to max-count
    if min-count = 0 and max-count = 0
        perform new-state
        if pw-status not = 0 exit paragraph end-if
        move 7 to pw-nfa-kind(state)
        move state to res-start res-end res-base
        perform push-frag
        exit paragraph
    end-if
    move 0 to started
    move 0 to res-start res-end
    move t-base to res-base
    perform varying j from 1 by 1 until j > min-count
        if pw-status not = 0 exit perform end-if
        if j = 1
            move t-start to cl-start
            move t-end to cl-end
        else
            perform clone-template
        end-if
        if pw-status not = 0 exit perform end-if
        if started = 0
            move cl-start to res-start
            move cl-end to res-end
            move 1 to started
        else
            move cl-start to pw-nfa-o1(res-end)
            move cl-end to res-end
        end-if
    end-perform
    if pw-status = 0
        if max-count = -1
            perform clone-template
            if pw-status = 0
                perform new-state
                if pw-status = 0
                    move 7 to pw-nfa-kind(state)
                    move state to exit-state
                    perform new-state
                end-if
            end-if
            if pw-status = 0
                move 6 to pw-nfa-kind(state)
                move state to split-state
                move cl-start to pw-nfa-o1(split-state)
                move exit-state to pw-nfa-o2(split-state)
                move split-state to pw-nfa-o1(cl-end)
                if started = 1
                    move split-state to pw-nfa-o1(res-end)
                    move exit-state to res-end
                else
                    move split-state to res-start
                    move exit-state to res-end
                    move 1 to started
                end-if
            end-if
        else
            if max-count > min-count
                compute opt-count = max-count - min-count
                perform varying j from 1 by 1 until j > opt-count
                    if pw-status not = 0 exit perform end-if
                    perform clone-template
                    if pw-status not = 0 exit perform end-if
                    perform new-state
                    if pw-status not = 0 exit perform end-if
                    move 7 to pw-nfa-kind(state)
                    move state to exit-state
                    perform new-state
                    if pw-status not = 0 exit perform end-if
                    move 6 to pw-nfa-kind(state)
                    move state to split-state
                    move cl-start to pw-nfa-o1(split-state)
                    move exit-state to pw-nfa-o2(split-state)
                    move exit-state to pw-nfa-o1(cl-end)
                    if started = 1
                        move split-state to pw-nfa-o1(res-end)
                        move exit-state to res-end
                    else
                        move split-state to res-start
                        move exit-state to res-end
                        move 1 to started
                    end-if
                end-perform
            end-if
        end-if
    end-if
    if pw-status = 0 perform push-frag end-if.
clone-template.
    if pw-status not = 0 exit paragraph end-if
    compute rel-len = t-top - t-base + 1
    if pw-nfa-used + rel-len > 16384
        move 1 to pw-status
        exit paragraph
    end-if
    compute new-base = pw-nfa-used + 1
    perform varying rel from 0 by 1 until rel >= rel-len
        compute old-idx = t-base + rel
        compute new-idx = new-base + rel
        move pw-nfa-kind(old-idx) to pw-nfa-kind(new-idx)
        move pw-nfa-ex(old-idx) to pw-nfa-ex(new-idx)
        move pw-nfa-o1(old-idx) to old-val
        if old-val >= t-base and old-val <= t-top
            compute pw-nfa-o1(new-idx) =
                new-base + old-val - t-base
        else
            move 0 to pw-nfa-o1(new-idx)
        end-if
        if pw-nfa-kind(old-idx) = 1
            move pw-nfa-o2(old-idx) to pw-nfa-o2(new-idx)
        else
            move pw-nfa-o2(old-idx) to old-val
            if old-val >= t-base and old-val <= t-top
                compute pw-nfa-o2(new-idx) =
                    new-base + old-val - t-base
            else
                move 0 to pw-nfa-o2(new-idx)
            end-if
        end-if
    end-perform
    compute pw-nfa-used = new-base + rel-len - 1
    compute cl-start = new-base + t-start - t-base
    compute cl-end = new-base + t-end - t-base.
end program praxo-pattern-compile.
