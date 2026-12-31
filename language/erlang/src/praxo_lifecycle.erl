-module(praxo_lifecycle).
-export([with_options/2, start/1, finish/2, within/2, capture/0, restore/2,
    detach/1, wrap_tool/2, close_tools/2, classify/2]).

with_options(Options, Fun) ->
    Previous = capture(),
    Registry = ets:new(praxo_lifecycle_open, [set, public]),
    case maps:get(lifecycle_mode, Options, <<"lifecycle-v1">>) of
        <<"lifecycle-v1">> ->
            Context0 = case Previous of undefined -> #{}; _ -> Previous end,
            Observer = maps:get(lifecycle_observer, Options,
                maps:get(observer, Context0, undefined)),
            put(praxo_lifecycle, Context0#{observer => Observer,
                registry => Registry,
                remote => maps:get(observation_context, Options, undefined)});
        _ -> erase(praxo_lifecycle)
    end,
    try within(run, Fun)
    after ets:delete(Registry), set_context(Previous)
    end.

capture() -> get(praxo_lifecycle).

restore(Context, Fun) ->
    Previous = capture(),
    set_context(Context),
    try Fun()
    after set_context(Previous)
    end.

set_context(undefined) -> erase(praxo_lifecycle);
set_context(Context) -> put(praxo_lifecycle, Context).

start(Kind) ->
    case capture() of
        #{observer := Observer} = Context when is_function(Observer, 1) ->
            Parent = maps:get(span, Context, undefined),
            {TraceId, ParentId} = parent_ids(Parent, maps:get(remote, Context, undefined)),
            Guard = atomics:new(1, []),
            Span = #{span_kind => Kind, trace_id => TraceId, span_id => hex(8),
                parent_span_id => ParentId, started_at => erlang:system_time(nanosecond),
                monotonic_start => erlang:monotonic_time(nanosecond),
                correlation => praxo_execution_correlation:current(),
                observer => Observer, previous => Context, guard => Guard,
                registry => maps:get(registry, Context)},
            ets:insert(maps:get(registry, Context), {Guard, Span}),
            put(praxo_lifecycle, Context#{span => Span}),
            notify(Span, start),
            Span;
        _ -> undefined
    end.

parent_ids(#{trace_id := Trace, span_id := Span}, _) -> {Trace, Span};
parent_ids(_, Remote) when is_map(Remote) ->
    try praxo_correlation_observation:decode_observation(Remote) of
        Parsed -> {maps:get(<<"traceId">>, Parsed), maps:get(<<"spanId">>, Parsed)}
    catch _:_ -> {hex(16), undefined}
    end;
parent_ids(_, _) -> {hex(16), undefined}.

hex(Size) ->
    Bytes = crypto:strong_rand_bytes(Size),
    case Bytes =:= binary:copy(<<0>>, Size) of
        true -> hex(Size);
        false -> binary:encode_hex(Bytes, lowercase)
    end.

detach(undefined) -> ok;
detach(Span) -> set_context(maps:get(previous, Span)), ok.

finish(undefined, _) -> ok;
finish(Span, Result) ->
    case atomics:compare_exchange(maps:get(guard, Span), 1, 0, 1) of
        ok ->
            ets:delete(maps:get(registry, Span), maps:get(guard, Span)),
            End = erlang:system_time(nanosecond),
            Duration = max(0, erlang:monotonic_time(nanosecond) -
                maps:get(monotonic_start, Span)),
            Effective = case praxo_execution:deadline_expired() of
                true -> {error, <<"AGENT_DEADLINE_EXCEEDED">>};
                false -> Result
            end,
            Classification = classify(Effective, operation(maps:get(span_kind, Span))),
            notify(maps:merge(Span#{ended_at => max(End, maps:get(started_at, Span)),
                duration_ns => Duration}, Classification), 'end');
        _ -> ok
    end,
    case capture() of
        #{span := #{guard := Guard}} when Guard =:= map_get(guard, Span) -> detach(Span);
        _ -> ok
    end,
    ok.

within(Kind, Fun) ->
    Span = start(Kind),
    try Fun() of
        Result -> close_children(Span, Result), finish(Span, Result), Result
    catch Class:Reason:Stack ->
        close_children(Span, {error, Reason}),
        finish(Span, {error, Reason}),
        erlang:raise(Class, Reason, Stack)
    end.

close_children(undefined, _) -> ok;
close_children(#{span_kind := run} = Span, Result) ->
    Open = ets:tab2list(maps:get(registry, Span)),
    Children = [Child || {_, Child} <- Open,
        maps:get(guard, Child) =/= maps:get(guard, Span)],
    Sorted = lists:sort(fun(A, B) ->
        maps:get(started_at, A) > maps:get(started_at, B)
    end, Children),
    lists:foreach(fun(Child) -> finish(Child, Result) end, Sorted);
close_children(_, _) -> ok.

wrap_tool(Tool, Span) ->
    detach(Span),
    Context = case capture() of
        undefined -> undefined;
        C -> C#{span => Span}
    end,
    Invoke = maps:get(lifecycle_invoke, Tool, maps:get(invoke, Tool)),
    Tool#{lifecycle_span => Span, lifecycle_invoke => Invoke, invoke => fun(Arguments) ->
        restore(Context, fun() ->
            try within(toolAttempt, fun() -> Invoke(Arguments) end) of
                Result -> finish(Span, Result), Result
            catch Class:Reason:Stack ->
                finish(Span, {error, Reason}),
                erlang:raise(Class, Reason, Stack)
            end
        end)
    end}.

close_tools(Prepared, Result) ->
    lists:foreach(fun({_, Tool, _}) ->
        finish(maps:get(lifecycle_span, Tool, undefined), Result)
    end, Prepared).

classify({error, Code, _}, Operation) -> classify({error, Code}, Operation);
classify({error, Code}, Operation) ->
    Failure = praxo_candidate_errors:classify({praxo_error, Code}, Operation),
    Labels = praxo_candidate_errors:projection(Failure),
    Outcome = case Code of
        <<"AGENT_POLICY_DENIED">> -> <<"policy-denied">>;
        <<"AGENT_CANCELLED">> -> <<"cancelled">>;
        <<"AGENT_DEADLINE_EXCEEDED">> -> <<"timeout">>;
        <<"TOOL_TIMEOUT">> -> <<"timeout">>;
        _ -> <<"failed">>
    end,
    Labels#{outcome => Outcome};
classify({praxo_candidate_tool_failure, _, Failure}, Operation) ->
    classify({error, maps:get(code, Failure, undefined)}, Operation);
classify(_, Operation) ->
    #{outcome => <<"completed">>, code => <<"OK">>, category => <<"none">>,
        operation => Operation}.

operation(run) -> <<"run.execute">>;
operation(policy) -> <<"policy.evaluate">>;
operation(modelAction) -> <<"model.generate">>;
operation(modelAttempt) -> <<"model.generate">>;
operation(toolAction) -> <<"tool.invoke">>;
operation(toolAttempt) -> <<"tool.invoke">>.

notify(Span, Phase) ->
    Event = (maps:without([observer, previous, guard, monotonic_start, registry], Span))#{phase => Phase},
    try (maps:get(observer, Span))(Event)
    catch _:_ -> ok
    end,
    ok.
