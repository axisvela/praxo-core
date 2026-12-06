       >>source format free
identification division.
program-id. praxo-candidate-project recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "candidate.cpy".
procedure division using px-candidate-failure
    px-candidate-projection.
    initialize px-candidate-projection
    move px-cand-code to px-proj-code
    move px-cand-category to px-proj-category
    move px-cand-operation to px-proj-operation
    goback.
end program praxo-candidate-project.
