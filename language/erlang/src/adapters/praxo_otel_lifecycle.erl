-module(praxo_otel_lifecycle).
-export([new/2, observer/1, flush/1, stats/1, close/1]).

new(Endpoint, Options) ->
    Queue = ets:new(praxo_otel_queue, [ordered_set, public]),
    ets:insert(Queue, [{size, 0}, {dropped, 0}]),
    Links = validate_links(maps:get(links, Options, [])),
    #{endpoint => praxo_util:to_bin(Endpoint), queue => Queue,
        capacity => limit(maps:get(queue_capacity, Options, 256), 4096),
        batch_size => limit(maps:get(batch_size, Options, 128), 1024),
        service_name => service(maps:get(service_name, Options, <<"praxo-core">>)),
        include_correlation_ids => maps:get(include_correlation_ids, Options, false) =:= true,
        transport => maps:get(transport, Options, undefined),
        timeout => limit(maps:get(timeout, Options, 10000), 60000),
        metrics_endpoint => maps:get(metrics_endpoint, Options,
            binary:replace(praxo_util:to_bin(Endpoint), <<"/v1/traces">>, <<"/v1/metrics">>)),
        links => Links, mode => <<"lifecycle-v1">>}.

limit(N, Max) when is_integer(N), N > 0, N =< Max -> N;
limit(_, _) -> erlang:error(badarg).

service(Value) when is_binary(Value), byte_size(Value) > 0, byte_size(Value) =< 256 -> Value;
service(_) -> erlang:error(badarg).

validate_links(Links) when is_list(Links), length(Links) =< 16 ->
    [validate_link(Link) || Link <- Links];
validate_links(_) -> erlang:error(invalid_trace_links).

validate_link(#{<<"traceparent">> := Parent} = Link) ->
    Parsed = praxo_correlation_observation:validate_traceparent(Parent),
    State = maps:get(<<"tracestate">>, Link, undefined),
    _ = praxo_correlation_observation:validate_tracestate(State),
    Base = #{<<"traceId">> => maps:get(<<"traceId">>, Parsed),
        <<"spanId">> => maps:get(<<"spanId">>, Parsed)},
    case State of undefined -> Base; _ -> Base#{<<"traceState">> => State} end;
validate_link(_) -> erlang:error(invalid_trace_link).

observer(Sink) ->
    fun(#{phase := 'end'} = Event) -> enqueue(Sink, Event);
       (_) -> ok
    end.

enqueue(Sink, Event) ->
    Queue = maps:get(queue, Sink),
    try
        Safe = safe_event(Event),
        Size = ets:update_counter(Queue, size, 1),
        case Size =< maps:get(capacity, Sink) of
            true ->
                Id = erlang:unique_integer([positive, monotonic]),
                ets:insert(Queue, {{event, Id}, Safe}), ok;
            false ->
                ets:update_counter(Queue, size, -1),
                ets:update_counter(Queue, dropped, 1),
                {error, queue_full}
        end
    catch _:_ -> {error, closed}
    end.

safe_event(Event) ->
    Kind = maps:get(span_kind, Event),
    _ = name(Kind),
    Trace = maps:get(trace_id, Event),
    Span = maps:get(span_id, Event),
    _ = praxo_correlation_observation:format_traceparent(Trace, Span, <<"01">>),
    Parent = maps:get(parent_span_id, Event, undefined),
    case Parent of
        undefined -> ok;
        _ -> praxo_correlation_observation:format_traceparent(Trace, Parent, <<"01">>)
    end,
    Outcome0 = maps:get(outcome, Event, <<"unknown">>),
    Outcome = case lists:member(Outcome0,
        [<<"completed">>, <<"failed">>, <<"policy-denied">>, <<"cancelled">>,
            <<"timeout">>, <<"unknown">>]) of
        true -> Outcome0;
        false -> <<"unknown">>
    end,
    Operation = operation(Kind),
    Labels = case maps:get(code, Event, <<"OK">>) of
        <<"OK">> -> #{code => <<"OK">>, category => <<"none">>, operation => Operation};
        Code -> maps:without([outcome],
            praxo_lifecycle:classify({error, Code}, Operation))
    end,
    Start = nanos(maps:get(started_at, Event)),
    End = nanos(maps:get(ended_at, Event)),
    true = End >= Start,
    Duration = nanos(maps:get(duration_ns, Event)),
    Correlation = case maps:get(correlation, Event, undefined) of
        C when is_map(C) -> maps:filter(fun(_, V) ->
            is_binary(V) andalso byte_size(V) =< 128
        end, maps:with([run_id, root_run_id, parent_run_id,
            session_id, action_id, attempt_id], C));
        _ -> #{}
    end,
    maps:merge((maps:with([span_kind, trace_id, span_id, parent_span_id], Event))#{
        started_at => Start, ended_at => End, duration_ns => Duration, correlation => Correlation},
        Labels#{outcome => Outcome}).

nanos(N) when is_integer(N), N >= 0, N =< 18446744073709551615 -> N;
nanos(_) -> erlang:error(badarg).

stats(Sink) ->
    Q = maps:get(queue, Sink),
    #{queued => ets:lookup_element(Q, size, 2),
        dropped => ets:lookup_element(Q, dropped, 2)}.

