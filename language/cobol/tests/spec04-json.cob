       >>source format free
identification division.
program-id. spec04-json recursive.
environment division.
configuration section.
repository. function all intrinsic.
input-output section.
file-control.
    select s04-in assign to in-file-filename
        organization is line sequential
        file status is in-file-stat.
data division.
file section.
fd s04-in.
01 s04-in-rec pic x(4096).
working-storage section.
01 in-file-filename pic x(1024).
01 in-file-stat pic xx.
01 ws-k binary-long.
01 ws-pos binary-long.
01 ws-depth binary-long.
01 ws-root-done pic 9.
01 ws-root-node binary-long.
01 ws-last-node binary-long.
01 ws-closed-node binary-long.
01 ws-type occurs 256 times pic x.
01 ws-cnode occurs 256 times binary-long.
01 ws-cstate occurs 256 times pic 9.
01 ws-parent-tmp binary-long.
01 ws-key-off binary-long.
01 ws-key-len binary-long.
01 ws-tmp-off binary-long.
01 ws-str-len binary-long.
01 ws-uval binary-long.
01 ws-u2 binary-long.
01 ws-byte binary-long.
01 ws-h binary-long.
01 ws-bad pic 9.
01 ws-skip-cont binary-long.
01 ws-eof pic 9.
01 ws-line-len binary-long.
01 ws-new-len binary-long.
01 ws-start binary-long.
01 ws-tok-len binary-long.
01 ws-seen binary-long.
01 ws-target binary-long.
01 ws-match binary-long.
01 ws-append-mode pic 9.
01 ws-default-int binary-long.
01 ws-default-b pic 9.
01 ws-ch pic x.
linkage section.
copy "spec04-json.cpy".
procedure division using s04j-context s04j-opts.
    move spaces to s04j-status
    evaluate s04j-op
        when "READ" perform load-file
        when "LOAD" perform load-file
            if s04j-status = "OK"
                perform parse-text
            end-if
        when "PARSE" perform parse-text
        when "APPEND" perform parse-append
        when "GTEXT" perform op-gtext
        when "GINT" perform op-gint
        when "GBOOL" perform op-gbool
        when "GET" perform op-get
        when "CHILD" perform op-child
        when "COUNT" perform op-count
        when "TEXT" perform op-text
        when "RAW" perform op-raw
        when "HASSTR" perform op-hasstr
        when other move "BAD_OP" to s04j-status
    end-evaluate
    goback.

load-file.
    move spaces to s04j-src in-file-filename
    move 0 to s04j-src-len
    compute ws-line-len = function length(function trim(s04j-path))
    if ws-line-len < 1 or ws-line-len > 1000
        move "BAD_PATH" to s04j-status
        goback
    end-if
    move s04j-path(1:ws-line-len) to in-file-filename(1:ws-line-len)
    open input s04-in
    if in-file-stat not = "00"
        move "FILE_MISSING" to s04j-status
        goback
    end-if
    move 0 to ws-eof
    perform until ws-eof = 1 or s04j-status not = spaces
        read s04-in next record
            at end move 1 to ws-eof
            not at end
                move 4096 to ws-line-len
                perform until ws-line-len < 1
                    or (s04-in-rec(ws-line-len:1) not = space
                        and s04-in-rec(ws-line-len:1) not = x"00")
                    subtract 1 from ws-line-len
                end-perform
                if ws-line-len > 0
                    compute ws-new-len = s04j-src-len + ws-line-len
                    if s04j-src-len > 0
                        add 1 to ws-new-len
                    end-if
                    if ws-new-len > 65536
                        move "JSON_TOO_LARGE" to s04j-status
                    else
                        if s04j-src-len > 0
                            add 1 to s04j-src-len
                            move x"0a" to s04j-src(s04j-src-len:1)
                        end-if
                        move s04-in-rec(1:ws-line-len)
                            to s04j-src(s04j-src-len + 1:ws-line-len)
                        add ws-line-len to s04j-src-len
                    end-if
                end-if
        end-read
    end-perform
    close s04-in
    if s04j-status = spaces
        move "OK" to s04j-status
    end-if.

