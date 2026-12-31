-module(praxo_lifecycle_tests).

-export([run/0]).

check(true, _Label) -> ok;
check(false, Label) -> erlang:error({lifecycle_check_failed, Label});
check(Other, Label) -> erlang:error({lifecycle_check_failed, Label, Other}).

allow(_Action) -> #{allowed => true, reason => <<>>}.

session() -> praxo_models:session(<<"session-private">>).

done() -> praxo_models:response(praxo_models:message_assistant(<<"private-output">>)).

tool_request() ->
    praxo_models:response(praxo_models:message_assistant(<<"">>, [
        praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"argument-private">>})
    ])).

drain(Ref) -> drain(Ref, []).
drain(Ref, Acc) ->
    receive
        {lifecycle_event, Ref, Event} -> drain(Ref, [Event | Acc])
    after 0 -> lists:reverse(Acc)
    end.

drain_otel(Ref) -> drain_otel(Ref, []).
drain_otel(Ref, Acc) ->
    receive
        {otel_request, Ref, Endpoint, Body, Headers} ->
            drain_otel(Ref, [{Endpoint, Body, Headers} | Acc])
    after 0 -> lists:reverse(Acc)
    end.

ends(Events, Kind) ->
    [Event || Event <- Events,
        maps:get(span_kind, Event) =:= Kind,
        maps:get(phase, Event) =:= 'end'].

starts(Events, Kind) ->
    [Event || Event <- Events,
        maps:get(span_kind, Event) =:= Kind,
        maps:get(phase, Event) =:= start].

parent_kind(Events, ChildKind, ParentKind) ->
    Parents = maps:from_list([{maps:get(span_id, Event), maps:get(span_kind, Event)}
        || Event <- starts(Events, run) ++ starts(Events, policy) ++
            starts(Events, modelAction) ++ starts(Events, modelAttempt) ++
            starts(Events, toolAction) ++ starts(Events, toolAttempt)]),
    lists:any(fun(Event) ->
        case maps:get(parent_span_id, Event, undefined) of
            undefined -> false;
            ParentId -> maps:get(ParentId, Parents, none) =:= ParentKind
        end
    end, starts(Events, ChildKind)).

go(Options) ->
    praxo_candidate:run(Options, session(), <<"private-prompt">>).

