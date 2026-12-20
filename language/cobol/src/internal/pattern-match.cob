       >>source format free
identification division.
program-id. praxo-pattern-match.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 pos binary-long.
01 n binary-long.
01 i binary-long.
01 k binary-long.
01 state binary-long.
01 kind binary-long.
01 cp binary-long.
01 cur-set pic 9.
01 target-set pic 9.
01 add-id binary-long.
01 qhead binary-long.
01 qtail binary-long.
01 cl-pos binary-long.
01 matched pic 9.
01 boundary pic 9.
01 left-word pic 9.
01 right-word pic 9.
01 word-cp binary-long.
01 word-flag pic 9.
01 int-start binary-long.
01 int-count binary-long.
01 int-neg binary-long.
01 int-idx binary-long.
01 hit pic 9.
linkage section.
copy "pattern-workspace.cpy".
procedure division using pw-workspace.
main-match.
    move 0 to pw-status pw-matched
    move 1 to cur-set
    move 0 to pw-set-n(1) pw-set-n(2)
    perform varying i from 1 by 1 until i > pw-nfa-used
        move 0 to pw-cur-bit(i) pw-nxt-bit(i)
    end-perform
    move pw-txt-count to n
    move 0 to pos matched
    perform until pos > n or matched = 1 or pw-status not = 0
        move cur-set to target-set
        move pos to cl-pos
        move 1 to qhead
        move 0 to qtail
        move pw-nfa-start to add-id
        perform add-state
        perform run-closure
        if pw-status not = 0 exit perform end-if
        perform check-accept
        if matched = 1 exit perform end-if
        if pos = n exit perform end-if
        compute k = 3 - cur-set
        move k to target-set
        perform clear-target
        compute cl-pos = pos + 1
        move 1 to qhead
        move 0 to qtail
        if cur-set = 1
            perform varying i from 1 by 1
                until i > pw-set-n(1) or pw-status not = 0
                move pw-cur-list(i) to state
                if pw-nfa-kind(state) = 1
                    move pw-txt-cp(pos + 1) to cp
                    perform char-matches
                    if hit = 1
                        move pw-nfa-o1(state) to add-id
                        perform add-state
                    end-if
                end-if
            end-perform
        else
            perform varying i from 1 by 1
                until i > pw-set-n(2) or pw-status not = 0
                move pw-nxt-list(i) to state
                if pw-nfa-kind(state) = 1
                    move pw-txt-cp(pos + 1) to cp
                    perform char-matches
                    if hit = 1
                        move pw-nfa-o1(state) to add-id
                        perform add-state
                    end-if
                end-if
            end-perform
        end-if
        if pw-status not = 0 exit perform end-if
        perform run-closure
        move target-set to cur-set
        add 1 to pos
    end-perform
    move matched to pw-matched
    goback.
add-state.
    if pw-status not = 0 exit paragraph end-if
    if add-id <= 0 exit paragraph end-if
    if target-set = 1
        if pw-cur-bit(add-id) = 1 exit paragraph end-if
        move 1 to pw-cur-bit(add-id)
        add 1 to pw-set-n(1)
        if pw-set-n(1) > 16384
            move 1 to pw-status
            exit paragraph
        end-if
        move add-id to pw-cur-list(pw-set-n(1))
    else
        if pw-nxt-bit(add-id) = 1 exit paragraph end-if
        move 1 to pw-nxt-bit(add-id)
        add 1 to pw-set-n(2)
        if pw-set-n(2) > 16384
            move 1 to pw-status
            exit paragraph
        end-if
        move add-id to pw-nxt-list(pw-set-n(2))
    end-if
    add 1 to qtail
    if qtail > 16384
        move 1 to pw-status
        exit paragraph
    end-if
    move add-id to pw-queue(qtail).
clear-target.
    if target-set = 1
        perform varying i from 1 by 1 until i > pw-set-n(1)
            move pw-cur-list(i) to state
            move 0 to pw-cur-bit(state)
        end-perform
        move 0 to pw-set-n(1)
    else
        perform varying i from 1 by 1 until i > pw-set-n(2)
            move pw-nxt-list(i) to state
            move 0 to pw-nxt-bit(state)
        end-perform
        move 0 to pw-set-n(2)
    end-if.
check-accept.
    move 0 to matched
    if cur-set = 1
        if pw-cur-bit(pw-nfa-accept) = 1 move 1 to matched end-if
    else
        if pw-nxt-bit(pw-nfa-accept) = 1 move 1 to matched end-if
    end-if.
run-closure.
    perform until qhead > qtail or pw-status not = 0
        move pw-queue(qhead) to state
        add 1 to qhead
        move pw-nfa-kind(state) to kind
        evaluate true
            when kind = 6
                move pw-nfa-o1(state) to add-id
                perform add-state
                move pw-nfa-o2(state) to add-id
                perform add-state
            when kind = 7
                move pw-nfa-o1(state) to add-id
                perform add-state
            when kind = 2
                if cl-pos = 0
                    move pw-nfa-o1(state) to add-id
                    perform add-state
                end-if
            when kind = 3
                if cl-pos = n
                    move pw-nfa-o1(state) to add-id
                    perform add-state
                end-if
            when kind = 4
                perform compute-boundary
                if boundary = 1
                    move pw-nfa-o1(state) to add-id
                    perform add-state
                end-if
            when kind = 5
                perform compute-boundary
                if boundary = 0
                    move pw-nfa-o1(state) to add-id
                    perform add-state
                end-if
            when other
                continue
        end-evaluate
    end-perform.
compute-boundary.
    move 0 to left-word right-word
    if cl-pos > 0
        move pw-txt-cp(cl-pos) to word-cp
        perform check-word
        move word-flag to left-word
    end-if
    if cl-pos < n
        move pw-txt-cp(cl-pos + 1) to word-cp
        perform check-word
        move word-flag to right-word
    end-if
    if left-word not = right-word
        move 1 to boundary
    else
        move 0 to boundary
    end-if.
check-word.
    move 0 to word-flag
    if (word-cp >= 48 and word-cp <= 57)
        or (word-cp >= 65 and word-cp <= 90)
        or (word-cp >= 97 and word-cp <= 122)
        or word-cp = 95
        move 1 to word-flag
    end-if.
char-matches.
    move 0 to hit
    compute int-neg = function mod(pw-nfa-ex(state), 2)
    compute int-count = (pw-nfa-ex(state) - int-neg) / 2
    move pw-nfa-o2(state) to int-start
    perform varying int-idx from int-start by 1
        until int-idx >= int-start + int-count
        if cp >= pw-pool-low(int-idx)
            and cp <= pw-pool-high(int-idx)
            move 1 to hit
            exit perform
        end-if
    end-perform
    if int-neg = 1
        if hit = 1 move 0 to hit else move 1 to hit end-if
    end-if.
end program praxo-pattern-match.
