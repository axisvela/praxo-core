-module(praxo_sink).
-export([new/0, multi/1, filter/2, pii_redacted/1, emit/2, kinds/1]).

new() ->
    #{mode => record, kinds => []}.

multi(Sinks) ->
    #{mode => multi, sinks => Sinks}.

filter(Target, Predicate) ->
    #{mode => filter, target => Target, predicate => Predicate}.

pii_redacted(Target) ->
    #{mode => pii_redacted, target => Target}.

emit(#{mode := multi, sinks := Sinks} = Sink, Event) ->
    Sink#{sinks => [emit(Current, Event) || Current <- Sinks]};
emit(#{mode := filter, target := Target, predicate := Predicate} = Sink, Event) ->
    case Predicate == [] orelse lists:member(maps:get(kind, Event), Predicate) of
        true -> Sink#{target => emit(Target, Event)};
        false -> Sink
    end;
emit(#{mode := pii_redacted, target := Target} = Sink, Event) ->
    Data = maps:get(data, Event, null),
    Redacted = Event#{data => praxo_middleware:redact_event_value(Data)},
    Sink#{target => emit(Target, Redacted)};
emit(Sink, Event) ->
    case maps:get(handler, Sink, undefined) of
        Handler when is_function(Handler, 1) -> _ = Handler(Event);
        _ -> ok
    end,
    Sink#{kinds => maps:get(kinds, Sink) ++ [maps:get(kind, Event)]}.

kinds(#{mode := multi, sinks := Sinks}) ->
    [kinds(Sink) || Sink <- Sinks];
kinds(#{mode := filter, target := Target}) ->
    kinds(Target);
kinds(#{mode := pii_redacted, target := Target}) ->
    kinds(Target);
kinds(Sink) ->
    maps:get(kinds, Sink).
