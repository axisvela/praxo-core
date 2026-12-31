-module(praxo_correlation_transitions).

-export([
    start_run/4,
    start_action/2,
    start_attempt/2,
    authorize_retry/1,
    resume_run/5,
    add_causal_link/3,
    add_domain_ref/3,
    resolve_context/3,
    project/3
]).

start_run(Parent, RunIdRaw, SessionId, HostRaw) ->
    RunId = praxo_correlation_model:valid_id(RunIdRaw),
    Host = case is_map(HostRaw) of true -> HostRaw; false -> #{} end,
    AllowedHost = [<<"scopeRef">>, <<"correlationRef">>, <<"sessionRef">>, <<"processRef">>],
    case [Key || Key <- maps:keys(Host), not lists:member(Key, AllowedHost)] of
        [_ | _] -> praxo_correlation_model:invalid(<<"host context contains non-host keys">>);
        [] -> ok
    end,
    HostRefs = maps:from_list([
        begin
            AllowedTypes = host_ref_types(Key),
            {Key, praxo_correlation_model:validate_ref(Value, AllowedTypes, false)}
        end
        || {Key, Value} <- maps:to_list(Host)
    ]),
    Base = case absent(Parent) of
        true ->
            B0 = #{<<"runId">> => RunId, <<"rootRunId">> => RunId},
            case absent(SessionId) of
                true -> B0;
                false -> B0#{<<"sessionId">> => SessionId}
            end;
        false ->
            P = praxo_correlation_model:validate_snapshot(Parent),
            case maps:is_key(<<"runId">>, P) of
                false -> praxo_correlation_model:invalid(<<"parent run has no runId">>);
                true -> ok
            end,
            PRunId = maps:get(<<"runId">>, P),
            case PRunId =:= RunId of
                true -> praxo_correlation_model:invalid(<<"spawn runId must differ from parent runId">>);
                false -> ok
            end,
            Root = case maps:get(<<"rootRunId">>, P, undefined) of
                undefined -> PRunId;
                <<>> -> PRunId;
                RootValue -> RootValue
            end,
            B0 = #{
                <<"runId">> => RunId,
                <<"rootRunId">> => Root,
                <<"parentRunId">> => PRunId
            },
            B1 = lists:foldl(
                fun(Key, Acc) ->
                    case maps:is_key(Key, P) of
                        true -> Acc#{Key => praxo_correlation_model:deep_copy(maps:get(Key, P))};
                        false -> Acc
                    end
                end,
                B0,
                [<<"scopeRef">>, <<"correlationRef">>, <<"processRef">>, <<"sessionRef">>]
            ),
            case absent(SessionId) of
                false -> B1#{<<"sessionId">> => SessionId};
                true ->
                    case maps:is_key(<<"sessionId">>, P) of
                        true -> B1#{<<"sessionId">> => maps:get(<<"sessionId">>, P)};
                        false -> B1
                    end
            end
    end,
    Result = maps:fold(fun(Key, Ref, Acc) -> Acc#{Key => Ref} end, Base, HostRefs),
    praxo_correlation_model:validate_snapshot(Result, false).

host_ref_types(<<"scopeRef">>) -> [<<"scope">>];
host_ref_types(<<"correlationRef">>) -> [<<"correlation">>];
host_ref_types(<<"sessionRef">>) -> [<<"session">>];
host_ref_types(<<"processRef">>) -> [<<"process">>].

start_action(Snapshot, ActionId) ->
    Result = praxo_correlation_model:validate_snapshot(Snapshot, false),
    Updated = Result#{<<"actionId">> => praxo_correlation_model:valid_id(ActionId)},
    praxo_correlation_model:validate_snapshot(maps:remove(<<"attemptId">>, Updated), false).

start_attempt(Snapshot, AttemptIdRaw) ->
    Result = praxo_correlation_model:validate_snapshot(Snapshot, false),
    case maps:get(<<"actionId">>, Result, undefined) of
        undefined -> praxo_correlation_model:invalid(<<"attempt requires actionId">>);
        <<>> -> praxo_correlation_model:invalid(<<"attempt requires actionId">>);
        _ -> ok
    end,
    AttemptId = praxo_correlation_model:valid_id(AttemptIdRaw),
    case maps:get(<<"attemptId">>, Result, undefined) =:= AttemptId of
        true -> praxo_correlation_model:invalid(<<"attemptId must be fresh per dispatch">>);
        false -> ok
    end,
    praxo_correlation_model:validate_snapshot(Result#{<<"attemptId">> => AttemptId}, false).

authorize_retry(Input) when is_map(Input) ->
    Certainty = maps:get(<<"effectCertainty">>, Input, undefined),
    case lists:member(Certainty, praxo_correlation_model:effect_certainties()) of
        false -> praxo_correlation_model:invalid(<<"unknown effectCertainty">>);
        true -> ok
    end,
    BoolKeys = [<<"idempotent">>, <<"hasIdempotencyKey">>, <<"reconciled">>, <<"effectConfirmedAbsent">>],
    lists:foreach(
        fun(Key) ->
            case maps:is_key(Key, Input) andalso not is_boolean(maps:get(Key, Input)) of
                true -> praxo_correlation_model:invalid(<<Key/binary, " must be boolean">>);
                false -> ok
            end
        end,
        BoolKeys
    ),
    Idempotent = maps:get(<<"idempotent">>, Input, false),
    HasKey = maps:get(<<"hasIdempotencyKey">>, Input, false),
    Reconciled = maps:get(<<"reconciled">>, Input, false),
    Absent = maps:get(<<"effectConfirmedAbsent">>, Input, false),
    if
        Certainty =:= <<"committed">> ->
            #{<<"allowRetry">> => false, <<"reason">> => <<"committed-effect">>};
        Certainty =:= <<"not-started">>; Certainty =:= <<"proven-no-effect">> ->
            #{<<"allowRetry">> => true, <<"reason">> => <<"no-effect-evidence">>};
        Reconciled andalso Absent ->
            #{<<"allowRetry">> => true, <<"reason">> => <<"reconciled-absent">>};
        Idempotent andalso HasKey ->
            #{<<"allowRetry">> => true, <<"reason">> => <<"idempotency-key">>};
        true ->
            #{<<"allowRetry">> => false, <<"reason">> => <<"unknown-effect-no-idempotency">>}
    end;
authorize_retry(_) ->
    praxo_correlation_model:invalid(<<"retry input must be an object">>).

resume_run(Previous, NewRunIdRaw, CheckpointRef, RelationRaw, HostScopeRef) ->
    P = praxo_correlation_model:validate_snapshot(Previous, false),
    case maps:is_key(<<"runId">>, P) of
        false -> praxo_correlation_model:invalid(<<"previous run has no runId">>);
        true -> ok
    end,
    PRunId = maps:get(<<"runId">>, P),
    NewRunId = praxo_correlation_model:valid_id(NewRunIdRaw),
    case NewRunId =:= PRunId of
        true -> praxo_correlation_model:invalid(<<"resume must mint a new runId">>);
        false -> ok
    end,
    Relation = case absent(RelationRaw) of
        true -> <<"resume-of">>;
        false -> RelationRaw
    end,
    case Relation =:= <<"resume-of">> orelse Relation =:= <<"retry-of">> of
        false -> praxo_correlation_model:invalid(<<"resume relation must be resume-of or retry-of">>);
        true -> ok
    end,
    RunTarget = #{
        <<"source">> => <<"praxo-core">>,
        <<"type">> => <<"run">>,
        <<"id">> => PRunId,
        <<"verified">> => true
    },
    Base0 = #{
        <<"runId">> => NewRunId,
        <<"rootRunId">> => NewRunId,
        <<"causalLinks">> => [#{<<"type">> => Relation, <<"target">> => RunTarget}]
    },
    {Base1, Links} = case absent(CheckpointRef) of
        true ->
            {Base0, maps:get(<<"causalLinks">>, Base0)};
        false ->
            Cref = praxo_correlation_model:validate_ref(CheckpointRef, [<<"checkpoint">>], false),
            Links0 = maps:get(<<"causalLinks">>, Base0) ++
                [#{<<"type">> => Relation, <<"target">> => Cref}],
            {Base0#{<<"checkpointRef">> => Cref}, Links0}
    end,
    Base2 = Base1#{<<"causalLinks">> => Links},
    Base3 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, P) of
                true -> Acc#{Key => praxo_correlation_model:deep_copy(maps:get(Key, P))};
                false -> Acc
            end
        end,
        Base2,
        [<<"sessionId">>, <<"correlationRef">>, <<"processRef">>]
    ),
    Base4 = case absent(HostScopeRef) of
        true -> Base3;
        false -> Base3#{
            <<"scopeRef">> => praxo_correlation_model:validate_ref(HostScopeRef, [<<"scope">>], false)
        }
    end,
    praxo_correlation_model:validate_snapshot(Base4, false).