success() ->
    Ref = make_ref(),
    Parent = self(),
    Observer = fun(Event) -> Parent ! {lifecycle_event, Ref, Event} end,
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) -> Arguments end),
    Model = praxo_agent:scripted_model([tool_request(), done()]),
    Options0 = (praxo_candidate:new_options(Model))#{
        tools => [Tool],
        policy => fun allow/1,
        lifecycle_observer => Observer
    },
    Options = praxo_candidate:set_scope(Options0, [<<"echo">>]),
    {ok, Result, _} = go(Options),
    check(maps:get(output, Result) =:= <<"private-output">>, result_output),
    Events = drain(Ref),
    Starts = [E || E <- Events, maps:get(phase, E) =:= start],
    Ends = [E || E <- Events, maps:get(phase, E) =:= 'end'],
    check(length(Starts) =:= length(Ends) andalso Starts =/= [], balanced),
    lists:foreach(fun(Kind) ->
        End = ends(Events, Kind),
        check(End =/= [], {missing_end, Kind}),
        check(lists:all(fun(E) -> maps:get(outcome, E) =:= <<"completed">> end, End),
            {completed, Kind})
    end, [run, policy, modelAction, modelAttempt, toolAction, toolAttempt]),
    check(parent_kind(Events, modelAction, run), model_parent),
    check(parent_kind(Events, policy, modelAction), policy_parent),
    check(parent_kind(Events, modelAttempt, modelAction), attempt_parent),
    check(parent_kind(Events, toolAction, run), tool_parent),
    check(parent_kind(Events, toolAttempt, toolAction), tool_attempt_parent),
    Attempt = hd(ends(Events, modelAttempt)),
    check(maps:get(action_id, Attempt, <<>>) =/= <<>> orelse
        maps:get(correlation, Attempt, #{}) =/= #{}, correlation_present).

observer_isolation() ->
    Model = praxo_agent:scripted_model([done()]),
    Observer = fun(_Event) -> erlang:error(observer_failed) end,
    Options0 = (praxo_candidate:new_options(Model))#{
        policy => fun allow/1,
        lifecycle_observer => Observer
    },
    Options = praxo_candidate:set_scope(Options0, []),
    {ok, Result, _} = go(Options),
    check(maps:get(output, Result) =:= <<"private-output">>, isolated_result).

denial() ->
    Ref = make_ref(),
    Parent = self(),
    Observer = fun(Event) -> Parent ! {lifecycle_event, Ref, Event} end,
    Deny = fun(Action) ->
        case maps:get(kind, Action) of
            <<"model.generate">> -> #{allowed => false, reason => <<"blocked">>};
            _ -> #{allowed => true, reason => <<>>}
        end
    end,
    Model = praxo_agent:scripted_model([done()]),
    Options0 = (praxo_candidate:new_options(Model))#{
        policy => Deny,
        lifecycle_observer => Observer
    },
    Options = praxo_candidate:set_scope(Options0, []),
    {error, Failure, _} = go(Options),
    check(maps:get(code, Failure) =:= <<"AGENT_POLICY_DENIED">>, denial_code),
    Events = drain(Ref),
    PolicyEnds = ends(Events, policy),
    check(lists:any(fun(E) -> maps:get(outcome, E) =:= <<"policy-denied">> end, PolicyEnds),
        denial_outcome),
    check(ends(Events, modelAttempt) =:= [], denied_no_attempt).

retry() ->
    Ref = make_ref(),
    Parent = self(),
    put(lifecycle_attempts, 0),
    Model = #{generate => fun(_Request) ->
        Count = get(lifecycle_attempts),
        put(lifecycle_attempts, Count + 1),
        case Count of
            0 -> {error, <<"PROVIDER_HTTP">>, praxo_agent:failing_model()};
            _ -> {ok, done(), praxo_agent:failing_model()}
        end
    end},
    Middleware = fun(Next) ->
        fun(Kind, Request) ->
            case Next(Kind, Request) of
                {error, _Code, _Model} -> Next(Kind, Request);
                Other -> Other
            end
        end
    end,
    Options0 = praxo_candidate:model_middleware((praxo_candidate:new_options(Model))#{
        policy => fun allow/1,
        lifecycle_observer => fun(Event) -> Parent ! {lifecycle_event, Ref, Event} end
    }, [Middleware]),
    Options = praxo_candidate:set_scope(Options0, []),
    {ok, Result, _} = go(Options),
    check(maps:get(output, Result) =:= <<"private-output">>, retry_output),
    Events = drain(Ref),
    check(length(ends(Events, modelAction)) =:= 1, retry_one_action),
    Attempts = ends(Events, modelAttempt),
    check(length(Attempts) =:= 2, {retry_two_attempts, length(Attempts)}),
    [First, Second] = Attempts,
    check(maps:get(outcome, First) =:= <<"failed">> andalso
        maps:get(outcome, Second) =:= <<"completed">>, retry_outcomes),
    check(maps:get(span_id, First) =/= maps:get(span_id, Second), retry_attempt_ids),
    check(maps:get(parent_span_id, First) =:= maps:get(parent_span_id, Second),
        retry_parent).

