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

identification division.
program-id. praxo-execution-deadline recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 dl-depth binary-long value 0.
01 dl-stack occurs 16 times.
   05 dl-at pic s9(17) comp-3.
   05 dl-owned pic 9.
01 ws-date pic x(21).
01 ws-year pic 9(4).
01 ws-month pic 99.
01 ws-day pic 99.
01 ws-hour pic 99.
01 ws-minute pic 99.
01 ws-second pic 99.
01 ws-hundredth pic 99.
01 ws-ticks pic s9(17) comp-3.
01 ws-now-ms pic s9(17) comp-3.
01 ws-new-at pic s9(17) comp-3.
01 ws-remaining pic s9(17) comp-3.
linkage section.
copy "execution.cpy".
procedure division using px-deadline-request px-deadline-result.
    initialize px-deadline-result
    evaluate px-dlr-op
        when "enter" perform enter-deadline
        when "leave" perform leave-deadline
        when "clear" move 0 to dl-depth
        when "check" perform check-deadline
        when "state" perform read-state
        when other move "INVALID_REQUEST" to px-dlr-status
    end-evaluate
    goback.
compute-now.
    move function current-date to ws-date move ws-date(1:4) to ws-year
    move ws-date(5:2) to ws-month
    move ws-date(7:2) to ws-day move ws-date(9:2) to ws-hour
    move ws-date(11:2) to ws-minute move ws-date(13:2) to ws-second
    move ws-date(15:2) to ws-hundredth
    compute ws-ticks = ((((((ws-year * 100 + ws-month) * 100
        + ws-day) * 24 + ws-hour) * 60 + ws-minute) * 60
        + ws-second) * 100) + ws-hundredth
    compute ws-now-ms = ws-ticks * 10.
enter-deadline.
    if px-dlr-timeout-ms <= 0
        move "AGENT_DEADLINE_EXCEEDED" to px-dlr-status
        perform read-state exit paragraph
    end-if
    if dl-depth >= 16
        move "EXECUTION_INTERNAL" to px-dlr-status
        perform read-state exit paragraph
    end-if
    perform compute-now
    compute ws-new-at = ws-now-ms + px-dlr-timeout-ms
    if dl-depth > 0 and dl-at(dl-depth) < ws-new-at
        move dl-at(dl-depth) to ws-new-at
    end-if
    add 1 to dl-depth move ws-new-at to dl-at(dl-depth)
    move 1 to dl-owned(dl-depth) perform read-state.
leave-deadline.
    if dl-depth > 0 subtract 1 from dl-depth end-if
    perform read-state.
check-deadline.
    perform read-state
    if px-dlr-expired = 1 move "AGENT_DEADLINE_EXCEEDED" to px-dlr-status end-if.
read-state.
    move spaces to px-dlr-status move 0 to px-dlr-active px-dlr-expired px-dlr-owned
    move 0 to px-dlr-remaining-ms px-dlr-current-ms
    if dl-depth <= 0 exit paragraph end-if
    perform compute-now
    move 1 to px-dlr-active
    move dl-owned(dl-depth) to px-dlr-owned
    move dl-at(dl-depth) to px-dlr-current-ms
    if ws-now-ms >= dl-at(dl-depth)
        move 1 to px-dlr-expired move 0 to ws-remaining
    else compute ws-remaining = dl-at(dl-depth) - ws-now-ms end-if
    if ws-remaining > 2147483647
        move 2147483647 to px-dlr-remaining-ms
    else move ws-remaining to px-dlr-remaining-ms end-if.
end program praxo-execution-deadline.