skip-space.
    move 1 to ws-skip-cont
    perform until ws-skip-cont = 0 or ws-pos > s04j-src-len
        move s04j-src(ws-pos:1) to ws-ch
        if ws-ch = " " or ws-ch = x"09" or ws-ch = x"0a" or ws-ch = x"0d"
            add 1 to ws-pos
        else
            move 0 to ws-skip-cont
        end-if
    end-perform.

append-byte.
    if s04j-pool-len >= 131000
        move "JSON_CAPACITY" to s04j-status
    else
        add 1 to s04j-pool-len
        move function char(ws-byte + 1)
            to s04j-pool(s04j-pool-len:1)
    end-if.

parse-hex4.
    move 0 to ws-uval ws-bad
    perform varying ws-k from 0 by 1 until ws-k > 3 or ws-bad = 1
        if ws-pos + ws-k > s04j-src-len
            move 1 to ws-bad
        else
            move s04j-src(ws-pos + ws-k:1) to ws-ch
            compute ws-h = function ord(ws-ch) - 1
            if ws-h >= 48 and ws-h <= 57
                compute ws-h = ws-h - 48
            else
                if ws-h >= 97 and ws-h <= 102
                    compute ws-h = ws-h - 87
                else
                    if ws-h >= 65 and ws-h <= 70
                        compute ws-h = ws-h - 55
                    else
                        move 1 to ws-bad
                        move 0 to ws-h
                    end-if
                end-if
            end-if
            compute ws-uval = ws-uval * 16 + ws-h
        end-if
    end-perform
    if ws-bad = 1
        move "JSON_INVALID" to s04j-status
    end-if.

emit-utf8.
    if ws-uval < 128
        move ws-uval to ws-byte
        perform append-byte
    else
        if ws-uval < 2048
            compute ws-byte = 192 + function integer(ws-uval / 64)
            perform append-byte
            compute ws-byte = 128 + mod(ws-uval, 64)
            perform append-byte
        else
            if ws-uval < 65536
                compute ws-byte = 224 + function integer(ws-uval / 4096)
                perform append-byte
                compute ws-byte = 128 + mod(function integer(ws-uval / 64), 64)
                perform append-byte
                compute ws-byte = 128 + mod(ws-uval, 64)
                perform append-byte
            else
                compute ws-byte = 240 + function integer(ws-uval / 262144)
                perform append-byte
                compute ws-byte = 128 + mod(function integer(ws-uval / 4096), 64)
                perform append-byte
                compute ws-byte = 128 + mod(function integer(ws-uval / 64), 64)
                perform append-byte
                compute ws-byte = 128 + mod(ws-uval, 64)
                perform append-byte
            end-if
        end-if
    end-if.

parse-string.
    move s04j-pool-len to ws-tmp-off
    add 1 to ws-tmp-off
    add 1 to ws-pos
    move 0 to ws-bad
    perform until ws-bad = 1 or s04j-status not = spaces
        if ws-pos > s04j-src-len
            move "JSON_INVALID" to s04j-status
            exit perform
        end-if
        move s04j-src(ws-pos:1) to ws-ch
        if ws-ch = '"'
            add 1 to ws-pos
            move 1 to ws-bad
        else
            compute ws-uval = function ord(ws-ch) - 1
            if ws-uval < 32
                move "JSON_INVALID" to s04j-status
                exit perform
            end-if
            if ws-uval = 92
                add 1 to ws-pos
                if ws-pos > s04j-src-len
                    move "JSON_INVALID" to s04j-status
                    exit perform
                end-if
                move s04j-src(ws-pos:1) to ws-ch
                evaluate ws-ch
                    when '"'
                        move 34 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when '\'
                        move 92 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when "/"
                        move 47 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when "b"
                        move 8 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when "f"
                        move 12 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when "n"
                        move 10 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when "r"
                        move 13 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when "t"
                        move 9 to ws-byte
                        perform append-byte
                        add 1 to ws-pos
                    when "u"
                        add 1 to ws-pos
                        perform parse-hex4
                        if s04j-status = spaces
                            move ws-uval to ws-u2
                            add 4 to ws-pos
                            if ws-u2 >= 55296 and ws-u2 <= 56319
                                if ws-pos + 5 > s04j-src-len
                                    move "JSON_INVALID" to s04j-status
                                else
                                    if s04j-src(ws-pos:2) not = '\u'
                                        move "JSON_INVALID" to s04j-status
                                    else
                                        add 2 to ws-pos
                                        perform parse-hex4
                                        if s04j-status = spaces
                                            if ws-uval >= 56320 and ws-uval <= 57343
                                                compute ws-uval = 65536
                                                    + (ws-u2 - 55296) * 1024
                                                    + (ws-uval - 56320)
                                                add 4 to ws-pos
                                            else
                                                move "JSON_INVALID" to s04j-status
                                            end-if
                                        end-if
                                    end-if
                                end-if
                            else
                                if ws-u2 >= 56320 and ws-u2 <= 57343
                                    move "JSON_INVALID" to s04j-status
                                end-if
                            end-if
                        end-if
                        if s04j-status = spaces
                            perform emit-utf8
                        end-if
                    when other
                        move "JSON_INVALID" to s04j-status
                end-evaluate
            else
                compute ws-byte = function ord(ws-ch) - 1
                perform append-byte
                add 1 to ws-pos
            end-if
        end-if
    end-perform
    compute ws-str-len = s04j-pool-len - ws-tmp-off + 1.

