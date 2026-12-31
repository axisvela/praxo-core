-module(praxo_correlation_mapping).

-export([
    product_types/0,
    map_ref/4,
    map_nomivela_evidence/1,
    map_eidovela_context/2,
    map_symbivela_record/1,
    map_rheovela_record/1,
    map_aegivela_record/1,
    map_harmovela_envelope/1,
    map_ontovela_assertion/1,
    map_ontovela_effect/1,
    map_kelivela_record/1
]).

product_types() ->
    #{
        <<"nomivela">> => #{
            <<"registryAgent">> => <<"registryAgent">>,
            <<"namespace">> => <<"namespace">>,
            <<"instance">> => <<"instance">>,
            <<"evidence">> => <<"external">>
        },
        <<"eidovela">> => #{<<"verifiedContext">> => <<"principal">>},
        <<"symbivela">> => #{
            <<"approval">> => <<"approval">>,
            <<"humanDecision">> => <<"humanDecision">>
        },
        <<"rheovela">> => #{<<"process">> => <<"process">>, <<"event">> => <<"event">>},
        <<"aegivela">> => #{
            <<"policyEvaluation">> => <<"policyEvaluation">>,
            <<"policyDecision">> => <<"policyDecision">>,
            <<"approval">> => <<"approval">>,
            <<"grant">> => <<"grant">>,
            <<"evidence">> => <<"external">>
        },
        <<"harmovela">> => #{<<"envelope">> => <<"correlation">>, <<"event">> => <<"event">>},
        <<"kelivela">> => #{<<"sandbox">> => <<"sandbox">>, <<"operation">> => <<"operation">>},
        <<"ontovela">> => #{
            <<"twin">> => <<"twin">>,
            <<"assertion">> => <<"assertion">>,
            <<"snapshot">> => <<"snapshot">>,
            <<"effect">> => <<"effect">>,
            <<"receipt">> => <<"receipt">>
        }
    }.

map_ref(Product, Kind, Record, Trusted) ->
    Mapping = maps:get(Product, product_types(), undefined),
    case Mapping of
        undefined -> praxo_correlation_model:invalid(
            <<"unknown product: ", (to_text(Product))/binary>>);
        _ -> ok
    end,
    CoreType = maps:get(Kind, Mapping, undefined),
    case CoreType of
        undefined -> praxo_correlation_model:invalid(
            <<"unknown ", (to_text(Product))/binary, " mapping kind: ",
              (to_text(Kind))/binary>>);
        _ -> ok
    end,
    RecordMap = record(Record, <<"product record">>),
    Id = text(RecordMap, <<"id">>, <<"id">>),
    Ref0 = #{<<"source">> => Product, <<"type">> => CoreType, <<"id">> => Id},
    Ref1 = case maps:is_key(<<"version">>, RecordMap) of
        true -> Ref0#{<<"version">> => text(RecordMap, <<"version">>, <<"version">>)};
        false -> Ref0
    end,
    Verified = case maps:is_key(<<"verified">>, RecordMap) of
        false -> false;
        true ->
            Item = maps:get(<<"verified">>, RecordMap),
            case is_boolean(Item) of
                true -> Item;
                false -> praxo_correlation_model:invalid(<<"verified must be boolean">>)
            end
    end,
    Effective = case Trusted of true -> Verified; _ -> false end,
    praxo_correlation_model:validate_ref(
        Ref1#{<<"verified">> => Effective}, [CoreType], not Trusted).

map_nomivela_evidence(Record) ->
    RecordMap = record(Record, <<"NOMIVELA evidence">>),
    Source = text(RecordMap, <<"source">>, <<"evidence source">>),
    CorrelationId = text(RecordMap, <<"correlationId">>, <<"evidence correlationId">>),
    EvidenceId = case maps:get(<<"id">>, RecordMap, undefined) of
        Value when Value =/= undefined, Value =/= null, Value =/= <<>> -> Value;
        _ -> <<Source/binary, ":", CorrelationId/binary>>
    end,
    Mapped0 = #{<<"id">> => EvidenceId},
    Mapped = case maps:is_key(<<"version">>, RecordMap) of
        true -> Mapped0#{<<"version">> => maps:get(<<"version">>, RecordMap)};
        false -> Mapped0
    end,
    map_ref(<<"nomivela">>, <<"evidence">>, Mapped, false).

map_eidovela_context(Record, Profile) ->
    RecordMap = record(Record, <<"EIDOVELA verified context">>),
    case Profile =:= <<"v2">> orelse Profile =:= <<"v3">> of
        false -> praxo_correlation_model:invalid(<<"EIDOVELA profile must be v2 or v3">>);
        true -> ok
    end,
    Issuer = text(RecordMap, <<"issuer">>, <<"EIDOVELA issuer">>),
    Subject = maps:get(<<"subjectRef">>, RecordMap, undefined),
    SubjectId = if
        is_map(Subject) -> text(Subject, <<"id">>, <<"EIDOVELA subjectRef.id">>);
        is_binary(Subject) -> text(RecordMap, <<"subjectRef">>, <<"EIDOVELA subjectRef">>);
        true -> praxo_correlation_model:invalid(
            <<"EIDOVELA verified context requires subjectRef">>)
    end,
    Namespace = case Profile of
        <<"v3">> ->
            case maps:is_key(<<"tenant_id">>, RecordMap) of
                true -> praxo_correlation_model:invalid(
                    <<"EIDOVELA v3 uses namespace, not legacy tenant_id">>);
                false -> ok
            end,
            text(RecordMap, <<"namespace">>, <<"EIDOVELA v3 namespace">>);
        <<"v2">> -> null
    end,
    NamespaceText = case Namespace of null -> <<"-">>; _ -> Namespace end,
    CompositeId = <<Issuer/binary, ":", NamespaceText/binary, ":", SubjectId/binary>>,
    PrincipalRef = map_ref(
        <<"eidovela">>,
        <<"verifiedContext">>,
        #{
            <<"id">> => CompositeId,
            <<"version">> => Profile,
            <<"verified">> => maps:get(<<"verified">>, RecordMap, false)
        },
        false
    ),
    Result0 = #{
        <<"profile">> => Profile,
        <<"issuer">> => Issuer,
        <<"principalRef">> => PrincipalRef,
        <<"namespace">> => Namespace
    },
    case Profile =:= <<"v2">> andalso maps:is_key(<<"tenant_id">>, RecordMap) of
        false -> Result0;
        true ->
            Raw = maps:get(<<"tenant_id">>, RecordMap),
            case is_binary(Raw) andalso string:trim(Raw) =/= <<>> of
                false -> praxo_correlation_model:invalid(<<"EIDOVELA raw tenant_id invalid">>);
                true -> Result0#{<<"rawTenantClaim">> => Raw}
            end
    end.

