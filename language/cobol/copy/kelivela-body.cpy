open-sandbox.
    move 2 to ws-body-position
    move "{" to ws-body
    move '"templateId":' to ws-literal perform append-literal
    move function trim(px-kelivela-template-id) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-template-id))
    perform append-quoted
    move ',"templateVersion":' to ws-literal perform append-literal
    move function trim(px-kelivela-template-version) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-template-version))
    perform append-quoted
    move ',"ttlSeconds":' to ws-literal perform append-literal
    if px-kelivela-ttl-seconds <= 0
        move 60 to px-kelivela-ttl-seconds
    end-if
    move px-kelivela-ttl-seconds to ws-number-text
    move function trim(ws-number-text) to ws-source
    compute ws-source-length = function length(
        function trim(ws-number-text))
    perform append-raw
    move ',"capabilities":["files.read","files.write",' &
        '"commands.execute"],"requirements":{"network":"deny",' &
        '"isolation":"none"}}' to ws-literal
    perform append-literal
    compute ws-body-length = ws-body-position - 1
    perform start-url
    move "/sandboxes" to ws-literal perform append-url
    move "POST" to ws-method
    if function trim(px-kelivela-idempotency-key) = spaces
        move "cobol-" to ws-key
        move function trim(function current-date) to ws-key(7:21)
        compute ws-key-length = 6 + function length(
            function trim(function current-date))
    else
        move function trim(px-kelivela-idempotency-key) to ws-key
        compute ws-key-length = function length(
            function trim(px-kelivela-idempotency-key))
    end-if
    perform send-request
    if px-status not = spaces goback end-if
    perform parse-response
    if px-status not = spaces goback end-if
    move 1 to ws-parent
    move "id" to ws-key perform find-field
    if ws-found = 0
        move "KELIVELA_RESPONSE" to px-status
        goback
    end-if
    move px-json-value(ws-value-node) to ws-id
    compute ws-id-length = px-json-value-length(ws-value-node)
    if ws-id-length = 0
        move "KELIVELA_RESPONSE" to px-status
        goback
    end-if
    perform wait-sandbox
    if px-status not = spaces goback end-if
    move ws-id(1:ws-id-length) to px-kelivela-id-out
    move ws-id-length to px-kelivela-id-out-length
    move px-kelivela-response to px-kelivela-output
    move px-kelivela-response-length to px-kelivela-output-length.
attach-sandbox.
    if function trim(px-kelivela-sandbox-id) = spaces
        move "KELIVELA_INVALID_ARGUMENT" to px-status
        goback
    end-if
    move function trim(px-kelivela-sandbox-id) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-sandbox-id))
    perform encode-component
    perform start-url
    move "/sandboxes/" to ws-literal perform append-url
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "/attach" to ws-literal perform append-url
    move "POST" to ws-method
    move spaces to ws-body
    move 0 to ws-body-length
    move spaces to ws-key
    move 0 to ws-key-length
    perform send-request
    if px-status not = spaces goback end-if
    perform parse-response
    if px-status not = spaces goback end-if
    move 1 to ws-parent
    move "id" to ws-key perform find-field
    if ws-found = 1
        move px-json-value(ws-value-node) to ws-id
        compute ws-id-length = px-json-value-length(ws-value-node)
    end-if
    if ws-id-length = 0
        move function trim(px-kelivela-sandbox-id) to ws-id
        compute ws-id-length = function length(
            function trim(px-kelivela-sandbox-id))
    end-if
    move ws-id(1:ws-id-length) to px-kelivela-id-out
    move ws-id-length to px-kelivela-id-out-length
    move px-kelivela-response to px-kelivela-output
    move px-kelivela-response-length to px-kelivela-output-length.