adapter_test() ->
    Ref = make_ref(),
    Parent = self(),
    Transport = fun(Endpoint, Body, Headers) ->
        Parent ! {otel_request, Ref, Endpoint, Body, Headers},
        {ok, 200, <<>>}
    end,
    Link = #{<<"traceparent">> =>
        <<"00-abcdefabcdefabcdefabcdefabcdefab-abcdefabcdefabcd-01">>},
    Sink = praxo_otel_lifecycle:new(<<"http://127.0.0.1:4318/v1/traces">>, #{
        transport => Transport,
        include_correlation_ids => true,
        links => [Link]
    }),
    Model = praxo_agent:scripted_model([tool_request(), done()]),
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) -> Arguments end),
    Options0 = (praxo_candidate:new_options(Model))#{
        tools => [Tool],
        policy => fun allow/1,
        lifecycle_observer => praxo_otel_lifecycle:observer(Sink),
        observation_context => #{
            <<"traceparent">> => <<"00-12345678901234567890123456789012-1234567890123456-00">>,
            <<"tracestate">> => <<"vendor=value">>
        }
    },
    Options = praxo_candidate:set_scope(Options0, [<<"echo">>]),
    {ok, _, _} = go(Options),
    Stats = praxo_otel_lifecycle:stats(Sink),
    check(maps:get(queued, Stats) > 0, adapter_pending),
    check(drain_otel(Ref) =:= [], no_io_during_execution),
    check(praxo_otel_lifecycle:flush(Sink) =:= ok, adapter_flush),
    Requests = drain_otel(Ref),
    check(Requests =/= [], exported_requests),
    Joined = lists:foldl(fun({_Endpoint, Body, Headers}, Acc) ->
        Header = proplists:get_value("content-type", Headers),
        check(Header =:= "application/json", content_type),
        <<Acc/binary, Body/binary>>
    end, <<>>, Requests),
    lists:foreach(fun(Needle) ->
        check(binary:match(Joined, Needle) =/= nomatch, {exported, Needle})
    end, [<<"agent.run">>, <<"praxo.run.id">>,
        <<"12345678901234567890123456789012">>, <<"abcdefabcdefabcd">>,
        <<"praxo.execution.runs">>]),
    lists:foreach(fun(Forbidden) ->
        check(binary:match(Joined, Forbidden) =:= nomatch, {privacy, Forbidden})
    end, [<<"private-prompt">>, <<"private-output">>, <<"argument-private">>]),
    praxo_otel_lifecycle:close(Sink).

bounded_queue() ->
    Ref = make_ref(),
    Parent = self(),
    Transport = fun(_Endpoint, _Body, _Headers) ->
        Parent ! {otel_request, Ref, <<>>, <<>>, []},
        {ok, 200, <<>>}
    end,
    Sink = praxo_otel_lifecycle:new(<<"http://127.0.0.1:4318/v1/traces">>, #{
        transport => Transport,
        queue_capacity => 1
    }),
    Observer = praxo_otel_lifecycle:observer(Sink),
    Event = #{
        phase => 'end',
        span_kind => run,
        trace_id => <<"12345678901234567890123456789012">>,
        span_id => <<"1234567890123456">>,
        started_at => 1000000000000,
        ended_at => 1000000001000,
        duration_ns => 1000,
        code => <<"OK">>, category => <<"none">>, operation => <<"run.execute">>,
        outcome => <<"completed">>, correlation => #{run_id => <<"r">>}
    },
    lists:foreach(fun(_) -> Observer(Event) end, lists:seq(1, 8)),
    Stats = praxo_otel_lifecycle:stats(Sink),
    check(maps:get(queued, Stats) =:= 1 andalso maps:get(dropped, Stats) >= 1,
        bounded_stats),
    praxo_otel_lifecycle:close(Sink).

invalid_link() ->
    Rejected = try
        praxo_otel_lifecycle:new(<<"http://127.0.0.1:4318/v1/traces">>, #{
            links => [#{<<"traceparent">> =>
                <<"00-00000000000000000000000000000000-1234567890123456-01">>}]
        }),
        false
    catch _:_ -> true
    end,
    check(Rejected, invalid_link_rejected).

run() ->
    success(),
    observer_isolation(),
    denial(),
    retry(),
    adapter_test(),
    bounded_queue(),
    invalid_link(),
    io:format("erlang lifecycle OTLP tests passed~n").
