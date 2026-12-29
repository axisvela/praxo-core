       enter-candidate-deadline.
           if px-ef-deadline-ms < 0
               or (px-ef-deadline-provided = 1
                   and px-ef-deadline-ms <= 0)
               move spaces to ws-code
               move "deadline" to ws-boundary
               perform classify-status
               exit paragraph
           end-if
           if px-ef-deadline-ms <= 0 exit paragraph end-if
           initialize px-deadline-request px-deadline-result
           move "enter" to px-dlr-op
           move px-ef-deadline-ms to px-dlr-timeout-ms
           call "praxo-execution-deadline" using px-deadline-request
               px-deadline-result
           end-call
           if px-dlr-status not = spaces
               move spaces to ws-code
               move "deadline" to ws-boundary
               perform classify-status
               exit paragraph
           end-if
           move 1 to ws-deadline-entered.
       enter-candidate-correlation.
           initialize px-correlation-request px-correlation-result
           move "enter" to px-corr-op
           move spaces to px-corr-enter-run-id
           move px-session-id of work-session to px-corr-enter-session-id
           call "praxo-execution-correlation" using
               px-correlation-request px-correlation-result
           end-call
           if px-corr-status not = spaces
               move px-corr-status to ws-code
               move "run.execute" to ws-boundary
               perform classify-status
               exit paragraph
           end-if
           move 1 to ws-correlation-entered
           move px-corr-run-id to px-result-run-id.
       leave-candidate-deadline.
           if ws-correlation-entered = 1
               initialize px-correlation-request px-correlation-result
               move "leave" to px-corr-op
               call "praxo-execution-correlation" using
                   px-correlation-request px-correlation-result
               end-call
               move 0 to ws-correlation-entered
           end-if
           if ws-deadline-entered = 0 exit paragraph end-if
           initialize px-deadline-request px-deadline-result
           move "leave" to px-dlr-op
           call "praxo-execution-deadline" using px-deadline-request
               px-deadline-result
           end-call
           move 0 to ws-deadline-entered.
       check-candidate-deadline.
           if ws-deadline-entered = 0 exit paragraph end-if
           if px-cand-code not = spaces exit paragraph end-if
           initialize px-deadline-request px-deadline-result
           move "check" to px-dlr-op
           call "praxo-execution-deadline" using px-deadline-request
               px-deadline-result
           end-call
           if px-dlr-status not = spaces
               move spaces to ws-code
               move "deadline" to ws-boundary
               perform classify-status
           end-if.
       check-candidate-boundaries.
           if px-cand-code not = spaces
               perform check-cancelled
               exit paragraph
           end-if
           perform check-candidate-deadline
           if px-cand-code = spaces perform check-cancelled end-if.
       map-candidate-deadline-cancel.
           if ws-deadline-entered = 0 exit paragraph end-if
           if px-cand-code not = "AGENT_CANCELLED" exit paragraph end-if
           initialize px-deadline-request px-deadline-result
           move "state" to px-dlr-op
           call "praxo-execution-deadline" using px-deadline-request
               px-deadline-result
           end-call
           if px-dlr-expired = 0 exit paragraph end-if
           move px-cand-secondary-count to ws-saved-secondary-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-cand-secondary-count
                   or ws-sec-index > 8
               move px-cand-secondary-errors(ws-sec-index)
                   to ws-saved-secondary-errors(ws-sec-index)
           end-perform
           move spaces to px-cand-code
           move spaces to ws-code
           move "deadline" to ws-boundary
           perform classify-status
           move ws-saved-secondary-count to px-cand-secondary-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > ws-saved-secondary-count
               move ws-saved-secondary-errors(ws-sec-index)
                   to px-cand-secondary-errors(ws-sec-index)
           end-perform.
       attach-candidate-secondary.
           if ws-attach-candidate = spaces exit paragraph end-if
           initialize px-secondary-request px-secondary-result
           move px-cand-code to px-sec-primary
           move ws-attach-candidate to px-sec-candidate
           move px-cand-secondary-count to px-sec-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-cand-secondary-count
                   or ws-sec-index > 8
               move px-cand-secondary-errors(ws-sec-index)
                   to px-sec-values(ws-sec-index)
           end-perform
           call "praxo-execution-secondary" using px-secondary-request
               px-secondary-result
           end-call
           move px-sec-result-count to px-cand-secondary-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-sec-result-count
               move px-sec-result-values(ws-sec-index)
                   to px-cand-secondary-errors(ws-sec-index)
           end-perform
           move px-cand-secondary-count to px-result-secondary-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-cand-secondary-count
               move px-cand-secondary-errors(ws-sec-index)
                   to px-result-secondary-errors(ws-sec-index)
           end-perform.
       finalize-candidate-run.
           if ws-outcome-recorded = 1 exit paragraph end-if
           move 1 to ws-outcome-recorded
           perform map-candidate-deadline-cancel
           if px-ef-outcome-ledger-program = spaces
               perform leave-candidate-deadline
               exit paragraph
           end-if
           initialize px-execution-record-request
               px-execution-record-result
           move px-ef-outcome-ledger-program
               to px-exr-ledger-program
           move spaces to px-exr-session-id
           if px-cand-code = spaces
               move "succeeded" to px-exr-state
               move "OK" to px-exr-reason
           else
               if px-cand-code = "AGENT_CANCELLED"
                   or px-cand-code = "AGENT_ABORTED"
                   move "cancelled" to px-exr-state
                   move px-cand-code to px-exr-reason
               else
                   move "failed" to px-exr-state
                   move px-cand-code to px-exr-reason
               end-if
           end-if
           move px-cand-code to px-exr-primary
           move px-cand-secondary-count to px-exr-secondary-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-cand-secondary-count
                   or ws-sec-index > 8
               move px-cand-secondary-errors(ws-sec-index)
                   to px-exr-secondary(ws-sec-index)
           end-perform
           call "praxo-execution-record" using
               px-execution-record-request px-execution-record-result
               px-user-data
           end-call
           if px-exr-status not = spaces and px-cand-code = spaces
               move px-exr-status to ws-code
               move "run.execute" to ws-boundary
               perform classify-status
               perform leave-candidate-deadline
               exit paragraph
           end-if
           if px-exr-result-count > 0
               move px-exr-result-count to px-cand-secondary-count
               perform varying ws-sec-index from 1 by 1
                   until ws-sec-index > px-exr-result-count
                   move px-exr-result-secondary(ws-sec-index)
                       to px-cand-secondary-errors(ws-sec-index)
               end-perform
               move px-cand-secondary-count to px-result-secondary-count
               perform varying ws-sec-index from 1 by 1
                   until ws-sec-index > px-cand-secondary-count
                   move px-cand-secondary-errors(ws-sec-index)
                       to px-result-secondary-errors(ws-sec-index)
               end-perform
           end-if
           perform leave-candidate-deadline.