read-file.
    perform build-sandbox-files-url
    move "?path=" to ws-literal perform append-url
    move function trim(px-kelivela-path) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-path))
    perform encode-component
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "GET" to ws-method
    move spaces to ws-body
    move 0 to ws-body-length
    move spaces to ws-key
    move 0 to ws-key-length
    perform send-request
    if px-status not = spaces goback end-if
    perform parse-response
    if px-status not = spaces goback end-if
    move 1 to ws-parent
    move "contentBase64" to ws-key perform find-field
    if ws-found = 0
        move "KELIVELA_RESPONSE" to px-status
        goback
    end-if
    move px-json-value(ws-value-node) to ws-source
    compute ws-source-length = px-json-value-length(ws-value-node)
    perform decode-base64
    if px-status not = spaces goback end-if
    move ws-decoded to px-kelivela-content-out
    move ws-decoded-length to px-kelivela-content-out-length
    move px-kelivela-response to px-kelivela-output
    move px-kelivela-response-length to px-kelivela-output-length.
write-file.
    move function trim(px-kelivela-content) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-content))
    perform encode-base64
    move 2 to ws-body-position
    move '{"contentBase64":' to ws-body
    move '"' to ws-literal perform append-literal
    move ws-encoded(1:ws-encoded-length) to ws-literal perform append-literal
    move '"}' to ws-literal perform append-literal
    compute ws-body-length = ws-body-position - 1
    perform build-sandbox-files-url
    move "?path=" to ws-literal perform append-url
    move function trim(px-kelivela-path) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-path))
    perform encode-component
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "PUT" to ws-method
    move spaces to ws-key
    move 0 to ws-key-length
    perform send-request
    if px-status not = spaces goback end-if
    move px-kelivela-response to px-kelivela-output
    move px-kelivela-response-length to px-kelivela-output-length.
list-entries.
    move function trim(px-kelivela-sandbox-id) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-sandbox-id))
    perform encode-component
    perform start-url
    move "/sandboxes/" to ws-literal perform append-url
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "/entries?path=" to ws-literal perform append-url
    move function trim(px-kelivela-path) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-path))
    perform encode-component
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "GET" to ws-method
    move spaces to ws-body
    move 0 to ws-body-length
    move spaces to ws-key
    move 0 to ws-key-length
    perform send-request
    if px-status not = spaces goback end-if
    move px-kelivela-response to px-kelivela-output
    move px-kelivela-response-length to px-kelivela-output-length.
delete-file.
    perform build-sandbox-files-url
    move "?path=" to ws-literal perform append-url
    move function trim(px-kelivela-path) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-path))
    perform encode-component
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "DELETE" to ws-method
    move spaces to ws-body
    move 0 to ws-body-length
    move spaces to ws-key
    move 0 to ws-key-length
    perform send-request.
execute-command.
    if function trim(px-kelivela-command) = spaces
        move "KELIVELA_INVALID_ARGUMENT" to px-status
        goback
    end-if
    move 2 to ws-body-position
    move '{"kind":"command","argv":' to ws-body
    move function trim(px-kelivela-command) to ws-literal
    perform append-literal
    move ',"timeoutMs":' to ws-literal perform append-literal
    if px-kelivela-timeout-ms <= 0
        move 30000 to px-kelivela-timeout-ms
    end-if
    move px-kelivela-timeout-ms to ws-number-text
    move function trim(ws-number-text) to ws-literal perform append-literal
    move "}" to ws-literal perform append-literal
    compute ws-body-length = ws-body-position - 1
    move function trim(px-kelivela-sandbox-id) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-sandbox-id))
    perform encode-component
    perform start-url
    move "/sandboxes/" to ws-literal perform append-url
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "/operations" to ws-literal perform append-url
    move "POST" to ws-method
    move "cobol-" to ws-key
    move function trim(function current-date) to ws-key(7:21)
    compute ws-key-length = 6 + function length(
        function trim(function current-date))
    perform send-request
    if px-status not = spaces goback end-if
    perform parse-response
    if px-status not = spaces goback end-if
    move 1 to ws-parent
    move "id" to ws-key perform find-field
    if ws-found = 0
        move "KELIVELA_RESPONSE" to px-status
        goback
    end-if
    move px-json-value(ws-value-node) to ws-id
    compute ws-id-length = px-json-value-length(ws-value-node)
    perform wait-operation
    if px-status not = spaces goback end-if
    move px-kelivela-response to px-kelivela-output
    move px-kelivela-response-length to px-kelivela-output-length.