identification division.
program-id. praxo-execution-secondary recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-index binary-long.
01 ws-found pic 9.
linkage section.
copy "execution.cpy".
procedure division using px-secondary-request px-secondary-result.
    initialize px-secondary-result
    if px-sec-count > 0
        perform varying ws-index from 1 by 1
            until ws-index > px-sec-count or ws-index > 8
            move px-sec-values(ws-index)
                to px-sec-result-values(ws-index)
        end-perform
        if px-sec-count <= 8
            move px-sec-count to px-sec-result-count
        else
            move 8 to px-sec-result-count
        end-if
    end-if
    if px-sec-candidate = spaces
        or px-sec-candidate = px-sec-primary
        goback
    end-if
    move 0 to ws-found
    perform varying ws-index from 1 by 1
        until ws-index > px-sec-result-count
        if function trim(px-sec-result-values(ws-index))
            = function trim(px-sec-candidate)
            move 1 to ws-found
        end-if
    end-perform
    if ws-found = 0 and px-sec-result-count < 8
        add 1 to px-sec-result-count
        move px-sec-candidate
            to px-sec-result-values(px-sec-result-count)
    end-if
    goback.
end program praxo-execution-secondary.

identification division.
program-id. praxo-outcome-ledger recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 stored-count binary-long value 0.
01 stored-records occurs 16 times.
   05 stored-run-id pic x(128).
   05 stored-session-id pic x(128).
   05 stored-state pic x(16).
   05 stored-reason pic x(64).
   05 stored-effect-certainty pic x(16).
   05 stored-retry-authorized pic 9.
01 ws-index binary-long.
01 ws-found binary-long.
linkage section.
copy "execution.cpy".
01 px-user-data pic x(4096).
procedure division using px-outcome-ledger-request
    px-outcome-ledger-result px-user-data.
    initialize px-outcome-ledger-result
    evaluate px-olr-op
        when "validate" perform validate-record
        when "record"
            perform validate-record
            if px-olr-status = spaces perform store-record end-if
        when "load" perform load-record
        when "all" perform list-records
        when "records" perform list-records
        when "clear" move 0 to stored-count
        when other move "INVALID_REQUEST" to px-olr-status
    end-evaluate
    goback.
validate-record.
    move spaces to px-olr-status
    move 1 to px-olr-valid
    if function trim(px-olr-run-id) = spaces
        or function trim(px-olr-reason) = spaces
        or not (px-olr-state = "succeeded"
            or px-olr-state = "failed"
            or px-olr-state = "cancelled")
        or not (px-olr-effect-certainty = "committed"
            or px-olr-effect-certainty = "no-effect"
            or px-olr-effect-certainty = "unknown")
        or (px-olr-retry-authorized = 1
            and px-olr-effect-certainty = "unknown")
        move 0 to px-olr-valid
        move "AGENT_INVALID_OPTIONS" to px-olr-status
    end-if.
find-record.
    move 0 to ws-found
    perform varying ws-index from 1 by 1
        until ws-index > stored-count or ws-found > 0
        if function trim(stored-run-id(ws-index))
            = function trim(px-olr-run-id)
            move ws-index to ws-found
        end-if
    end-perform.
store-record.
    perform find-record
    if ws-found > 0
        move px-olr-session-id to stored-session-id(ws-found)
        move px-olr-state to stored-state(ws-found)
        move px-olr-reason to stored-reason(ws-found)
        move px-olr-effect-certainty
            to stored-effect-certainty(ws-found)
        move px-olr-retry-authorized
            to stored-retry-authorized(ws-found)
    else
        if stored-count >= 16
            move "EXECUTION_CAPACITY" to px-olr-status
            exit paragraph
        end-if
        add 1 to stored-count
        move px-olr-run-id to stored-run-id(stored-count)
        move px-olr-session-id to stored-session-id(stored-count)
        move px-olr-state to stored-state(stored-count)
        move px-olr-reason to stored-reason(stored-count)
        move px-olr-effect-certainty
            to stored-effect-certainty(stored-count)
        move px-olr-retry-authorized
            to stored-retry-authorized(stored-count)
    end-if
    move stored-count to px-olr-count.
