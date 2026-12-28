       enter-run-deadline.
           if px-deadline-ms < 0
               or (px-deadline-provided = 1 and px-deadline-ms <= 0)
               move "AGENT_DEADLINE_EXCEEDED" to px-result-error
               exit paragraph
           end-if
           if px-deadline-ms > 0
               initialize px-deadline-request px-deadline-result
               move "enter" to px-dlr-op
               move px-deadline-ms to px-dlr-timeout-ms
               call "praxo-execution-deadline" using px-deadline-request
                   px-deadline-result
               end-call
               if px-dlr-status not = spaces
                   move px-dlr-status to px-result-error
                   exit paragraph
               end-if
               move 1 to ws-deadline-entered
           end-if
           perform enter-run-correlation
           if px-result-error not = spaces
               perform leave-run-deadline
           end-if.
       enter-run-correlation.
           initialize px-correlation-request px-correlation-result
           move "enter" to px-corr-op
           move spaces to px-corr-enter-run-id
           move px-session-id of work-session to px-corr-enter-session-id
           call "praxo-execution-correlation" using
               px-correlation-request px-correlation-result
           end-call
           if px-corr-status not = spaces
               move px-corr-status to px-result-error
               exit paragraph
           end-if
           move 1 to ws-correlation-entered
           move px-corr-run-id to px-result-run-id.
       leave-run-deadline.
           if ws-deadline-entered = 1
               initialize px-deadline-request px-deadline-result
               move "leave" to px-dlr-op
               call "praxo-execution-deadline" using px-deadline-request
                   px-deadline-result
               end-call
               move 0 to ws-deadline-entered
           end-if
           if ws-correlation-entered = 1
               initialize px-correlation-request px-correlation-result
               move "leave" to px-corr-op
               call "praxo-execution-correlation" using
                   px-correlation-request px-correlation-result
               end-call
               move 0 to ws-correlation-entered
           end-if.
       check-deadline.
           if ws-deadline-entered = 0 exit paragraph end-if
           if px-result-error not = spaces exit paragraph end-if
           initialize px-deadline-request px-deadline-result
           move "check" to px-dlr-op
           call "praxo-execution-deadline" using px-deadline-request
               px-deadline-result
           end-call
           if px-dlr-status not = spaces
               move px-dlr-status to px-result-error
           end-if.
       check-boundaries.
           if px-result-error not = spaces exit paragraph end-if
           perform check-deadline
           if px-result-error = spaces perform check-cancelled end-if.
       map-expired-cancellation.
           if ws-deadline-entered = 0 exit paragraph end-if
           if px-result-error not = "AGENT_CANCELLED"
               and px-result-error not = "AGENT_ABORTED" exit paragraph end-if
           initialize px-deadline-request px-deadline-result
           move "state" to px-dlr-op
           call "praxo-execution-deadline" using px-deadline-request
               px-deadline-result
           end-call
           if px-dlr-expired = 1
               move "AGENT_DEADLINE_EXCEEDED" to px-result-error
           end-if.
       attach-result-secondary.
           if ws-attach-candidate = spaces exit paragraph end-if
           initialize px-secondary-request px-secondary-result
           move px-result-error to px-sec-primary
           move ws-attach-candidate to px-sec-candidate
           move px-result-secondary-count to px-sec-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-result-secondary-count
                   or ws-sec-index > 8
               move px-result-secondary-errors(ws-sec-index)
                   to px-sec-values(ws-sec-index)
           end-perform
           call "praxo-execution-secondary" using px-secondary-request
               px-secondary-result
           end-call
           move px-sec-result-count to px-result-secondary-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-sec-result-count
               move px-sec-result-values(ws-sec-index)
                   to px-result-secondary-errors(ws-sec-index)
           end-perform.
       resolve-ledger-reason.
           move px-result-error to ws-ledger-reason
           evaluate ws-ledger-reason
               when "AGENT_CANCELLED" continue
               when "AGENT_ABORTED" continue
               when "AGENT_DEADLINE_EXCEEDED" continue
               when "AGENT_INVALID_OPTIONS" continue
               when "AGENT_POLICY_DENIED" continue
               when "AGENT_POLICY_FAILED" continue
               when "AGENT_TOOL_NOT_ALLOWED" continue
               when "AGENT_TOOL_NOT_SELECTED" continue
               when "AGENT_APPROVAL_DENIED" continue
               when "AGENT_INTERRUPT_UNHANDLED" continue
               when "AGENT_INTERRUPT_DECISION_INVALID" continue
               when "AGENT_MAX_STEPS" continue
               when "AGENT_MAX_TOKENS" continue
               when "AGENT_CONTEXT_BUDGET" continue
               when "AGENT_MODEL_CALL_LIMIT" continue
               when "AGENT_TOOL_CALL_LIMIT" continue
               when "AGENT_MODEL_FAILED" continue
               when "AGENT_STRUCTURED_OUTPUT" continue
               when "AGENT_MIDDLEWARE" continue
               when "AGENT_STREAM" continue
               when "MODEL_CONFIG" continue
               when "MODEL_RESPONSE" continue
               when "MODEL_STREAM" continue
               when "MODEL_HTTP" continue
               when "MODEL_OPERATION_UNSUPPORTED" continue
               when "TOOL_NOT_FOUND" continue
               when "TOOL_ARGUMENTS_INVALID" continue
               when "TOOL_INVOCATION_FAILED" continue
               when "TOOL_RESULT" continue
               when "MIDDLEWARE_FAILED" continue
               when "HOOK_FAILED" continue
               when "SINK_DELIVERY_FAILED" continue
               when "STREAM_DELIVERY_FAILED" continue
               when "EXECUTION_CLEANUP_FAILED" continue
               when "EXECUTION_INTERNAL" continue
               when "PRAXO_ERROR" continue
               when other move "EXECUTION_INTERNAL"
                   to ws-ledger-reason
           end-evaluate.
       finalize-run.
           if ws-outcome-recorded = 1 exit paragraph end-if
           move 1 to ws-outcome-recorded
           perform map-expired-cancellation
           if px-outcome-ledger-program = spaces
               perform leave-run-deadline
               exit paragraph
           end-if
           initialize px-execution-record-request
               px-execution-record-result
           move px-outcome-ledger-program
               to px-exr-ledger-program
           move spaces to px-exr-session-id
           if px-result-error = spaces
               move "succeeded" to px-exr-state
               move "OK" to px-exr-reason
           else
               if px-result-error = "AGENT_CANCELLED"
                   or px-result-error = "AGENT_ABORTED"
                   move "cancelled" to px-exr-state
                   move px-result-error to px-exr-reason
               else
                   move "failed" to px-exr-state
                   perform resolve-ledger-reason
                   move ws-ledger-reason to px-exr-reason
               end-if
           end-if
           move px-result-error to px-exr-primary
           move px-result-secondary-count
               to px-exr-secondary-count
           perform varying ws-sec-index from 1 by 1
               until ws-sec-index > px-result-secondary-count
                   or ws-sec-index > 8
               move px-result-secondary-errors(ws-sec-index)
                   to px-exr-secondary(ws-sec-index)
           end-perform
           call "praxo-execution-record" using
               px-execution-record-request px-execution-record-result
               px-user-data
           end-call
           if px-exr-result-count > 0
               move px-exr-result-count to px-result-secondary-count
               perform varying ws-sec-index from 1 by 1
                   until ws-sec-index > px-exr-result-count
                   move px-exr-result-secondary(ws-sec-index)
                       to px-result-secondary-errors(ws-sec-index)
               end-perform
           end-if
           if px-exr-status not = spaces
               and px-result-error = spaces
               move px-exr-status to px-result-error
           end-if
           perform leave-run-deadline.
