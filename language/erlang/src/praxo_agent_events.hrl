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

fail(Options, RunId, Code) ->
    _ = after_run(Options, undefined, Code),
    maybe_emit_cancel_projection(Options, RunId, Code),
    record_primary(Options, Code),
    Options1 =
        try
            emit(Options, <<"run.failed">>, RunId, #{<<"error">> => Code})
        catch
            _:_ -> Options
        end,
    {error, Code, Options1}.

terminal_fail(Options, RunId, Code) ->
    maybe_emit_cancel_projection(Options, RunId, Code),
    record_primary(Options, Code),
    Options1 =
        try
            emit(Options, <<"run.failed">>, RunId, #{<<"error">> => Code})
        catch
            _:_ -> Options
        end,
    {error, Code, Options1}.

record_primary(Options, Code) when is_binary(Code) ->
    case maps:get(primary_recorder, Options, undefined) of
        undefined -> ok;
        Fun -> _ = Fun(Code), ok
    end;
record_primary(_Options, _Code) ->
    ok.
