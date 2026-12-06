-module(praxo_candidate_errors).

-export([
    classify/2,
    projection/1,
    failure/4,
    effect_certainties/0,
    execution_states/0,
    effects/1,
    outcome/1,
    metric_labels/1
]).

failure(Code, Category, Operation, Cause) ->
    #{
        code => Code,
        category => Category,
        operation => Operation,
        cause => Cause,
        effect_certainty => <<"unknown">>,
        retry_authorized => false,
        praxo_candidate => true
    }.

classify({praxo_candidate_error, Code, Category, Operation, Cause}, _Operation) ->
    failure(Code, Category, Operation, Cause);
classify(
    #{code := _Code, category := _Category, operation := _Operation, praxo_candidate := true} =
        Failure,
    _Op
) ->
    case maps:is_key(cause, Failure) of
        true -> Failure;
        false -> Failure#{cause => undefined}
    end;
classify({praxo_error, Code}, Operation) when is_binary(Code) ->
    with_cause(resolve(Code, Operation), {praxo_error, Code});
classify(Error, Operation) ->
    with_cause(fallback_failure(Operation), Error).

with_cause(Failure, Cause) ->
    Failure#{cause => Cause}.

resolve(Code, Operation) ->
    case maps:find(Code, known()) of
        {ok, {Category, Owner}} when Owner =/= undefined ->
            failure(Code, Category, Owner, undefined);
        {ok, {Category, undefined}} ->
            case maps:find(Code, multi()) of
                {ok, Operations} ->
                    case lists:member(Operation, Operations) of
                        true -> failure(Code, Category, Operation, undefined);
                        false -> fallback_failure(Operation)
                    end;
                error ->
                    fallback_failure(Operation)
            end;
        error ->
            fallback_failure(Operation)
    end.

fallback_failure(Operation) ->
    case maps:find(Operation, fallback()) of
        {ok, {Code, Category}} ->
            failure(Code, Category, Operation, undefined);
        error ->
            failure(<<"EXECUTION_INTERNAL">>, <<"internal">>, <<"run.execute">>, undefined)
    end.

projection(
    #{code := Code, category := Category, operation := Operation, praxo_candidate := true}
) ->
    #{code => Code, category => Category, operation => Operation};
projection(Error) ->
    projection(classify(Error, <<"run.execute">>)).

effect_certainties() ->
    [<<"committed">>, <<"no-effect">>, <<"unknown">>].

execution_states() ->
    [<<"completed">>, <<"failed">>, <<"cancelled">>].

effects(Args) when is_map(Args) ->
    Certainty = effects_certainty(Args),
    Retry =
        maps:get(retry_safe, Args, false) =:= true andalso Certainty =/= <<"unknown">>,
    #{effect_certainty => Certainty, retry_authorized => Retry}.

outcome(Args) when is_map(Args) ->
    State = maps:get(execution_state, Args, <<"failed">>),
    case lists:member(State, execution_states()) of
        true -> ok;
        false -> erlang:error({invalid_execution_state, State})
    end,
    Reason = maps:get(reason_code, Args, maps:get(code, Args, undefined)),
    case is_binary(Reason) andalso byte_size(Reason) > 0 of
        true -> ok;
        false -> erlang:error(missing_reason_code)
    end,
    Effects = effects(Args),
    #{
        execution_state => State,
        reason_code => Reason,
        effect_certainty => maps:get(effect_certainty, Effects),
        retry_authorized => maps:get(retry_authorized, Effects)
    }.

metric_labels(Args) when is_map(Args) ->
    Allowed = [code, category, operation],
    case [Key || Key <- maps:keys(Args), not lists:member(Key, Allowed)] of
        [] -> ok;
        [Unbounded | _] -> erlang:error({unbounded_metric_label, Unbounded})
    end,
    case [Key || Key <- Allowed, not maps:is_key(Key, Args)] of
        [] -> ok;
        [Missing | _] -> erlang:error({missing_metric_label, Missing})
    end,
    Code = maps:get(code, Args),
    Category = maps:get(category, Args),
    Operation = maps:get(operation, Args),
    case maps:find(Code, known()) of
        error ->
            erlang:error({unknown_metric_code, Code});
        {ok, {ExpectedCategory, Owner}} ->
            case ExpectedCategory =:= Category of
                true -> ok;
                false -> erlang:error(metric_category_mismatch)
            end,
            case Owner of
                undefined ->
                    case maps:find(Code, multi()) of
                        {ok, Operations} ->
                            case lists:member(Operation, Operations) of
                                true -> ok;
                                false -> erlang:error(metric_operation_mismatch)
                            end;
                        error ->
                            erlang:error(metric_operation_mismatch)
                    end;
                _ ->
                    case Owner =:= Operation of
                        true -> ok;
                        false -> erlang:error(metric_operation_mismatch)
                    end
            end,
            #{code => Code, category => Category, operation => Operation}
    end.