load-record.
    perform find-record
    if ws-found > 0
        move 1 to px-olr-found
        move 1 to px-olr-count
        move stored-run-id(ws-found) to px-olr-res-run-id(1)
        move stored-session-id(ws-found)
            to px-olr-res-session-id(1)
        move stored-state(ws-found) to px-olr-res-state(1)
        move stored-reason(ws-found) to px-olr-res-reason(1)
        move stored-effect-certainty(ws-found)
            to px-olr-res-effect-certainty(1)
        move stored-retry-authorized(ws-found)
            to px-olr-res-retry-authorized(1)
    end-if.
list-records.
    move stored-count to px-olr-count
    perform varying ws-index from 1 by 1
        until ws-index > stored-count
        move stored-run-id(ws-index)
            to px-olr-res-run-id(ws-index)
        move stored-session-id(ws-index)
            to px-olr-res-session-id(ws-index)
        move stored-state(ws-index)
            to px-olr-res-state(ws-index)
        move stored-reason(ws-index)
            to px-olr-res-reason(ws-index)
        move stored-effect-certainty(ws-index)
            to px-olr-res-effect-certainty(ws-index)
        move stored-retry-authorized(ws-index)
            to px-olr-res-retry-authorized(ws-index)
    end-perform.
end program praxo-outcome-ledger.

identification division.
program-id. praxo-execution-record recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-sequence-number pic 9(12) value 0.
01 ws-sequence-text pic x(12).
01 ws-ledger-request.
   05 ws-lr-op pic x(16).
   05 ws-lr-run-id pic x(128).
   05 ws-lr-session-id pic x(128).
   05 ws-lr-state pic x(16).
   05 ws-lr-reason pic x(64).
   05 ws-lr-effect-certainty pic x(16).
   05 ws-lr-retry-authorized pic 9.
01 ws-ledger-result.
   05 ws-lrs-status pic x(64).
   05 ws-lrs-valid pic 9.
   05 ws-lrs-count binary-long.
   05 ws-lrs-found pic 9.
   05 ws-lrs-records occurs 16 times.
      10 ws-lrs-run-id pic x(128).
      10 ws-lrs-session-id pic x(128).
      10 ws-lrs-state pic x(16).
      10 ws-lrs-reason pic x(64).
      10 ws-lrs-effect-certainty pic x(16).
      10 ws-lrs-retry-authorized pic 9.
01 ws-secondary-request.
   05 ws-sr-primary pic x(64).
   05 ws-sr-candidate pic x(64).
   05 ws-sr-count binary-long.
   05 ws-sr-values occurs 8 times pic x(64).
01 ws-secondary-result.
   05 ws-srr-count binary-long.
   05 ws-srr-values occurs 8 times pic x(64).
01 ws-status pic x(64).
01 ws-index binary-long.
linkage section.
copy "execution.cpy".
01 px-user-data pic x(4096).
procedure division using px-execution-record-request
    px-execution-record-result px-user-data.
    initialize px-execution-record-result
    add 1 to ws-sequence-number
    move ws-sequence-number to ws-sequence-text
    string function trim(function current-date) "-"
        delimited by size
        function trim(ws-sequence-text) delimited by size
        into px-exr-run-id
    end-string
    move px-exr-secondary-count to px-exr-result-count
    if px-exr-secondary-count > 0
        perform varying ws-index from 1 by 1
            until ws-index > px-exr-secondary-count or ws-index > 8
            move px-exr-secondary(ws-index)
                to px-exr-result-secondary(ws-index)
        end-perform
        if px-exr-secondary-count > 8
            move 8 to px-exr-result-count
        end-if
    end-if
    if px-exr-ledger-program = spaces goback end-if
    initialize ws-ledger-request ws-ledger-result
    move "record" to ws-lr-op
    move px-exr-run-id to ws-lr-run-id
    move px-exr-session-id to ws-lr-session-id
    move px-exr-state to ws-lr-state
    move px-exr-reason to ws-lr-reason
    move "unknown" to ws-lr-effect-certainty
    move 0 to ws-lr-retry-authorized
    move spaces to ws-status
    call px-exr-ledger-program using ws-ledger-request
        ws-ledger-result px-user-data
        on exception move "OUTCOME_LEDGER_FAILURE" to ws-status
    end-call
    if ws-status = spaces move ws-lrs-status to ws-status end-if
    if ws-status not = spaces
        move ws-status to px-exr-status
        if px-exr-primary not = spaces
            and ws-status not = px-exr-primary
            initialize ws-secondary-request ws-secondary-result
            move px-exr-primary to ws-sr-primary
            move ws-status to ws-sr-candidate
            move px-exr-secondary-count to ws-sr-count
            perform varying ws-index from 1 by 1
                until ws-index > px-exr-secondary-count
                    or ws-index > 8
                move px-exr-secondary(ws-index)
                    to ws-sr-values(ws-index)
            end-perform
            call "praxo-execution-secondary" using
                ws-secondary-request ws-secondary-result
            end-call
            move ws-srr-count to px-exr-result-count
            perform varying ws-index from 1 by 1
                until ws-index > ws-srr-count
                move ws-srr-values(ws-index)
                    to px-exr-result-secondary(ws-index)
            end-perform
        end-if
    end-if
    goback.
