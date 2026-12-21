       >>source format free
identification division.
program-id. cobol-contract-tests.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "toolcall.cpy".
copy "checkpoint.cpy".
copy "schema.cpy".
copy "policy.cpy".
copy "context.cpy".
copy "memory.cpy".
copy "plugin.cpy".
copy "middleware.cpy".
copy "event.cpy".
copy "registry.cpy".
01 assertion-ok pic 9.
01 assertion-label pic x(128).
01 failures binary-long value 0.
01 index-number binary-long.
01 depth-pointer binary-long.
01 depth-index binary-long.
linkage section.
procedure division.
    perform toolcall-cases
    perform checkpoint-cases
    perform schema-cases
    perform policy-cases
    perform context-cases
    perform memory-cases
    perform plugin-cases
    perform middleware-cases
    perform event-cases
    perform registry-cases
    if failures = 0
        display "PASS: native COBOL contract boundary cases"
    else
        display "FAIL: " failures " contract assertions"
        move 1 to return-code
    end-if
    goback.
toolcall-cases.
    initialize px-toolcall-request px-toolcall-result
    move "parse" to px-tc-op
    move '<tool_call name="echo">{"text":"hi"}</tool_call>'
        to px-tc-content
    compute px-tc-length = function length(
        function trim(px-tc-content trailing))
    call "praxo-toolcall" using px-toolcall-request px-toolcall-result
    move 1 to assertion-ok
    if px-tc-found not = 1 or px-tc-name(1:4) not = "echo"
        or px-tc-input-length not = 13
        move 0 to assertion-ok
    end-if
    move "toolcall xml" to assertion-label
    perform assert-ok
    initialize px-toolcall-request px-toolcall-result
    move "parse" to px-tc-op
    move '<echo.run>{"x":"}"}  </echo.run>' to px-tc-content
    compute px-tc-length = function length(
        function trim(px-tc-content trailing))
    call "praxo-toolcall" using px-toolcall-request px-toolcall-result
    move 1 to assertion-ok
    if px-tc-found not = 1 or px-tc-name(1:8) not = "echo.run"
        move 0 to assertion-ok
    end-if
    move "toolcall dotted nested" to assertion-label
    perform assert-ok
    initialize px-toolcall-request px-toolcall-result
    move "parse" to px-tc-op
    move 'echo.run {"a":1}' to px-tc-content
    compute px-tc-length = function length(
        function trim(px-tc-content trailing))
    call "praxo-toolcall" using px-toolcall-request px-toolcall-result
    move 1 to assertion-ok
    if px-tc-found not = 1 or px-tc-name(1:8) not = "echo.run"
        move 0 to assertion-ok
    end-if
    move "toolcall plain" to assertion-label
    perform assert-ok
    initialize px-toolcall-request px-toolcall-result
    move "parse" to px-tc-op
    move "plain text" to px-tc-content
    compute px-tc-length = function length(
        function trim(px-tc-content trailing))
    call "praxo-toolcall" using px-toolcall-request px-toolcall-result
    move 1 to assertion-ok
    if px-tc-found not = 0 move 0 to assertion-ok end-if
    move "toolcall invalid" to assertion-label
    perform assert-ok
    initialize px-toolcall-request px-toolcall-result
    move "strip" to px-tc-op
    move 'a<echo.run>{"x":1}</echo.run>b' to px-tc-content
    compute px-tc-length = function length(
        function trim(px-tc-content trailing))
    call "praxo-toolcall" using px-toolcall-request px-toolcall-result
    move 1 to assertion-ok
    if px-tc-text-length not = 2 or px-tc-text(1:2) not = "ab"
        move 0 to assertion-ok
    end-if
    move "toolcall strip dotted" to assertion-label
    perform assert-ok.
