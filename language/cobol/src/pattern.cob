       >>source format free
identification division.
program-id. praxo-pattern-check recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "pattern.cpy".
procedure division using px-pattern-request px-pattern-result.
    call "praxo-pattern-engine" using px-pattern-request
        px-pattern-result
    goback.
end program praxo-pattern-check.
