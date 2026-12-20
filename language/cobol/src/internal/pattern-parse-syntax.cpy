simple-quantifier.
    if pw-status not = 0 exit paragraph end-if
    if pw-la-node = 0
        move 1 to pw-status
        exit paragraph
    end-if
    move pw-la-node to q-child
    if cur-cp = 42
        move 0 to q-min
        move -1 to q-max
    else
        if cur-cp = 43
            move 1 to q-min
            move -1 to q-max
        else
            move 0 to q-min
            move 1 to q-max
        end-if
    end-if
    add 1 to idx
    perform lazy-possessive
    if pw-status not = 0 exit paragraph end-if
    if cur-cp = 63
        move 1 to pw-la-null
        perform add-unquant
    else
        perform add-variable
    end-if
    if pw-status = 0 perform wrap-append-quant end-if.
brace-quantifier.
    if pw-status not = 0 exit paragraph end-if
    if pw-la-node = 0
        move 1 to pw-status
        exit paragraph
    end-if
    move pw-la-node to q-child
    perform parse-quantifier
    if pw-status = 0 perform lazy-possessive end-if
    if pw-status = 0
        if q-max not = -1 and q-max <= 1
            if q-min = 0 move 1 to pw-la-null end-if
            perform add-unquant
        else
            perform add-variable
        end-if
    end-if
    if pw-status = 0 perform wrap-append-quant end-if.
parse-quantifier.
    move 0 to q-min q-max tmp
    add 1 to idx
    perform until idx > pat-n
        or pw-pat-cp(idx) < 48 or pw-pat-cp(idx) > 57
        compute q-min = q-min * 10 + pw-pat-cp(idx) - 48
        if q-min > 1000
            move 1 to pw-status
            exit paragraph
        end-if
        add 1 to idx
        add 1 to tmp
    end-perform
    if tmp = 0
        move 1 to pw-status
        exit paragraph
    end-if
    move q-min to q-max
    if idx <= pat-n and pw-pat-cp(idx) = 44
        add 1 to idx
        move 0 to q-max tmp
        perform until idx > pat-n
            or pw-pat-cp(idx) < 48 or pw-pat-cp(idx) > 57
            compute q-max = q-max * 10 + pw-pat-cp(idx) - 48
            if q-max > 1000
                move 1 to pw-status
                exit paragraph
            end-if
            add 1 to idx
            add 1 to tmp
        end-perform
        if tmp = 0 move -1 to q-max end-if
    end-if
    if pw-status not = 0 exit paragraph end-if
    if idx > pat-n or pw-pat-cp(idx) not = 125
        move 1 to pw-status
        exit paragraph
    end-if
    if q-max not = -1 and q-max < q-min
        move 1 to pw-status
        exit paragraph
    end-if
    add 1 to idx.
lazy-possessive.
    if idx <= pat-n
        if pw-pat-cp(idx) = 63
            add 1 to idx
        else
            if pw-pat-cp(idx) = 43
                move 1 to pw-status
            end-if
        end-if
    end-if.
wrap-append-quant.
    perform alloc-node
    if pw-status not = 0 exit paragraph end-if
    move 8 to pw-node-kind(cur-node)
    move q-child to pw-node-a(cur-node)
    move q-min to pw-node-min(cur-node)
    move q-max to pw-node-max(cur-node)
    move cur-node to app-node
    perform append-node
    move 0 to pw-la-node.