checkpoint-cases.
    initialize px-checkpoint-request px-checkpoint-result
    move "register" to px-ck-op
    move "spec.payload" to px-ck-type
    move 12 to px-ck-type-length
    call "praxo-checkpoint" using px-checkpoint-request px-checkpoint-result
    move 1 to assertion-ok
    if px-ck-error not = spaces move 0 to assertion-ok end-if
    move "checkpoint register" to assertion-label
    perform assert-ok
    move "marshal" to px-ck-op
    move '{"value":"x"}' to px-ck-value
    compute px-ck-value-length = function length(
        function trim(px-ck-value trailing))
    call "praxo-checkpoint" using px-checkpoint-request px-checkpoint-result
    move 1 to assertion-ok
    if px-ck-error not = spaces or px-ck-output-length < 10
        move 0 to assertion-ok
    end-if
    move "checkpoint marshal" to assertion-label
    perform assert-ok
    move px-ck-output(1:px-ck-output-length) to px-ck-value
    move px-ck-output-length to px-ck-value-length
    move "unmarshal" to px-ck-op
    call "praxo-checkpoint" using px-checkpoint-request px-checkpoint-result
    move 1 to assertion-ok
    if px-ck-error not = spaces or px-ck-output not = '{"value":"x"}'
        move 0 to assertion-ok
    end-if
    move "checkpoint roundtrip" to assertion-label
    perform assert-ok
    move "marshal" to px-ck-op
    move "spec.missing" to px-ck-type
    move 12 to px-ck-type-length
    move "{}" to px-ck-value
    move 2 to px-ck-value-length
    call "praxo-checkpoint" using px-checkpoint-request px-checkpoint-result
    move 1 to assertion-ok
    if px-ck-error(1:27) not = "CHECKPOINT_TYPE_NOT_ALLOWED"
        move 0 to assertion-ok
    end-if
    move "checkpoint unregistered" to assertion-label
    perform assert-ok
    move "unmarshal" to px-ck-op
    move '{"type":"spec.missing","data":{}}' to px-ck-value
    compute px-ck-value-length = function length(
        function trim(px-ck-value trailing))
    call "praxo-checkpoint" using px-checkpoint-request px-checkpoint-result
    move 1 to assertion-ok
    if px-ck-error(1:27) not = "CHECKPOINT_TYPE_NOT_ALLOWED"
        move 0 to assertion-ok
    end-if
    move "checkpoint bad envelope" to assertion-label
    perform assert-ok.
schema-cases.
    initialize px-schema-request px-schema-result
    move '{"type":"array","items":{"type":"integer"}}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '[1,"x"]' to px-sch-data
    compute px-sch-data-length = function length(
        function trim(px-sch-data trailing))
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error-count not = 1 or px-sch-path(1)(1:4) not = "$[1]"
        move 0 to assertion-ok
    end-if
    move "schema array path" to assertion-label
    perform assert-ok
    move '{"type":"number","enum":[1]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move "1.0" to px-sch-data
    move 3 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error-count not = 0 move 0 to assertion-ok end-if
    move "schema numeric enum" to assertion-label
    perform assert-ok
    initialize px-schema-request px-schema-result
    move '{"enum":["a",null]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '"a"' to px-sch-data
    move 3 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error not = spaces or px-sch-error-count not = 0
        move 0 to assertion-ok
    end-if
    move "schema untyped enum string" to assertion-label
    perform assert-ok
    initialize px-schema-request px-schema-result
    move '{"enum":["a",null]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move 'null' to px-sch-data
    move 4 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error not = spaces or px-sch-error-count not = 0
        move 0 to assertion-ok
    end-if
    move "schema untyped enum null" to assertion-label
    perform assert-ok
    initialize px-schema-request px-schema-result
    move '{"enum":["a"]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '"b"' to px-sch-data
    move 3 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error not = spaces or px-sch-error-count not = 1
        move 0 to assertion-ok
    end-if
    move "schema untyped enum reject" to assertion-label
    perform assert-ok
    initialize px-schema-request px-schema-result
    move '{"enum":[]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '"b"' to px-sch-data
    move 3 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error not = spaces or px-sch-error-count not = 0
        move 0 to assertion-ok
    end-if
    move "schema empty enum" to assertion-label
    perform assert-ok
    initialize px-schema-request px-schema-result
    move '{"enum":[{"x":1},[1]]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '{"x":1}' to px-sch-data
    move 7 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error not = spaces or px-sch-error-count not = 0
        move 0 to assertion-ok
    end-if
    move "schema object enum" to assertion-label
    perform assert-ok
    initialize px-schema-request px-schema-result
    move '{"enum":[{"x":1},[1]]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '{"x":2}' to px-sch-data
    move 7 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error not = spaces or px-sch-error-count not = 1
        move 0 to assertion-ok
    end-if
    move "schema object enum reject" to assertion-label
    perform assert-ok
    initialize px-schema-request px-schema-result
    move '{"enum":[{"x":1},[1]]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '[1]' to px-sch-data
    move 3 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error not = spaces or px-sch-error-count not = 0
        move 0 to assertion-ok
    end-if
    move "schema array enum" to assertion-label
    perform assert-ok
    move '{"type":"string","enum":["x"]}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '"x "' to px-sch-data
    move 4 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error-count not = 1 move 0 to assertion-ok end-if
    move "schema string trailing space" to assertion-label
    perform assert-ok
    move '{"type":"string","pattern":"a(?=b)"}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move '"a"' to px-sch-data
    move 3 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error = spaces move 0 to assertion-ok end-if
    move "schema unsupported pattern" to assertion-label
    perform assert-ok
    move '{"type":"integer"}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move "1.5" to px-sch-data
    move 3 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error-count not = 1 move 0 to assertion-ok end-if
    move "schema integer fraction" to assertion-label
    perform assert-ok
    move '{"type":"string","minLength":2}' to px-sch-schema
    compute px-sch-schema-length = function length(
        function trim(px-sch-schema trailing))
    move x"22c3a922" to px-sch-data
    move 4 to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request px-schema-result
    move 1 to assertion-ok
    if px-sch-error-count not = 1 move 0 to assertion-ok end-if
    move "schema unicode code points" to assertion-label
    perform assert-ok.
