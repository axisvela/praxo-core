invoke_tools(Options, Calls, Messages, RunId, Limit) ->
    Parallel =
        case maps:get(max_parallel_tools, Options, 1) of
            N when is_integer(N), N > 0 -> N;
            _ -> 1
        end,
    process_tool_batches(Options, Calls, Messages, RunId, Limit, Parallel, []).

process_tool_batches(Options, [], Messages, _RunId, Limit, _Parallel, Effective) ->
    {ok, Options, Messages, Effective, Limit};
process_tool_batches(Options, Calls, Messages, RunId, Limit, Parallel, Effective) ->
    case check_stop(Options) of
        {error, Code} ->
            tool_fail(Options, RunId, Code);
        ok ->
            Count = min(Parallel, length(Calls)),
            {Batch, Rest} = lists:split(Count, Calls),
            case prepare_batch(Options, Batch, RunId, Limit) of
                {ok, Prepared, Options1, Limit1} ->
                    BatchCalls = [Call || {_Index, _Tool, Call} <- Prepared],
                    case execute_batch(Options1, Prepared, Messages, RunId, Parallel) of
                        {ok, Options2, Messages1} ->
                            case check_cancelled(Options2) of
                                {error, Code} -> tool_fail(Options2, RunId, Code);
                                ok ->
                                    process_tool_batches(
                                        Options2,
                                        Rest,
                                        Messages1,
                                        RunId,
                                        Limit1,
                                        Parallel,
                                        Effective ++ BatchCalls
                                    )
                            end;
                        Error ->
                            Error
                    end;
                Error ->
                    Error
            end
    end.

rewrite_history(Options, Messages, Index, Message, EffectiveCalls) ->
    case maps:get(candidate, Options, false) of
        true ->
            replace_at(Messages, Index, Message#{tool_calls => EffectiveCalls});
        false ->
            Messages
    end.

prepare_batch(Options, Calls, RunId, Limit) ->
    prepare_batch(Options, Calls, RunId, Limit, []).

prepare_batch(Options, [], _RunId, Limit, Acc) ->
    {ok, lists:reverse(Acc), Options, Limit};
prepare_batch(Options, [Call | Rest], RunId, Limit, Acc) ->
    case prepare_tool(Options, Call, RunId, Limit) of
        {ok, Options1, Item, Limit1} ->
            prepare_batch(Options1, Rest, RunId, Limit1, [Item | Acc]);
        Error ->
            praxo_lifecycle:close_tools(Acc, Error),
            Error
    end.

prepare_tool(Options, Call, RunId, Limit) ->
    Span = praxo_lifecycle:start(toolAction),
    try prepare_tool_inner(Options, Call, RunId, Limit) of
        {ok, Options1, {Index, Tool, Call1}, Limit1} ->
            Wrapped = praxo_lifecycle:wrap_tool(Tool, Span),
            {ok, Options1, {Index, Wrapped, Call1}, Limit1};
        Error ->
            praxo_lifecycle:finish(Span, Error),
            Error
    catch Class:Reason:Stack ->
        praxo_lifecycle:finish(Span, {error, Reason}),
        erlang:raise(Class, Reason, Stack)
    end.

prepare_tool_inner(Options, Call, RunId, Limit) ->
    OriginalName = maps:get(name, Call),
    OriginalArguments = maps:get(arguments, Call),
    case allowed(Options, OriginalName) of
        false ->
            tool_fail(Options, RunId, <<"AGENT_TOOL_NOT_ALLOWED">>);
        true ->
            Action = praxo_models:action(
                <<"tool.invoke">>,
                maps:get(session_id, Options),
                OriginalName,
                OriginalArguments
            ),
            case authorize(Options, Action) of
                {error, Code} ->
                    tool_fail(Options, RunId, Code);
                ok ->
                    Active = lists:foldl(
                        fun(Middleware, Current) ->
                            case maps:get(before_tool, Middleware, undefined) of
                                undefined -> Current;
                                Fun -> Fun(Current)
                            end
                        end,
                        Call,
                        maps:get(middleware, Options)
                    ),
                    Name = maps:get(name, Active),
                    case allowed(Options, Name) of
                        false ->
                            tool_fail(Options, RunId, <<"AGENT_TOOL_NOT_ALLOWED">>);
                        true ->
                            case apply_interrupt(Options, Active, RunId) of
                                {error, Options1, Code} ->
                                    tool_fail(Options1, RunId, Code);
                                {skip, Options1, Call1, Value} ->
                                    {ok, Options1,
                                     {-1, interrupt_tool(Value), Call1}, Limit};
                                {ok, Options1, Active1} ->
                                    Name1 = maps:get(name, Active1),
                                    Arguments1 = maps:get(arguments, Active1),
                                    Changed = (Name1 =/= OriginalName) orelse
                                        (Arguments1 =/= OriginalArguments),
                                    FinalAction = praxo_models:action(
                                        <<"tool.invoke">>,
                                        maps:get(session_id, Options1),
                                        Name1,
                                        Arguments1
                                    ),
                                    Reauthorize = Changed orelse
                                        maps:get(candidate, Options1, false),
                                    case Reauthorize of
                                        true ->
                                            case authorize(Options1, FinalAction) of
                                                {error, Code} ->
                                                    tool_fail(Options1, RunId, Code);
                                                ok ->
                                                    prepare_selected_tool(
                                                        Options1, Active1, RunId, Limit
                                                    )
                                            end;
                                        false ->
                                            prepare_selected_tool(
                                                Options1, Active1, RunId, Limit
                                            )
                                    end
                            end
                    end
            end
    end.

interrupt_tool(Value) ->
    #{
        name => <<"interrupt.response">>,
        description => <<"interrupt response">>,
        calls => 0,
        invoke => fun(_Arguments) -> Value end
    }.