add_causal_link(Snapshot, Link, Untrusted) ->
    Result = praxo_correlation_model:validate_snapshot(Snapshot, false),
    Item = praxo_correlation_model:validate_link(Link, Untrusted),
    Links = maps:get(<<"causalLinks">>, Result, []),
    Key = praxo_correlation_model:link_key(Item),
    case lists:any(fun(Existing) ->
        praxo_correlation_model:link_key(Existing) =:= Key
    end, Links) of
        true -> praxo_correlation_model:validate_snapshot(Result, false);
        false ->
            case length(Links) >= praxo_correlation_model:max_causal_links() of
                true -> praxo_correlation_model:invalid(<<"causalLinks limit reached">>);
                false ->
                    praxo_correlation_model:validate_snapshot(
                        Result#{<<"causalLinks">> => Links ++ [Item]}, false)
            end
    end.

add_domain_ref(Snapshot, Ref, Untrusted) ->
    Result = praxo_correlation_model:validate_snapshot(Snapshot, false),
    Item = praxo_correlation_model:validate_ref(Ref, all, Untrusted),
    Refs = maps:get(<<"domainRefs">>, Result, []),
    Key = praxo_correlation_model:ref_key(Item),
    Index = find_ref_index(Refs, Key, 1),
    case Index of
        none ->
            case length(Refs) >= praxo_correlation_model:max_domain_refs() of
                true -> praxo_correlation_model:invalid(<<"domainRefs limit reached">>);
                false ->
                    praxo_correlation_model:validate_snapshot(
                        Result#{<<"domainRefs">> => Refs ++ [Item]}, false)
            end;
        N ->
            Existing = lists:nth(N, Refs),
            Updated = Existing#{<<"verified">> =>
                maps:get(<<"verified">>, Existing) andalso maps:get(<<"verified">>, Item)},
            NewRefs = replace_nth(Refs, N, Updated),
            praxo_correlation_model:validate_snapshot(
                Result#{<<"domainRefs">> => NewRefs}, false)
    end.

find_ref_index([], _Key, _N) -> none;
find_ref_index([Ref | Rest], Key, N) ->
    case praxo_correlation_model:ref_key(Ref) =:= Key of
        true -> N;
        false -> find_ref_index(Rest, Key, N + 1)
    end.

replace_nth(List, 1, Value) -> [Value | tl(List)];
replace_nth([Head | Tail], N, Value) -> [Head | replace_nth(Tail, N - 1, Value)].

resolve_context(Explicit, Ambient, UntrustedExplicit) ->
    case absent(Explicit) andalso absent(Ambient) of
        true -> praxo_correlation_model:invalid(<<"no context provided">>);
        false -> ok
    end,
    A = case absent(Ambient) of
        true -> none;
        false -> {some, praxo_correlation_model:validate_snapshot(Ambient, false)}
    end,
    E = case absent(Explicit) of
        true -> none;
        false -> {some, praxo_correlation_model:validate_snapshot(Explicit, UntrustedExplicit)}
    end,
    case {E, A} of
        {none, {some, AMap}} -> praxo_correlation_model:deep_copy(AMap);
        {{some, EMap}, none} -> praxo_correlation_model:deep_copy(EMap);
        {{some, EMap}, {some, AMap}} -> merge_contexts(AMap, EMap)
    end.

merge_contexts(A, E) ->
    lists:foreach(
        fun(Key) ->
            case maps:is_key(Key, A) andalso maps:is_key(Key, E) andalso
                maps:get(Key, A) =/= maps:get(Key, E) of
                true -> praxo_correlation_model:conflict(
                    <<"explicit and ambient disagree on ", Key/binary>>);
                false -> ok
            end
        end,
        [<<"runId">>, <<"rootRunId">>, <<"sessionId">>, <<"parentRunId">>]
    ),
    RefFields = [<<"scopeRef">>, <<"correlationRef">>, <<"sessionRef">>,
                 <<"processRef">>, <<"checkpointRef">>],
    lists:foreach(
        fun(Key) ->
            case maps:is_key(Key, A) andalso maps:is_key(Key, E) of
                true ->
                    case praxo_correlation_model:ref_key(maps:get(Key, A)) =:=
                        praxo_correlation_model:ref_key(maps:get(Key, E)) of
                        false -> praxo_correlation_model:conflict(
                            <<"explicit and ambient disagree on ", Key/binary>>);
                        true -> ok
                    end;
                false -> ok
            end
        end,
        RefFields
    ),
    Merged0 = praxo_correlation_model:deep_copy(A),
    Merged1 = lists:foldl(
        fun(Key, Acc) ->
            case not maps:is_key(Key, Acc) andalso maps:is_key(Key, E) of
                true -> Acc#{Key => maps:get(Key, E)};
                false -> Acc
            end
        end,
        Merged0,
        [<<"runId">>, <<"rootRunId">>, <<"sessionId">>, <<"parentRunId">>]
    ),
    Merged2 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, E) of
                true -> Acc#{Key => maps:get(Key, E)};
                false -> Acc
            end
        end,
        Merged1,
        [<<"actionId">>, <<"attemptId">>]
    ),
    Merged3 = lists:foldl(
        fun(Key, Acc) ->
            case {maps:is_key(Key, A), maps:is_key(Key, E)} of
                {true, true} ->
                    ARef = maps:get(Key, A),
                    ERef = maps:get(Key, E),
                    Pair = praxo_correlation_model:deep_copy(ERef),
                    Verified = maps:get(<<"verified">>, ARef) andalso
                        maps:get(<<"verified">>, ERef),
                    Acc#{Key => Pair#{<<"verified">> => Verified}};
                {false, true} ->
                    Acc#{Key => praxo_correlation_model:deep_copy(maps:get(Key, E))};
                _ -> Acc
            end
        end,
        Merged2,
        RefFields
    ),
    Merged4 = case ordered_domain_merge(
        maps:get(<<"domainRefs">>, A, []),
        maps:get(<<"domainRefs">>, E, [])
    ) of
        [] -> Merged3;
        DomainRefs -> Merged3#{<<"domainRefs">> => DomainRefs}
    end,
    Merged5 = case ordered_link_merge(
        maps:get(<<"causalLinks">>, A, []) ++ maps:get(<<"causalLinks">>, E, [])
    ) of
        [] -> Merged4;
        Links -> Merged4#{<<"causalLinks">> => Links}
    end,
    praxo_correlation_model:validate_snapshot(Merged5, false).