policy-cases.
    initialize px-policy-request px-policy-result
    move 1 to px-pol-grant-count
    move "/root" to px-pol-root(1)
    move 5 to px-pol-root-length(1)
    move "read" to px-pol-access(1)
    move 4 to px-pol-access-length(1)
    move "/root/a" to px-pol-target
    move 7 to px-pol-target-length
    move "read" to px-pol-need
    move 4 to px-pol-need-length
    call "praxo-policy" using px-policy-request px-policy-result
    move 1 to assertion-ok
    if px-pol-error not = spaces or px-pol-allowed not = 1
        move 0 to assertion-ok
    end-if
    move "policy absolute root" to assertion-label
    perform assert-ok
    move "root" to px-pol-root(1)
    move 4 to px-pol-root-length(1)
    move "root-evil/x" to px-pol-target
    move 11 to px-pol-target-length
    call "praxo-policy" using px-policy-request px-policy-result
    move 1 to assertion-ok
    if px-pol-allowed not = 0 move 0 to assertion-ok end-if
    move "policy sibling" to assertion-label
    perform assert-ok
    move "root/../outside/x" to px-pol-target
    move 17 to px-pol-target-length
    call "praxo-policy" using px-policy-request px-policy-result
    move 1 to assertion-ok
    if px-pol-allowed not = 0 move 0 to assertion-ok end-if
    move "policy traversal" to assertion-label
    perform assert-ok
    move "C:relative" to px-pol-target
    move 10 to px-pol-target-length
    call "praxo-policy" using px-policy-request px-policy-result
    move 1 to assertion-ok
    if px-pol-error = spaces move 0 to assertion-ok end-if
    move "policy drive relative" to assertion-label
    perform assert-ok.
context-cases.
    initialize px-context-request px-context-result
    move "compact" to px-ctx-op
    move 1 to px-ctx-count
    move "system" to px-ctx-role(1)
    move "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        to px-ctx-content(1)
    move 50 to px-ctx-content-length(1)
    move 2 to px-ctx-max-tokens
    call "praxo-context" using px-context-request px-context-result
    move 1 to assertion-ok
    if px-ctx-ok not = 0 move 0 to assertion-ok end-if
    move "context impossible" to assertion-label
    perform assert-ok
    move 0 to px-ctx-max-tokens
    call "praxo-context" using px-context-request px-context-result
    move 1 to assertion-ok
    if px-ctx-ok not = 1 or px-ctx-out-count not = 1
        move 0 to assertion-ok
    end-if
    move "context disabled" to assertion-label
    perform assert-ok.
memory-cases.
    initialize px-memory-request px-memory-result
    move "clear" to px-mem-op
    call "praxo-memory" using px-memory-request px-memory-result
    move "put" to px-mem-op
    move "s1" to px-mem-session
    move 2 to px-mem-session-length
    move "m1" to px-mem-id
    move 2 to px-mem-id-length
    move "Alpha" to px-mem-content
    move 5 to px-mem-content-length
    move "2026-01-01T00:00:00Z" to px-mem-created
    call "praxo-memory" using px-memory-request px-memory-result
    move "s2" to px-mem-session
    move 2 to px-mem-session-length
    move "m2" to px-mem-id
    move 2 to px-mem-id-length
    move "alpha" to px-mem-content
    move 5 to px-mem-content-length
    move "2026-01-02T00:00:00Z" to px-mem-created
    call "praxo-memory" using px-memory-request px-memory-result
    move "search" to px-mem-op
    move "s2" to px-mem-session
    move 2 to px-mem-session-length
    move "alp" to px-mem-query
    move 3 to px-mem-query-length
    move 10 to px-mem-limit
    call "praxo-memory" using px-memory-request px-memory-result
    move 1 to assertion-ok
    if px-mem-count not = 1 or px-mem-res-id(1)(1:2) not = "m2"
        move 0 to assertion-ok
    end-if
    move "memory isolation substring" to assertion-label
    perform assert-ok.