apply_interrupt(Options, Call, RunId) ->
    Name = maps:get(name, Call),
    case lists:member(Name, maps:get(interrupt_on, Options)) of
        false ->
            {ok, Options, Call};
        true ->
            case {maps:get(on_interrupt_decision, Options),
                  maps:get(on_interrupt, Options)} of
                {undefined, undefined} ->
                    {error, Options, <<"AGENT_INTERRUPT_UNHANDLED">>};
                {DecisionFun, _} when DecisionFun =/= undefined ->
                    Options1 = emit(
                        Options,
                        <<"tool.interrupt">>,
                        RunId,
                        #{<<"name">> => Name,
                          <<"arguments">> => maps:get(arguments, Call)}
                    ),
                    Decision = DecisionFun(#{
                        run_id => RunId,
                        session_id => maps:get(session_id, Options1),
                        call => Call
                    }),
                    case maps:get(action, Decision, <<>>) of
                        <<"approve">> ->
                            {ok, Options1, Call};
                        <<"edit">> ->
                            case maps:get(arguments, Decision, undefined) of
                                undefined ->
                                    {error, Options1,
                                     <<"AGENT_INTERRUPT_DECISION_INVALID">>};
                                Arguments ->
                                    {ok, Options1, Call#{arguments => Arguments}}
                            end;
                        <<"reject">> ->
                            {error, Options1, <<"AGENT_APPROVAL_DENIED">>};
                        <<"respond">> ->
                            {skip, Options1, Call,
                             maps:get(response, Decision, <<>>)};
                        _ ->
                            {error, Options1,
                             <<"AGENT_INTERRUPT_DECISION_INVALID">>}
                    end;
                {undefined, ApprovalFun} ->
                    Options1 = emit(
                        Options,
                        <<"tool.interrupt">>,
                        RunId,
                        #{<<"name">> => Name,
                          <<"arguments">> => maps:get(arguments, Call)}
                    ),
                    Approved = ApprovalFun(#{
                        run_id => RunId,
                        session_id => maps:get(session_id, Options1),
                        call => Call
                    }),
                    case Approved of
                        true -> {ok, Options1, Call};
                        _ -> {error, Options1, <<"AGENT_APPROVAL_DENIED">>}
                    end
            end
    end.

prepare_selected_tool(Options, Call, RunId, Limit) ->
    Name = maps:get(name, Call),
    Tools = maps:get(tools, Options),
    Index = praxo_util:index_of(
        fun(Tool) -> maps:get(name, Tool) == Name end,
        Tools
    ),
    Selection =
        case maps:get(tool_selection, Options) of
            undefined -> ok;
            Selected -> praxo_middleware:check_tool_selected(Selected, Name)
        end,
    case Selection of
        {error, Code} ->
            tool_fail(Options, RunId, Code);
        ok ->
            case Index of
                undefined ->
                    Options1 = emit(
                        Options,
                        <<"run.failed">>,
                        RunId,
                        #{<<"error">> => <<"tool not found">>}
                    ),
                    {error, <<"TOOL_NOT_FOUND">>, Options1};
                _ ->
                    case check_tool_limit(Limit) of
                        {error, Code, _} ->
                            tool_fail(Options, RunId, Code);
                        {ok, Limit1} ->
                            Tool = lists:nth(Index + 1, Tools),
                            Options1 = emit(
                                Options,
                                <<"tool.call">>,
                                RunId,
                                #{
                                    <<"name">> => Name,
                                    <<"arguments">> => maps:get(arguments, Call)
                                }
                            ),
                            {ok, Options1, {Index, Tool, Call}, Limit1}
                    end
            end
    end.