close(Sink) -> ets:delete(maps:get(queue, Sink)), ok.

flush(Sink) ->
    Q = maps:get(queue, Sink),
    Entries = ets:select(Q, [{{{event, '$1'}, '$2'}, [], ['$_']}],
        maps:get(batch_size, Sink)),
    case Entries of
        '$end_of_table' -> ok;
        {Items, _} ->
            Taken = lists:flatmap(fun({Key, _}) ->
                case ets:take(Q, Key) of
                    [{_, Event}] -> ets:update_counter(Q, size, -1), [Event];
                    [] -> []
                end
            end, Items),
            case Taken of
                [] -> ok;
                _ -> export(Sink, Taken)
            end
    end.

export(Sink, Events) ->
    Trace = #{<<"resourceSpans">> => [#{
        <<"resource">> => resource(Sink),
        <<"scopeSpans">> => [#{<<"scope">> => #{<<"name">> => <<"praxo-core">>},
            <<"spans">> => [span(Sink, E) || E <- Events]}]}]},
    Metrics = #{<<"resourceMetrics">> => [#{
        <<"resource">> => resource(Sink),
        <<"scopeMetrics">> => [#{<<"scope">> => #{<<"name">> => <<"praxo-core">>},
            <<"metrics">> => lists:flatmap(fun metrics/1, Events)}]}]},
    TraceResult = send(Sink, maps:get(endpoint, Sink), Trace),
    MetricResult = send(Sink, maps:get(metrics_endpoint, Sink), Metrics),
    case TraceResult of ok -> MetricResult; Error -> Error end.

resource(Sink) ->
    #{<<"attributes">> => [attr(<<"service.name">>, maps:get(service_name, Sink))]}.

span(Sink, E) ->
    Kind = maps:get(span_kind, E),
    Outcome = maps:get(outcome, E),
    Attributes = [attr(<<"praxo.execution.outcome">>, Outcome)] ++ labels(E) ++ ids(Sink, E),
    Status = case Outcome of
        <<"completed">> -> 1;
        <<"failed">> -> 2;
        <<"timeout">> -> 2;
        _ -> 0
    end,
    Base = #{<<"traceId">> => maps:get(trace_id, E),
        <<"spanId">> => maps:get(span_id, E), <<"name">> => name(Kind), <<"kind">> => 1,
        <<"startTimeUnixNano">> => integer_to_binary(maps:get(started_at, E)),
        <<"endTimeUnixNano">> => integer_to_binary(maps:get(ended_at, E)),
        <<"attributes">> => Attributes, <<"links">> => maps:get(links, Sink),
        <<"status">> => #{<<"code">> => Status}},
    case maps:get(parent_span_id, E, undefined) of
        undefined -> Base;
        Parent -> Base#{<<"parentSpanId">> => Parent}
    end.

