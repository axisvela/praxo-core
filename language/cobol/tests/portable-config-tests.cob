       >>source format free
       identification division.
       program-id. portable-config-tests.
       environment division.
       configuration section.
       repository. function all intrinsic.
       data division.
       working-storage section.
       copy "portable-config.cpy".
       01 failures binary-long value 0.
       01 ws-expect-status binary-long.
       01 ws-expect-code pic x(32).
       01 ws-case-label pic x(64).
       procedure division.
       main-logic.
           perform test-valid
           perform test-extension
           perform test-cases
           if failures not = 0
               display "FAIL: COBOL portable config assertions=" failures
               move 1 to return-code
           else
               display "COBOL portable config tests passed"
               move 0 to return-code
           end-if
           goback.
       test-valid.
           initialize px-pc-request px-pc-response
           move "LOAD" to px-pc-operation
           move '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move spaces to px-pc-known-program
           call "praxo-portable-config" using px-pc-request
               px-pc-response
           if px-pc-status not = 0
               add 1 to failures
               display "FAIL valid status " px-pc-status
               exit paragraph
           end-if
           if function trim(px-pc-model-id) not = "openai:gpt-5"
               add 1 to failures
               display "FAIL model id " function trim(px-pc-model-id)
           end-if
           if function trim(px-pc-log-level) not = "info"
               add 1 to failures
               display "FAIL log level " function trim(px-pc-log-level)
           end-if
           if function trim(px-pc-profile-mode) not = "react"
               add 1 to failures
               display "FAIL profile mode " function trim(px-pc-profile-mode)
           end-if
           move "ALLOWS" to px-pc-operation
           move "catalog.lookup" to px-pc-tool-name
           call "praxo-portable-config" using px-pc-request
               px-pc-response
           if px-pc-allowed not = "Y"
               add 1 to failures
               display "FAIL allows declared tool"
           end-if
           move "catalog.delete" to px-pc-tool-name
           call "praxo-portable-config" using px-pc-request
               px-pc-response
           if px-pc-allowed not = "N"
               add 1 to failures
               display "FAIL denies undeclared tool"
           end-if.
       test-extension.
           initialize px-pc-request px-pc-response
           move "VALIDATE" to px-pc-operation
           move '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move "accepts-demo" to px-pc-known-program
           move 0 to ws-expect-status
           move spaces to ws-expect-code
           move "extension accepted" to ws-case-label
           perform run-case
           move spaces to px-pc-known-program
           move 3 to ws-expect-status
           move "INVALID_SEMANTICS" to ws-expect-code
           move "extension unhandled" to ws-case-label
           perform run-case.
       test-cases.
           move "VALIDATE" to px-pc-operation
           move spaces to px-pc-known-program
           move '{"localId":"a"}x' to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move 1 to ws-expect-status
           move "INVALID_JSON" to ws-expect-code
           move "trailing content" to ws-case-label
           perform run-case
           move '{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move 1 to ws-expect-status
           move "INVALID_JSON" to ws-expect-code
           move "duplicate keys" to ws-case-label
           perform run-case
           move '{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move 2 to ws-expect-status
           move "INVALID_SCHEMA" to ws-expect-code
           move "missing localId" to ws-case-label
           perform run-case
           move '{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move 2 to ws-expect-status
           move "INVALID_SCHEMA" to ws-expect-code
           move "bad tool name" to ws-case-label
           perform run-case
           move '{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move 2 to ws-expect-status
           move "INVALID_SCHEMA" to ws-expect-code
           move "duplicate tools" to ws-case-label
           perform run-case
           move '{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move 3 to ws-expect-status
           move "INVALID_SEMANTICS" to ws-expect-code
           move "identity collision" to ws-case-label
           perform run-case
           move '{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}'
               to px-pc-text
           compute px-pc-text-length = length(trim(px-pc-text trailing))
           move "accepts-demo" to px-pc-known-program
           move 2 to ws-expect-status
           move "INVALID_SCHEMA" to ws-expect-code
           move "malformed extension" to ws-case-label
           perform run-case.
       run-case.
           call "praxo-portable-config" using px-pc-request
               px-pc-response
           if px-pc-status not = ws-expect-status
               add 1 to failures
               display "FAIL " function trim(ws-case-label)
                   " status=" px-pc-status " code="
                   function trim(px-pc-code)
               exit paragraph
           end-if
           if function trim(px-pc-code)
               not = function trim(ws-expect-code)
               add 1 to failures
               display "FAIL " function trim(ws-case-label)
                   " code=" function trim(px-pc-code)
           end-if.
       end program portable-config-tests.
       identification division.
       program-id. accepts-demo.
       data division.
       linkage section.
       01 ws-identifier pic x(256).
       01 ws-result pic x.
       procedure division using ws-identifier ws-result.
           if function trim(ws-identifier) = "acme.demo.v1"
               move "Y" to ws-result
           else
               move "N" to ws-result
           end-if
           goback.
       end program accepts-demo.
