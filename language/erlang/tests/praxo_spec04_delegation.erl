-module(praxo_spec04_delegation).

-export([run/0]).

run() ->
    Fixture = praxo_spec04_support:fixture("delegation.json"),
    Cases = maps:get(<<"cases">>, Fixture),
    praxo_spec04_support:check(length(Cases) =:= 17, delegation_trace_cardinality),
    RootFixture = maps:get(<<"root">>, Fixture),
    lists:foreach(fun(Case) ->
        Root = maps:merge(RootFixture, maps:get(<<"root">>, Case, #{})),
        {ok, Manager} = praxo_contract04_delegation:start(Root, #{paused => true}),
        RootHandle = praxo_contract04_delegation:root(Manager),
        Handles0 = #{<<"root">> => RootHandle},
        Handles = lists:foldl(fun(Step, Acc) ->
            Result = apply_step(Manager, Step, Acc),
            Expected = maps:get(<<"expect">>, Step),
            praxo_spec04_support:check(Result =:= Expected,
                {delegation_case, maps:get(<<"id">>, Case), Step, Result, Expected}),
            case {maps:get(<<"op">>, Step), Result} of
                {<<"launch">>, <<"admitted">>} ->
                    Node = maps:get({admitted, Step}, Acc, undefined),
                    _ = Node,
                    next_handles(Manager, Step, Acc);
                _ ->
                    Acc
            end
        end, Handles0, maps:get(<<"steps">>, Case)),
        _ = Handles,
        Snapshot = praxo_contract04_delegation:snapshot(Manager),
        Expect = maps:get(<<"expect">>, Case),
        praxo_spec04_support:check(
            maps:get(consumed, Snapshot) =:= maps:get(<<"consumed">>, Expect),
            {delegation_consumed, maps:get(<<"id">>, Case), Snapshot, Expect}),
        praxo_spec04_support:check(
            maps:get(effects, Snapshot) =:= maps:get(<<"effects">>, Expect),
            {delegation_effects, maps:get(<<"id">>, Case), Snapshot, Expect}),
        praxo_contract04_delegation:stop(Manager)
    end, Cases),
    io:format("spec04 delegation traces=17 passed~n").

apply_step(Manager, Step, Handles) ->
    Op = maps:get(<<"op">>, Step),
    Id = maps:get(<<"id">>, Step, undefined),
    Node = maps:get(Id, Handles, make_ref()),
    Result = case Op of
        <<"launch">> ->
            Parent = maps:get(maps:get(<<"parent">>, Step), Handles, make_ref()),
            case praxo_contract04_delegation:launch(Manager, Parent, Step) of
                {<<"admitted">>, Handle} ->
                    put({admitted, Step}, Handle),
                    <<"admitted">>;
                Reason ->
                    Reason
            end;
        <<"reserve">> ->
            case praxo_contract04_delegation:reserve(Manager, Node,
                maps:get(<<"unit">>, Step), maps:get(<<"tool">>, Step, undefined),
                #{}, maps:get(<<"reservation">>, Step)) of
                {<<"reserved">>, _Reservation} -> <<"reserved">>;
                Reason -> Reason
            end;
        <<"dispatch">> ->
            praxo_contract04_delegation:dispatch(
                Manager, maps:get(<<"reservation">>, Step));
        <<"release">> ->
            praxo_contract04_delegation:release(
                Manager, maps:get(<<"reservation">>, Step));
        <<"cancel">> ->
            praxo_contract04_delegation:cancel(Manager, Node);
        <<"call">> ->
            praxo_contract04_delegation:call(Manager, Node,
                maps:get(<<"unit">>, Step), maps:get(<<"tool">>, Step, undefined))
    end,
    Result.

next_handles(Manager, Step, Acc) ->
    _ = Manager,
    Handle = get({admitted, Step}),
    Acc#{maps:get(<<"id">>, Step) => Handle}.