plugin-cases.
    initialize px-plugin-request px-plugin-result
    move '{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0","kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},"protocol":"jsonrpc-2","capabilities":["a","b","a"],"permissions":{},"limits":{},"health":{},"isolation":"process"}'
        to px-plug-raw
    compute px-plug-length = function length(
        function trim(px-plug-raw trailing))
    call "praxo-plugin" using px-plugin-request px-plugin-result
    move 1 to assertion-ok
    if px-plug-valid not = 0 move 0 to assertion-ok end-if
    move "plugin nested field and duplicate" to assertion-label
    perform assert-ok.
middleware-cases.
    initialize px-middleware-request px-middleware-result
    move "pii" to px-mw-op
    move "a@b.com and c@d.com" to px-mw-text
    compute px-mw-text-length = function length(
        function trim(px-mw-text trailing))
    call "praxo-middleware" using px-middleware-request px-middleware-result
    move 1 to assertion-ok
    if px-mw-result not = "[REDACTED:email] and [REDACTED:email]"
        move 0 to assertion-ok
    end-if
    move "middleware multiple emails" to assertion-label
    perform assert-ok
    move "pii-json" to px-mw-op
    move '{"a":{"b":["x@example.com"]}}' to px-mw-text
    compute px-mw-text-length = function length(
        function trim(px-mw-text trailing))
    call "praxo-middleware" using px-middleware-request px-middleware-result
    move 1 to assertion-ok
    if px-mw-result not = '{"a":{"b":["[REDACTED:email]"]}}'
        move 0 to assertion-ok
    end-if
    move "middleware deep json pii" to assertion-label
    perform assert-ok
    initialize px-middleware-request px-middleware-result
    move spaces to px-mw-text
    move 1 to depth-pointer
    perform varying depth-index from 1 by 1
        until depth-index > 34
        string '{"a":' delimited by size into px-mw-text
            with pointer depth-pointer
        end-string
    end-perform
    string '"x@example.com"' delimited by size into px-mw-text
        with pointer depth-pointer
    end-string
    perform varying depth-index from 1 by 1
        until depth-index > 34
        string '}' delimited by size into px-mw-text
            with pointer depth-pointer
        end-string
    end-perform
    compute px-mw-text-length = depth-pointer - 1
    move "pii-json" to px-mw-op
    call "praxo-middleware" using px-middleware-request
        px-middleware-result
    move 1 to assertion-ok
    if px-mw-error not = "POLICY_ERROR"
        move 0 to assertion-ok
    end-if
    move "middleware json pii depth bound" to assertion-label
    perform assert-ok
    initialize px-middleware-request px-middleware-result
    move "call-limit" to px-mw-op
    move "iso-a" to px-mw-run
    move 1 to px-mw-model-limit
    move 0 to px-mw-tool-limit
    move "model" to px-mw-kind
    call "praxo-middleware" using px-middleware-request px-middleware-result
    move 1 to assertion-ok
    if px-mw-ok not = 1 or px-mw-error not = spaces
        move 0 to assertion-ok
    end-if
    move "middleware call limit first" to assertion-label
    perform assert-ok
    initialize px-middleware-result
    call "praxo-middleware" using px-middleware-request px-middleware-result
    move 1 to assertion-ok
    if px-mw-error not = "AGENT_MODEL_CALL_LIMIT"
        move 0 to assertion-ok
    end-if
    move "middleware call limit second" to assertion-label
    perform assert-ok
    move "iso-b" to px-mw-run
    initialize px-middleware-result
    call "praxo-middleware" using px-middleware-request px-middleware-result
    move 1 to assertion-ok
    if px-mw-ok not = 1 or px-mw-error not = spaces
        move 0 to assertion-ok
    end-if
    move "middleware call limit isolated run" to assertion-label
    perform assert-ok
    move "iso-a" to px-mw-run
    initialize px-middleware-result
    call "praxo-middleware" using px-middleware-request px-middleware-result
    move 1 to assertion-ok
    if px-mw-error not = "AGENT_MODEL_CALL_LIMIT"
        move 0 to assertion-ok
    end-if
    move "middleware call limit isolation preserved" to assertion-label
    perform assert-ok.
