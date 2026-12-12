       >>source format free
       identification division.
       program-id. praxo-portable-config recursive.
       environment division.
       configuration section.
       repository. function all intrinsic.
       data division.
       working-storage section.
       78 pc-ok value 0.
       78 pc-invalid-json value 1.
       78 pc-invalid-schema value 2.
       78 pc-invalid-semantics value 3.
       01 ws-status binary-long.
       01 ws-ok binary-long.
       01 ws-dup binary-long.
       01 ws-i binary-long.
       01 ws-j binary-long.
       01 ws-k binary-long.
       01 ws-m binary-long.
       01 ws-n binary-long.
       01 ws-p binary-long.
       01 ws-parent binary-long.
       01 ws-key pic x(64).
       01 ws-value-node binary-long.
       01 ws-found binary-long.
       01 ws-text pic x(2048).
       01 ws-length binary-long.
       01 ws-char pic x.
       01 ws-version binary-long.
       01 ws-dot binary-long.
       01 ws-start binary-long.
       01 ws-seg-length binary-long.
       01 ws-segment pic x(256).
       01 ws-seg-ok binary-long.
       01 ws-fail-path pic x(64).
       01 ws-allowed.
          05 ws-allowed-count binary-long.
          05 ws-allowed-name occurs 12 times pic x(64).
       01 ws-enum.
          05 ws-enum-count binary-long.
          05 ws-enum-name occurs 6 times pic x(64).
       01 ws-identifier pic x(256).
       01 ws-known-result pic x.
       01 ws-program-name pic x(32).
       01 ws-required binary-long.
       01 ws-name-a pic x(2048).
       01 ws-name-b pic x(2048).
       01 ws-length-a binary-long.
       01 ws-length-b binary-long.
       01 ws-app-node binary-long.
       01 ws-model-node binary-long.
       01 ws-tools-node binary-long.
       01 ws-tool-node binary-long.
       01 ws-servers-node binary-long.
       01 ws-ext-node binary-long.
       01 ws-fields-node binary-long.
       local-storage section.
       copy "json.cpy".
       linkage section.
       copy "portable-config.cpy".
       procedure division using px-pc-request px-pc-response.
       main-logic.
           perform reset-report
           evaluate px-pc-operation
               when "VALIDATE"
                   perform validate-text
               when "LOAD"
                   perform load-operation
               when "ALLOWS"
                   perform check-allows
               when other
                   move pc-invalid-schema to ws-status
                   move "INVALID_SCHEMA" to px-pc-code
                   move "config" to px-pc-path
           end-evaluate
           move ws-status to px-pc-status
           goback.
       reset-report.
           move spaces to px-pc-code px-pc-path
           move "N" to px-pc-allowed.
       validate-text.
           move pc-ok to ws-status
           move spaces to px-pc-code px-pc-path ws-fail-path
           move px-pc-text to px-json-text
           move px-pc-text-length to px-json-length
           move spaces to px-json-error
           call "praxo-json-parse" using px-json-input px-json-document
               px-json-error
           if px-json-error not = spaces
               move pc-invalid-json to ws-status
               move "INVALID_JSON" to px-pc-code
               move "config" to px-pc-path
               exit paragraph
           end-if
           perform check-duplicates
           if ws-dup = 1
               move pc-invalid-json to ws-status
               move "INVALID_JSON" to px-pc-code
               move "config" to px-pc-path
               exit paragraph
           end-if
           perform schema-root
           if ws-status not = pc-ok exit paragraph end-if
           perform semantics-tools
           if ws-status not = pc-ok exit paragraph end-if
           perform semantics-identity
           if ws-status not = pc-ok exit paragraph end-if
           perform semantics-extensions.
       check-duplicates.
           move 0 to ws-dup
           perform varying ws-i from 1 by 1 until ws-i > px-json-count
               if px-json-kind(ws-i) not = 'K' exit perform cycle end-if
               perform varying ws-j from 1 by 1 until ws-j >= ws-i
                   if px-json-kind(ws-j) = 'K'
                       and px-json-parent(ws-j) = px-json-parent(ws-i)
                       and function trim(px-json-value(ws-j))
                           = function trim(px-json-value(ws-i))
                       move 1 to ws-dup
                       exit perform
                   end-if
               end-perform
               if ws-dup = 1 exit perform end-if
           end-perform.
       find-field.
           move 0 to ws-found ws-value-node
           perform varying ws-k from 1 by 1 until ws-k > px-json-count
               if px-json-parent(ws-k) = ws-parent
                   and px-json-kind(ws-k) = 'K'
                   and function trim(px-json-value(ws-k)) = ws-key
                   move 1 to ws-found
                   compute ws-value-node = ws-k + 1
                   exit perform
               end-if
           end-perform.
       load-value-text.
           move spaces to ws-text
           move 0 to ws-length
           if ws-value-node < 1 or > px-json-count goback end-if
           move px-json-value-length(ws-value-node) to ws-length
           if ws-length > 2048 move 2048 to ws-length end-if
           move px-json-value(ws-value-node) to ws-text.
       only-keys.
           move 1 to ws-ok
           perform varying ws-m from 1 by 1 until ws-m > px-json-count
               if px-json-parent(ws-m) = ws-parent
                   and px-json-kind(ws-m) = 'K'
                   move 0 to ws-found
                   perform varying ws-p from 1 by 1
                       until ws-p > ws-allowed-count
                       if function trim(ws-allowed-name(ws-p))
                           = function trim(px-json-value(ws-m))
                           move 1 to ws-found
                           exit perform
                       end-if
                   end-perform
                   if ws-found = 0
                       move 0 to ws-ok
                       exit perform
                   end-if
               end-if
           end-perform.
       fail-schema.
           move pc-invalid-schema to ws-status
           move "INVALID_SCHEMA" to px-pc-code
           move ws-fail-path to px-pc-path.
       fail-semantics.
           move pc-invalid-semantics to ws-status
           move "INVALID_SEMANTICS" to px-pc-code
           move ws-fail-path to px-pc-path.
       token-text.
           move 1 to ws-ok
           if ws-length < 1
               move 0 to ws-ok
               exit paragraph
           end-if
           if ws-text(1:1) = space or x"09" or x"0a" or x"0d"
               move 0 to ws-ok
           end-if
           if ws-text(ws-length:1) = space or x"09" or x"0a" or x"0d"
               move 0 to ws-ok
           end-if.
       ident-segment.
           move 1 to ws-seg-ok
           if ws-seg-length < 1
               move 0 to ws-seg-ok
               exit paragraph
           end-if
           perform varying ws-k from 1 by 1 until ws-k > ws-seg-length
               move ws-segment(ws-k:1) to ws-char
               if not (ws-char >= 'a' and <= 'z'
                   or ws-char >= 'A' and <= 'Z'
                   or ws-char >= '0' and <= '9' or ws-char = '_')
                   move 0 to ws-seg-ok
                   exit perform
               end-if
           end-perform.
       id-text.
           move 0 to ws-ok ws-version
           if ws-length < 3 exit paragraph end-if
           compute ws-dot = ws-length - 2
           perform varying ws-n from 1 by 1 until ws-n > ws-dot
               if ws-text(ws-n:1) = '.'
                   and ws-text(ws-n + 1:1) = 'v'
                   and ws-text(ws-n + 2:1) >= '0'
                   and ws-text(ws-n + 2:1) <= '9'
                   move ws-n to ws-version
               end-if
           end-perform
           if ws-version <= 1 exit paragraph end-if
           move 0 to ws-dot
           perform varying ws-n from 1 by 1 until ws-n > ws-length
               if ws-text(ws-n:1) = '.' and ws-dot = 0 move ws-n to ws-dot end-if
           end-perform
           if ws-dot = 0 or ws-dot >= ws-version exit paragraph end-if
           compute ws-start = ws-version + 2
           perform varying ws-n from ws-start by 1
               until ws-n > ws-length
               if ws-text(ws-n:1) < '0' or > '9' exit paragraph end-if
           end-perform
           move 1 to ws-start
           perform varying ws-n from 1 by 1 until ws-n > ws-version
               if ws-n = ws-version or ws-text(ws-n:1) = '.'
                   compute ws-seg-length = ws-n - ws-start
                   if ws-seg-length < 1 exit paragraph end-if
                   move ws-text(ws-start:ws-seg-length) to ws-segment
                   perform ident-segment
                   if ws-seg-ok = 0 exit paragraph end-if
                   compute ws-start = ws-n + 1
               end-if
           end-perform
           move 1 to ws-ok.
       model-text.
           move 0 to ws-ok
           if ws-length < 1 exit paragraph end-if
           move ws-text(1:1) to ws-char
           if not (ws-char >= 'a' and <= 'z' or ws-char >= 'A' and <= 'Z'
               or ws-char >= '0' and <= '9')
               exit paragraph
           end-if
           perform varying ws-n from 2 by 1 until ws-n > ws-length
               move ws-text(ws-n:1) to ws-char
               if not (ws-char >= 'a' and <= 'z' or ws-char >= 'A' and <= 'Z'
                   or ws-char >= '0' and <= '9' or ws-char = '.'
                   or ws-char = '_' or ws-char = ':' or ws-char = '/'
                   or ws-char = '-')
                   exit paragraph
               end-if
           end-perform
           move 1 to ws-ok.
       tool-text.
           move 0 to ws-ok
           if ws-length < 1 exit paragraph end-if
           perform varying ws-n from 1 by 1 until ws-n > ws-length
               move ws-text(ws-n:1) to ws-char
               if not (ws-char >= 'a' and <= 'z' or ws-char >= 'A' and <= 'Z'
                   or ws-char >= '0' and <= '9' or ws-char = '_'
                   or ws-char = '.' or ws-char = ':' or ws-char = '-')
                   exit paragraph
               end-if
           end-perform
           move 1 to ws-ok.
       enum-value.
           move 0 to ws-ok
           if ws-value-node < 1 or > px-json-count exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'S' exit paragraph end-if
           perform varying ws-n from 1 by 1 until ws-n > ws-enum-count
               if px-json-value-length(ws-value-node)
                   = function length(function trim(ws-enum-name(ws-n)))
                   and px-json-value(ws-value-node)
                       (1:px-json-value-length(ws-value-node))
                       = function trim(ws-enum-name(ws-n))
                   move 1 to ws-ok
                   exit perform
               end-if
           end-perform.
       schema-root.
           if px-json-count < 1 or px-json-kind(1) not = 'O'
               move "config" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move 10 to ws-allowed-count
           move "localId" to ws-allowed-name(1)
           move "core_config_version" to ws-allowed-name(2)
           move "app" to ws-allowed-name(3)
           move "model" to ws-allowed-name(4)
           move "tools" to ws-allowed-name(5)
           move "policy" to ws-allowed-name(6)
           move "mcp_servers" to ws-allowed-name(7)
           move "observability" to ws-allowed-name(8)
           move "extensions" to ws-allowed-name(9)
           move "profile" to ws-allowed-name(10)
           move 1 to ws-parent
           perform only-keys
           if ws-ok = 0
               move "config" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move 1 to ws-parent
           move "localId" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'S'
               move "localId" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           perform load-value-text
           perform token-text
           if ws-ok = 0
               move "localId" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move 1 to ws-parent
           move "core_config_version" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'S'
               move "core_config_version" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           if px-json-value-length(ws-value-node) not = 3
               or px-json-value(ws-value-node)(1:3) not = '1.0'
               move "core_config_version" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           perform schema-app
           if ws-status not = pc-ok exit paragraph end-if
           perform schema-model
           if ws-status not = pc-ok exit paragraph end-if
           perform schema-tools
           if ws-status not = pc-ok exit paragraph end-if
           perform schema-mcp
           if ws-status not = pc-ok exit paragraph end-if
           perform schema-policy
           if ws-status not = pc-ok exit paragraph end-if
           perform schema-observability
           if ws-status not = pc-ok exit paragraph end-if
           perform schema-profile
           if ws-status not = pc-ok exit paragraph end-if
           perform schema-extensions.
       schema-app.
           move 1 to ws-parent
           move "app" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'O'
               move "app" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-app-node
           move ws-app-node to ws-parent
           move 2 to ws-allowed-count
           move "name" to ws-allowed-name(1)
           move "description" to ws-allowed-name(2)
           perform only-keys
           if ws-ok = 0
               move "app" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-app-node to ws-parent
           move "name" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'S'
               move "app.name" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           perform load-value-text
           perform token-text
           if ws-ok = 0
               move "app.name" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-app-node to ws-parent
           move "description" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) not = 'S'
               move "app.description" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if.
       schema-model.
           move 1 to ws-parent
           move "model" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'O'
               move "model" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-model-node
           move ws-model-node to ws-parent
           move 2 to ws-allowed-count
           move "id" to ws-allowed-name(1)
           move "params" to ws-allowed-name(2)
           perform only-keys
           if ws-ok = 0
               move "model" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-model-node to ws-parent
           move "id" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'S'
               move "model.id" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           perform load-value-text
           perform model-text
           if ws-ok = 0
               move "model.id" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-model-node to ws-parent
           move "params" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'O'
               move "model.params" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-fields-node
           perform varying ws-i from 1 by 1 until ws-i > px-json-count
               if px-json-parent(ws-i) = ws-fields-node
                   and px-json-kind(ws-i) not = 'K'
                   if px-json-kind(ws-i) = 'O' or 'A' or 'Z'
                       move "model.params" to ws-fail-path
                       perform fail-schema
                       exit paragraph
                   end-if
               end-if
           end-perform.
       schema-tools.
           move 1 to ws-parent
           move "tools" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'A'
               move "tools" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-tools-node
           perform varying ws-i from 1 by 1 until ws-i > px-json-count
               if px-json-parent(ws-i) = ws-tools-node
                   and px-json-kind(ws-i) not = 'K'
                   move ws-i to ws-tool-node
                   perform schema-tool
                   if ws-status not = pc-ok exit paragraph end-if
               end-if
           end-perform.
       schema-tool.
           move 4 to ws-allowed-count
           move "name" to ws-allowed-name(1)
           move "description" to ws-allowed-name(2)
           move "inputSchema" to ws-allowed-name(3)
           move "approval" to ws-allowed-name(4)
           move ws-tool-node to ws-parent
           perform only-keys
           if ws-ok = 0
               move "tools" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-tool-node to ws-parent
           move "name" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'S'
               move "tools[].name" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           perform load-value-text
           perform tool-text
           if ws-ok = 0
               move "tools[].name" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-tool-node to ws-parent
           move "description" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) not = 'S'
               move "tools[].description" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-tool-node to ws-parent
           move "inputSchema" to ws-key
           perform find-field
           if ws-found = 1
               and not (px-json-kind(ws-value-node) = 'O'
                   or px-json-kind(ws-value-node) = 'A'
                   or px-json-kind(ws-value-node) = 'T'
                   or px-json-kind(ws-value-node) = 'F')
               move "tools[].inputSchema" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-tool-node to ws-parent
           move "approval" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) not = 'O'
               move "tools[].approval" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if.
       schema-mcp.
           move 1 to ws-parent
           move "mcp_servers" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'O'
               move "mcp_servers" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-servers-node
           perform varying ws-i from 1 by 1 until ws-i > px-json-count
               if px-json-parent(ws-i) = ws-servers-node
                   and px-json-kind(ws-i) not = 'K'
                   move ws-i to ws-fields-node
                   perform schema-server
                   if ws-status not = pc-ok exit paragraph end-if
               end-if
           end-perform.
       schema-server.
           move 2 to ws-allowed-count
           move "ref" to ws-allowed-name(1)
           move "transport" to ws-allowed-name(2)
           move ws-fields-node to ws-parent
           perform only-keys
           if ws-ok = 0
               move "mcp_servers" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-fields-node to ws-parent
           move "ref" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'S'
               move "mcp_servers[].ref" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           perform load-value-text
           perform token-text
           if ws-ok = 0
               move "mcp_servers[].ref" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-fields-node to ws-parent
           move "transport" to ws-key
           perform find-field
           if ws-found = 1
               move 3 to ws-enum-count
               move "stdio" to ws-enum-name(1)
               move "http" to ws-enum-name(2)
               move "sse" to ws-enum-name(3)
               perform enum-value
               if ws-ok = 0
                   move "mcp_servers[].transport" to ws-fail-path
                   perform fail-schema
                   exit paragraph
               end-if
           end-if.
       schema-policy.
           move 1 to ws-parent
           move "policy" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'O'
               move "policy" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-fields-node
           move ws-fields-node to ws-parent
           move 1 to ws-allowed-count
           move "file" to ws-allowed-name(1)
           perform only-keys
           if ws-ok = 0
               move "policy" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-fields-node to ws-parent
           move "file" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) not = 'S'
               move "policy.file" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if.
       schema-observability.
           move 1 to ws-parent
           move "observability" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'O'
               move "observability" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-fields-node
           move ws-fields-node to ws-parent
           move 1 to ws-allowed-count
           move "log_level" to ws-allowed-name(1)
           perform only-keys
           if ws-ok = 0
               move "observability" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-fields-node to ws-parent
           move "log_level" to ws-key
           perform find-field
           if ws-found = 1
               move 4 to ws-enum-count
               move "debug" to ws-enum-name(1)
               move "info" to ws-enum-name(2)
               move "warn" to ws-enum-name(3)
               move "error" to ws-enum-name(4)
               perform enum-value
               if ws-ok = 0
                   move "observability.log_level" to ws-fail-path
                   perform fail-schema
                   exit paragraph
               end-if
           end-if.
       schema-profile.
           move 1 to ws-parent
           move "profile" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'O'
               move "profile" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-fields-node
           move ws-fields-node to ws-parent
           move 2 to ws-allowed-count
           move "mode" to ws-allowed-name(1)
           move "effort" to ws-allowed-name(2)
           perform only-keys
           if ws-ok = 0
               move "profile" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-fields-node to ws-parent
           move "mode" to ws-key
           perform find-field
           if ws-found = 1
               move 3 to ws-enum-count
               move "neutral" to ws-enum-name(1)
               move "react" to ws-enum-name(2)
               move "reflexion" to ws-enum-name(3)
               perform enum-value
               if ws-ok = 0
                   move "profile.mode" to ws-fail-path
                   perform fail-schema
                   exit paragraph
               end-if
           end-if
           move ws-fields-node to ws-parent
           move "effort" to ws-key
           perform find-field
           if ws-found = 1
               move 3 to ws-enum-count
               move "low" to ws-enum-name(1)
               move "medium" to ws-enum-name(2)
               move "high" to ws-enum-name(3)
               perform enum-value
               if ws-ok = 0
                   move "profile.effort" to ws-fail-path
                   perform fail-schema
                   exit paragraph
               end-if
           end-if.
       schema-extensions.
           move 1 to ws-parent
           move "extensions" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if px-json-kind(ws-value-node) not = 'A'
               move "extensions" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-value-node to ws-fields-node
           perform varying ws-i from 1 by 1 until ws-i > px-json-count
               if px-json-parent(ws-i) = ws-fields-node
                   and px-json-kind(ws-i) not = 'K'
                   move ws-i to ws-ext-node
                   perform schema-extension
                   if ws-status not = pc-ok exit paragraph end-if
               end-if
           end-perform.
       schema-extension.
           move 3 to ws-allowed-count
           move "id" to ws-allowed-name(1)
           move "required" to ws-allowed-name(2)
           move "config" to ws-allowed-name(3)
           move ws-ext-node to ws-parent
           perform only-keys
           if ws-ok = 0
               move "extensions" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-ext-node to ws-parent
           move "id" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'S'
               move "extensions[].id" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           perform load-value-text
           perform id-text
           if ws-ok = 0
               move "extensions[].id" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if
           move ws-ext-node to ws-parent
           move "required" to ws-key
           perform find-field
           if ws-found = 1
               and not (px-json-kind(ws-value-node) = 'T'
                   or px-json-kind(ws-value-node) = 'F')
               move "extensions[].required" to ws-fail-path
               perform fail-schema
               exit paragraph
           end-if.
       semantics-tools.
           move 1 to ws-parent
           move "tools" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'A'
               exit paragraph
           end-if
           move ws-value-node to ws-tools-node
           perform varying ws-i from 1 by 1 until ws-i > px-json-count
               if px-json-parent(ws-i) = ws-tools-node
                   and px-json-kind(ws-i) not = 'K'
                   move ws-i to ws-tool-node
                   perform find-tool-name
                   perform varying ws-j from 1 by 1 until ws-j >= ws-i
                       if px-json-parent(ws-j) = ws-tools-node
                           and px-json-kind(ws-j) not = 'K'
                           move ws-j to ws-parent
                           move "name" to ws-key
                           perform find-field
                           if ws-found = 1
                               and ws-length-a = px-json-value-length(ws-value-node)
                               and ws-name-a = px-json-value(ws-value-node)
                               move "tools[].name" to ws-fail-path
                               perform fail-schema
                               exit paragraph
                           end-if
                       end-if
                   end-perform
               end-if
           end-perform.
       find-tool-name.
           move ws-tool-node to ws-parent
           move "name" to ws-key
           perform find-field
           move spaces to ws-name-a
           move 0 to ws-length-a
           if ws-found = 1
               move px-json-value(ws-value-node) to ws-name-a
               move px-json-value-length(ws-value-node) to ws-length-a
           end-if.
       semantics-identity.
           move 1 to ws-parent
           move "app" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'O'
               exit paragraph
           end-if
           move ws-value-node to ws-app-node
           move ws-app-node to ws-parent
           move "name" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           move px-json-value(ws-value-node) to ws-name-a
           move px-json-value-length(ws-value-node) to ws-length-a
           move 1 to ws-parent
           move "localId" to ws-key
           perform find-field
           if ws-found = 0 exit paragraph end-if
           if ws-length-a = px-json-value-length(ws-value-node)
               and ws-name-a = px-json-value(ws-value-node)
               move "app.name" to ws-fail-path
               perform fail-semantics
           end-if.
       semantics-extensions.
           move 1 to ws-parent
           move "extensions" to ws-key
           perform find-field
           if ws-found = 0 or px-json-kind(ws-value-node) not = 'A'
               exit paragraph
           end-if
           move ws-value-node to ws-fields-node
           perform varying ws-i from 1 by 1 until ws-i > px-json-count
               if px-json-parent(ws-i) = ws-fields-node
                   and px-json-kind(ws-i) not = 'K'
                   move ws-i to ws-ext-node
                   perform extension-rules
                   if ws-status not = pc-ok exit paragraph end-if
               end-if
           end-perform.
       extension-rules.
           move ws-ext-node to ws-parent
           move "id" to ws-key
           perform find-field
           move spaces to ws-name-a ws-identifier
           move 0 to ws-length-a
           if ws-found = 1
               move px-json-value(ws-value-node) to ws-name-a
               move px-json-value-length(ws-value-node) to ws-length-a
               move px-json-value(ws-value-node) to ws-identifier
           end-if
           move ws-fields-node to ws-parent
           perform varying ws-j from 1 by 1 until ws-j >= ws-i
               if px-json-parent(ws-j) = ws-fields-node
                   and px-json-kind(ws-j) not = 'K'
                   move ws-j to ws-parent
                   move "id" to ws-key
                   perform find-field
                   if ws-found = 1
                       and ws-length-a = px-json-value-length(ws-value-node)
                       and ws-name-a = px-json-value(ws-value-node)
                       move "extensions[].id" to ws-fail-path
                       perform fail-semantics
                       exit paragraph
                   end-if
               end-if
           end-perform
           move 1 to ws-required
           move ws-ext-node to ws-parent
           move "required" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) = 'F'
               move 0 to ws-required
           end-if
           if ws-required = 1
               move 0 to ws-found
               move spaces to ws-known-result
               if function trim(px-pc-known-program) not = spaces
                   move function trim(px-pc-known-program) to ws-program-name
                   call ws-program-name using ws-identifier ws-known-result
               end-if
               if ws-known-result not = 'Y'
                   move "extensions[].id" to ws-fail-path
                   perform fail-semantics
               end-if
           end-if.
       load-operation.
           move 0 to px-pc-tool-count
           perform validate-text
           if ws-status not = pc-ok exit paragraph end-if
           move spaces to px-pc-local-id px-pc-app-name px-pc-app-description
               px-pc-model-id px-pc-log-level px-pc-profile-mode
               px-pc-profile-effort
           move 1 to ws-parent
           move "localId" to ws-key
           perform find-field
           if ws-found = 1 move px-json-value(ws-value-node) to px-pc-local-id
           end-if
           move 1 to ws-parent
           move "app" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) = 'O'
               move ws-value-node to ws-app-node
               move ws-app-node to ws-parent
               move "name" to ws-key
               perform find-field
               if ws-found = 1
                   move px-json-value(ws-value-node) to px-pc-app-name
               end-if
               move ws-app-node to ws-parent
               move "description" to ws-key
               perform find-field
               if ws-found = 1
                   move px-json-value(ws-value-node)
                       to px-pc-app-description
               end-if
           end-if
           move 1 to ws-parent
           move "model" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) = 'O'
               move ws-value-node to ws-model-node
               move ws-model-node to ws-parent
               move "id" to ws-key
               perform find-field
               if ws-found = 1
                   move px-json-value(ws-value-node) to px-pc-model-id
               end-if
           end-if
           move 1 to ws-parent
           move "observability" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) = 'O'
               move ws-value-node to ws-fields-node
               move ws-fields-node to ws-parent
               move "log_level" to ws-key
               perform find-field
               if ws-found = 1
                   move px-json-value(ws-value-node) to px-pc-log-level
               end-if
           end-if
           move 1 to ws-parent
           move "profile" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) = 'O'
               move ws-value-node to ws-fields-node
               move ws-fields-node to ws-parent
               move "mode" to ws-key
               perform find-field
               if ws-found = 1
                   move px-json-value(ws-value-node) to px-pc-profile-mode
               end-if
               move ws-fields-node to ws-parent
               move "effort" to ws-key
               perform find-field
               if ws-found = 1
                   move px-json-value(ws-value-node)
                       to px-pc-profile-effort
               end-if
           end-if
           move 1 to ws-parent
           move "tools" to ws-key
           perform find-field
           if ws-found = 1 and px-json-kind(ws-value-node) = 'A'
               move ws-value-node to ws-tools-node
               perform varying ws-i from 1 by 1 until ws-i > px-json-count
                   if px-json-parent(ws-i) = ws-tools-node
                       and px-json-kind(ws-i) not = 'K'
                       move ws-i to ws-tool-node
                       move ws-tool-node to ws-parent
                       move "name" to ws-key
                       perform find-field
                       if ws-found = 1
                           and px-pc-tool-count < 64
                           add 1 to px-pc-tool-count
                           move px-json-value(ws-value-node)
                               to px-pc-tool(px-pc-tool-count)
                       end-if
                   end-if
               end-perform
           end-if.
       check-allows.
           move "N" to px-pc-allowed
           perform varying ws-i from 1 by 1
               until ws-i > px-pc-tool-count
               if function trim(px-pc-tool(ws-i))
                   = function trim(px-pc-tool-name)
                   move "Y" to px-pc-allowed
                   exit perform
               end-if
           end-perform.
       end program praxo-portable-config.
