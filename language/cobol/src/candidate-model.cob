       >>source format free
identification division.
program-id. praxo-candidate-model-call recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 mw-index binary-long.
copy "candidate-middleware.cpy".
linkage section.
copy "callbacks.cpy".
copy "effective.cpy".
01 px-session-record.
   copy "history.cpy".
01 px-user-data pic x(4096).
01 px-model-boundary pic x(32).
procedure division using px-session-record px-response
    px-effective-options px-user-data px-status px-model-boundary.
    initialize px-status
    move spaces to px-model-boundary
    perform varying mw-index from 1 by 1
        until mw-index > px-ef-model-mw-count
        initialize px-cand-model-mw-request
        move "before" to px-cmmr-phase
        move mw-index to px-cmmr-index
        move px-ef-model-mw-count to px-cmmr-count
        move px-ef-model-mw-programs(mw-index)
            to px-cmmr-name
        move spaces to px-status
        call px-ef-model-mw-programs(mw-index) using
            px-session-record px-response
            px-cand-model-mw-request px-user-data px-status
            on exception move "MIDDLEWARE_FAILURE" to px-status
        end-call
        if px-status not = spaces
            move "middleware.invoke" to px-model-boundary
            goback
        end-if
    end-perform
    move spaces to px-status
    call px-ef-model-program using px-session-record px-response
        px-user-data px-status
        on exception move "MODEL_FAILURE" to px-status
    end-call
    if px-status not = spaces
        move "model.generate" to px-model-boundary
        goback
    end-if
    perform varying mw-index from px-ef-model-mw-count by -1
        until mw-index < 1
        initialize px-cand-model-mw-request
        move "after" to px-cmmr-phase
        move mw-index to px-cmmr-index
        move px-ef-model-mw-count to px-cmmr-count
        move px-ef-model-mw-programs(mw-index)
            to px-cmmr-name
        move spaces to px-status
        call px-ef-model-mw-programs(mw-index) using
            px-session-record px-response
            px-cand-model-mw-request px-user-data px-status
            on exception move "MIDDLEWARE_FAILURE" to px-status
        end-call
        if px-status not = spaces
            move "middleware.invoke" to px-model-boundary
            goback
        end-if
    end-perform
    goback.
end program praxo-candidate-model-call.
