       >>source format free
identification division.
program-id. praxo-otel-metrics recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-body pic x(16384).
01 ws-body-position binary-long.
01 ws-source pic x(4096).
01 ws-source-length binary-long.
01 ws-literal pic x(4096).
01 ws-piece pic x(16384).
01 ws-piece-length binary-long.
01 ws-attr-key pic x(128).
01 ws-attr-value pic x(2048).
01 ws-attr-value-length binary-long.
01 ws-attr-count binary-long.
01 ws-nanos pic z(19).
01 ws-nanos-text pic x(19).
01 ws-service pic x(128).
01 ws-label-index binary-long.
01 ws-key pic x(64).
01 ws-value pic x(128).
01 ws-code pic x(128).
01 ws-category pic x(128).
01 ws-operation pic x(128).
01 ws-code-found pic 9.
01 ws-category-found pic 9.
01 ws-operation-found pic 9.
local-storage section.
copy "otel-call.cpy".
copy "json.cpy".
linkage section.
copy "otel-metrics.cpy".
01 px-user-data pic x(4096).
01 px-status pic x(64).
procedure division using px-otel-metrics-request px-otel-metrics-result
    px-user-data px-status.
    initialize px-otel-metrics-result
    move spaces to px-status
    if function trim(px-otel-metrics-endpoint) = spaces
        move "OTEL_URL" to px-status
        goback
    end-if
    if px-otel-metrics-transport = spaces
        move "OTEL_HTTP" to px-status
        goback
    end-if
    if px-otel-metrics-label-count < 0
        or px-otel-metrics-label-count > 16
        move "AGENT_INVALID_OPTIONS" to px-status
        goback
    end-if
    move 0 to ws-code-found ws-category-found ws-operation-found
    move spaces to ws-code ws-category ws-operation
    perform varying ws-label-index from 1 by 1
        until ws-label-index > px-otel-metrics-label-count
        move function trim(px-otel-metrics-label-key(ws-label-index))
            to ws-key
        move function trim(px-otel-metrics-label-value(ws-label-index))
            to ws-value
        evaluate ws-key
            when "code"
                if ws-code-found = 1 or ws-value = spaces
                    move "AGENT_INVALID_OPTIONS" to px-status
                    goback
                end-if
                move 1 to ws-code-found
                move ws-value to ws-code
            when "category"
                if ws-category-found = 1 or ws-value = spaces
                    move "AGENT_INVALID_OPTIONS" to px-status
                    goback
                end-if
                move 1 to ws-category-found
                move ws-value to ws-category
            when "operation"
                if ws-operation-found = 1 or ws-value = spaces
                    move "AGENT_INVALID_OPTIONS" to px-status
                    goback
                end-if
                move 1 to ws-operation-found
                move ws-value to ws-operation
            when other
                move "AGENT_INVALID_OPTIONS" to px-status
                goback
        end-evaluate
    end-perform
    if ws-code-found = 0 or ws-category-found = 0
        or ws-operation-found = 0
        move "AGENT_INVALID_OPTIONS" to px-status
        goback
    end-if
    if function trim(px-otel-metrics-service-name) = spaces
        move "praxo-core" to ws-service
    else
        move function trim(px-otel-metrics-service-name) to ws-service
    end-if
    move px-otel-metrics-nanos to ws-nanos
    move function trim(ws-nanos) to ws-nanos-text
    perform build-body
    if px-status not = spaces goback end-if
    move px-otel-metrics-endpoint to px-otel-url
    compute px-otel-url-length = function length(
        function trim(px-otel-metrics-endpoint))
    move "POST" to px-otel-method
    move "application/json" to px-otel-content-type
    move ws-body to px-otel-body
    compute px-otel-body-length = ws-body-position - 1
    move 0 to px-otel-status-code
    move spaces to px-otel-response
    move 0 to px-otel-response-length
    call px-otel-metrics-transport using px-otel-call
        px-user-data px-status
    if px-status not = spaces goback end-if
    if px-otel-status-code < 200 or px-otel-status-code >= 300
        move "OTEL_HTTP" to px-status
        compute px-otel-metrics-err-length = px-otel-response-length
        if px-otel-metrics-err-length > 512
            move 512 to px-otel-metrics-err-length
        end-if
        if px-otel-metrics-err-length > 0
            move px-otel-response(1:px-otel-metrics-err-length)
                to px-otel-metrics-error-body
        end-if
    end-if
    move ws-body to px-otel-metrics-output
    compute px-otel-metrics-output-length = ws-body-position - 1
    goback.
