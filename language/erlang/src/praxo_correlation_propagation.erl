-module(praxo_correlation_propagation).

-export([
    encode_envelope/1,
    decode_envelope/1,
    encode_worker/1,
    decode_worker/1,
    encode_mcp_meta/1,
    decode_mcp_meta/1,
    adopt_context/4,
    adopt_worker_context/4,
    adopt_mcp_context/4
]).

-define(ENVELOPE_KEYS,
    [<<"kind">>, <<"version">>, <<"runId">>, <<"rootRunId">>, <<"sessionId">>,
     <<"correlationRef">>, <<"sessionRef">>, <<"processRef">>, <<"checkpointRef">>,
     <<"domainRefs">>, <<"causalLinks">>]).
encode_envelope(Snapshot) ->
    Validated = praxo_correlation_model:validate_snapshot(Snapshot, false),
    case maps:is_key(<<"runId">>, Validated) andalso maps:is_key(<<"rootRunId">>, Validated) of
        false -> praxo_correlation_model:invalid(
            <<"propagated snapshot requires runId and rootRunId">>);
        true -> ok
    end,
    Envelope0 = #{
        <<"kind">> => praxo_correlation_model:propagation_kind(),
        <<"version">> => praxo_correlation_model:propagation_version(),
        <<"runId">> => maps:get(<<"runId">>, Validated),
        <<"rootRunId">> => maps:get(<<"rootRunId">>, Validated)
    },
    Envelope1 = case maps:is_key(<<"sessionId">>, Validated) of
        true -> Envelope0#{<<"sessionId">> => maps:get(<<"sessionId">>, Validated)};
        false -> Envelope0
    end,
    Envelope2 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, Validated) of
                true -> Acc#{Key => praxo_correlation_model:project_ref(
                    maps:get(Key, Validated))};
                false -> Acc
            end
        end,
        Envelope1,
        [<<"correlationRef">>, <<"sessionRef">>, <<"processRef">>, <<"checkpointRef">>]
    ),
    Envelope3 = case maps:is_key(<<"domainRefs">>, Validated) of
        false -> Envelope2;
        true ->
            Refs = maps:get(<<"domainRefs">>, Validated),
            case length(Refs) > praxo_correlation_model:max_worker_domain_refs() of
                true -> praxo_correlation_model:invalid(
                    <<"domainRefs exceeds propagation limit">>);
                false -> Envelope2#{
                    <<"domainRefs">> => [
                        praxo_correlation_model:project_ref(Ref) || Ref <- Refs
                    ]
                }
            end
    end,
    Envelope4 = case maps:is_key(<<"causalLinks">>, Validated) of
        false -> Envelope3;
        true ->
            Links = maps:get(<<"causalLinks">>, Validated),
            case length(Links) > praxo_correlation_model:max_propagation_links() of
                true -> praxo_correlation_model:invalid(
                    <<"causalLinks exceeds propagation limit">>);
                false -> Envelope3#{
                    <<"causalLinks">> => [
                        #{
                            <<"type">> => maps:get(<<"type">>, Link),
                            <<"target">> => praxo_correlation_model:project_ref(
                                maps:get(<<"target">>, Link))
                        }
                        || Link <- Links
                    ]
                }
            end
    end,
    case praxo_correlation_model:byte_len(Envelope4) >
        praxo_correlation_model:max_envelope_bytes() of
        true -> praxo_correlation_model:invalid(<<"envelope exceeds byte budget">>);
        false -> Envelope4
    end.