end program praxo-execution-record.

identification division.
program-id. praxo-execution-correlation recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 corr-depth binary-long value 0.
01 corr-sequence pic 9(12) value 0.
01 corr-sequence-text pic x(12).
01 corr-stack occurs 16 times.
   05 corr-run-id pic x(128).
   05 corr-root-run-id pic x(128).
   05 corr-parent-run-id pic x(128).
   05 corr-session-id pic x(128).
linkage section.
copy "correlation.cpy".
procedure division using px-correlation-request px-correlation-result.
    initialize px-correlation-result
    evaluate px-corr-op
        when "enter" perform enter-correlation
        when "leave" perform leave-correlation
        when "current" perform read-correlation
        when "clear" move 0 to corr-depth perform read-correlation
        when other move "INVALID_REQUEST" to px-corr-status perform read-correlation
    end-evaluate
    goback.
enter-correlation.
    if corr-depth >= 16
        move "EXECUTION_INTERNAL" to px-corr-status
        perform read-correlation
        exit paragraph
    end-if
    if function trim(px-corr-enter-run-id) = spaces
        add 1 to corr-sequence
        move corr-sequence to corr-sequence-text
        string function trim(function current-date) "-"
            delimited by size
            function trim(corr-sequence-text) delimited by size
            into px-corr-enter-run-id
        end-string
    end-if
    if corr-depth > 0
        move corr-run-id(corr-depth) to corr-parent-run-id(corr-depth + 1)
        if function trim(corr-root-run-id(corr-depth)) = spaces
            move corr-run-id(corr-depth) to corr-root-run-id(corr-depth + 1)
        else
            move corr-root-run-id(corr-depth) to corr-root-run-id(corr-depth + 1)
        end-if
    else
        move spaces to corr-parent-run-id(1)
        move px-corr-enter-run-id to corr-root-run-id(1)
    end-if
    add 1 to corr-depth
    move px-corr-enter-run-id to corr-run-id(corr-depth)
    move px-corr-enter-session-id to corr-session-id(corr-depth)
    perform read-correlation.
leave-correlation.
    if corr-depth > 0 subtract 1 from corr-depth end-if
    perform read-correlation.
read-correlation.
    move 0 to px-corr-active
    move spaces to px-corr-run-id px-corr-root-run-id
        px-corr-parent-run-id px-corr-session-id
    if corr-depth <= 0 exit paragraph end-if
    move 1 to px-corr-active
    move corr-run-id(corr-depth) to px-corr-run-id
    move corr-root-run-id(corr-depth) to px-corr-root-run-id
    move corr-parent-run-id(corr-depth) to px-corr-parent-run-id
    move corr-session-id(corr-depth) to px-corr-session-id.
end program praxo-execution-correlation.
