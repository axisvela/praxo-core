-module(praxo_contract04_delegation_state).

-export([
    new/1,
    launch/3,
    reserve/6,
    dispatch/2,
    release/2,
    cancel/2,
    snapshot/1,
    status/2
]).

-define(MAX_INT, 2147483647).
-define(UNITS, [<<"childRuns">>, <<"modelCalls">>, <<"toolCalls">>]).
-define(RESET_KEYS, [<<"depth">>, <<"maxDepth">>, <<"limits">>, <<"ledger">>,
    <<"allowNoPolicy">>, <<"policy">>]).

new(Root) when is_map(Root) ->
    Limits = maps:get(<<"limits">>, Root, undefined),
    MaxDepth = maps:get(<<"maxDepth">>, Root, undefined),
    Tools = maps:get(<<"tools">>, Root, undefined),
    Delegable = maps:get(<<"delegable">>, Root, undefined),
    Ceiling = maps:get(<<"ceiling">>, Root, undefined),
    Denied = maps:get(<<"deniedTools">>, Root, []),
    PolicyError = maps:get(<<"policyError">>, Root, false),
    Policies = maps:get(policies, Root, maps:get(<<"policies">>, Root, [])),
    case valid_limits(Limits) andalso valid_int(MaxDepth) andalso
        valid_list(Tools) andalso valid_list(Delegable) andalso valid_list(Ceiling) andalso
        valid_list(Denied) andalso is_boolean(PolicyError) andalso valid_policies(Policies) of
        false ->
            error;
        true ->
            Handle = make_ref(),
            RootTools = subset_list(unique(Tools), unique(Ceiling)),
            Node = #{
                parent => undefined,
                depth => 0,
                tools => RootTools,
                delegable => unique(Delegable),
                denied => unique(Denied),
                policy_error => PolicyError,
                policies => Policies,
                cancelled => false,
                status => root,
                result => undefined
            },
            {ok, #{
                root => Handle,
                nodes => #{Handle => Node},
                identities => #{},
                limits => Limits,
                max_depth => MaxDepth,
                consumed => #{<<"childRuns">> => 0, <<"modelCalls">> => 0,
                    <<"toolCalls">> => 0},
                reservations => #{},
                used => #{},
                effects => 0,
                queue => [],
                active => #{},
                paused => false,
                workers => 2
            }}
    end;
new(_) ->
    error.

launch(State, Parent, Request) when is_map(Request) ->
    case lists:any(fun(Key) -> maps:is_key(Key, Request) end, ?RESET_KEYS) of
        true ->
            {<<"reset-denied">>, State};
        false ->
            Nodes = maps:get(nodes, State),
            ParentNode = maps:get(Parent, Nodes, undefined),
            Id = maps:get(<<"id">>, Request, undefined),
            case ParentNode of
                undefined ->
                    {<<"parent-denied">>, State};
                _ ->
                    ParentCancelled = maps:get(cancelled, ParentNode),
                    IdentitySeen = Id =/= undefined andalso
                        maps:is_key(Id, maps:get(identities, State)),
                    if
                        ParentCancelled ->
                            {<<"cancelled">>, State};
                        IdentitySeen ->
                            {<<"identity-denied">>, State};
                        true ->
                            launch_admit(State, Parent, ParentNode, Request)
                    end
            end
    end;
launch(State, _Parent, _Request) ->
    {<<"parent-denied">>, State}.

launch_admit(State, Parent, ParentNode, Request) ->
    Depth = maps:get(depth, ParentNode) + 1,
    ReqTools0 = maps:get(<<"tools">>, Request, []),
    ReqTools = case is_list(ReqTools0) of true -> unique(ReqTools0); false -> [] end,
    Allowed = subset_list(maps:get(tools, ParentNode),
        subset_list(maps:get(delegable, ParentNode), maps:get(tools, ParentNode))),
    MaxDepth = maps:get(max_depth, State),
    if
        Depth > MaxDepth ->
            {<<"depth-denied">>, State};
        true ->
            case subset_bool(ReqTools, Allowed) of
                false ->
                    {<<"scope-denied">>, State};
                true ->
                    case available(State, <<"childRuns">>) of
                        false ->
                            {<<"budget-denied">>, State};
                        true ->
                            DeniedReq = case maps:get(<<"deniedTools">>, Request, []) of
                                List when is_list(List) -> List;
                                _ -> []
                            end,
                            Child = #{
                                parent => Parent,
                                depth => Depth,
                                tools => ReqTools,
                                delegable => subset_list(ReqTools,
                                    maps:get(delegable, ParentNode)),
                                denied => unique(maps:get(denied, ParentNode) ++ DeniedReq),
                                policy_error => maps:get(policy_error, ParentNode),
                                policies => maps:get(policies, ParentNode),
                                cancelled => false,
                                status => queued,
                                result => undefined
                            },
                            Handle = make_ref(),
                            Id = maps:get(<<"id">>, Request, undefined),
                            Identities = case Id of
                                undefined -> maps:get(identities, State);
                                _ -> (maps:get(identities, State))#{Id => true}
                            end,
                            State1 = State#{
                                nodes => (maps:get(nodes, State))#{Handle => Child},
                                identities => Identities,
                                consumed => debit(maps:get(consumed, State), <<"childRuns">>)
                            },
                            {{<<"admitted">>, Handle}, State1}
                    end
            end
    end.