decode_envelope(Value) ->
    case is_map(Value) of
        false -> praxo_correlation_model:invalid(<<"envelope must be an object">>);
        true -> ok
    end,
    case [Key || Key <- maps:keys(Value), not lists:member(Key, ?ENVELOPE_KEYS)] of
        [_ | _] -> praxo_correlation_model:invalid(<<"envelope contains unknown fields">>);
        [] -> ok
    end,
    case maps:get(<<"kind">>, Value, undefined) =:= praxo_correlation_model:propagation_kind()
        andalso maps:get(<<"version">>, Value, undefined) =:=
            praxo_correlation_model:propagation_version() of
        false -> praxo_correlation_model:invalid(<<"envelope kind or version mismatch">>);
        true -> ok
    end,
    case praxo_correlation_model:byte_len(Value) >
        praxo_correlation_model:max_envelope_bytes() of
        true -> praxo_correlation_model:invalid(<<"envelope exceeds byte budget">>);
        false -> ok
    end,
    Snapshot0 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, Value) of
                true -> Acc#{Key => maps:get(Key, Value)};
                false -> Acc
            end
        end,
        #{},
        [<<"runId">>, <<"rootRunId">>, <<"sessionId">>, <<"correlationRef">>,
         <<"sessionRef">>, <<"processRef">>, <<"checkpointRef">>]
    ),
    case maps:is_key(<<"runId">>, Snapshot0) andalso maps:is_key(<<"rootRunId">>, Snapshot0) of
        false -> praxo_correlation_model:invalid(<<"envelope requires runId and rootRunId">>);
        true -> ok
    end,
    Snapshot1 = lists:foldl(
        fun({Key, Limit}, Acc) ->
            case maps:is_key(Key, Value) of
                false -> Acc;
                true ->
                    Raw = maps:get(Key, Value),
                    case is_list(Raw) andalso length(Raw) =< Limit of
                        false -> praxo_correlation_model:invalid(
                            <<"envelope ", Key/binary, " exceeds propagation limit">>);
                        true -> Acc#{Key => Raw}
                    end
            end
        end,
        Snapshot0,
        [{<<"domainRefs">>, praxo_correlation_model:max_worker_domain_refs()},
         {<<"causalLinks">>, praxo_correlation_model:max_propagation_links()}]
    ),
    Validated0 = praxo_correlation_model:validate_snapshot(Snapshot1, true),
    Validated1 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, Acc) of
                true -> Acc#{Key => (maps:get(Key, Acc))#{<<"verified">> => false}};
                false -> Acc
            end
        end,
        Validated0,
        [<<"correlationRef">>, <<"sessionRef">>, <<"processRef">>, <<"checkpointRef">>]
    ),
    Validated2 = case maps:is_key(<<"domainRefs">>, Validated1) of
        true -> Validated1#{
            <<"domainRefs">> => [
                Ref#{<<"verified">> => false} || Ref <- maps:get(<<"domainRefs">>, Validated1)
            ]
        };
        false -> Validated1
    end,
    case maps:is_key(<<"causalLinks">>, Validated2) of
        true ->
            Validated2#{
                <<"causalLinks">> => [
                    Link#{
                        <<"target">> => (maps:get(<<"target">>, Link))#{<<"verified">> => false}
                    }
                    || Link <- maps:get(<<"causalLinks">>, Validated2)
                ]
            };
        false -> Validated2
    end.

encode_worker(Snapshot) ->
    Envelope = encode_envelope(Snapshot),
    Encoded = praxo_correlation_model:canonical_json(Envelope),
    case byte_size(Encoded) > praxo_correlation_model:max_envelope_bytes() of
        true -> praxo_correlation_model:invalid(<<"worker envelope exceeds byte budget">>);
        false -> Encoded
    end.

decode_worker(Payload) ->
    case is_binary(Payload) of
        false -> praxo_correlation_model:invalid(<<"worker payload must be a JSON string">>);
        true -> ok
    end,
    case byte_size(Payload) > praxo_correlation_model:max_envelope_bytes() of
        true -> praxo_correlation_model:invalid(<<"worker envelope exceeds byte budget">>);
        false -> ok
    end,
    case praxo_json:parse(Payload) of
        {ok, Data} -> decode_envelope(Data);
        {error, _} -> praxo_correlation_model:invalid(<<"worker payload is not valid JSON">>)
    end.

encode_mcp_meta(Snapshot) ->
    #{praxo_correlation_model:mcp_meta_key() => encode_envelope(Snapshot)}.

decode_mcp_meta(Meta) ->
    case is_map(Meta) of
        false -> praxo_correlation_model:invalid(<<"MCP _meta must be an object">>);
        true -> ok
    end,
    Key = praxo_correlation_model:mcp_meta_key(),
    case maps:is_key(Key, Meta) of
        false -> praxo_correlation_model:invalid(<<"MCP _meta missing correlation entry">>);
        true -> decode_envelope(maps:get(Key, Meta))
    end.