parse-number-token.
    move ws-pos to ws-start
    if s04j-src(ws-pos:1) = "-"
        add 1 to ws-pos
    end-if
    if ws-pos > s04j-src-len
        move "JSON_INVALID" to s04j-status
        exit paragraph
    end-if
    move s04j-src(ws-pos:1) to ws-ch
    if ws-ch = "0"
        add 1 to ws-pos
        if ws-pos <= s04j-src-len
            move s04j-src(ws-pos:1) to ws-ch
            if ws-ch >= "0" and ws-ch <= "9"
                move "JSON_INVALID" to s04j-status
                exit paragraph
            end-if
        end-if
    else
        if ws-ch >= "1" and ws-ch <= "9"
            add 1 to ws-pos
            perform until ws-pos > s04j-src-len
                move s04j-src(ws-pos:1) to ws-ch
                if ws-ch >= "0" and ws-ch <= "9"
                    add 1 to ws-pos
                else
                    exit perform
                end-if
            end-perform
        else
            move "JSON_INVALID" to s04j-status
            exit paragraph
        end-if
    end-if
    if ws-pos <= s04j-src-len and s04j-src(ws-pos:1) = "."
        add 1 to ws-pos
        if ws-pos > s04j-src-len
            move "JSON_INVALID" to s04j-status
            exit paragraph
        end-if
        move s04j-src(ws-pos:1) to ws-ch
        if ws-ch < "0" or ws-ch > "9"
            move "JSON_INVALID" to s04j-status
            exit paragraph
        end-if
        perform until ws-pos > s04j-src-len
            move s04j-src(ws-pos:1) to ws-ch
            if ws-ch >= "0" and ws-ch <= "9"
                add 1 to ws-pos
            else
                exit perform
            end-if
        end-perform
    end-if
    if ws-pos <= s04j-src-len
        and (s04j-src(ws-pos:1) = "e" or s04j-src(ws-pos:1) = "E")
        add 1 to ws-pos
        if ws-pos <= s04j-src-len
            and (s04j-src(ws-pos:1) = "+" or s04j-src(ws-pos:1) = "-")
            add 1 to ws-pos
        end-if
        if ws-pos > s04j-src-len
            move "JSON_INVALID" to s04j-status
            exit paragraph
        end-if
        move s04j-src(ws-pos:1) to ws-ch
        if ws-ch < "0" or ws-ch > "9"
            move "JSON_INVALID" to s04j-status
            exit paragraph
        end-if
        perform until ws-pos > s04j-src-len
            move s04j-src(ws-pos:1) to ws-ch
            if ws-ch >= "0" and ws-ch <= "9"
                add 1 to ws-pos
            else
                exit perform
            end-if
        end-perform
    end-if
    compute ws-tok-len = ws-pos - ws-start
    if ws-tok-len < 1 or s04j-pool-len + ws-tok-len > 131000
        move "JSON_INVALID" to s04j-status
        exit paragraph
    end-if
    move s04j-pool-len to ws-tmp-off
    add 1 to ws-tmp-off
    move s04j-src(ws-start:ws-tok-len) to s04j-pool(ws-tmp-off:ws-tok-len)
    add ws-tok-len to s04j-pool-len
    move ws-tmp-off to s04j-val-off(ws-last-node)
    move ws-tok-len to s04j-val-len(ws-last-node)
    move "N" to s04j-kind(ws-last-node).

