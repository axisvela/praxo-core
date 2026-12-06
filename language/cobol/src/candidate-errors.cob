       >>source format free
identification division.
program-id. praxo-candidate-boundary recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
linkage section.
copy "candidate.cpy".
copy "candidate-request.cpy".
procedure division using px-candidate-boundary-request
    px-candidate-failure.
    initialize px-candidate-failure
    evaluate px-cbr-boundary
        when "run.validate"
            move "AGENT_INVALID_OPTIONS" to px-cand-code
            move "configuration" to px-cand-category
            move "run.validate" to px-cand-operation
        when "run.validate.model"
            move "AGENT_MODEL_REQUIRED" to px-cand-code
            move "configuration" to px-cand-category
            move "run.validate" to px-cand-operation
        when "run.validate.policy"
            move "AGENT_POLICY_REQUIRED" to px-cand-code
            move "configuration" to px-cand-category
            move "run.validate" to px-cand-operation
        when "run.validate.scope"
            move "AGENT_TOOL_SCOPE_REQUIRED" to px-cand-code
            move "configuration" to px-cand-category
            move "run.validate" to px-cand-operation
        when "policy.authorize"
            move "AGENT_POLICY_FAILED" to px-cand-code
            move "governance" to px-cand-category
            move "policy.authorize" to px-cand-operation
        when "tool.authorize"
            move "AGENT_TOOL_NOT_ALLOWED" to px-cand-code
            move "governance" to px-cand-category
            move "tool.authorize" to px-cand-operation
        when "approval.decide"
            move "AGENT_INTERRUPT_DECISION_INVALID" to px-cand-code
            move "governance" to px-cand-category
            move "approval.decide" to px-cand-operation
        when "model.generate"
            move "AGENT_MODEL_FAILED" to px-cand-code
            move "model" to px-cand-category
            move "model.generate" to px-cand-operation
        when "model.invalid-response"
            move "MODEL_RESPONSE" to px-cand-code
            move "model" to px-cand-category
            move "model.generate" to px-cand-operation
        when "model.stream"
            move "MODEL_STREAM" to px-cand-code
            move "model" to px-cand-category
            move "model.stream" to px-cand-operation
        when "model.unsupported"
            move "MODEL_OPERATION_UNSUPPORTED" to px-cand-code
            move "model" to px-cand-category
            move "model.stream" to px-cand-operation
        when "tool.resolve"
            move "TOOL_NOT_FOUND" to px-cand-code
            move "tool" to px-cand-category
            move "tool.resolve" to px-cand-operation
        when "tool.validate"
            move "TOOL_ARGUMENTS_INVALID" to px-cand-code
            move "tool" to px-cand-category
            move "tool.validate" to px-cand-operation
        when "tool.invoke"
            move "TOOL_INVOCATION_FAILED" to px-cand-code
            move "tool" to px-cand-category
            move "tool.invoke" to px-cand-operation
        when "tool.result"
            move "TOOL_RESULT" to px-cand-code
            move "tool" to px-cand-category
            move "tool.result" to px-cand-operation
        when "context.prepare"
            move "AGENT_CONTEXT_BUDGET" to px-cand-code
            move "resource" to px-cand-category
            move "context.prepare" to px-cand-operation
        when "middleware.invoke"
            move "MIDDLEWARE_FAILED" to px-cand-code
            move "internal" to px-cand-category
            move "middleware.invoke" to px-cand-operation
        when "hook.invoke"
            move "HOOK_FAILED" to px-cand-code
            move "internal" to px-cand-category
            move "hook.invoke" to px-cand-operation
        when "sink.emit"
            move "SINK_DELIVERY_FAILED" to px-cand-code
            move "transport" to px-cand-category
            move "sink.emit" to px-cand-operation
        when "stream.deliver"
            move "STREAM_DELIVERY_FAILED" to px-cand-code
            move "transport" to px-cand-category
            move "stream.deliver" to px-cand-operation
        when "run.cleanup"
            move "EXECUTION_CLEANUP_FAILED" to px-cand-code
            move "lifecycle" to px-cand-category
            move "run.cleanup" to px-cand-operation
        when "cancel"
            move "AGENT_CANCELLED" to px-cand-code
            move "lifecycle" to px-cand-category
            move "run.execute" to px-cand-operation
        when "abort"
            move "AGENT_ABORTED" to px-cand-code
            move "lifecycle" to px-cand-category
            move "run.execute" to px-cand-operation
        when "deadline"
            move "AGENT_DEADLINE_EXCEEDED" to px-cand-code
            move "lifecycle" to px-cand-category
            move "run.execute" to px-cand-operation
        when "step-limit"
            move "AGENT_MAX_STEPS" to px-cand-code
            move "resource" to px-cand-category
            move "run.execute" to px-cand-operation
        when "token-limit"
            move "AGENT_MAX_TOKENS" to px-cand-code
            move "resource" to px-cand-category
            move "run.execute" to px-cand-operation
        when other
            move "EXECUTION_INTERNAL" to px-cand-code
            move "internal" to px-cand-category
            move "run.execute" to px-cand-operation
    end-evaluate
    goback.