adopt_context(Incoming, LocalRunIdRaw, SessionId, HostScopeRef) ->
    IncomingValid = praxo_correlation_model:validate_snapshot(Incoming, true),
    case maps:is_key(<<"runId">>, IncomingValid) of
        false -> praxo_correlation_model:invalid(<<"propagated context has no runId">>);
        true -> ok
    end,
    IncomingRunId = maps:get(<<"runId">>, IncomingValid),
    LocalRunId = praxo_correlation_model:valid_id(LocalRunIdRaw),
    case LocalRunId =:= IncomingRunId of
        true -> praxo_correlation_model:invalid(
            <<"adopted runId must differ from propagated runId">>);
        false -> ok
    end,
    Result0 = #{<<"runId">> => LocalRunId, <<"rootRunId">> => LocalRunId},
    Result1 = case not absent(SessionId) of
        true -> Result0#{<<"sessionId">> => SessionId};
        false ->
            case maps:is_key(<<"sessionId">>, IncomingValid) of
                true -> Result0#{<<"sessionId">> => maps:get(<<"sessionId">>, IncomingValid)};
                false -> Result0
            end
    end,
    Result2 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, IncomingValid) of
                true ->
                    Ref = (praxo_correlation_model:project_ref(
                        maps:get(Key, IncomingValid)))#{<<"verified">> => false},
                    Acc#{Key => Ref};
                false -> Acc
            end
        end,
        Result1,
        [<<"correlationRef">>, <<"sessionRef">>, <<"processRef">>, <<"checkpointRef">>]
    ),
    Result3 = case absent(HostScopeRef) of
        true -> Result2;
        false -> Result2#{
            <<"scopeRef">> => praxo_correlation_model:validate_ref(
                HostScopeRef, [<<"scope">>], false)
        }
    end,
    Result4 = case maps:is_key(<<"domainRefs">>, IncomingValid) of
        true ->
            Refs = lists:sublist(
                maps:get(<<"domainRefs">>, IncomingValid),
                praxo_correlation_model:max_worker_domain_refs()),
            Projected = [
                (praxo_correlation_model:project_ref(Ref))#{<<"verified">> => false}
                || Ref <- Refs
            ],
            Result3#{<<"domainRefs">> => Projected};
        false -> Result3
    end,
    Links0 = [
        #{
            <<"type">> => maps:get(<<"type">>, Link),
            <<"target">> => (praxo_correlation_model:project_ref(
                maps:get(<<"target">>, Link)))#{<<"verified">> => false}
        }
        || Link <- maps:get(<<"causalLinks">>, IncomingValid, [])
    ],
    NewLink = #{
        <<"type">> => <<"links-run">>,
        <<"target">> => #{
            <<"source">> => praxo_correlation_model:own_run_source(),
            <<"type">> => <<"run">>,
            <<"id">> => IncomingRunId,
            <<"verified">> => false
        }
    },
    Key = praxo_correlation_model:link_key(NewLink),
    Links1 = case lists:any(
        fun(Item) -> praxo_correlation_model:link_key(Item) =:= Key end,
        Links0
    ) of
        true -> Links0;
        false -> Links0 ++ [NewLink]
    end,
    Result5 = case Links1 of
        [] -> Result4;
        _ ->
            case length(Links1) > praxo_correlation_model:max_causal_links() of
                true -> praxo_correlation_model:invalid(
                    <<"adopted causalLinks exceed snapshot limit">>);
                false -> Result4#{<<"causalLinks">> => Links1}
            end
    end,
    praxo_correlation_model:validate_snapshot(Result5, false).

adopt_worker_context(Payload, LocalRunId, SessionId, HostScopeRef) ->
    adopt_context(decode_worker(Payload), LocalRunId, SessionId, HostScopeRef).

adopt_mcp_context(Meta, LocalRunId, SessionId, HostScopeRef) ->
    adopt_context(decode_mcp_meta(Meta), LocalRunId, SessionId, HostScopeRef).

absent(undefined) -> true;
absent(null) -> true;
absent(nil) -> true;
absent(_) -> false.