map_symbivela_record(Record) ->
    RecordMap = record(Record, <<"SYMBIVELA record">>),
    case maps:get(<<"kind">>, RecordMap, undefined) of
        <<"approval">> ->
            Identifier = truthy_fallback(
                maps:get(<<"approval_id">>, RecordMap, undefined),
                maps:get(<<"id">>, RecordMap, undefined)
            ),
            simple_ref(<<"symbivela">>, <<"approval">>, RecordMap, Identifier);
        <<"humanDecision">> ->
            Identifier = truthy_fallback(
                maps:get(<<"decision_id">>, RecordMap, undefined),
                maps:get(<<"id">>, RecordMap, undefined)
            ),
            simple_ref(<<"symbivela">>, <<"humanDecision">>, RecordMap, Identifier);
        _ ->
            praxo_correlation_model:invalid(<<"unknown SYMBIVELA mapping kind">>)
    end.

map_rheovela_record(Record) ->
    RecordMap = record(Record, <<"RHEOVELA record">>),
    Ref = case maps:get(<<"kind">>, RecordMap, undefined) of
        <<"process">> ->
            Identifier = truthy_fallback(
                maps:get(<<"stream_id">>, RecordMap, undefined),
                maps:get(<<"id">>, RecordMap, undefined)
            ),
            map_ref(<<"rheovela">>, <<"process">>, #{<<"id">> => Identifier}, false);
        <<"event">> ->
            map_ref(<<"rheovela">>, <<"event">>, #{
                <<"id">> => text(RecordMap, <<"id">>, <<"id">>)
            }, false);
        _ ->
            praxo_correlation_model:invalid(<<"unknown RHEOVELA mapping kind">>)
    end,
    #{<<"ref">> => Ref, <<"orderingAuthority">> => <<"rheovela">>}.