build-body.
    move 2 to ws-body-position
    move "{" to ws-body
    move '{"resourceMetrics":[{"resource":{"attributes":[' to ws-literal
    perform append-literal
    move 0 to ws-attr-count
    move "service.name" to ws-attr-key
    move ws-service to ws-attr-value
    compute ws-attr-value-length = function length(
        function trim(ws-service trailing))
    perform append-attribute
    if px-status not = spaces exit paragraph end-if
    move ']},"scopeMetrics":[{"scope":{"name":"praxo-core"},' to
        ws-literal
    perform append-literal
    move '"metrics":[{"name":"praxo.execution.failures",' to ws-literal
    perform append-literal
    move '"description":"Execution failures with bounded ' to ws-literal
    perform append-literal
    move 'classification labels","unit":"{failure}",' to ws-literal
    perform append-literal
    move '"sum":{"dataPoints":[{"attributes":[' to ws-literal
    perform append-literal
    move 0 to ws-attr-count
    move "code" to ws-attr-key
    move ws-code to ws-attr-value
    compute ws-attr-value-length = function length(
        function trim(ws-code))
    perform append-attribute
    if px-status not = spaces exit paragraph end-if
    move "category" to ws-attr-key
    move ws-category to ws-attr-value
    compute ws-attr-value-length = function length(
        function trim(ws-category))
    perform append-attribute
    if px-status not = spaces exit paragraph end-if
    move "operation" to ws-attr-key
    move ws-operation to ws-attr-value
    compute ws-attr-value-length = function length(
        function trim(ws-operation))
    perform append-attribute
    if px-status not = spaces exit paragraph end-if
    move '],"startTimeUnixNano":' to ws-literal
    perform append-literal
    move function trim(ws-nanos-text) to ws-source
    compute ws-source-length = function length(
        function trim(ws-nanos-text))
    perform quote-source
    if px-status not = spaces exit paragraph end-if
    move ',"timeUnixNano":' to ws-literal
    perform append-literal
    move function trim(ws-nanos-text) to ws-source
    compute ws-source-length = function length(
        function trim(ws-nanos-text))
    perform quote-source
    if px-status not = spaces exit paragraph end-if
    move ',"asInt":"1"}],"aggregationTemporality":2,' to ws-literal
    perform append-literal
    move '"isMonotonic":true}}]}]}]}' to ws-literal
    perform append-literal.
append-attribute.
    if ws-attr-count > 0
        move "," to ws-literal
        perform append-literal
    end-if
    move '{"key":' to ws-literal
    perform append-literal
    move ws-attr-key to ws-source
    compute ws-source-length = function length(
        function trim(ws-attr-key))
    perform quote-source
    if px-status not = spaces exit paragraph end-if
    move ',"value":{"stringValue":' to ws-literal
    perform append-literal
    move ws-attr-value to ws-source
    move ws-attr-value-length to ws-source-length
    perform quote-source
    if px-status not = spaces exit paragraph end-if
    move "}}" to ws-literal
    perform append-literal
    add 1 to ws-attr-count.
append-literal.
    compute ws-piece-length = function length(function trim(ws-literal))
    if ws-piece-length > 0
        move ws-literal(1:ws-piece-length) to ws-piece
        perform append-piece
    end-if.
append-piece.
    if ws-piece-length > 0
        if ws-body-position + ws-piece-length - 1 > 16384
            move "OTEL_JSON" to px-status
            exit paragraph
        end-if
        move ws-piece(1:ws-piece-length) to
            ws-body(ws-body-position:ws-piece-length)
        add ws-piece-length to ws-body-position
    end-if.
quote-source.
    move ws-source to px-string-value
    move ws-source-length to px-string-length
    move spaces to px-json-error
    call "praxo-json-quote" using px-json-string px-json-output
        px-json-error
    if px-json-error not = spaces
        move "OTEL_JSON" to px-status
        exit paragraph
    end-if
    move px-output-text to ws-piece
    move px-output-length to ws-piece-length
    perform append-piece.
end program praxo-otel-metrics.