close-sandbox.
    if function trim(px-kelivela-cleanup) = "detach"
        goback
    end-if
    move function trim(px-kelivela-sandbox-id) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-sandbox-id))
    perform encode-component
    perform start-url
    move "/sandboxes/" to ws-literal perform append-url
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "/close" to ws-literal perform append-url
    move "POST" to ws-method
    move spaces to ws-body
    move 0 to ws-body-length
    move "cobol-" to ws-key
    move function trim(function current-date) to ws-key(7:21)
    compute ws-key-length = 6 + function length(
        function trim(function current-date))
    perform send-request
    if px-status not = spaces goback end-if
    move function trim(px-kelivela-sandbox-id) to ws-id
    compute ws-id-length = function length(
        function trim(px-kelivela-sandbox-id))
    perform wait-sandbox
    if px-status = spaces
        move px-kelivela-response to px-kelivela-output
        move px-kelivela-response-length to px-kelivela-output-length
    end-if.
build-sandbox-files-url.
    move function trim(px-kelivela-sandbox-id) to ws-source
    compute ws-source-length = function length(
        function trim(px-kelivela-sandbox-id))
    perform encode-component
    perform start-url
    move "/sandboxes/" to ws-literal perform append-url
    move ws-encoded(1:ws-encoded-length) to ws-literal
    perform append-url
    move "/files" to ws-literal perform append-url.
start-url.
    move ws-base(1:ws-base-length) to ws-url
    compute ws-url-length = ws-base-length
    move "/sandbox/v1" to ws-url(ws-url-length + 1:11)
    add 11 to ws-url-length.
append-url.
    compute ws-piece-length = function length(function trim(ws-literal))
    if ws-piece-length > 0
        move ws-literal(1:ws-piece-length) to
            ws-url(ws-url-length + 1:ws-piece-length)
        add ws-piece-length to ws-url-length
    end-if.
append-literal.
    compute ws-piece-length = function length(function trim(ws-literal))
    if ws-piece-length > 0
        move ws-literal(1:ws-piece-length) to
            ws-body(ws-body-position:ws-piece-length)
        add ws-piece-length to ws-body-position
    end-if.
append-raw.
    if ws-source-length > 0
        move ws-source(1:ws-source-length) to
            ws-body(ws-body-position:ws-source-length)
        add ws-source-length to ws-body-position
    end-if.
append-quoted.
    move spaces to px-json-string
    move spaces to px-json-error
    if ws-source-length > 0
        move ws-source(1:ws-source-length) to px-json-string
    end-if
    move ws-source-length to px-string-length
    call "praxo-json-quote" using px-json-string px-json-output
        px-json-error
    if px-json-error not = spaces
        move "KELIVELA_RESPONSE" to px-status
        exit paragraph
    end-if
    if px-output-length > 0
        move px-output-text(1:px-output-length) to
            ws-body(ws-body-position:px-output-length)
        add px-output-length to ws-body-position
    end-if.
send-request.
    move ws-method to px-kelivela-method
    move ws-url to px-kelivela-url
    move ws-url-length to px-kelivela-url-length
    move "Bearer " to px-kelivela-authorization
    move function trim(px-kelivela-token) to
        px-kelivela-authorization(8:256)
    compute px-kelivela-auth-length = 7 + function length(
        function trim(px-kelivela-token))
    move ws-key to px-kelivela-key-send
    move ws-key-length to px-kelivela-key-send-length
    move ws-body to px-kelivela-body
    move ws-body-length to px-kelivela-body-length
    move px-kelivela-user-data to px-kelivela-user-data-call
    move 0 to px-kelivela-status-code
    move spaces to px-kelivela-response
    move 0 to px-kelivela-response-length
    call px-kelivela-transport-program using px-kelivela-call
        px-status
    if px-status not = spaces exit paragraph end-if
    if px-kelivela-status-code < 200 or >= 300
        perform http-error
    end-if.