map_aegivela_record(Record) ->
    RecordMap = record(Record, <<"AEGIVELA record">>),
    Kind = text(RecordMap, <<"kind">>, <<"kind">>),
    Allowed = [<<"policyEvaluation">>, <<"policyDecision">>, <<"approval">>,
               <<"grant">>, <<"evidence">>],
    case lists:member(Kind, Allowed) of
        false -> praxo_correlation_model:invalid(<<"unknown AEGIVELA mapping kind">>);
        true -> ok
    end,
    Mapped0 = #{<<"id">> => maps:get(<<"id">>, RecordMap, undefined)},
    Mapped = case maps:is_key(<<"version">>, RecordMap) of
        true -> Mapped0#{<<"version">> => maps:get(<<"version">>, RecordMap)};
        false -> Mapped0
    end,
    #{<<"ref">> => map_ref(<<"aegivela">>, Kind, Mapped, false)}.

map_harmovela_envelope(Record) ->
    RecordMap = record(Record, <<"Harmovela envelope">>),
    EnvelopeId = text(RecordMap, <<"id">>, <<"id">>),
    text(RecordMap, <<"source">>, <<"source">>),
    EventRef = map_ref(<<"harmovela">>, <<"event">>, #{<<"id">> => EnvelopeId}, false),
    Result0 = #{<<"eventRef">> => EventRef, <<"causalLinks">> => []},
    Result1 = case maps:is_key(<<"correlation_id">>, RecordMap) of
        false -> Result0;
        true ->
            Ref = #{
                <<"source">> => <<"harmovela">>,
                <<"type">> => <<"correlation">>,
                <<"id">> => text(RecordMap, <<"correlation_id">>, <<"correlation_id">>),
                <<"verified">> => false
            },
            Result0#{<<"correlationRef">> => Ref}
    end,
    case maps:is_key(<<"causation_id">>, RecordMap) of
        false -> Result1;
        true ->
            Target = #{
                <<"source">> => <<"harmovela">>,
                <<"type">> => <<"event">>,
                <<"id">> => text(RecordMap, <<"causation_id">>, <<"causation_id">>),
                <<"verified">> => false
            },
            Link = #{<<"type">> => <<"triggered-by">>, <<"target">> => Target},
            Result1#{<<"causalLinks">> =>
                maps:get(<<"causalLinks">>, Result1) ++ [Link]}
    end.

map_ontovela_assertion(Record) ->
    RecordMap = record(Record, <<"ONTOVELA StateAssertion">>),
    AssertionId = text(RecordMap, <<"id">>, <<"id">>),
    text(RecordMap, <<"source">>, <<"source">>),
    StateKind = text(RecordMap, <<"stateKind">>, <<"stateKind">>),
    case lists:member(StateKind, praxo_correlation_model:world_state_kinds()) of
        false -> praxo_correlation_model:invalid(
            <<"ONTOVELA stateKind not in frozen enum">>);
        true -> ok
    end,
    Basis = case maps:is_key(<<"basisStatus">>, RecordMap) of
        true -> maps:get(<<"basisStatus">>, RecordMap);
        false -> <<"ready">>
    end,
    case lists:member(Basis, praxo_correlation_model:world_basis_statuses()) of
        false -> praxo_correlation_model:invalid(
            <<"ONTOVELA basisStatus not in frozen enum">>);
        true -> ok
    end,
    case Basis =:= <<"ready">> andalso
        not lists:member(StateKind, praxo_correlation_model:real_basis_kinds()) of
        true -> praxo_correlation_model:invalid(
            <<"ONTOVELA ready basis requires observed, reported or derived state">>);
        false -> ok
    end,
    case StateKind of
        <<"observed">> -> validate_observed(RecordMap, <<"ONTOVELA assertion">>);
        _ -> ok
    end,
    Ref = map_ref(<<"ontovela">>, <<"assertion">>, #{<<"id">> => AssertionId}, false),
    Result0 = #{
        <<"assertionRef">> => Ref,
        <<"stateKind">> => StateKind,
        <<"basisStatus">> => Basis
    },
    case maps:is_key(<<"evidenceRef">>, RecordMap) of
        true -> Result0#{
            <<"evidenceRef">> => praxo_correlation_model:validate_ref(
                maps:get(<<"evidenceRef">>, RecordMap), all, true)
        };
        false -> Result0
    end.