pop-container.
    move ws-cnode(ws-depth) to ws-closed-node
    compute s04j-size(ws-closed-node) = ws-pos - s04j-start(ws-closed-node)
    subtract 1 from ws-depth.

push-container.
    if ws-depth >= 256
        move "JSON_CAPACITY" to s04j-status
    else
        add 1 to ws-depth
        move s04j-kind(ws-last-node) to ws-type(ws-depth)
        move ws-last-node to ws-cnode(ws-depth)
        move 1 to ws-cstate(ws-depth)
    end-if.

parse-child-value.
    perform skip-space
    if ws-pos > s04j-src-len
        move "JSON_INVALID" to s04j-status
        exit paragraph
    end-if
    if s04j-count >= 8192
        move "JSON_CAPACITY" to s04j-status
        exit paragraph
    end-if
    add 1 to s04j-count
    move s04j-count to ws-last-node
    initialize s04j-nodes(ws-last-node)
    move ws-parent-tmp to s04j-parent(ws-last-node)
    move ws-key-off to s04j-key-off(ws-last-node)
    move ws-key-len to s04j-key-len(ws-last-node)
    move ws-pos to s04j-start(ws-last-node)
    if ws-parent-tmp = 0
        move ws-last-node to ws-root-node
        move 1 to ws-root-done
    else
        move 2 to ws-cstate(ws-depth)
    end-if
    move s04j-src(ws-pos:1) to ws-ch
    evaluate ws-ch
        when "{"
            move "O" to s04j-kind(ws-last-node)
            add 1 to ws-pos
            perform push-container
        when "["
            move "A" to s04j-kind(ws-last-node)
            add 1 to ws-pos
            perform push-container
        when '"'
            move "S" to s04j-kind(ws-last-node)
            perform parse-string
            if s04j-status = spaces
                move ws-tmp-off to s04j-val-off(ws-last-node)
                move ws-str-len to s04j-val-len(ws-last-node)
                compute s04j-size(ws-last-node) = ws-pos - s04j-start(ws-last-node)
            end-if
        when "t"
            if ws-pos + 3 <= s04j-src-len
                and s04j-src(ws-pos:4) = "true"
                move "T" to s04j-kind(ws-last-node)
                move s04j-pool-len to ws-tmp-off
                add 1 to ws-tmp-off
                move "true" to s04j-pool(ws-tmp-off:4)
                add 4 to s04j-pool-len ws-pos
                move ws-tmp-off to s04j-val-off(ws-last-node)
                move 4 to s04j-val-len(ws-last-node)
                compute s04j-size(ws-last-node) = ws-pos - s04j-start(ws-last-node)
            else
                move "JSON_INVALID" to s04j-status
            end-if
        when "f"
            if ws-pos + 4 <= s04j-src-len
                and s04j-src(ws-pos:5) = "false"
                move "F" to s04j-kind(ws-last-node)
                move s04j-pool-len to ws-tmp-off
                add 1 to ws-tmp-off
                move "false" to s04j-pool(ws-tmp-off:5)
                add 5 to s04j-pool-len ws-pos
                move ws-tmp-off to s04j-val-off(ws-last-node)
                move 5 to s04j-val-len(ws-last-node)
                compute s04j-size(ws-last-node) = ws-pos - s04j-start(ws-last-node)
            else
                move "JSON_INVALID" to s04j-status
            end-if
        when "n"
            if ws-pos + 3 <= s04j-src-len
                and s04j-src(ws-pos:4) = "null"
                move "Z" to s04j-kind(ws-last-node)
                move s04j-pool-len to ws-tmp-off
                add 1 to ws-tmp-off
                move "null" to s04j-pool(ws-tmp-off:4)
                add 4 to s04j-pool-len ws-pos
                move ws-tmp-off to s04j-val-off(ws-last-node)
                move 4 to s04j-val-len(ws-last-node)
                compute s04j-size(ws-last-node) = ws-pos - s04j-start(ws-last-node)
            else
                move "JSON_INVALID" to s04j-status
            end-if
        when other
            perform parse-number-token
            if s04j-status = spaces
                compute s04j-size(ws-last-node) = ws-pos - s04j-start(ws-last-node)
            end-if
    end-evaluate.

