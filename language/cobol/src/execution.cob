       >>source format free
identification division.
program-id. praxo-execution-outcome recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 certainty-valid pic 9.
linkage section.
copy "execution.cpy".
procedure division using px-execution-outcome-request
    px-execution-outcome.
    initialize px-execution-outcome
    move px-eor-state to px-out-state
    move px-eor-reason to px-out-reason
    move 0 to certainty-valid
    if px-eor-certainty = "committed"
        or px-eor-certainty = "no-effect"
        or px-eor-certainty = "unknown"
        move 1 to certainty-valid
    end-if
    if certainty-valid = 1
        move px-eor-certainty to px-out-effect-certainty
        move 1 to px-out-valid
    else
        move "unknown" to px-out-effect-certainty
    end-if
    move 0 to px-out-retry-authorized
    if px-eor-effect-verified = 1
        and px-eor-retry-safe = 1
        and px-out-effect-certainty not = "unknown"
        move 1 to px-out-retry-authorized
    end-if
    goback.
end program praxo-execution-outcome.

identification division.
program-id. praxo-execution-metric-label recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "execution.cpy".
procedure division using px-metric-label-request.
    move 0 to px-mlr-allowed
    if px-mlr-label = "code"
        or px-mlr-label = "category"
        or px-mlr-label = "operation"
        move 1 to px-mlr-allowed
    end-if
    goback.
end program praxo-execution-metric-label.

identification division.
program-id. praxo-execution-metric-labels recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "candidate.cpy".
copy "execution.cpy".
procedure division using px-candidate-failure px-metric-labels.
    initialize px-metric-labels
    move px-cand-code to px-ml-code
    move px-cand-category to px-ml-category
    move px-cand-operation to px-ml-operation
    goback.
end program praxo-execution-metric-labels.
