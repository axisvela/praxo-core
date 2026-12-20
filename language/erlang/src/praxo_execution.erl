-module(praxo_execution).

-export([
    enter_deadline/1,
    leave_deadline/1,
    with_deadline/2,
    current_deadline/0,
    remaining_time/0,
    deadline_expired/0,
    deadline_owned/0,
    deadline_active/0,
    outcome_record/4,
    validate_outcome_record/1,
    new_memory_outcome_ledger/0,
    delete_memory_outcome_ledger/1,
    record_outcome/2,
    memory_outcome_ledger_load/2,
    memory_outcome_ledger_records/1,
    secondary_errors/1,
    attach_secondary/2
]).

-define(DEADLINE_AT, '$praxo_deadline_at').
-define(DEADLINE_OWNED, '$praxo_deadline_owned').

enter_deadline(TimeoutMs) when is_integer(TimeoutMs), TimeoutMs > 0 ->
    PreviousAt = get(?DEADLINE_AT),
    PreviousOwned = get(?DEADLINE_OWNED),
    Now = erlang:monotonic_time(millisecond),
    DeadlineAt = case PreviousAt of
        undefined -> Now + TimeoutMs;
        Existing -> min(Existing, Now + TimeoutMs)
    end,
    put(?DEADLINE_AT, DeadlineAt),
    put(?DEADLINE_OWNED, true),
    #{previous_at => PreviousAt, previous_owned => PreviousOwned}.

leave_deadline(#{previous_at := PreviousAt, previous_owned := PreviousOwned}) ->
    case PreviousAt of
        undefined -> erase(?DEADLINE_AT);
        _ -> put(?DEADLINE_AT, PreviousAt)
    end,
    case PreviousOwned of
        undefined -> erase(?DEADLINE_OWNED);
        _ -> put(?DEADLINE_OWNED, PreviousOwned)
    end,
    ok;
leave_deadline(_Other) ->
    ok.

with_deadline(TimeoutMs, Fun) when is_function(Fun, 0) ->
    Scope = enter_deadline(TimeoutMs),
    try Fun() after leave_deadline(Scope) end.

current_deadline() ->
    get(?DEADLINE_AT).

deadline_active() ->
    get(?DEADLINE_AT) =/= undefined.

remaining_time() ->
    case get(?DEADLINE_AT) of
        undefined ->
            undefined;
        DeadlineAt ->
            Remaining = DeadlineAt - erlang:monotonic_time(millisecond),
            case Remaining < 0 of
                true -> 0;
                false -> Remaining
            end
    end.

deadline_expired() ->
    case get(?DEADLINE_AT) of
        undefined -> false;
        DeadlineAt -> erlang:monotonic_time(millisecond) >= DeadlineAt
    end.

deadline_owned() ->
    get(?DEADLINE_OWNED) =:= true.

outcome_record(RunId, SessionId, State, Reason) ->
    #{
        run_id => RunId,
        session_id => SessionId,
        state => State,
        reason => Reason,
        effect_certainty => <<"unknown">>,
        retry_authorized => false
    }.

validate_outcome_record(Record) when is_map(Record) ->
    RunId = maps:get(run_id, Record, undefined),
    State = maps:get(state, Record, undefined),
    Reason = maps:get(reason, Record, undefined),
    Certainty = maps:get(effect_certainty, Record, undefined),
    Retry = maps:get(retry_authorized, Record, false),
    if
        not is_binary(RunId) orelse byte_size(RunId) =:= 0 ->
            {error, outcome_run_id_required};
        State =/= <<"succeeded">> andalso State =/= <<"failed">>
                andalso State =/= <<"cancelled">> ->
            {error, {invalid_outcome_state, State}};
        not is_binary(Reason) orelse byte_size(Reason) =:= 0 ->
            {error, outcome_reason_required};
        Certainty =/= <<"committed">> andalso Certainty =/= <<"no-effect">>
                andalso Certainty =/= <<"unknown">> ->
            {error, {invalid_effect_certainty, Certainty}};
        Retry =:= true andalso Certainty =:= <<"unknown">> ->
            {error, retry_requires_known_effect_certainty};
        true ->
            ok
    end;
validate_outcome_record(_Other) ->
    {error, invalid_outcome_record}.

new_memory_outcome_ledger() ->
    Table = ets:new(praxo_memory_outcome_ledger, [set, public]),
    #{
        kind => memory_outcome_ledger,
        table => Table,
        record_outcome => fun(Record) -> memory_record(Table, Record) end
    }.

delete_memory_outcome_ledger(#{kind := memory_outcome_ledger, table := Table}) ->
    case ets:info(Table) of
        undefined -> ok;
        _ -> ets:delete(Table), ok
    end;
delete_memory_outcome_ledger(_Ledger) ->
    ok.

memory_record(Table, Record) ->
    case validate_outcome_record(Record) of
        ok -> memory_store(Table, Record);
        {error, _} = Error -> Error
    end.

memory_store(Table, Record) ->
    RunId = maps:get(run_id, Record),
    case ets:lookup(Table, {record, RunId}) of
        [] ->
            Order = case ets:lookup(Table, order) of
                [{order, Existing}] -> Existing;
                [] -> []
            end,
            ets:insert(Table, {order, Order ++ [RunId]});
        _ ->
            ok
    end,
    ets:insert(Table, {{record, RunId}, Record}),
    ok.

record_outcome(Ledger, Record) ->
    case validate_outcome_record(Record) of
        ok ->
            try call_ledger(Ledger, Record) of
                ok -> ok;
                {ok, _} -> ok;
                {error, Reason} -> {error, Reason};
                Other -> {error, {invalid_outcome_ledger_result, Other}}
            catch
                Class:Reason:Stack ->
                    {error, {outcome_ledger_exception, {Class, Reason, Stack}}}
            end;
        {error, _} = Error ->
            Error
    end.

call_ledger(#{kind := memory_outcome_ledger, table := Table}, Record) ->
    memory_store(Table, Record);
call_ledger(#{record_outcome := Fun}, Record) when is_function(Fun, 1) ->
    Fun(Record);
call_ledger(Fun, Record) when is_function(Fun, 1) ->
    Fun(Record);
call_ledger(_Ledger, _Record) ->
    {error, invalid_outcome_ledger}.

memory_outcome_ledger_load(#{kind := memory_outcome_ledger, table := Table}, RunId) ->
    case ets:lookup(Table, {record, RunId}) of
        [{_, Record}] -> {ok, Record};
        [] -> not_found
    end;
memory_outcome_ledger_load(_Ledger, _RunId) ->
    not_found.

memory_outcome_ledger_records(#{kind := memory_outcome_ledger, table := Table}) ->
    Order = case ets:lookup(Table, order) of
        [{order, Existing}] -> Existing;
        [] -> []
    end,
    [
        Record
     || RunId <- Order,
        [{_, Record}] <- [ets:lookup(Table, {record, RunId})]
    ];
memory_outcome_ledger_records(_Ledger) ->
    [].

secondary_errors(Error) when is_map(Error) ->
    maps:get(secondary_errors, Error, []);
secondary_errors(_Error) ->
    [].

attach_secondary(Primary, Secondary) when Secondary =:= undefined; Secondary =:= Primary ->
    Primary;
attach_secondary(Primary, Secondary) when is_map(Primary) ->
    Existing = secondary_errors(Primary),
    case lists:any(fun(Item) -> Item =:= Secondary end, Existing) of
        true ->
            Primary;
        false ->
            Primary#{secondary_errors => Existing ++ [Secondary]}
    end;
attach_secondary(Primary, _Secondary) ->
    Primary.