parse-text.
    move 0 to ws-append-mode
    perform parse-core.

parse-append.
    move 1 to ws-append-mode
    perform parse-core
    if s04j-status = "OK"
        move ws-root-node to s04j-out-node
    end-if.

parse-core.
    move spaces to s04j-status
    if ws-append-mode = 0
        move spaces to s04j-pool
        move 0 to s04j-pool-len s04j-count ws-root-node
    end-if
    move 0 to ws-depth ws-root-done
    move 1 to ws-pos
    perform until s04j-status not = spaces
        perform skip-space
        if ws-depth = 0
            if ws-root-done = 1
                if ws-pos > s04j-src-len
                    move ws-root-node to s04j-root
                    move "OK" to s04j-status
                else
                    move "CONFIG_JSON_TRAILING" to s04j-status
                end-if
                exit perform
            end-if
            move 0 to ws-parent-tmp ws-key-off ws-key-len
            perform parse-child-value
        else
            if s04j-src-len < ws-pos
                move "JSON_INVALID" to s04j-status
                exit perform
            end-if
            if ws-type(ws-depth) = "O"
                if ws-cstate(ws-depth) = 1 or ws-cstate(ws-depth) = 3
                    if s04j-src(ws-pos:1) = "}" and ws-cstate(ws-depth) = 1
                        add 1 to ws-pos
                        perform pop-container
                    else
                        if s04j-src(ws-pos:1) not = '"'
                            move "JSON_INVALID" to s04j-status
                            exit perform
                        end-if
                        perform parse-string
                        if s04j-status = spaces
                            move ws-tmp-off to ws-key-off
                            move ws-str-len to ws-key-len
                            perform skip-space
                            if ws-pos > s04j-src-len
                                or s04j-src(ws-pos:1) not = ":"
                                move "JSON_INVALID" to s04j-status
                                exit perform
                            end-if
                            add 1 to ws-pos
                            move ws-cnode(ws-depth) to ws-parent-tmp
                            perform parse-child-value
                        end-if
                    end-if
                else
                    if s04j-src(ws-pos:1) = "}"
                        add 1 to ws-pos
                        perform pop-container
                    else
                        if s04j-src(ws-pos:1) = ","
                            add 1 to ws-pos
                            move 3 to ws-cstate(ws-depth)
                        else
                            move "JSON_INVALID" to s04j-status
                            exit perform
                        end-if
                    end-if
                end-if
            else
                if ws-cstate(ws-depth) = 1 or ws-cstate(ws-depth) = 3
                    if s04j-src(ws-pos:1) = "]" and ws-cstate(ws-depth) = 1
                        add 1 to ws-pos
                        perform pop-container
                    else
                        move 0 to ws-key-off ws-key-len
                        move ws-cnode(ws-depth) to ws-parent-tmp
                        perform parse-child-value
                    end-if
                else
                    if s04j-src(ws-pos:1) = "]"
                        add 1 to ws-pos
                        perform pop-container
                    else
                        if s04j-src(ws-pos:1) = ","
                            add 1 to ws-pos
                            move 3 to ws-cstate(ws-depth)
                        else
                            move "JSON_INVALID" to s04j-status
                            exit perform
                        end-if
                    end-if
                end-if
            end-if
        end-if
    end-perform.

key-equals.
    move 0 to ws-match
    compute ws-tok-len = function length(function trim(s04j-key))
    if s04j-key-len(ws-target) = ws-tok-len and ws-tok-len > 0
        if s04j-pool(s04j-key-off(ws-target):ws-tok-len)
            = s04j-key(1:ws-tok-len)
            move 1 to ws-match
        end-if
    end-if.