effects_certainty(Args) ->
    Effective = maps:get(effect_verified, Args, false) =:= true,
    PreEffect = maps:get(pre_effect_verified, Args, false) =:= true,
    case {Effective, PreEffect} of
        {true, true} ->
            erlang:error(contradictory_effect_evidence);
        {true, false} ->
            <<"committed">>;
        {false, true} ->
            <<"no-effect">>;
        {false, false} ->
            primary_certainty(maps:get(primary, Args, undefined))
    end.

primary_certainty(undefined) ->
    <<"unknown">>;
primary_certainty(Primary) when is_map(Primary) ->
    case maps:get(effect_certainty, Primary, undefined) of
        undefined ->
            <<"unknown">>;
        Certainty ->
            case lists:member(Certainty, effect_certainties()) of
                true -> Certainty;
                false -> erlang:error({invalid_effect_certainty, Certainty})
            end
    end;
primary_certainty(_Primary) ->
    <<"unknown">>.

known() ->
    #{
        <<"AGENT_MODEL_REQUIRED">> => {<<"configuration">>, <<"run.validate">>},
        <<"AGENT_POLICY_REQUIRED">> => {<<"configuration">>, <<"run.validate">>},
        <<"AGENT_TOOL_SCOPE_REQUIRED">> => {<<"configuration">>, <<"run.validate">>},
        <<"AGENT_INVALID_OPTIONS">> => {<<"configuration">>, <<"run.validate">>},
        <<"AGENT_POLICY_DENIED">> => {<<"governance">>, <<"policy.authorize">>},
        <<"AGENT_TOOL_NOT_ALLOWED">> => {<<"governance">>, <<"tool.authorize">>},
        <<"AGENT_TOOL_NOT_SELECTED">> => {<<"governance">>, <<"tool.authorize">>},
        <<"AGENT_INTERRUPT_UNHANDLED">> => {<<"configuration">>, <<"approval.decide">>},
        <<"AGENT_INTERRUPT_DECISION_INVALID">> => {<<"governance">>, <<"approval.decide">>},
        <<"TOOL_NOT_FOUND">> => {<<"tool">>, <<"tool.resolve">>},
        <<"TOOL_RESULT">> => {<<"tool">>, <<"tool.result">>},
        <<"AGENT_MAX_STEPS">> => {<<"resource">>, <<"run.execute">>},
        <<"AGENT_MAX_TOKENS">> => {<<"resource">>, <<"run.execute">>},
        <<"AGENT_CONTEXT_BUDGET">> => {<<"resource">>, <<"context.prepare">>},
        <<"AGENT_TOOL_CALL_LIMIT">> => {<<"resource">>, <<"tool.invoke">>},
        <<"AGENT_SUBAGENT_UPDATE_UNSUPPORTED">> => {<<"lifecycle">>, <<"subagent.update">>},
        <<"AGENT_RUBRIC_FAILED">> => {<<"governance">>, <<"evaluation.grade">>},
        <<"CHECKPOINT_TYPE_NOT_ALLOWED">> => {<<"governance">>, <<"checkpoint.decode">>},
        <<"HTTP_BODY_TOO_LARGE">> => {<<"resource">>, <<"http.read">>},
        <<"PLUGIN_NOT_ACTIVE">> => {<<"lifecycle">>, <<"plugin.transition">>},
        <<"PLUGIN_INVALID_TRANSITION">> => {<<"lifecycle">>, <<"plugin.transition">>},
        <<"PLUGIN_DRAIN_TIMEOUT">> => {<<"lifecycle">>, <<"plugin.drain">>},
        <<"PLUGIN_DRAIN_CANCELED">> => {<<"lifecycle">>, <<"plugin.drain">>},
        <<"PLUGIN_INFLIGHT_UNDERFLOW">> => {<<"internal">>, <<"plugin.release">>},
        <<"AGENT_ABORTED">> => {<<"lifecycle">>, <<"run.execute">>},
        <<"AGENT_MIDDLEWARE">> => {<<"internal">>, <<"middleware.invoke">>},
        <<"AGENT_STREAM">> => {<<"lifecycle">>, undefined},
        <<"AGENT_OFFLOAD">> => {<<"internal">>, <<"tool.result">>},
        <<"PRAXO_ERROR">> => {<<"internal">>, <<"run.execute">>},
        <<"CHECKPOINT_ERROR">> => {<<"lifecycle">>, <<"checkpoint.store">>},
        <<"PLUGIN_INVALID_MANIFEST">> => {<<"configuration">>, <<"plugin.validate">>},
        <<"MCP_ERROR">> => {<<"transport">>, <<"mcp.call">>},
        <<"MCP_PROTOCOL">> => {<<"transport">>, <<"mcp.call">>},
        <<"MCP_TRANSPORT">> => {<<"transport">>, <<"mcp.call">>},
        <<"MCP_HANDSHAKE">> => {<<"transport">>, <<"mcp.call">>},
        <<"MCP_PAGINATION">> => {<<"transport">>, <<"mcp.call">>},
        <<"MCP_DUPLICATE_TOOL">> => {<<"configuration">>, <<"mcp.call">>},
        <<"MCP_TOOL_ERROR">> => {<<"tool">>, <<"mcp.call">>},
        <<"MCP_RPC">> => {<<"transport">>, <<"mcp.call">>},
        <<"MCP_TIMEOUT">> => {<<"transport">>, <<"mcp.call">>},
        <<"MCP_CLOSED">> => {<<"lifecycle">>, <<"mcp.call">>},
        <<"MCP_CANCELLED">> => {<<"lifecycle">>, <<"mcp.call">>},
        <<"AGENT_POLICY_FAILED">> => {<<"governance">>, <<"policy.authorize">>},
        <<"AGENT_MODEL_FAILED">> => {<<"model">>, undefined},
        <<"TOOL_ARGUMENTS_INVALID">> => {<<"tool">>, <<"tool.validate">>},
        <<"TOOL_INVOCATION_FAILED">> => {<<"tool">>, <<"tool.invoke">>},
        <<"AGENT_DEADLINE_EXCEEDED">> => {<<"lifecycle">>, undefined},
        <<"MIDDLEWARE_FAILED">> => {<<"internal">>, <<"middleware.invoke">>},
        <<"HOOK_FAILED">> => {<<"internal">>, <<"hook.invoke">>},
        <<"SINK_DELIVERY_FAILED">> => {<<"transport">>, <<"sink.emit">>},
        <<"STREAM_DELIVERY_FAILED">> => {<<"transport">>, <<"stream.deliver">>},
        <<"EXECUTION_CLEANUP_FAILED">> => {<<"lifecycle">>, <<"run.cleanup">>},
        <<"EXECUTION_INTERNAL">> => {<<"internal">>, <<"run.execute">>},
        <<"AGENT_MODEL_CALL_LIMIT">> => {<<"resource">>, undefined},
        <<"AGENT_STRUCTURED_OUTPUT">> => {<<"model">>, undefined},
        <<"AGENT_CANCELLED">> => {<<"lifecycle">>, undefined},
        <<"POLICY_ERROR">> => {<<"governance">>, undefined},
        <<"AGENT_APPROVAL_DENIED">> => {<<"governance">>, undefined},
        <<"MODEL_CONFIG">> => {<<"configuration">>, <<"run.validate">>},
        <<"MODEL_HTTP">> => {<<"transport">>, undefined},
        <<"MODEL_RESPONSE">> => {<<"model">>, undefined},
        <<"MODEL_STREAM">> => {<<"model">>, <<"model.stream">>},
        <<"MODEL_OPERATION_UNSUPPORTED">> => {<<"model">>, undefined}
    }.