http-error.
    move "KELIVELA_HTTP" to ws-failure
    move px-kelivela-response to px-json-text
    move px-kelivela-response-length to px-json-length
    call "praxo-json-parse" using px-json-input px-json-document
        px-json-error
    if px-json-error = spaces and px-json-count > 0
        move 1 to ws-parent
        move "error" to ws-key perform find-field
        if ws-found = 1
            move ws-value-node to ws-parent
            move "code" to ws-key perform find-field
            if ws-found = 1
                evaluate function trim(px-json-value(ws-value-node))
                    when "PERMISSION_DENIED"
                        move "KELIVELA_PERMISSION_DENIED" to ws-failure
                    when "NOT_FOUND"
                        move "KELIVELA_NOT_FOUND" to ws-failure
                    when "CONFLICT"
                        move "KELIVELA_CONFLICT" to ws-failure
                    when "UNAUTHENTICATED"
                        move "KELIVELA_UNAUTHENTICATED" to ws-failure
                    when other continue
                end-evaluate
            end-if
        end-if
    end-if
    move ws-failure to px-status.
parse-response.
    move px-kelivela-response to px-json-text
    move px-kelivela-response-length to px-json-length
    call "praxo-json-parse" using px-json-input px-json-document
        px-json-error
    if px-json-error not = spaces or px-json-count < 1
        move "KELIVELA_RESPONSE" to px-status
    end-if.
find-field.
    move 0 to ws-found ws-value-node
    perform varying ws-find from 1 by 1 until ws-find > px-json-count
        if px-json-parent(ws-find) = ws-parent
            and px-json-kind(ws-find) = 'K'
            and function trim(px-json-value(ws-find)) = ws-key
            move 1 to ws-found
            compute ws-value-node = ws-find + 1
            exit perform
        end-if
    end-perform.
wait-sandbox.
    move 0 to ws-attempt
    perform until ws-attempt >= 60 or px-status not = spaces
        add 1 to ws-attempt
        move function trim(px-kelivela-sandbox-id) to ws-source
        if ws-id-length > 0
            move ws-id(1:ws-id-length) to ws-source
            move ws-id-length to ws-source-length
        else
            compute ws-source-length = function length(
                function trim(px-kelivela-sandbox-id))
        end-if
        perform encode-component
        perform start-url
        move "/sandboxes/" to ws-literal perform append-url
        move ws-encoded(1:ws-encoded-length) to ws-literal
        perform append-url
        move "GET" to ws-method
        move spaces to ws-body
        move 0 to ws-body-length
        move spaces to ws-key
        move 0 to ws-key-length
        perform send-request
        if px-status not = spaces exit perform end-if
        perform parse-response
        if px-status not = spaces exit perform end-if
        move 1 to ws-parent
        move "state" to ws-key perform find-field
        if ws-found = 1
            move px-json-value(ws-value-node) to ws-state
            evaluate function trim(ws-state)
                when "ready" exit perform
                when "closed" exit perform
                when "failed" exit perform
                when "cleanup_unknown" exit perform
                when other continue
            end-evaluate
        end-if
    end-perform
    if ws-attempt >= 60 and px-status = spaces
        move "KELIVELA_TIMEOUT" to px-status
    end-if.
wait-operation.
    move 0 to ws-attempt
    perform until ws-attempt >= 60 or px-status not = spaces
        add 1 to ws-attempt
        move ws-id(1:ws-id-length) to ws-source
        move ws-id-length to ws-source-length
        perform encode-component
        perform start-url
        move "/operations/" to ws-literal perform append-url
        move ws-encoded(1:ws-encoded-length) to ws-literal
        perform append-url
        move "GET" to ws-method
        move spaces to ws-body
        move 0 to ws-body-length
        move spaces to ws-key
        move 0 to ws-key-length
        perform send-request
        if px-status not = spaces exit perform end-if
        perform parse-response
        if px-status not = spaces exit perform end-if
        move 1 to ws-parent
        move "state" to ws-key perform find-field
        if ws-found = 1
            move px-json-value(ws-value-node) to ws-state
            evaluate function trim(ws-state)
                when "succeeded" exit perform
                when "failed" exit perform
                when "canceled" exit perform
                when "outcome_unknown" exit perform
                when other continue
            end-evaluate
        end-if
    end-perform
    if ws-attempt >= 60 and px-status = spaces
        move "KELIVELA_TIMEOUT" to px-status
    end-if
    if px-status = spaces and ws-state not = "succeeded"
        move "KELIVELA_OPERATION_FAILED" to px-status
    end-if.
