       >>source format free
identification division.
program-id. praxo-contract04-validate recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "contract04.cpy".
procedure division using px-c04-request px-c04-response.
    call "praxo-contract04-parse" using px-c04-request px-c04-response
    end-call
    if px-c04-diag-count > 0 goback end-if
    call "praxo-contract04-schema" using px-c04-request px-c04-response
    end-call
    call "praxo-contract04-schema-extra" using px-c04-request px-c04-response
    end-call
    call "praxo-contract04-semantics" using px-c04-request px-c04-response
    end-call
    goback.
end program praxo-contract04-validate.