execute_batch(Options, Prepared, Messages, RunId, Parallel) ->
    try case maps:get(candidate, Options, false) of
        true ->
            execute_batch_candidate(Options, Prepared, Messages, RunId, Parallel);
        false ->
            execute_batch_legacy(Options, Prepared, Messages, Parallel)
    end of
        Result -> praxo_lifecycle:close_tools(Prepared, Result), Result
    catch Class:Reason:Stack ->
        praxo_lifecycle:close_tools(Prepared, {error, Reason}),
        erlang:raise(Class, Reason, Stack)
    end.

execute_batch_legacy(Options, Prepared, Messages, 1) ->
    lists:foldl(
        fun({Index, Tool, Call}, {ok, OptionsAcc, MessagesAcc}) ->
            {Tool1, Value0} = call(Tool, maps:get(arguments, Call)),
            UpdatedTools =
                case Index of
                    -1 -> maps:get(tools, OptionsAcc);
                    _ -> replace_at(maps:get(tools, OptionsAcc), Index, Tool1)
                end,
            OptionsAcc1 = OptionsAcc#{tools => UpdatedTools},
            Value =
                case maps:get(pii, OptionsAcc1) of
                    true -> praxo_middleware:redact_value(Value0);
                    false -> Value0
                end,
            MessagesAcc1 = MessagesAcc ++ [
                praxo_models:message_tool(
                    praxo_json:encode(Value),
                    maps:get(id, Call)
                )
            ],
            {ok, OptionsAcc1, MessagesAcc1}
        end,
        {ok, Options, Messages},
        Prepared
    );
execute_batch_legacy(Options, Prepared, Messages, _Parallel) ->
    Parent = self(),
    Correlation = praxo_execution_correlation:current(),
    Workers = lists:map(
        fun({Index, Tool, Call}) ->
            Ref = make_ref(),
            Remaining = praxo_execution:remaining_time(),
            {Pid, Mon} = spawn_monitor(fun() ->
                Scope = case Remaining of
                    undefined -> undefined;
                    _ -> praxo_execution:enter_deadline(Remaining)
                end,
                try
                    WorkerResult = with_worker_correlation(Correlation, fun() ->
                        call(Tool, maps:get(arguments, Call))
                    end),
                    Parent ! {Ref, WorkerResult}
                after
                    case Scope of
                        undefined -> ok;
                        _ -> praxo_execution:leave_deadline(Scope)
                    end
                end
            end),
            {Ref, Pid, Mon, Call, Index}
        end,
        Prepared
    ),
    collect_workers(Workers, Options, Messages, undefined).

collect_workers([], Options, Messages, undefined) ->
    {ok, Options, Messages};
collect_workers([], Options, _Messages, FirstError) ->
    {error, FirstError, Options};
collect_workers([{Ref, Pid, Mon, Call, Index} | Rest], Options, Messages, FirstError) ->
    case FirstError of
        undefined ->
            receive
                {Ref, {Tool1, Value0}} ->
                    drain_monitor(Mon),
                    {Options1, Messages1} =
                        apply_worker_result(Index, Tool1, Value0, Call, Options, Messages),
                    collect_workers(Rest, Options1, Messages1, undefined);
                {'DOWN', Mon, process, _, Reason} ->
                    collect_workers(Rest, Options, Messages, to_code(Reason))
            after
                30000 ->
                    kill_worker(Pid, Mon),
                    collect_workers(Rest, Options, Messages, <<"TOOL_TIMEOUT">>)
            end;
        _ ->
            kill_worker(Pid, Mon),
            collect_workers(Rest, Options, Messages, FirstError)
    end.

apply_worker_result(Index, Tool1, Value0, Call, Options, Messages) ->
    UpdatedTools =
        case Index of
            -1 -> maps:get(tools, Options);
            _ -> replace_at(maps:get(tools, Options), Index, Tool1)
        end,
    Options1 = Options#{tools => UpdatedTools},
    Value =
        case maps:get(pii, Options1) of
            true -> praxo_middleware:redact_value(Value0);
            false -> Value0
        end,
    Messages1 = Messages ++ [
        praxo_models:message_tool(
            praxo_json:encode(Value),
            maps:get(id, Call)
        )
    ],
    {Options1, Messages1}.

replace_at(List, Index, Value) ->
    lists:sublist(List, Index) ++ [Value] ++ lists:nthtail(Index + 1, List).

tool_fail(Options, RunId, Code) ->
    EffectiveCode = case praxo_execution:deadline_expired() of
        true -> <<"AGENT_DEADLINE_EXCEEDED">>;
        false -> Code
    end,
    {error, ErrorCode, Options1} = fail(Options, RunId, EffectiveCode),
    {error, ErrorCode, Options1}.
