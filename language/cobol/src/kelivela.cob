       >>source format free
identification division.
program-id. praxo-kelivela recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "kelivela-call.cpy".
copy "json.cpy".
01 ws-base pic x(512).
01 ws-base-length binary-long.
01 ws-origin-host pic x(512).
01 ws-origin-length binary-long.
01 ws-origin-position binary-long.
01 ws-origin-allowed pic 9.
01 ws-url pic x(2048).
01 ws-url-length binary-long.
01 ws-body pic x(32768).
01 ws-body-length binary-long.
01 ws-body-position binary-long.
01 ws-literal pic x(4096).
01 ws-piece-length binary-long.
01 ws-source pic x(16384).
01 ws-source-length binary-long.
01 ws-encoded pic x(32768).
01 ws-encoded-length binary-long.
01 ws-decoded pic x(16384).
01 ws-decoded-length binary-long.
01 ws-method pic x(8).
01 ws-key pic x(128).
01 ws-key-length binary-long.
01 ws-id pic x(128).
01 ws-id-length binary-long.
01 ws-state pic x(32).
01 ws-parent binary-long.
01 ws-find binary-long.
01 ws-found binary-long.
01 ws-value-node binary-long.
01 ws-attempt binary-long.
01 ws-char pic x.
01 ws-code binary-long.
01 ws-first binary-long.
01 ws-second binary-long.
01 ws-third binary-long.
01 ws-value binary-long.
01 ws-accumulator binary-long.
01 ws-bits binary-long.
01 ws-byte binary-long.
01 ws-out-position binary-long.
01 ws-in-position binary-long.
01 ws-number-text pic 9(9).
01 ws-alphabet-position binary-long.
01 ws-alphabet pic x(64)
    value "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".
01 ws-hex pic x(16) value "0123456789ABCDEF".
01 ws-failure pic x(64).
linkage section.
copy "kelivela.cpy".
01 px-status pic x(64).
procedure division using px-kelivela-options px-kelivela-result px-status.
    initialize px-kelivela-result
    move spaces to px-status
    move function trim(px-kelivela-endpoint) to ws-base
    compute ws-base-length = function length(
        function trim(px-kelivela-endpoint))
    perform until ws-base-length = 0
        if ws-base(ws-base-length:1) not = "/" exit perform end-if
        subtract 1 from ws-base-length
    end-perform
    if ws-base-length = 0
        or function trim(px-kelivela-token) = spaces
        or function trim(px-kelivela-template-id) = spaces
        or function trim(px-kelivela-template-version) = spaces
        move "KELIVELA_INVALID_CONFIG" to px-status
        goback
    end-if
    if ws-base-length < 8
        move "KELIVELA_INVALID_CONFIG" to px-status
        goback
    end-if
    perform check-origin-allowlist
    if px-status not = spaces goback end-if
    if function trim(px-kelivela-transport-program) = spaces
        move "KELIVELA_INVALID_CONFIG" to px-status
        goback
    end-if
    evaluate function trim(px-kelivela-operation)
        when "OPEN" perform open-sandbox
        when "ATTACH" perform attach-sandbox
        when "READ" perform read-file
        when "WRITE" perform write-file
        when "LIST" perform list-entries
        when "DELETE" perform delete-file
        when "EXECUTE" perform execute-command
        when "CLOSE" perform close-sandbox
        when other move "KELIVELA_INVALID_ARGUMENT" to px-status
    end-evaluate
    goback.
copy "kelivela-body.cpy".
check-origin-allowlist.
    move 0 to ws-origin-allowed
    if ws-base-length > 8 and ws-base(1:8) = "https://"
        if ws-base(9:1) not = "/" and ws-base(9:1) not = ":"
            move 1 to ws-origin-allowed
        end-if
    end-if
    if ws-origin-allowed = 0
        and ws-base-length > 7
        and ws-base(1:7) = "http://"
        perform extract-origin-host
        if ws-origin-length > 0
            inspect ws-origin-host(1:ws-origin-length) converting
                "ABCDEFGHIJKLMNOPQRSTUVWXYZ" to
                "abcdefghijklmnopqrstuvwxyz"
            if ws-origin-host(1:ws-origin-length) = "localhost"
                move 1 to ws-origin-allowed
            else
                if ws-origin-length > 4
                    and ws-origin-host(1:4) = "127."
                    move 1 to ws-origin-allowed
                    perform validate-loopback-address
                end-if
            end-if
        end-if
    end-if
    if ws-origin-allowed = 0
        move "KELIVELA_INVALID_CONFIG" to px-status
    end-if.
extract-origin-host.
    move spaces to ws-origin-host
    move 0 to ws-origin-length
    move 8 to ws-origin-position
    perform until ws-origin-position > ws-base-length
        if ws-base(ws-origin-position:1) = "/"
            or ws-base(ws-origin-position:1) = ":"
            or ws-base(ws-origin-position:1) = "?"
            or ws-base(ws-origin-position:1) = "#"
            exit perform
        end-if
        add 1 to ws-origin-length
        move ws-base(ws-origin-position:1)
            to ws-origin-host(ws-origin-length:1)
        add 1 to ws-origin-position
    end-perform.
validate-loopback-address.
    perform varying ws-origin-position from 5 by 1
        until ws-origin-position > ws-origin-length
        if ws-origin-host(ws-origin-position:1) < "0"
            or > "9"
            if ws-origin-host(ws-origin-position:1) not = "."
                move 0 to ws-origin-allowed
            end-if
        end-if
    end-perform.
end program praxo-kelivela.