parse-escape.
    if pw-status not = 0 exit paragraph end-if
    if idx + 1 > pat-n
        move 1 to pw-status
        exit paragraph
    end-if
    move 0 to esc-type esc-single esc-cp esc-na esc-neg
        esc-start esc-count
    perform varying j from 1 by 1 until j > 256
        move 0 to esc-bit(j)
    end-perform
    move pw-pat-cp(idx + 1) to cur-cp
    evaluate true
        when cur-cp = 100 or cur-cp = 68
            if esc-in = 1 and cur-cp = 68
                move 1 to pw-status
                exit paragraph
            end-if
            move 1 to esc-type
            compute esc-start = pw-pool-used + 1
            move 48 to pa-low
            move 57 to pa-high
            perform pool-add
            if cur-cp = 100
                perform varying j from 49 by 1 until j > 58
                    move 1 to esc-bit(j)
                end-perform
            else
                perform varying j from 1 by 1 until j > 256
                    move 1 to esc-bit(j)
                end-perform
                perform varying j from 49 by 1 until j > 58
                    move 0 to esc-bit(j)
                end-perform
                move 1 to esc-na
                move 1 to esc-neg
            end-if
            compute esc-count = pw-pool-used - esc-start + 1
            add 2 to idx
        when cur-cp = 119 or cur-cp = 87
            if esc-in = 1 and cur-cp = 87
                move 1 to pw-status
                exit paragraph
            end-if
            move 1 to esc-type
            compute esc-start = pw-pool-used + 1
            move 48 to pa-low move 57 to pa-high perform pool-add
            move 65 to pa-low move 90 to pa-high perform pool-add
            move 95 to pa-low move 95 to pa-high perform pool-add
            move 97 to pa-low move 122 to pa-high perform pool-add
            if pw-status not = 0 exit paragraph end-if
            if cur-cp = 119
                perform varying j from 49 by 1 until j > 58
                    move 1 to esc-bit(j)
                end-perform
                perform varying j from 66 by 1 until j > 91
                    move 1 to esc-bit(j)
                end-perform
                move 1 to esc-bit(96)
                perform varying j from 98 by 1 until j > 123
                    move 1 to esc-bit(j)
                end-perform
            else
                perform varying j from 1 by 1 until j > 256
                    move 1 to esc-bit(j)
                end-perform
                perform varying j from 49 by 1 until j > 58
                    move 0 to esc-bit(j)
                end-perform
                perform varying j from 66 by 1 until j > 91
                    move 0 to esc-bit(j)
                end-perform
                move 0 to esc-bit(96)
                perform varying j from 98 by 1 until j > 123
                    move 0 to esc-bit(j)
                end-perform
                move 1 to esc-na
                move 1 to esc-neg
            end-if
            compute esc-count = pw-pool-used - esc-start + 1
            add 2 to idx
        when cur-cp = 115 or cur-cp = 83
            if esc-in = 1 and cur-cp = 83
                move 1 to pw-status
                exit paragraph
            end-if
            move 1 to esc-type
            compute esc-start = pw-pool-used + 1
            move 9 to pa-low move 10 to pa-high perform pool-add
            move 12 to pa-low move 13 to pa-high perform pool-add
            move 32 to pa-low move 32 to pa-high perform pool-add
            if pw-status not = 0 exit paragraph end-if
            if cur-cp = 115
                move 1 to esc-bit(10) esc-bit(11) esc-bit(13)
                    esc-bit(14) esc-bit(33)
            else
                perform varying j from 1 by 1 until j > 256
                    move 1 to esc-bit(j)
                end-perform
                move 0 to esc-bit(10) esc-bit(11) esc-bit(13)
                    esc-bit(14) esc-bit(33)
                move 1 to esc-na
                move 1 to esc-neg
            end-if
            compute esc-count = pw-pool-used - esc-start + 1
            add 2 to idx
        when cur-cp = 98 or cur-cp = 66
            if esc-in = 1
                move 1 to pw-status
                exit paragraph
            end-if
            if cur-cp = 98 move 3 to esc-type else move 4 to esc-type end-if
            add 2 to idx
        when cur-cp = 110 or cur-cp = 114 or cur-cp = 116 or cur-cp = 102
            evaluate cur-cp
                when 110 move 10 to esc-cp
                when 114 move 13 to esc-cp
                when 116 move 9 to esc-cp
                when other move 12 to esc-cp
            end-evaluate
            add 2 to idx
            perform esc-single-finish
        when cur-cp = 120
            if idx + 3 > pat-n
                move 1 to pw-status
            else
                move pw-pat-cp(idx + 2) to hex-char
                perform hex-convert
                move hex-val to k
                move pw-pat-cp(idx + 3) to hex-char
                perform hex-convert
                move hex-val to tmp
                if k < 0 or tmp < 0
                    move 1 to pw-status
                else
                    compute esc-cp = k * 16 + tmp
                    add 4 to idx
                    perform esc-single-finish
                end-if
            end-if
        when other
            if pw-status not = 0 exit paragraph end-if
            if (cur-cp >= 48 and cur-cp <= 57)
                or (cur-cp >= 65 and cur-cp <= 90)
                or (cur-cp >= 97 and cur-cp <= 122)
                or cur-cp = 95 or cur-cp >= 128
                move 1 to pw-status
                exit paragraph
            end-if
            move cur-cp to esc-cp
            add 2 to idx
            perform esc-single-finish
    end-evaluate.
hex-convert.
    if hex-char >= 48 and hex-char <= 57
        compute hex-val = hex-char - 48
    else
        if hex-char >= 65 and hex-char <= 70
            compute hex-val = hex-char - 55
        else
            if hex-char >= 97 and hex-char <= 102
                compute hex-val = hex-char - 87
            else
                move -1 to hex-val
            end-if
        end-if
    end-if.