end program praxo-candidate-boundary.

identification division.
program-id. praxo-candidate-classify recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 class-known pic 9.
01 class-category pic x(32).
01 class-op1 pic x(32).
01 class-op2 pic x(32).
01 class-op3 pic x(32).
01 class-op4 pic x(32).
01 fallback-code pic x(64).
01 fallback-category pic x(32).
01 fallback-operation pic x(32).
linkage section.
copy "candidate.cpy".
copy "candidate-request.cpy".
procedure division using px-candidate-classify-request
    px-candidate-failure.
    initialize px-candidate-failure
    move px-ccr-code to px-cand-cause
    perform resolve-label
    if px-ccr-code not = spaces
        perform resolve-known
        if class-known = 1
            if class-op2 = spaces
                move px-ccr-code to px-cand-code
                move class-category to px-cand-category
                move class-op1 to px-cand-operation
                move 1 to px-cand-preserved
                goback
            end-if
            if fallback-operation = class-op1
                or fallback-operation = class-op2
                or fallback-operation = class-op3
                or fallback-operation = class-op4
                move px-ccr-code to px-cand-code
                move class-category to px-cand-category
                move fallback-operation to px-cand-operation
                move 1 to px-cand-preserved
                goback
            end-if
            move "EXECUTION_INTERNAL" to px-cand-code
            move "internal" to px-cand-category
            move "run.execute" to px-cand-operation
            goback
        end-if
    end-if
    move fallback-code to px-cand-code
    move fallback-category to px-cand-category
    move fallback-operation to px-cand-operation
    move 0 to px-cand-preserved
    goback.
