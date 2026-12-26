       >>source format free
identification division.
program-id. spec04-json-merge recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "spec04-json.cpy".
copy "spec04-json-out.cpy".
01 ws-base-root binary-long.
01 ws-patch-root binary-long.
linkage section.
copy "spec04-json-merge.cpy".
procedure division using s04m-request s04m-result.
    initialize s04m-result
    move s04m-base to s04j-src
    move s04m-base-len to s04j-src-len
    move "PARSE" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    if s04j-status not = "OK"
        goback
    end-if
    move s04j-root to ws-base-root
    move spaces to s04j-src
    move s04m-patch to s04j-src
    move s04m-patch-len to s04j-src-len
    move "APPEND" to s04j-op
    call "spec04-json" using s04j-context s04j-opts end-call
    if s04j-status not = "OK"
        goback
    end-if
    move s04j-out-node to ws-patch-root
    move 0 to s04jo-length
    move "MERGE" to s04jo-op
    move ws-base-root to s04jo-node-a
    move ws-patch-root to s04jo-node-b
    call "spec04-json-out" using s04j-context s04jo-opts end-call
    if s04jo-length < 1 or s04jo-length > 8192
        goback
    end-if
    move s04jo-text to s04m-out
    move s04jo-length to s04m-out-len
    move 1 to s04m-ok
    goback.
end program spec04-json-merge.
