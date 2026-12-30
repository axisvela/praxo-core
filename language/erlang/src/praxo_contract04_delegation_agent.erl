-module(praxo_contract04_delegation_agent).

-export([run/5]).

run(Manager, Node, Options0, Session, Prompt) ->
    Key = {praxo_contract04_delegation_model, make_ref()},
    put(Key, maps:get(model, Options0)),
    SourceTools = case maps:get(candidate_tool_bindings, Options0, undefined) of
        Bindings when is_map(Bindings) -> maps:values(Bindings);
        _ -> maps:get(tools, Options0, [])
    end,
    WrappedTools = [wrap_tool(Manager, Node, Tool) || Tool <- SourceTools],
    PriorCancellation = maps:get(cancellation, Options0, undefined),
    Cancellation = fun() ->
        case cancellation_requested(Manager, Node) of
            true -> true;
            false -> prior_cancelled(PriorCancellation, Options0)
        end
    end,
    WrappedModel = fun(Request) ->
        delegated_model(Manager, Node, Key, Request)
    end,
    Effective = Options0#{
        model => WrappedModel,
        tools => WrappedTools,
        candidate_tool_bindings => undefined,
        cancellation => Cancellation
    },
    try praxo_contract04_agent:run(Effective, Session, Prompt)
    after
        erase(Key)
    end.

delegated_model(Manager, Node, Key, Request) ->
    case praxo_contract04_delegation:call(
        Manager, Node, <<"modelCalls">>, undefined, #{}) of
        <<"dispatched">> ->
            Inner = get(Key),
            Next = fun(NextRequest) ->
                delegated_model(Manager, Node, Key, NextRequest)
            end,
            case praxo_agent:generate(Inner, Request) of
                {ok, Response, Inner2} ->
                    put(Key, Inner2),
                    {ok, Response, Next};
                {error, Code, Inner2} ->
                    put(Key, Inner2),
                    {error, Code, Next};
                Other ->
                    Other
            end;
        Reason ->
            fail(Reason, <<"modelCalls">>)
    end.

wrap_tool(Manager, Node, Tool) when is_map(Tool) ->
    case maps:get(invoke, Tool, undefined) of
        Invoke when is_function(Invoke, 1) ->
            Tool#{
                invoke => fun(Arguments) ->
                    case praxo_contract04_delegation:call(
                        Manager, Node, <<"toolCalls">>, maps:get(name, Tool), Arguments) of
                        <<"dispatched">> ->
                            Invoke(Arguments);
                        Reason ->
                            fail(Reason, <<"toolCalls">>)
                    end
                end
            };
        _ ->
            Tool
    end;
wrap_tool(_Manager, _Node, Tool) ->
    Tool.

cancellation_requested(Manager, Node) ->
    try gen_server:call(Manager, {cancelled, Node}, infinity) of
        true -> true;
        _ -> false
    catch
        _:_ -> false
    end.

prior_cancelled(undefined, _Options) ->
    false;
prior_cancelled(Fun, _Options) when is_function(Fun, 0) ->
    try Fun() =:= true catch _:_ -> false end;
prior_cancelled(Fun, Options) when is_function(Fun, 1) ->
    try Fun(Options) =:= true catch _:_ -> false end;
prior_cancelled(true, _Options) ->
    true;
prior_cancelled(_, _Options) ->
    false.

fail(Reason, Unit) ->
    Code = error_code(Reason, Unit),
    {Category, Operation} = error_meta(Code),
    throw({praxo_candidate_error, Code, Category, Operation, {delegation, Reason}}).

error_code(<<"budget-denied">>, <<"modelCalls">>) -> <<"AGENT_MODEL_CALL_LIMIT">>;
error_code(<<"budget-denied">>, <<"toolCalls">>) -> <<"AGENT_TOOL_CALL_LIMIT">>;
error_code(<<"scope-denied">>, _) -> <<"AGENT_TOOL_NOT_ALLOWED">>;
error_code(<<"policy-error">>, _) -> <<"AGENT_POLICY_FAILED">>;
error_code(<<"policy-denied">>, _) -> <<"AGENT_POLICY_DENIED">>;
error_code(<<"cancelled">>, _) -> <<"AGENT_CANCELLED">>;
error_code(_, _) -> <<"AGENT_INVALID_OPTIONS">>.

error_meta(<<"AGENT_MODEL_CALL_LIMIT">>) ->
    {<<"resource">>, <<"model.generate">>};
error_meta(<<"AGENT_TOOL_CALL_LIMIT">>) ->
    {<<"resource">>, <<"tool.invoke">>};
error_meta(<<"AGENT_TOOL_NOT_ALLOWED">>) ->
    {<<"governance">>, <<"tool.authorize">>};
error_meta(<<"AGENT_POLICY_DENIED">>) ->
    {<<"governance">>, <<"policy.authorize">>};
error_meta(<<"AGENT_POLICY_FAILED">>) ->
    {<<"governance">>, <<"policy.authorize">>};
error_meta(<<"AGENT_CANCELLED">>) ->
    {<<"lifecycle">>, <<"tool.invoke">>};
error_meta(_) ->
    {<<"configuration">>, <<"run.validate">>}.