map_ontovela_effect(Record) ->
    RecordMap = record(Record, <<"ONTOVELA effect">>),
    EffectId = text(RecordMap, <<"effectId">>, <<"effectId">>),
    StateKind = text(RecordMap, <<"stateKind">>, <<"stateKind">>),
    case lists:member(StateKind, praxo_correlation_model:world_state_kinds()) of
        false -> praxo_correlation_model:invalid(
            <<"ONTOVELA effect stateKind is required and must be in frozen enum">>);
        true -> ok
    end,
    case StateKind of
        <<"observed">> -> validate_observed(RecordMap, <<"ONTOVELA effect">>);
        _ -> ok
    end,
    Evidence = maps:get(<<"evidenceRef">>, RecordMap, undefined),
    case is_map(Evidence) of
        false -> praxo_correlation_model:invalid(
            <<"ONTOVELA effect requires evidenceRef">>);
        true -> ok
    end,
    EvidenceRef = praxo_correlation_model:validate_ref(Evidence, all, true),
    EffectRef = map_ref(<<"ontovela">>, <<"effect">>, #{<<"id">> => EffectId}, false),
    AssertionId = case maps:get(<<"assertionId">>, RecordMap, undefined) of
        Value when Value =:= undefined; Value =:= null; Value =:= <<>>;
                Value =:= false; Value =:= 0 ->
            <<"effect:", EffectId/binary>>;
        Value when is_binary(Value) -> Value;
        _ -> praxo_correlation_model:invalid(
            <<"ONTOVELA assertionId must be a string">>)
    end,
    AssertionRef = map_ref(<<"ontovela">>, <<"assertion">>,
        #{<<"id">> => AssertionId}, false),
    #{
        <<"effectRef">> => EffectRef,
        <<"assertionRef">> => AssertionRef,
        <<"stateKind">> => StateKind,
        <<"evidenceRef">> => EvidenceRef
    }.

map_kelivela_record(Record) ->
    RecordMap = record(Record, <<"Kelivela record">>),
    Ref = case maps:get(<<"kind">>, RecordMap, undefined) of
        <<"sandbox">> ->
            map_ref(<<"kelivela">>, <<"sandbox">>, #{
                <<"id">> => text(RecordMap, <<"id">>, <<"id">>)
            }, false);
        <<"operation">> ->
            map_ref(<<"kelivela">>, <<"operation">>, #{
                <<"id">> => text(RecordMap, <<"id">>, <<"id">>)
            }, false);
        _ ->
            praxo_correlation_model:invalid(<<"unknown Kelivela mapping kind">>)
    end,
    #{<<"ref">> => Ref}.

validate_observed(Record, Label) ->
    case maps:get(<<"sourceVerified">>, Record, undefined) =:= true of
        false -> praxo_correlation_model:invalid(
            <<Label/binary, ": observed state requires sourceVerified">>);
        true -> ok
    end,
    case maps:get(<<"sourceClass">>, Record, undefined) =:= <<"independent-observer">> of
        false -> praxo_correlation_model:invalid(
            <<Label/binary, ": observed state requires independent-observer">>);
        true -> ok
    end,
    Evidence = maps:get(<<"evidenceRef">>, Record, undefined),
    case is_map(Evidence) andalso maps:size(Evidence) > 0 of
        false -> praxo_correlation_model:invalid(
            <<Label/binary, ": observed state requires evidenceRef">>);
        true -> praxo_correlation_model:validate_ref(Evidence, all, false)
    end.

simple_ref(Product, Kind, Record, Identifier) ->
    Mapped0 = #{<<"id">> => Identifier},
    Mapped = case maps:is_key(<<"version">>, Record) of
        true -> Mapped0#{<<"version">> => maps:get(<<"version">>, Record)};
        false -> Mapped0
    end,
    map_ref(Product, Kind, Mapped, false).

record(Value, _Label) when is_map(Value) -> Value;
record(_, Label) ->
    praxo_correlation_model:invalid(<<Label/binary, " must be an object">>).

text(Record, Key, Label) ->
    Value = maps:get(Key, Record, undefined),
    Ok = is_binary(Value) andalso Value =/= <<>> andalso
        praxo_correlation_model:trimmed(Value) andalso
        not praxo_correlation_model:has_control(Value),
    case Ok of
        false -> praxo_correlation_model:invalid(
            <<Label/binary, " must be a non-empty trimmed string">>);
        true -> Value
    end.

truthy_fallback(Value, Default) ->
    case Value of
        undefined -> Default;
        null -> Default;
        <<>> -> Default;
        false -> Default;
        _ -> Value
    end.

to_text(Value) when is_binary(Value) -> Value;
to_text(Value) -> iolist_to_binary(io_lib:format("~p", [Value])).
