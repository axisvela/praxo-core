execute_batch_candidate(Options, Prepared, Messages, RunId, Parallel) ->
    Outcomes = candidate_outcomes(Options, Prepared, Parallel),
    {Options2, Messages2, FirstError, ObservationError} =
        lists:foldl(
            fun(Outcome, {OAcc, MAcc, First, Obs}) ->
                {OAcc1, MAcc1, ApplyError} = apply_candidate_outcome(OAcc, MAcc, Outcome),
                Obs1 = observe_candidate_outcome(OAcc1, Outcome, Obs),
                First1 = first_candidate_error(candidate_error(Outcome), ApplyError, First),
                {OAcc1, MAcc1, First1, Obs1}
            end,
            {Options, Messages, undefined, undefined},
            Outcomes
        ),
    case {FirstError, ObservationError} of
        {undefined, undefined} ->
            {ok, Options2, Messages2};
        {{error, Code}, _} ->
            tool_fail(Options2, RunId, Code);
        {undefined, {error, Code}} ->
            tool_fail(Options2, RunId, Code)
    end.

candidate_outcomes(_Options, Prepared, 1) ->
    [candidate_run_one(Item) || Item <- Prepared];
candidate_outcomes(_Options, Prepared, _Parallel) ->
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
                    Result =
                        with_worker_correlation(Correlation, fun() ->
                            try call(Tool, maps:get(arguments, Call))
                            catch
                                Class:Reason:Stack -> {praxo_candidate_worker_error, Class, Reason, Stack}
                            end
                        end),
                    Parent ! {Ref, Result}
                after
                    case Scope of
                        undefined -> ok;
                        _ -> praxo_execution:leave_deadline(Scope)
                    end
                end
            end),
            {Ref, Pid, Mon, Index, Call}
        end,
        Prepared
    ),
    collect_candidate_workers(Workers).

candidate_run_one({Index, Tool, Call}) ->
    try call(Tool, maps:get(arguments, Call)) of
        {Tool1, {praxo_candidate_tool_failure, _Ref, Failure}} ->
            {Index, Call, undefined, maps:get(code, Failure), Failure, Tool1};
        {Tool1, Value} ->
            {Index, Call, Value, undefined, undefined, Tool1}
    catch
        Class:Reason:Stack ->
            {Index, Call, undefined, <<"TOOL_INVOCATION_FAILED">>, undefined,
                {Class, Reason, Stack}}
    end.

collect_candidate_workers(Workers) ->
    [
        receive_candidate_worker(Worker)
     || Worker <- Workers
    ].

receive_candidate_worker({Ref, Pid, Mon, Index, Call}) ->
    receive
        {Ref, {praxo_candidate_worker_error, Class, Reason, Stack}} ->
            drain_monitor(Mon),
            {Index, Call, undefined, <<"TOOL_INVOCATION_FAILED">>, undefined,
                {Class, Reason, Stack}};
        {Ref, {Tool1, {praxo_candidate_tool_failure, _MRef, Failure}}} ->
            drain_monitor(Mon),
            {Index, Call, undefined, maps:get(code, Failure), Failure, Tool1};
        {Ref, {Tool1, Value}} ->
            drain_monitor(Mon),
            {Index, Call, Value, undefined, undefined, Tool1};
        {'DOWN', Mon, process, _, Reason} ->
            {Index, Call, undefined, to_code(Reason), undefined, undefined}
    after
        30000 ->
            kill_worker(Pid, Mon),
            {Index, Call, undefined, <<"TOOL_TIMEOUT">>, undefined, undefined}
    end.

apply_candidate_outcome(Options, Messages, {Index, Call, Value, ErrorCode, Failure, ToolState}) ->
    Options1 = set_candidate_tool(Options, Index, ToolState),
    case ErrorCode of
        undefined ->
            case candidate_tool_message(Options1, Call, Value) of
                {ok, Message} -> {Options1, Messages ++ [Message], undefined};
                {error, Code} -> {Options1, Messages, {error, Code}}
            end;
        _ ->
            record_candidate_failure(Options1, Failure),
            {Options1, Messages, undefined}
    end.

candidate_tool_message(Options, Call, Value0) ->
    Value =
        case maps:get(pii, Options) of
            true -> praxo_middleware:redact_value(Value0);
            false -> Value0
        end,
    try praxo_json:encode(Value) of
        Encoded -> {ok, praxo_models:message_tool(Encoded, maps:get(id, Call))}
    catch
        _:_ -> {error, <<"TOOL_RESULT">>}
    end.

set_candidate_tool(Options, _Index, undefined) ->
    Options;
set_candidate_tool(Options, -1, _Tool) ->
    Options;
set_candidate_tool(Options, Index, Tool) ->
    Options#{tools => replace_at(maps:get(tools, Options), Index, Tool)}.

record_candidate_failure(_Options, undefined) ->
    ok;
record_candidate_failure(Options, Failure) ->
    case maps:get(failure_recorder, Options, undefined) of
        undefined -> ok;
        Fun -> _ = Fun(Failure), ok
    end.

observe_candidate_outcome(Options, {_Index, Call, Value, ErrorCode, Failure, _Tool}, Obs) ->
    case maps:get(on_tool_result, Options, undefined) of
        undefined ->
            Obs;
        Fun ->
            ErrorArg =
                case Failure of
                    undefined ->
                        case ErrorCode of
                            undefined -> undefined;
                            Code -> #{code => Code}
                        end;
                    _ ->
                        Failure
                end,
            try Fun(Call, Value, ErrorArg) of
                _ -> Obs
            catch
                _:_ -> first_observation_error(Obs)
            end
    end.

first_observation_error(undefined) ->
    {error, <<"HOOK_FAILED">>};
first_observation_error(Obs) ->
    Obs.

candidate_error({_Index, _Call, _Value, undefined, _Failure, _Tool}) ->
    undefined;
candidate_error({_Index, _Call, _Value, Code, _Failure, _Tool}) ->
    {error, Code}.

first_candidate_error(undefined, undefined, First) ->
    First;
first_candidate_error({error, Code}, _ApplyError, undefined) ->
    {error, Code};
first_candidate_error(undefined, {error, Code}, undefined) ->
    {error, Code};
first_candidate_error(_OutcomeError, _ApplyError, First) ->
    First.

drain_monitor(Mon) ->
    receive
        {'DOWN', Mon, process, _, _} -> ok
    after
        0 -> ok
    end.

kill_worker(Pid, Mon) ->
    exit(Pid, kill),
    receive
        {'DOWN', Mon, process, _, _} -> ok
    after
        5000 -> ok
    end.
