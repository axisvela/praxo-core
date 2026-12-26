-module(praxo_spec04_support).

-export([
    root/0,
    read/1,
    fixture/1,
    fixture_bytes/1,
    check/2,
    check/3,
    counter_new/0,
    counter_inc/2,
    counter_get/2,
    counter_all/1,
    event_log_new/0,
    event_record/2,
    event_events/1,
    allow/1,
    deny_action/1
]).

root() ->
    case os:getenv("PRAXO_SPEC_ROOT") of
        false -> "../../spec";
        "" -> "../../spec";
        Value -> Value
    end.

fixture_bytes(Name) ->
    read(filename:join([root(), "contract-0.4.0", Name])).

fixture(Name) ->
    {ok, Value} = praxo_json:parse(fixture_bytes(Name)),
    Value.

read(Path) ->
    {ok, Data} = file:read_file(Path),
    Data.

check(true, _Label) ->
    ok;
check(false, Label) ->
    erlang:error({spec04_check_failed, Label});
check(Other, Label) ->
    erlang:error({spec04_check_failed, Label, Other}).

check(Other, Label, Extra) ->
    erlang:error({spec04_check_failed, Label, Extra, Other}).

counter_new() ->
    Table = ets:new(praxo_spec04_counter, [set, public]),
    ets:insert(Table, [{models, 0}, {tools, 0}]),
    Table.

counter_inc(Table, Key) ->
    ets:update_counter(Table, Key, 1).

counter_get(Table, Key) ->
    ets:lookup_element(Table, Key, 2).

counter_all(Table) ->
    maps:from_list(ets:tab2list(Table)).

event_log_new() ->
    ets:new(praxo_spec04_events, [ordered_set, public]).

event_record(Table, Event) ->
    Sequence = ets:update_counter(Table, '$counter', {2, 1}, {'$counter', 0}),
    ets:insert(Table, {Sequence, Event}),
    ok.

event_events(Table) ->
    [Event || {Sequence, Event} <- ets:tab2list(Table), is_integer(Sequence)].

allow(_Action) ->
    #{allowed => true, reason => <<>>}.

deny_action(Action) ->
    Kind = maps:get(kind, Action, <<>>),
    #{allowed => Kind =/= <<"tool.invoke">>, reason => <<"denied">>}.