encode-component.
    move spaces to ws-encoded
    move 1 to ws-out-position
    perform varying ws-in-position from 1 by 1
        until ws-in-position > ws-source-length
        move ws-source(ws-in-position:1) to ws-char
        compute ws-code = function ord(ws-char) - 1
        if (ws-code >= 65 and <= 90)
            or (ws-code >= 97 and <= 122)
            or (ws-code >= 48 and <= 57)
            or ws-code = 45 or ws-code = 46 or ws-code = 95
            or ws-code = 126
            move ws-char to ws-encoded(ws-out-position:1)
            add 1 to ws-out-position
        else
            move "%" to ws-encoded(ws-out-position:1)
            compute ws-first = ws-code / 16
            compute ws-second = function mod(ws-code, 16)
            move ws-hex(ws-first + 1:1) to
                ws-encoded(ws-out-position + 1:1)
            move ws-hex(ws-second + 1:1) to
                ws-encoded(ws-out-position + 2:1)
            add 3 to ws-out-position
        end-if
    end-perform
    compute ws-encoded-length = ws-out-position - 1.
encode-base64.
    move spaces to ws-encoded
    move 1 to ws-out-position
    move 1 to ws-in-position
    perform until ws-in-position > ws-source-length
        move 0 to ws-first ws-second ws-third
        compute ws-first = function ord(ws-source(ws-in-position:1)) - 1
        if ws-in-position + 1 <= ws-source-length
            compute ws-second =
                function ord(ws-source(ws-in-position + 1:1)) - 1
        end-if
        if ws-in-position + 2 <= ws-source-length
            compute ws-third =
                function ord(ws-source(ws-in-position + 2:1)) - 1
        end-if
        compute ws-value = ws-first / 4
        move ws-alphabet(ws-value + 1:1) to
            ws-encoded(ws-out-position:1)
        compute ws-value = function mod(ws-first, 4) * 16 + ws-second / 16
        move ws-alphabet(ws-value + 1:1) to
            ws-encoded(ws-out-position + 1:1)
        if ws-in-position + 1 <= ws-source-length
            compute ws-value = function mod(ws-second, 16) * 4
                + ws-third / 64
            move ws-alphabet(ws-value + 1:1) to
                ws-encoded(ws-out-position + 2:1)
        else
            move "=" to ws-encoded(ws-out-position + 2:1)
        end-if
        if ws-in-position + 2 <= ws-source-length
            compute ws-value = function mod(ws-third, 64)
            move ws-alphabet(ws-value + 1:1) to
                ws-encoded(ws-out-position + 3:1)
        else
            move "=" to ws-encoded(ws-out-position + 3:1)
        end-if
        add 4 to ws-out-position
        add 3 to ws-in-position
    end-perform
    compute ws-encoded-length = ws-out-position - 1.
decode-base64.
    move spaces to ws-decoded
    move 1 to ws-out-position
    move 1 to ws-in-position
    move 0 to ws-accumulator ws-bits
    perform until ws-in-position > ws-source-length
        move ws-source(ws-in-position:1) to ws-char
        add 1 to ws-in-position
        if ws-char = "=" or ws-char = space
            exit perform cycle
        end-if
        move 0 to ws-value
        perform varying ws-alphabet-position from 1 by 1
            until ws-alphabet-position > 64 or ws-value > 0
            if ws-alphabet(ws-alphabet-position:1) = ws-char
                move ws-alphabet-position to ws-value
            end-if
        end-perform
        if ws-value = 0
            move "KELIVELA_RESPONSE" to px-status
            exit paragraph
        end-if
        subtract 1 from ws-value
        compute ws-accumulator = ws-accumulator * 64 + ws-value
        add 6 to ws-bits
        if ws-bits >= 8
            subtract 8 from ws-bits
            compute ws-byte = function mod(
                ws-accumulator / (2 ** ws-bits), 256)
            move function char(ws-byte + 1) to
                ws-decoded(ws-out-position:1)
            add 1 to ws-out-position
            compute ws-accumulator = function mod(
                ws-accumulator, 2 ** ws-bits)
        end-if
    end-perform
    compute ws-decoded-length = ws-out-position - 1.