reserve(State, Node, Unit, Tool, Arguments, Id0) ->
    Id = case Id0 of
        undefined -> generated_id();
        _ -> Id0
    end,
    case authorize(State, Node, Unit, Tool, Arguments) of
        nil ->
            case maps:is_key(Id, maps:get(used, State)) of
                true ->
                    {<<"reservation-denied">>, State};
                false ->
                    case available(State, Unit) of
                        false ->
                            {<<"budget-denied">>, State};
                        true ->
                            Entry = #{
                                node => Node,
                                unit => Unit,
                                tool => Tool,
                                arguments => Arguments
                            },
                            State1 = State#{
                                reservations => (maps:get(reservations, State))#{Id => Entry},
                                used => (maps:get(used, State))#{Id => true}
                            },
                            {{<<"reserved">>, Id}, State1}
                    end
            end;
        Reason ->
            {Reason, State}
    end.

dispatch(State, Id) ->
    Reservations = maps:get(reservations, State),
    case maps:find(Id, Reservations) of
        error ->
            {<<"reservation-denied">>, State};
        {ok, Entry} ->
            State1 = State#{reservations => maps:remove(Id, Reservations)},
            Node = maps:get(node, Entry),
            Unit = maps:get(unit, Entry),
            Tool = maps:get(tool, Entry),
            Arguments = maps:get(arguments, Entry),
            case authorize(State1, Node, Unit, Tool, Arguments) of
                nil ->
                    State2 = State1#{
                        consumed => debit(maps:get(consumed, State1), Unit),
                        effects => maps:get(effects, State1) +
                            case Unit of <<"toolCalls">> -> 1; _ -> 0 end
                    },
                    {<<"dispatched">>, State2};
                Reason ->
                    {Reason, State1}
            end
    end.

release(State, Id) ->
    Reservations = maps:get(reservations, State),
    case maps:is_key(Id, Reservations) of
        true ->
            {<<"released">>, State#{reservations => maps:remove(Id, Reservations)}};
        false ->
            {<<"reservation-denied">>, State}
    end.

cancel(State, Node) ->
    Nodes0 = maps:get(nodes, State),
    case maps:is_key(Node, Nodes0) of
        false ->
            {<<"parent-denied">>, State};
        true ->
            Targets = descendants(Nodes0, Node),
            Nodes1 = lists:foldl(fun(Handle, Acc) ->
                Current = maps:get(Handle, Acc),
                case maps:get(status, Current) of
                    completed -> Acc;
                    failed -> Acc;
                    running -> Acc#{Handle => Current#{cancelled => true}};
                    _ -> Acc#{Handle => Current#{cancelled => true,
                        status => cancelled, result => undefined}}
                end
            end, Nodes0, Targets),
            Reservations0 = maps:get(reservations, State),
            Reservations1 = maps:filter(fun(_Id, Entry) ->
                EntryNode = maps:get(node, Entry),
                case maps:find(EntryNode, Nodes1) of
                    {ok, N} -> not maps:get(cancelled, N);
                    error -> false
                end
            end, Reservations0),
            {<<"cancelled">>, State#{nodes => Nodes1, reservations => Reservations1}}
    end.

snapshot(State) ->
    #{
        consumed => maps:get(consumed, State),
        effects => maps:get(effects, State)
    }.

status(State, Node) ->
    case maps:find(Node, maps:get(nodes, State)) of
        error -> {error, unknown};
        {ok, Value} -> {maps:get(status, Value), maps:get(result, Value)}
    end.