ids(#{include_correlation_ids := true}, E) ->
    C = maps:get(correlation, E, undefined),
    case is_map(C) of
        false -> [];
        true -> [attr(Name, Value) || {Key, Name} <-
            [{run_id, <<"praxo.run.id">>}, {root_run_id, <<"praxo.root_run.id">>},
             {parent_run_id, <<"praxo.parent_run.id">>}, {session_id, <<"praxo.session.id">>},
             {action_id, <<"praxo.action.id">>}, {attempt_id, <<"praxo.attempt.id">>}],
            Value <- [maps:get(Key, C, undefined)], is_binary(Value),
            byte_size(Value) > 0, byte_size(Value) =< 128]
    end;
ids(_, _) -> [].

labels(E) -> [attr(atom_to_binary(K, utf8), maps:get(K, E))
    || K <- [code, category, operation]].

metrics(#{span_kind := run} = E) ->
    [counter(<<"praxo.execution.runs">>, E),
        #{<<"name">> => <<"praxo.execution.run.duration">>, <<"unit">> => <<"s">>,
          <<"histogram">> => #{<<"aggregationTemporality">> => 1,
            <<"dataPoints">> => [(point(E))#{
                <<"count">> => <<"1">>,
                <<"sum">> => maps:get(duration_ns, E) / 1000000000,
                <<"bucketCounts">> => [<<"1">>], <<"explicitBounds">> => []}]}}];
metrics(#{span_kind := Kind} = E) when Kind =:= modelAttempt; Kind =:= toolAttempt ->
    [counter(<<"praxo.execution.attempts">>, E)];
metrics(_) -> [].

counter(Name, E) ->
    #{<<"name">> => Name, <<"sum">> => #{<<"aggregationTemporality">> => 1,
        <<"isMonotonic">> => true,
        <<"dataPoints">> => [(point(E))#{<<"asInt">> => <<"1">>}]}}.

point(E) ->
    #{<<"attributes">> => labels(E),
        <<"startTimeUnixNano">> => integer_to_binary(maps:get(started_at, E)),
        <<"timeUnixNano">> => integer_to_binary(maps:get(ended_at, E))}.

attr(Key, Value) ->
    #{<<"key">> => Key, <<"value">> => #{<<"stringValue">> => Value}}.

name(run) -> <<"agent.run">>;
name(policy) -> <<"policy.evaluate">>;
name(modelAction) -> <<"model.generate">>;
name(modelAttempt) -> <<"model.attempt">>;
name(toolAction) -> <<"tool.invoke">>;
name(toolAttempt) -> <<"tool.attempt">>.

operation(run) -> <<"run.execute">>;
operation(policy) -> <<"policy.evaluate">>;
operation(modelAction) -> <<"model.generate">>;
operation(modelAttempt) -> <<"model.generate">>;
operation(toolAction) -> <<"tool.invoke">>;
operation(toolAttempt) -> <<"tool.invoke">>.

send(Sink, Endpoint, Payload) ->
    Body = praxo_json:encode(Payload),
    Headers = [{"content-type", "application/json"}],
    try case maps:get(transport, Sink) of
        undefined ->
            _ = application:ensure_all_started(inets),
            _ = application:ensure_all_started(ssl),
            Request = {binary_to_list(Endpoint), Headers, "application/json", Body},
            case httpc:request(post, Request,
                [{timeout, maps:get(timeout, Sink)}, {connect_timeout, maps:get(timeout, Sink)},
                    {autoredirect, false}], [{body_format, binary}]) of
                {ok, {{_, Status, _}, _, _}} when Status >= 200, Status < 300 -> ok;
                _ -> {error, otlp_export_failed}
            end;
        Transport ->
            case Transport(Endpoint, Body, Headers) of
                {ok, Status, _} when Status >= 200, Status < 300 -> ok;
                _ -> {error, otlp_export_failed}
            end
    end catch _:_ -> {error, otlp_export_failed}
    end.