resolve-label.
    move spaces to fallback-code fallback-category fallback-operation
    evaluate px-ccr-boundary
        when "run.validate"
            move "AGENT_INVALID_OPTIONS" to fallback-code
            move "configuration" to fallback-category
            move "run.validate" to fallback-operation
        when "run.validate.model"
            move "AGENT_MODEL_REQUIRED" to fallback-code
            move "configuration" to fallback-category
            move "run.validate" to fallback-operation
        when "run.validate.policy"
            move "AGENT_POLICY_REQUIRED" to fallback-code
            move "configuration" to fallback-category
            move "run.validate" to fallback-operation
        when "run.validate.scope"
            move "AGENT_TOOL_SCOPE_REQUIRED" to fallback-code
            move "configuration" to fallback-category
            move "run.validate" to fallback-operation
        when "policy.authorize"
            move "AGENT_POLICY_FAILED" to fallback-code
            move "governance" to fallback-category
            move "policy.authorize" to fallback-operation
        when "tool.authorize"
            move "AGENT_TOOL_NOT_ALLOWED" to fallback-code
            move "governance" to fallback-category
            move "tool.authorize" to fallback-operation
        when "approval.decide"
            move "AGENT_INTERRUPT_DECISION_INVALID" to fallback-code
            move "governance" to fallback-category
            move "approval.decide" to fallback-operation
        when "model.generate"
            move "AGENT_MODEL_FAILED" to fallback-code
            move "model" to fallback-category
            move "model.generate" to fallback-operation
        when "model.invalid-response"
            move "MODEL_RESPONSE" to fallback-code
            move "model" to fallback-category
            move "model.generate" to fallback-operation
        when "model.stream"
            move "MODEL_STREAM" to fallback-code
            move "model" to fallback-category
            move "model.stream" to fallback-operation
        when "model.unsupported"
            move "MODEL_OPERATION_UNSUPPORTED" to fallback-code
            move "model" to fallback-category
            move "model.stream" to fallback-operation
        when "tool.resolve"
            move "TOOL_NOT_FOUND" to fallback-code
            move "tool" to fallback-category
            move "tool.resolve" to fallback-operation
        when "tool.validate"
            move "TOOL_ARGUMENTS_INVALID" to fallback-code
            move "tool" to fallback-category
            move "tool.validate" to fallback-operation
        when "tool.invoke"
            move "TOOL_INVOCATION_FAILED" to fallback-code
            move "tool" to fallback-category
            move "tool.invoke" to fallback-operation
        when "tool.result"
            move "TOOL_RESULT" to fallback-code
            move "tool" to fallback-category
            move "tool.result" to fallback-operation
        when "context.prepare"
            move "AGENT_CONTEXT_BUDGET" to fallback-code
            move "resource" to fallback-category
            move "context.prepare" to fallback-operation
        when "middleware.invoke"
            move "MIDDLEWARE_FAILED" to fallback-code
            move "internal" to fallback-category
            move "middleware.invoke" to fallback-operation
        when "hook.invoke"
            move "HOOK_FAILED" to fallback-code
            move "internal" to fallback-category
            move "hook.invoke" to fallback-operation
        when "sink.emit"
            move "SINK_DELIVERY_FAILED" to fallback-code
            move "transport" to fallback-category
            move "sink.emit" to fallback-operation
        when "stream.deliver"
            move "STREAM_DELIVERY_FAILED" to fallback-code
            move "transport" to fallback-category
            move "stream.deliver" to fallback-operation
        when "run.cleanup"
            move "EXECUTION_CLEANUP_FAILED" to fallback-code
            move "lifecycle" to fallback-category
            move "run.cleanup" to fallback-operation
        when "cancel"
            move "AGENT_CANCELLED" to fallback-code
            move "lifecycle" to fallback-category
            move "run.execute" to fallback-operation
        when "abort"
            move "AGENT_ABORTED" to fallback-code
            move "lifecycle" to fallback-category
            move "run.execute" to fallback-operation
        when "deadline"
            move "AGENT_DEADLINE_EXCEEDED" to fallback-code
            move "lifecycle" to fallback-category
            move "run.execute" to fallback-operation
        when "step-limit"
            move "AGENT_MAX_STEPS" to fallback-code
            move "resource" to fallback-category
            move "run.execute" to fallback-operation
        when "token-limit"
            move "AGENT_MAX_TOKENS" to fallback-code
            move "resource" to fallback-category
            move "run.execute" to fallback-operation
        when other
            move "EXECUTION_INTERNAL" to fallback-code
            move "internal" to fallback-category
            move "run.execute" to fallback-operation
    end-evaluate.