esc-single-finish.
    if pw-status not = 0 exit paragraph end-if
    perform varying j from 1 by 1 until j > 256
        move 0 to esc-bit(j)
    end-perform
    move 0 to esc-na esc-neg
    if esc-cp <= 255
        compute j = esc-cp + 1
        move 1 to esc-bit(j)
    else
        move 1 to esc-na
    end-if
    compute esc-start = pw-pool-used + 1
    move esc-cp to pa-low
    move esc-cp to pa-high
    perform pool-add
    move 1 to esc-count
    move 1 to esc-type
    move 1 to esc-single.
parse-class.
    move 0 to cls-closed cls-content cls-neg prev-single
        cls-na cls-start cls-count prev-cp
    perform varying j from 1 by 1 until j > 256
        move 0 to cls-bit(j)
    end-perform
    add 1 to idx
    if idx <= pat-n and pw-pat-cp(idx) = 94
        move 1 to cls-neg
        add 1 to idx
    end-if
    perform until idx > pat-n or pw-status not = 0 or cls-closed = 1
        move pw-pat-cp(idx) to cur-cp
        if cur-cp = 93
            if cls-content = 0
                move 1 to pw-status
            else
                add 1 to idx
                move 1 to cls-closed
                if cls-neg = 1
                    move 1 to cls-na
                    perform varying j from 1 by 1 until j > 256
                        if cls-bit(j) = 1
                            move 0 to cls-bit(j)
                        else
                            move 1 to cls-bit(j)
                        end-if
                    end-perform
                end-if
                compute cls-count = pw-pool-used - cls-start + 1
            end-if
        else
            if cur-cp = 45 and prev-single = 1
                and idx < pat-n and pw-pat-cp(idx + 1) not = 93
                add 1 to idx
                if pw-pat-cp(idx) = 92
                    move 1 to esc-in
                    perform parse-escape
                    if pw-status = 0
                        if esc-single not = 1
                            move 1 to pw-status
                        else
                            move esc-cp to high-cp
                        end-if
                    end-if
                else
                    move pw-pat-cp(idx) to high-cp
                    add 1 to idx
                end-if
                if pw-status = 0
                    move prev-cp to low-cp
                    if high-cp < low-cp
                        move 1 to pw-status
                    else
                        if cls-start = 0
                            compute cls-start = pw-pool-used + 1
                        end-if
                        move low-cp to pa-low
                        move high-cp to pa-high
                        perform pool-add
                        if high-cp >= 256 move 1 to cls-na end-if
                        if low-cp < 0
                            move 0 to bit-low
                        else
                            move low-cp to bit-low
                        end-if
                        if high-cp > 255
                            move 255 to bit-high
                        else
                            move high-cp to bit-high
                        end-if
                        if bit-low <= bit-high
                            perform varying k from bit-low by 1
                                until k > bit-high
                                compute j = k + 1
                                move 1 to cls-bit(j)
                            end-perform
                        end-if
                        move 1 to cls-content
                        move 0 to prev-single
                    end-if
                end-if
            else
                if cur-cp = 92
                    move pw-pool-used to tmp
                    move 1 to esc-in
                    perform parse-escape
                    if pw-status = 0
                        if pw-pool-used > tmp and cls-start = 0
                            compute cls-start = tmp + 1
                        end-if
                        if esc-na = 1 move 1 to cls-na end-if
                        perform varying j from 1 by 1 until j > 256
                            if esc-bit(j) = 1
                                move 1 to cls-bit(j)
                            end-if
                        end-perform
                        move esc-single to prev-single
                        if esc-single = 1
                            move esc-cp to prev-cp
                        else
                            move 0 to prev-cp
                        end-if
                        move 1 to cls-content
                    end-if
                else
                    if cls-start = 0
                        compute cls-start = pw-pool-used + 1
                    end-if
                    move cur-cp to pa-low pa-high
                    perform pool-add
                    if pw-status = 0
                        if cur-cp <= 255
                            compute j = cur-cp + 1
                            move 1 to cls-bit(j)
                        else
                            move 1 to cls-na
                        end-if
                        move 1 to prev-single
                        move cur-cp to prev-cp
                        move 1 to cls-content
                        add 1 to idx
                    end-if
                end-if
            end-if
        end-if
    end-perform
    if pw-status = 0 and cls-closed = 0
        move 1 to pw-status
    end-if.