ordered_domain_merge(ARefs, ERefs) ->
    {_Order0, Items0} = lists:foldl(
        fun(Ref, {Order, Items}) ->
            Key = praxo_correlation_model:ref_key(Ref),
            case maps:is_key(Key, Items) of
                true -> {Order, Items};
                false -> {Order ++ [Key], Items#{Key => praxo_correlation_model:deep_copy(Ref)}}
            end
        end,
        {[], #{}},
        ARefs
    ),
    {Order1, Items1} = lists:foldl(
        fun(Ref, {Order, Items}) ->
            Key = praxo_correlation_model:ref_key(Ref),
            case maps:find(Key, Items) of
                {ok, Existing} ->
                    Verified = maps:get(<<"verified">>, Existing) orelse
                        maps:get(<<"verified">>, Ref),
                    {Order, Items#{Key => Existing#{<<"verified">> => Verified}}};
                error ->
                    {Order ++ [Key], Items#{Key => praxo_correlation_model:deep_copy(Ref)}}
            end
        end,
        {_Order0, Items0},
        ERefs
    ),
    [maps:get(Key, Items1) || Key <- Order1].

ordered_link_merge(Links) ->
    {Order, Items} = lists:foldl(
        fun(Link, {OrderAcc, ItemsAcc}) ->
            Key = praxo_correlation_model:link_key(Link),
            case maps:is_key(Key, ItemsAcc) of
                true -> {OrderAcc, ItemsAcc#{Key => praxo_correlation_model:deep_copy(Link)}};
                false ->
                    {OrderAcc ++ [Key],
                     ItemsAcc#{Key => praxo_correlation_model:deep_copy(Link)}}
            end
        end,
        {[], #{}},
        Links
    ),
    [maps:get(Key, Items) || Key <- Order].

project(Snapshot, IncludeScopeRef, IncludeDomainRefs) ->
    Snap = praxo_correlation_model:validate_snapshot(Snapshot, false),
    Result0 = #{<<"specVersion">> => praxo_correlation_model:spec_version()},
    Result1 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, Snap) of
                true -> Acc#{Key => maps:get(Key, Snap)};
                false -> Acc
            end
        end,
        Result0,
        praxo_correlation_model:snapshot_string_fields()
    ),
    Result2 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, Snap) of
                true -> Acc#{Key => praxo_correlation_model:project_ref(maps:get(Key, Snap))};
                false -> Acc
            end
        end,
        Result1,
        [<<"correlationRef">>, <<"sessionRef">>, <<"processRef">>, <<"checkpointRef">>]
    ),
    Result3 = case IncludeScopeRef =:= true andalso maps:is_key(<<"scopeRef">>, Snap) of
        true -> Result2#{
            <<"scopeRef">> => praxo_correlation_model:project_ref(maps:get(<<"scopeRef">>, Snap))
        };
        false -> Result2
    end,
    Result4 = case IncludeDomainRefs =:= true andalso maps:is_key(<<"domainRefs">>, Snap) of
        true -> Result3#{
            <<"domainRefs">> => [
                praxo_correlation_model:project_ref(Ref)
                || Ref <- maps:get(<<"domainRefs">>, Snap)
            ]
        };
        false -> Result3
    end,
    case maps:is_key(<<"causalLinks">>, Snap) of
        true ->
            Links = [
                #{
                    <<"type">> => maps:get(<<"type">>, Link),
                    <<"target">> => praxo_correlation_model:project_ref(
                        maps:get(<<"target">>, Link))
                }
                || Link <- maps:get(<<"causalLinks">>, Snap)
            ],
            Result4#{<<"causalLinks">> => Links};
        false -> Result4
    end.

absent(undefined) -> true;
absent(null) -> true;
absent(nil) -> true;
absent(_) -> false.