op-get.
    move 0 to s04j-found s04j-out-node ws-match
    if s04j-node < 1 or s04j-node > s04j-count
        exit paragraph
    end-if
    perform varying ws-target from 1 by 1 until ws-target > s04j-count
        if s04j-parent(ws-target) = s04j-node
            perform key-equals
            if ws-match = 1
                move 1 to s04j-found
                move ws-target to s04j-out-node
                exit perform
            end-if
        end-if
    end-perform.

op-child.
    move 0 to s04j-found s04j-out-node ws-seen
    if s04j-index < 1
        exit paragraph
    end-if
    perform varying ws-target from 1 by 1 until ws-target > s04j-count
        if s04j-parent(ws-target) = s04j-node
            add 1 to ws-seen
            if ws-seen = s04j-index
                move 1 to s04j-found
                move ws-target to s04j-out-node
                exit perform
            end-if
        end-if
    end-perform.

op-count.
    move 0 to s04j-out-count
    if s04j-node < 1 or s04j-node > s04j-count
        exit paragraph
    end-if
    perform varying ws-target from 1 by 1 until ws-target > s04j-count
        if s04j-parent(ws-target) = s04j-node
            add 1 to s04j-out-count
        end-if
    end-perform.

op-text.
    move spaces to s04j-out-text
    move 0 to s04j-out-len
    if s04j-node < 1 or s04j-node > s04j-count
        exit paragraph
    end-if
    if s04j-kind(s04j-node) = "S" or s04j-kind(s04j-node) = "N"
        move s04j-val-len(s04j-node) to s04j-out-len
        if s04j-out-len > 0 and s04j-out-len <= 8192
            move s04j-pool(s04j-val-off(s04j-node):s04j-out-len)
                to s04j-out-text(1:s04j-out-len)
        end-if
    else
        if s04j-kind(s04j-node) = "T"
            move 4 to s04j-out-len
            move "true" to s04j-out-text(1:4)
        else
            if s04j-kind(s04j-node) = "F"
                move 5 to s04j-out-len
                move "false" to s04j-out-text(1:5)
            else
                if s04j-kind(s04j-node) = "Z"
                    move 4 to s04j-out-len
                    move "null" to s04j-out-text(1:4)
                end-if
            end-if
        end-if
    end-if.

op-raw.
    move spaces to s04j-out-text
    move 0 to s04j-out-len
    if s04j-node < 1 or s04j-node > s04j-count
        exit paragraph
    end-if
    move s04j-size(s04j-node) to s04j-out-len
    if s04j-out-len > 0 and s04j-out-len <= 8192
        move s04j-src(s04j-start(s04j-node):s04j-out-len)
            to s04j-out-text(1:s04j-out-len)
    end-if.

op-hasstr.
    move 0 to s04j-found
    compute ws-tok-len = function length(function trim(s04j-key))
    perform varying ws-target from 1 by 1 until ws-target > s04j-count
        if s04j-parent(ws-target) = s04j-node
            if s04j-kind(ws-target) = "S"
                if s04j-val-len(ws-target) = ws-tok-len and ws-tok-len > 0
                    if s04j-pool(s04j-val-off(ws-target):ws-tok-len)
                        = s04j-key(1:ws-tok-len)
                        move 1 to s04j-found
                        exit perform
                    end-if
                end-if
            end-if
        end-if
    end-perform.

op-gtext.
    move spaces to s04j-out-text
    move 0 to s04j-out-len
    perform op-get
    if s04j-found = 1
        move s04j-out-node to s04j-node
        perform op-text
    end-if.

op-gint.
    move s04j-index to ws-default-int
    perform op-get
    if s04j-found = 1 and s04j-kind(s04j-out-node) = "N"
        compute s04j-intval = function numval(
            s04j-pool(s04j-val-off(s04j-out-node):s04j-val-len(s04j-out-node)))
    else
        move ws-default-int to s04j-intval
    end-if.

op-gbool.
    move s04j-index to ws-default-b
    perform op-get
    if s04j-found = 1
        if s04j-kind(s04j-out-node) = "T"
            move 1 to s04j-bval
        else
            move 0 to s04j-bval
        end-if
    else
        move ws-default-b to s04j-bval
    end-if.

end program spec04-json.