multi() ->
    #{
        <<"AGENT_APPROVAL_DENIED">> => [<<"approval.decide">>, <<"tool.authorize">>],
        <<"POLICY_ERROR">> => [<<"policy.authorize">>, <<"run.validate">>],
        <<"AGENT_CANCELLED">> =>
            [<<"run.execute">>, <<"model.generate">>, <<"model.stream">>, <<"tool.invoke">>],
        <<"AGENT_DEADLINE_EXCEEDED">> =>
            [<<"run.execute">>, <<"model.generate">>, <<"model.stream">>, <<"tool.invoke">>],
        <<"AGENT_STREAM">> => [<<"model.stream">>, <<"stream.deliver">>],
        <<"AGENT_MODEL_CALL_LIMIT">> => [<<"model.generate">>, <<"model.stream">>],
        <<"AGENT_STRUCTURED_OUTPUT">> =>
            [<<"model.generate">>, <<"model.stream">>, <<"middleware.invoke">>],
        <<"MODEL_HTTP">> => [<<"model.generate">>, <<"model.stream">>],
        <<"MODEL_RESPONSE">> => [<<"model.generate">>, <<"model.stream">>],
        <<"MODEL_OPERATION_UNSUPPORTED">> => [<<"model.generate">>, <<"model.stream">>],
        <<"AGENT_MODEL_FAILED">> => [<<"model.generate">>, <<"model.stream">>]
    }.

fallback() ->
    #{
        <<"run.validate">> => {<<"AGENT_INVALID_OPTIONS">>, <<"configuration">>},
        <<"policy.authorize">> => {<<"AGENT_POLICY_FAILED">>, <<"governance">>},
        <<"model.generate">> => {<<"AGENT_MODEL_FAILED">>, <<"model">>},
        <<"model.stream">> => {<<"AGENT_MODEL_FAILED">>, <<"model">>},
        <<"tool.resolve">> => {<<"TOOL_NOT_FOUND">>, <<"tool">>},
        <<"tool.invoke">> => {<<"TOOL_INVOCATION_FAILED">>, <<"tool">>},
        <<"tool.result">> => {<<"TOOL_RESULT">>, <<"tool">>},
        <<"middleware.invoke">> => {<<"MIDDLEWARE_FAILED">>, <<"internal">>},
        <<"hook.invoke">> => {<<"HOOK_FAILED">>, <<"internal">>},
        <<"sink.emit">> => {<<"SINK_DELIVERY_FAILED">>, <<"transport">>},
        <<"stream.deliver">> => {<<"STREAM_DELIVERY_FAILED">>, <<"transport">>}
    }.