authorize(State, NodeHandle, Unit, Tool, Arguments) ->
    case maps:find(NodeHandle, maps:get(nodes, State)) of
        error ->
            <<"parent-denied">>;
        {ok, Node} ->
            Cancelled = maps:get(cancelled, Node),
            ValidUnit = Unit =:= <<"modelCalls">> orelse Unit =:= <<"toolCalls">>,
            ToolUnit = Unit =:= <<"toolCalls">>,
            ToolAllowed = (not ToolUnit) orelse lists:member(Tool, maps:get(tools, Node)),
            PolicyError = maps:get(policy_error, Node),
            ToolDenied = ToolUnit andalso lists:member(Tool, maps:get(denied, Node)),
            if
                Cancelled ->
                    <<"cancelled">>;
                not ValidUnit ->
                    <<"unit-denied">>;
                not ToolAllowed ->
                    <<"scope-denied">>;
                PolicyError ->
                    <<"policy-error">>;
                ToolDenied ->
                    <<"policy-denied">>;
                true ->
                    authorize_policies(maps:get(policies, Node), Unit, Tool, Arguments)
            end
    end.

authorize_policies([], _Unit, _Tool, _Arguments) ->
    nil;
authorize_policies([Policy | Rest], Unit, Tool, Arguments) ->
    Kind = case Unit of <<"modelCalls">> -> <<"model.generate">>; _ -> <<"tool.invoke">> end,
    Action = praxo_models:action(Kind, <<"delegation">>, Tool, Arguments),
    Result = try Policy(Action) catch _:_ -> policy_exception end,
    case policy_decision(Result) of
        allow ->
            authorize_policies(Rest, Unit, Tool, Arguments);
        deny ->
            <<"policy-denied">>;
        invalid ->
            <<"policy-error">>
    end.

policy_decision(#{allowed := Allowed} = Decision) when is_boolean(Allowed) ->
    case maps:find(reason, Decision) of
        error ->
            decision_status(Allowed);
        {ok, Reason} when is_binary(Reason) ->
            decision_status(Allowed);
        _ ->
            invalid
    end;
policy_decision(_) ->
    invalid.

decision_status(true) -> allow;
decision_status(false) -> deny.

available(State, Unit) ->
    Reservations = maps:get(reservations, State),
    Held = length([1 || {_Id, Entry} <- maps:to_list(Reservations),
        maps:get(unit, Entry) =:= Unit]),
    Consumed = maps:get(Unit, maps:get(consumed, State), 0),
    Limit = maps:get(Unit, maps:get(limits, State), 0),
    Consumed + Held < Limit.

debit(Consumed, Unit) ->
    Consumed#{Unit => maps:get(Unit, Consumed, 0) + 1}.

generated_id() ->
    Unique = erlang:unique_integer([positive, monotonic]),
    <<"call-", (integer_to_binary(Unique))/binary>>.

valid_limits(Limits) when is_map(Limits) ->
    lists:sort(maps:keys(Limits)) =:= lists:sort(?UNITS) andalso
        lists:all(fun valid_int/1, maps:values(Limits));
valid_limits(_) ->
    false.

valid_int(Value) ->
    is_integer(Value) andalso Value >= 0 andalso Value =< ?MAX_INT.

valid_list(List) ->
    is_list(List) andalso lists:all(fun is_binary/1, List).

valid_policies(Policies) ->
    is_list(Policies) andalso lists:all(fun
        (Fun) when is_function(Fun, 1) -> true;
        (_) -> false
    end, Policies).

unique(List) ->
    unique(List, [], #{}).

unique([], Acc, _Seen) ->
    lists:reverse(Acc);
unique([Item | Rest], Acc, Seen) ->
    case maps:is_key(Item, Seen) of
        true -> unique(Rest, Acc, Seen);
        false -> unique(Rest, [Item | Acc], Seen#{Item => true})
    end.

subset_list(List, Allowed) ->
    [Item || Item <- unique(List), lists:member(Item, Allowed)].

subset_bool(Left, Right) ->
    lists:all(fun(Item) -> lists:member(Item, Right) end, Left).

descendants(Nodes, Handle) ->
    [Handle | lists:append([descendants(Nodes, Child) ||
        {Child, Node} <- maps:to_list(Nodes),
        maps:get(parent, Node, undefined) =:= Handle])].
