       >>source format free
identification division.
program-id. praxo-contract04-legacy recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
linkage section.
copy "contract04.cpy".
procedure division using px-c04-request px-c04-response.
    initialize px-c04-response
    move "0.3.0" to px-c04-expected-contract
    call "praxo-contract04-parse" using px-c04-request px-c04-response end-call
    if px-c04-diag-count > 0
        perform finish-result
        goback
    end-if
    call "praxo-contract04-schema" using px-c04-request px-c04-response end-call
    call "praxo-contract04-schema-extra" using px-c04-request px-c04-response end-call
    call "praxo-contract04-semantics" using px-c04-request px-c04-response end-call
    perform finish-result
    goback.

finish-result.
    if px-c04-diag-count > 0
        if px-c04-primary-code = spaces
            move px-c04-d-code(1) to px-c04-primary-code
            move px-c04-d-stage(1) to px-c04-primary-stage
        end-if
        move px-c04-primary-code to px-c04-status
    else
        move spaces to px-c04-primary-code
        move spaces to px-c04-status
        move "OK" to px-c04-status
    end-if.
end program praxo-contract04-legacy.