event-cases.
    initialize px-event-request px-event-result
    move "pii" to px-evt-op
    move 1 to px-evt-count
    move "a@b.com" to px-evt-events(1)
    call "praxo-event" using px-event-request px-event-result
    move 1 to assertion-ok
    if px-evt-error not = spaces or px-evt-delivered-count not = 1
        or px-evt-delivered(1) not = "[REDACTED:email]"
        or px-evt-events(1) not = "a@b.com"
        move 0 to assertion-ok
    end-if
    move "event pii redacted sink" to assertion-label
    perform assert-ok.
registry-cases.
    initialize px-registry-request px-registry-result
    move "register" to px-reg-op
    move "beta" to px-reg-name
    move 4 to px-reg-name-length
    move "Beta tool" to px-reg-description
    move 9 to px-reg-description-length
    move "beta-program" to px-reg-program
    move 12 to px-reg-program-length
    move "low" to px-reg-risk
    move 3 to px-reg-risk-length
    call "praxo-registry" using px-registry-request px-registry-result
    move 1 to assertion-ok
    if px-reg-error not = spaces move 0 to assertion-ok end-if
    move "registry register beta" to assertion-label
    perform assert-ok
    initialize px-registry-request px-registry-result
    move "register" to px-reg-op
    move "alpha" to px-reg-name
    move 5 to px-reg-name-length
    move "Alpha tool" to px-reg-description
    move 10 to px-reg-description-length
    move "alpha-program" to px-reg-program
    move 13 to px-reg-program-length
    move "high" to px-reg-risk
    move 4 to px-reg-risk-length
    call "praxo-registry" using px-registry-request px-registry-result
    move 1 to assertion-ok
    if px-reg-error not = spaces move 0 to assertion-ok end-if
    move "registry register alpha" to assertion-label
    perform assert-ok
    initialize px-registry-request px-registry-result
    move "list" to px-reg-op
    call "praxo-registry" using px-registry-request px-registry-result
    move 1 to assertion-ok
    if px-reg-count not = 2
        or px-reg-entry-name(1)(1:5) not = "alpha"
        or px-reg-entry-name(2)(1:4) not = "beta"
        move 0 to assertion-ok
    end-if
    move "registry list sorted" to assertion-label
    perform assert-ok
    initialize px-registry-request px-registry-result
    move "get" to px-reg-op
    move "alpha" to px-reg-name
    move 5 to px-reg-name-length
    call "praxo-registry" using px-registry-request px-registry-result
    move 1 to assertion-ok
    if px-reg-count not = 1
        or px-reg-entry-name(1)(1:5) not = "alpha"
        or px-reg-entry-program(1)(1:13) not = "alpha-program"
        move 0 to assertion-ok
    end-if
    move "registry get alpha" to assertion-label
    perform assert-ok
    initialize px-registry-request px-registry-result
    move "get" to px-reg-op
    move "missing" to px-reg-name
    move 7 to px-reg-name-length
    call "praxo-registry" using px-registry-request px-registry-result
    move 1 to assertion-ok
    if px-reg-error not = "TOOL_NOT_FOUND"
        move 0 to assertion-ok
    end-if
    move "registry missing" to assertion-label
    perform assert-ok
    initialize px-registry-request px-registry-result
    move "register" to px-reg-op
    move "beta" to px-reg-name
    move 4 to px-reg-name-length
    move "Beta two" to px-reg-description
    move 8 to px-reg-description-length
    move "beta-program" to px-reg-program
    move 12 to px-reg-program-length
    move "low" to px-reg-risk
    move 3 to px-reg-risk-length
    call "praxo-registry" using px-registry-request px-registry-result
    move "get" to px-reg-op
    move "beta" to px-reg-name
    move 4 to px-reg-name-length
    call "praxo-registry" using px-registry-request px-registry-result
    move 1 to assertion-ok
    if px-reg-count not = 1
        or px-reg-entry-description(1)(1:8) not = "Beta two"
        move 0 to assertion-ok
    end-if
    move "registry replace" to assertion-label
    perform assert-ok
    initialize px-registry-request px-registry-result
    move "register" to px-reg-op
    move "bad" to px-reg-name
    move 65 to px-reg-name-length
    call "praxo-registry" using px-registry-request px-registry-result
    move 1 to assertion-ok
    if px-reg-error not = "INVALID_REQUEST"
        move 0 to assertion-ok
    end-if
    move "registry invalid length" to assertion-label
    perform assert-ok.
assert-ok.
    if assertion-ok = 0
        add 1 to failures
        display "FAIL: " assertion-label
    end-if.
end program cobol-contract-tests.