resolve-known.
    move 0 to class-known
    move spaces to class-category class-op1 class-op2 class-op3 class-op4
    evaluate px-ccr-code
        when "AGENT_MODEL_REQUIRED"
            move 1 to class-known
            move "configuration" to class-category
            move "run.validate" to class-op1
        when "AGENT_POLICY_REQUIRED"
            move 1 to class-known
            move "configuration" to class-category
            move "run.validate" to class-op1
        when "AGENT_TOOL_SCOPE_REQUIRED"
            move 1 to class-known
            move "configuration" to class-category
            move "run.validate" to class-op1
        when "AGENT_INVALID_OPTIONS"
            move 1 to class-known
            move "configuration" to class-category
            move "run.validate" to class-op1
        when "MODEL_CONFIG"
            move 1 to class-known
            move "configuration" to class-category
            move "run.validate" to class-op1
        when "INVALID_REQUEST"
            move 1 to class-known
            move "configuration" to class-category
            move "run.validate" to class-op1
        when "AGENT_POLICY_DENIED"
            move 1 to class-known
            move "governance" to class-category
            move "policy.authorize" to class-op1
        when "AGENT_POLICY_FAILED"
            move 1 to class-known
            move "governance" to class-category
            move "policy.authorize" to class-op1
        when "POLICY_ERROR"
            move 1 to class-known
            move "governance" to class-category
            move "policy.authorize" to class-op1
            move "run.validate" to class-op2
        when "AGENT_TOOL_NOT_ALLOWED"
            move 1 to class-known
            move "governance" to class-category
            move "tool.authorize" to class-op1
        when "AGENT_TOOL_NOT_SELECTED"
            move 1 to class-known
            move "governance" to class-category
            move "tool.authorize" to class-op1
        when "AGENT_APPROVAL_DENIED"
            move 1 to class-known
            move "governance" to class-category
            move "approval.decide" to class-op1
            move "tool.authorize" to class-op2
        when "AGENT_INTERRUPT_UNHANDLED"
            move 1 to class-known
            move "configuration" to class-category
            move "approval.decide" to class-op1
        when "AGENT_INTERRUPT_DECISION_INVALID"
            move 1 to class-known
            move "governance" to class-category
            move "approval.decide" to class-op1
        when "TOOL_NOT_FOUND"
            move 1 to class-known
            move "tool" to class-category
            move "tool.resolve" to class-op1
        when "TOOL_ARGUMENTS_INVALID"
            move 1 to class-known
            move "tool" to class-category
            move "tool.validate" to class-op1
        when "TOOL_INVOCATION_FAILED"
            move 1 to class-known
            move "tool" to class-category
            move "tool.invoke" to class-op1
        when "TOOL_RESULT"
            move 1 to class-known
            move "tool" to class-category
            move "tool.result" to class-op1
        when "AGENT_MAX_STEPS"
            move 1 to class-known
            move "resource" to class-category
            move "run.execute" to class-op1
        when "AGENT_MAX_TOKENS"
            move 1 to class-known
            move "resource" to class-category
            move "run.execute" to class-op1
        when "AGENT_CONTEXT_BUDGET"
            move 1 to class-known
            move "resource" to class-category
            move "context.prepare" to class-op1
        when "AGENT_TOOL_CALL_LIMIT"
            move 1 to class-known
            move "resource" to class-category
            move "tool.invoke" to class-op1
        when "AGENT_MODEL_CALL_LIMIT"
            move 1 to class-known
            move "resource" to class-category
            move "model.generate" to class-op1
            move "model.stream" to class-op2
        when "AGENT_STRUCTURED_OUTPUT"
            move 1 to class-known
            move "model" to class-category
            move "model.generate" to class-op1
            move "model.stream" to class-op2
            move "middleware.invoke" to class-op3
        when "AGENT_CANCELLED"
            move 1 to class-known
            move "lifecycle" to class-category
            move "run.execute" to class-op1
            move "model.generate" to class-op2
            move "model.stream" to class-op3
            move "tool.invoke" to class-op4
        when "AGENT_ABORTED"
            move 1 to class-known
            move "lifecycle" to class-category
            move "run.execute" to class-op1
        when "AGENT_DEADLINE_EXCEEDED"
            move 1 to class-known
            move "lifecycle" to class-category
            move "run.execute" to class-op1
            move "model.generate" to class-op2
            move "model.stream" to class-op3
            move "tool.invoke" to class-op4
        when "AGENT_MODEL_FAILED"
            move 1 to class-known
            move "model" to class-category
            move "model.generate" to class-op1
            move "model.stream" to class-op2
        when "MODEL_RESPONSE"
            move 1 to class-known
            move "model" to class-category
            move "model.generate" to class-op1
            move "model.stream" to class-op2
        when "MODEL_STREAM"
            move 1 to class-known
            move "model" to class-category
            move "model.stream" to class-op1
        when "MODEL_HTTP"
            move 1 to class-known
            move "transport" to class-category
            move "model.generate" to class-op1
            move "model.stream" to class-op2
        when "MODEL_OPERATION_UNSUPPORTED"
            move 1 to class-known
            move "model" to class-category
            move "model.generate" to class-op1
            move "model.stream" to class-op2
        when "MODEL_ERROR"
            move 1 to class-known
            move "model" to class-category
            move "model.generate" to class-op1
        when "AGENT_MIDDLEWARE"
            move 1 to class-known
            move "internal" to class-category
            move "middleware.invoke" to class-op1
        when "AGENT_STREAM"
            move 1 to class-known
            move "lifecycle" to class-category
            move "model.stream" to class-op1
            move "stream.deliver" to class-op2
        when "MIDDLEWARE_FAILED"
            move 1 to class-known
            move "internal" to class-category
            move "middleware.invoke" to class-op1
        when "HOOK_FAILED"
            move 1 to class-known
            move "internal" to class-category
            move "hook.invoke" to class-op1
        when "SINK_DELIVERY_FAILED"
            move 1 to class-known
            move "transport" to class-category
            move "sink.emit" to class-op1
        when "STREAM_DELIVERY_FAILED"
            move 1 to class-known
            move "transport" to class-category
            move "stream.deliver" to class-op1
        when "EXECUTION_CLEANUP_FAILED"
            move 1 to class-known
            move "lifecycle" to class-category
            move "run.cleanup" to class-op1
        when "EXECUTION_INTERNAL"
            move 1 to class-known
            move "internal" to class-category
            move "run.execute" to class-op1
        when "PRAXO_ERROR"
            move 1 to class-known
            move "internal" to class-category
            move "run.execute" to class-op1
    end-evaluate.
end program praxo-candidate-classify.
