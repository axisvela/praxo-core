       >>source format free
identification division.
program-id. kelivela-tests recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "kelivela.cpy".
01 px-status pic x(64).
01 ws-expect-found binary-long.
01 ws-in-position binary-long.
procedure division.
    initialize px-kelivela-options px-kelivela-result
    move spaces to px-status
    move "https://kelivela.test" to px-kelivela-endpoint
    move "token" to px-kelivela-token
    move "reference" to px-kelivela-template-id
    move "1" to px-kelivela-template-version
    move 60 to px-kelivela-ttl-seconds
    move "destroy" to px-kelivela-cleanup
    move "fake-kelivela-transport" to px-kelivela-transport-program
    move "create-1" to px-kelivela-idempotency-key
    move spaces to px-kelivela-user-data
    move "OPEN" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "open failed: " function trim(px-status)
        stop run returning 1
    end-if
    if px-kelivela-id-out(1:px-kelivela-id-out-length) not = "sbx-1"
        display "unexpected id: "
            px-kelivela-id-out(1:px-kelivela-id-out-length)
        stop run returning 1
    end-if

    move "sbx-1" to px-kelivela-sandbox-id
    move "notes.txt" to px-kelivela-path
    move "hello" to px-kelivela-content
    move "WRITE" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "write failed: " function trim(px-status)
        stop run returning 1
    end-if

    move "READ" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "read failed: " function trim(px-status)
        stop run returning 1
    end-if
    if px-kelivela-content-out(1:px-kelivela-content-out-length) not =
        "hello"
        display "unexpected content: "
            px-kelivela-content-out(1:px-kelivela-content-out-length)
        stop run returning 1
    end-if

    move "LIST" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "list failed: " function trim(px-status)
        stop run returning 1
    end-if

    move '["echo","ok"]' to px-kelivela-command
    move 30000 to px-kelivela-timeout-ms
    move "EXECUTE" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "execute failed: " function trim(px-status)
        stop run returning 1
    end-if
    move 0 to ws-expect-found
    inspect px-kelivela-output(1:px-kelivela-output-length)
        tallying ws-expect-found for all '"stdout":"ok"'
    if ws-expect-found = 0
        display "unexpected operation: "
            px-kelivela-output(1:px-kelivela-output-length)
        stop run returning 1
    end-if

    move "DELETE" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "delete failed: " function trim(px-status)
        stop run returning 1
    end-if

    move "CLOSE" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "close failed: " function trim(px-status)
        stop run returning 1
    end-if

    move "F" to px-kelivela-user-data(1:1)
    move "OPEN" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = "KELIVELA_PERMISSION_DENIED"
        display "expected permission error, got: "
            function trim(px-status)
        stop run returning 1
    end-if

    move spaces to px-kelivela-user-data
    move "http://example.com" to px-kelivela-endpoint
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = "KELIVELA_INVALID_CONFIG"
        display "expected config error, got: " function trim(px-status)
        stop run returning 1
    end-if

    move "http://localhost.evil.test" to px-kelivela-endpoint
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = "KELIVELA_INVALID_CONFIG"
        display "expected localhost origin rejection, got: "
            function trim(px-status)
        stop run returning 1
    end-if

    move "http://127.evil.test" to px-kelivela-endpoint
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = "KELIVELA_INVALID_CONFIG"
        display "expected loopback prefix rejection, got: "
            function trim(px-status)
        stop run returning 1
    end-if

    move "https://kelivela.test" to px-kelivela-endpoint
    move "detach" to px-kelivela-cleanup
    move "CLOSE" to px-kelivela-operation
    call "praxo-kelivela" using px-kelivela-options px-kelivela-result
        px-status
    if px-status not = spaces
        display "detach close failed: " function trim(px-status)
        stop run returning 1
    end-if

    display "KELIVELA tests passed"
    stop run.
end program kelivela-tests.

identification division.
program-id. fake-kelivela-transport recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-url pic x(2048).
01 ws-url-length binary-long.
01 ws-question binary-long.
01 ws-in-position binary-long.
01 ws-mode pic x.
01 ws-closed pic 9 value 0.
01 ws-response pic x(32768).
01 ws-response-length binary-long.
linkage section.
copy "kelivela-call.cpy".
01 px-status pic x(64).
procedure division using px-kelivela-call px-status.
    move spaces to px-status
    move px-kelivela-user-data-call(1:1) to ws-mode
    move px-kelivela-url to ws-url
    move px-kelivela-url-length to ws-url-length
    move 0 to ws-question
    perform varying ws-in-position from 1 by 1
        until ws-in-position > ws-url-length
        if ws-url(ws-in-position:1) = "?"
            move ws-in-position to ws-question
            exit perform
        end-if
    end-perform
    if ws-question > 0
        compute ws-url-length = ws-question - 1
    end-if
    move spaces to ws-response
    move 0 to ws-response-length
    if ws-mode = "F"
        move 403 to px-kelivela-status-code
        move '{"error":{"code":"PERMISSION_DENIED","message":"denied"}}'
            to ws-response
        compute ws-response-length = function length(
            function trim(ws-response))
        perform return-response
        goback
    end-if
    evaluate true
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/sandboxes"
            move 201 to px-kelivela-status-code
            move '{"id":"sbx-1","state":"creating"}' to ws-response
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/sandboxes/sbx-1"
            if ws-closed = 1
                move 200 to px-kelivela-status-code
                move '{"id":"sbx-1","state":"closed"}' to ws-response
            else
                move 200 to px-kelivela-status-code
                move '{"id":"sbx-1","state":"ready"}' to ws-response
            end-if
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/sandboxes/sbx-3/attach"
            move 200 to px-kelivela-status-code
            move '{"id":"sbx-3","state":"ready"}' to ws-response
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files"
            evaluate px-kelivela-method
                when "PUT"
                    move 200 to px-kelivela-status-code
                    move '{"path":"notes.txt","name":"notes.txt","version":"1"}'
                        to ws-response
                when "DELETE"
                    move 204 to px-kelivela-status-code
                when other
                    move 200 to px-kelivela-status-code
                    move '{"path":"notes.txt","contentBase64":"aGVsbG8="}'
                        to ws-response
            end-evaluate
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/sandboxes/sbx-1/entries"
            move 200 to px-kelivela-status-code
            move '{"entries":[{"path":"notes.txt","name":"notes.txt"}]}'
                to ws-response
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/sandboxes/sbx-1/operations"
            move 201 to px-kelivela-status-code
            move '{"id":"op-1","state":"queued"}' to ws-response
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/operations/op-1"
            move 200 to px-kelivela-status-code
            move '{"id":"op-1","state":"succeeded","exitCode":0,' &
                '"stdout":"ok","stderr":""}' to ws-response
        when ws-url(1:ws-url-length) =
            "https://kelivela.test/sandbox/v1/sandboxes/sbx-1/close"
            move 1 to ws-closed
            move 200 to px-kelivela-status-code
            move '{"id":"sbx-1","state":"closing"}' to ws-response
        when other
            move 404 to px-kelivela-status-code
            move '{"error":{"code":"NOT_FOUND"}}' to ws-response
    end-evaluate
    compute ws-response-length = function length(
        function trim(ws-response))
    perform return-response
    goback.
return-response.
    move spaces to px-kelivela-response
    move 0 to px-kelivela-response-length
    if ws-response-length > 0
        move ws-response(1:ws-response-length) to px-kelivela-response
        move ws-response-length to px-kelivela-response-length
    end-if.
end program fake-kelivela-transport.
