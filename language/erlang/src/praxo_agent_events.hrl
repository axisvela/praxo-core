safe_emit(Options, Kind) ->
    try
        {ok, emit(Options, Kind)}
    catch
        _:Reason -> {error, Reason}
    end.

emit(Options, Kind) ->
    emit(Options, Kind, undefined, null).

emit(Options, Kind, RunId) ->
    emit(Options, Kind, RunId, null).

emit(Options, Kind, RunId, Data) ->
    case maps:get(events, Options) of
        undefined ->
            Options;
        Sink ->
            Event = praxo_models:event(Kind, maps:get(session_id, Options), RunId, Data),
            Options#{events => praxo_sink:emit(Sink, Event)}
    end.

check_stop(Options) ->
    case praxo_execution:deadline_expired() of
        true ->
            {error, <<"AGENT_DEADLINE_EXCEEDED">>};
        false ->
            check_cancelled(Options)
    end.

check_cancelled(Options) ->
    case maps:get(cancellation, Options, undefined) of
        undefined ->
            ok;
        Cancellation when is_function(Cancellation, 0) ->
            case Cancellation() of
                true -> {error, <<"AGENT_CANCELLED">>};
                _ -> ok
            end;
        Cancellation when is_function(Cancellation, 1) ->
            case Cancellation(Options) of
                true -> {error, <<"AGENT_CANCELLED">>};
                _ -> ok
            end;
        true ->
            {error, <<"AGENT_CANCELLED">>};
        _ ->
            ok
    end.

emit_stream(Options, RunId, Kind, Step, Data) ->
    case maps:get(on_stream, Options, undefined) of
        undefined ->
            ok;
        Fun ->
            Part = praxo_models:stream_part(
                RunId,
                maps:get(session_id, Options),
                Kind,
                Step,
                Data
            ),
            try
                Fun(Part),
                ok
            catch
                _:_ -> {error, <<"STREAM_ERROR">>}
            end
    end.

maybe_emit_cancel_projection(Options, RunId, <<"AGENT_CANCELLED">>) ->
    try
        _ = emit_stream(Options, RunId, <<"values">>, 0, #{
            <<"status">> => <<"cancelled">>,
            <<"reason">> => <<"AGENT_CANCELLED">>
        }),
        ok
    catch
        _:_ -> ok
    end;
maybe_emit_cancel_projection(_Options, _RunId, _Code) ->
    ok.

emit_failure(Options, RunId, Code) ->
    try
        {emit(Options, <<"run.failed">>, RunId, #{<<"error">> => Code}), undefined}
    catch
        _:Reason -> {Options, Reason}
    end.

secondary_from_error(undefined) ->
    skip;
secondary_from_error({praxo_candidate_abort, _}) ->
    skip;
secondary_from_error(Error) when is_map(Error); is_binary(Error) ->
    Error;
secondary_from_error(Error) ->
    to_code(Error).

attach_secondary_error(Options, Error, Primary) ->
    case secondary_from_error(Error) of
        skip ->
            Options;
        Secondary when Secondary =:= Primary ->
            Options;
        Secondary ->
            praxo_execution:attach_secondary(Options, Secondary)
    end.

fail(Options, RunId, Code) ->
    Cleanup = after_run(Options, undefined, Code),
    OptionsA = attach_secondary_error(Options, Cleanup, Code),
    maybe_emit_cancel_projection(OptionsA, RunId, Code),
    record_primary(OptionsA, Code),
    {OptionsB, ReportError} = emit_failure(OptionsA, RunId, Code),
    Options1 = attach_secondary_error(OptionsB, ReportError, Code),
    {error, Code, Options1}.

terminal_fail(Options, RunId, Code) ->
    maybe_emit_cancel_projection(Options, RunId, Code),
    record_primary(Options, Code),
    {OptionsB, ReportError} = emit_failure(Options, RunId, Code),
    Options1 = attach_secondary_error(OptionsB, ReportError, Code),
    {error, Code, Options1}.

record_primary(Options, Code) when is_binary(Code) ->
    case maps:get(primary_recorder, Options, undefined) of
        undefined -> ok;
        Fun -> _ = Fun(Code), ok
    end;
record_primary(_Options, _Code) ->
    ok.
