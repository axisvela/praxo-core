-module(praxo_correlation_cor_tests).

-export([run/1]).

run(Directory) ->
    Path = filename:join(Directory, "cor.json"),
    {ok, Content} = file:read_file(Path),
    {ok, Fixture} = praxo_json:parse(Content),
    <<"0.5.0">> = maps:get(<<"specVersion">>, Fixture),
    Cases = maps:get(<<"cases">>, Fixture),
    24 = length(Cases),
    lists:foreach(
        fun(Case) ->
            Scenario = maps:get(<<"scenario">>, Case),
            Input = maps:get(<<"input">>, Case, #{}),
            Actual = scenario(Scenario, Input),
            Expected = maps:get(<<"expect">>, Case),
            case praxo_json:equals(Actual, Expected) of
                true -> ok;
                false -> erlang:error({cor_failed, maps:get(<<"id">>, Case), Expected, Actual})
            end
        end,
        Cases
    ),
    length(Cases).

scenario(<<"concurrent_runs">>, Data) ->
    Rows = maps:get(<<"runs">>, Data),
    Results = [
        begin
            Snap = ok(praxo_execution_correlation:start_run(nil, maps:get(<<"id">>, Row),
                maps:get(<<"session">>, Row))),
            Action = ok(praxo_execution_correlation:start_action(Snap, maps:get(<<"action">>, Row))),
            ok(praxo_execution_correlation:start_attempt(Action, maps:get(<<"attempt">>, Row)))
        end
        || Row <- Rows
    ],
    RunIds = [maps:get(<<"runId">>, R) || R <- Results],
    AttemptIds = [maps:get(<<"attemptId">>, R) || R <- Results],
    #{
        <<"runIds">> => RunIds,
        <<"actionIds">> => [maps:get(<<"actionId">>, R) || R <- Results],
        <<"attemptIds">> => AttemptIds,
        <<"sessions">> => [maps:get(<<"sessionId">>, R) || R <- Results],
        <<"distinct">> => length(lists:usort(RunIds)) =:= length(RunIds) andalso
            length(lists:usort(AttemptIds)) =:= length(AttemptIds)
    };
scenario(<<"same_action">>, _Data) ->
    Snap = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    Action = ok(praxo_execution_correlation:start_action(Snap, <<"action-1">>)),
    First = ok(praxo_execution_correlation:start_attempt(Action, <<"att-1">>)),
    First2 = ok(praxo_execution_correlation:add_causal_link(First, link(<<"evaluated-by">>,
        <<"aegivela">>, <<"policyEvaluation">>, <<"eval-1">>))),
    Second = ok(praxo_execution_correlation:start_attempt(First2, <<"att-2">>)),
    Second2 = ok(praxo_execution_correlation:add_causal_link(Second, link(<<"evaluated-by">>,
        <<"aegivela">>, <<"policyEvaluation">>, <<"eval-2">>))),
    #{
        <<"actionId">> => maps:get(<<"actionId">>, Second2),
        <<"attemptIds">> => [maps:get(<<"attemptId">>, First), maps:get(<<"attemptId">>, Second)],
        <<"evaluationIds">> => [
            maps:get(<<"id">>, maps:get(<<"target">>, L))
            || L <- maps:get(<<"causalLinks">>, Second2)
        ]
    };
scenario(<<"delegation_fan_in">>, Data) ->
    Root = ok(praxo_execution_correlation:start_run(nil, maps:get(<<"root">>, Data))),
    Children = [
        ok(praxo_execution_correlation:start_run(Root, Child))
        || Child <- maps:get(<<"children">>, Data)
    ],
    Joined = lists:foldl(
        fun(Child, Acc) ->
            ok(praxo_execution_correlation:add_causal_link(Acc, link(
                <<"links-run">>, <<"praxo-core">>, <<"run">>, maps:get(<<"runId">>, Child))))
        end,
        Root,
        Children
    ),
    #{
        <<"parentRunIds">> => [maps:get(<<"parentRunId">>, C) || C <- Children],
        <<"rootRunIds">> => [maps:get(<<"rootRunId">>, C) || C <- Children],
        <<"joinTargets">> => [
            maps:get(<<"id">>, maps:get(<<"target">>, L))
            || L <- maps:get(<<"causalLinks">>, Joined)
        ]
    };
scenario(<<"worker_retry_resume">>, _Data) ->
    Parent = ok(praxo_execution_correlation:validate_snapshot(#{
        <<"runId">> => <<"run-parent">>,
        <<"rootRunId">> => <<"run-parent">>,
        <<"sessionId">> => <<"sess-1">>,
        <<"scopeRef">> => ref(<<"host">>, <<"scope">>, <<"scope-1">>, true),
        <<"attemptId">> => <<"attempt-old">>
    })),
    Encoded = ok(praxo_execution_correlation:encode_worker(Parent)),
    Adopted = ok(praxo_execution_correlation:adopt_worker_context(Encoded, <<"run-worker">>)),
    Action = ok(praxo_execution_correlation:start_action(Adopted, <<"action-worker">>)),
    Attempt = ok(praxo_execution_correlation:start_attempt(Action, <<"att-worker">>)),
    Resumed = ok(praxo_execution_correlation:resume_run(Attempt, <<"run-worker-resumed">>,
        ref(<<"store">>, <<"checkpoint">>, <<"ckpt-w">>, false))),
    #{
        <<"localRun">> => maps:get(<<"runId">>, Adopted),
        <<"localRoot">> => maps:get(<<"rootRunId">>, Adopted),
        <<"attemptIdPreserved">> => maps:is_key(<<"attemptId">>, Adopted),
        <<"linkTypes">> => [maps:get(<<"type">>, L) || L <- maps:get(<<"causalLinks">>, Adopted)],
        <<"resumedRun">> => maps:get(<<"runId">>, Resumed),
        <<"resumedTypes">> => [maps:get(<<"type">>, L) || L <- maps:get(<<"causalLinks">>, Resumed)],
        <<"oldAttemptVisible">> => maps:is_key(<<"attemptId">>, Resumed)
    };
scenario(<<"human_vs_policy">>, _Data) ->
    Snap0 = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    Links = [
        link(<<"authorized-by">>, <<"aegivela">>, <<"policyDecision">>, <<"dec-1">>),
        link(<<"approved-by">>, <<"symbivela">>, <<"approval">>, <<"appr-1">>),
        link(<<"human-decided-by">>, <<"symbivela">>, <<"humanDecision">>, <<"hd-1">>)
    ],
    Snap = lists:foldl(
        fun(L, Acc) -> ok(praxo_execution_correlation:add_causal_link(Acc, L)) end,
        Snap0,
        Links
    ),
    Causal = maps:get(<<"causalLinks">>, Snap),
    #{
        <<"linkTypes">> => [maps:get(<<"type">>, L) || L <- Causal],
        <<"targetTypes">> => [maps:get(<<"type">>, maps:get(<<"target">>, L)) || L <- Causal]
    };
scenario(<<"effect_unknown">>, _Data) ->
    #{
        <<"unknown">> => ok(praxo_execution_correlation:authorize_retry(
            #{<<"effectCertainty">> => <<"unknown">>})),
        <<"reconciled">> => ok(praxo_execution_correlation:authorize_retry(#{
            <<"effectCertainty">> => <<"unknown">>,
            <<"reconciled">> => true,
            <<"effectConfirmedAbsent">> => true
        })),
        <<"committed">> => ok(praxo_execution_correlation:authorize_retry(
            #{<<"effectCertainty">> => <<"committed">>}))
    };
scenario(<<"otel_off">>, _Data) ->
    Missing = code(fun() ->
        praxo_execution_correlation:decode_observation(#{<<"baggage">> => <<"tenant=secret">>})
    end),
    Snap0 = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    Snap = ok(praxo_execution_correlation:add_causal_link(Snap0,
        link(<<"observes">>, <<"kelivela">>, <<"receipt">>, <<"r-1">>))),
    #{
        <<"missingTrace">> => Missing,
        <<"linkCount">> => length(maps:get(<<"causalLinks">>, Snap)),
        <<"observationRequired">> => false
    };
scenario(<<"forged_identity">>, _Data) ->
    Unknown = code(fun() ->
        praxo_execution_correlation:validate_snapshot(#{
            <<"runId">> => <<"run-1">>, <<"tenantId">> => <<"forged">>})
    end),
    Zeros = binary:copy(<<"0">>, 32),
    Ones = binary:copy(<<"1">>, 16),
    Forged = code(fun() ->
        praxo_execution_correlation:decode_observation(#{
            <<"traceparent">> => <<"00-", Zeros/binary, "-", Ones/binary, "-01">>})
    end),
    Ref = ok(praxo_execution_correlation:validate_ref(#{
        <<"source">> => <<"host">>, <<"type">> => <<"scope">>,
        <<"id">> => <<"scope-1">>, <<"verified">> => true}, all, true)),
    Decoded = ok(praxo_execution_correlation:decode_observation(#{
        <<"traceparent">> => <<"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01">>,
        <<"baggage">> => <<"tenant=forged">>
    })),
    #{
        <<"unknownField">> => Unknown,
        <<"forgedTrace">> => Forged,
        <<"verified">> => maps:get(<<"verified">>, Ref),
        <<"baggageDropped">> => not maps:is_key(<<"baggage">>, Decoded)
    };
scenario(<<"duplicate_events">>, _Data) ->
    Snap0 = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    Link = link(<<"observes">>, <<"kelivela">>, <<"receipt">>, <<"r-1">>),
    Ref = ref(<<"ontovela">>, <<"assertion">>, <<"a-1">>, false),
    Snap1 = ok(praxo_execution_correlation:add_causal_link(Snap0, Link)),
    Snap2 = ok(praxo_execution_correlation:add_causal_link(Snap1, Link)),
    Snap3 = ok(praxo_execution_correlation:add_domain_ref(Snap2, Ref)),
    Snap4 = ok(praxo_execution_correlation:add_domain_ref(Snap3, Ref)),
    DuplicateLinks = length(maps:get(<<"causalLinks">>, Snap4)),
    DuplicateRefs = length(maps:get(<<"domainRefs">>, Snap4)),
    Snap5 = ok(praxo_execution_correlation:add_causal_link(Snap4,
        link(<<"observes">>, <<"ontovela">>, <<"assertion">>, <<"a-late">>))),
    #{
        <<"duplicateLinks">> => DuplicateLinks,
        <<"duplicateRefs">> => DuplicateRefs,
        <<"afterLateLink">> => length(maps:get(<<"causalLinks">>, Snap5))
    };
scenario(<<"kelivela_cancel">>, _Data) ->
    Mapped = ok(praxo_execution_correlation:map_ontovela_effect(#{
        <<"effectId">> => <<"effect-1">>,
        <<"stateKind">> => <<"inferred">>,
        <<"effectCertainty">> => <<"unknown">>,
        <<"evidenceRef">> => ref(<<"kelivela">>, <<"receipt">>, <<"rcpt-1">>, false),
        <<"cancelRequested">> => true,
        <<"cleanupConfirmed">> => false
    })),
    #{
        <<"stateKind">> => maps:get(<<"stateKind">>, Mapped),
        <<"effectType">> => maps:get(<<"type">>, maps:get(<<"effectRef">>, Mapped)),
        <<"reportedStopped">> => maps:get(<<"cleanupConfirmed">>, Mapped, false) =:= true
    };
scenario(<<"cross_language_model">>, _Data) ->
    First = #{<<"runId">> => <<"run-1">>, <<"rootRunId">> => <<"run-1">>,
              <<"sessionId">> => <<"s-1">>},
    Second = #{<<"sessionId">> => <<"s-1">>, <<"rootRunId">> => <<"run-1">>,
               <<"runId">> => <<"run-1">>},
    V1 = ok(praxo_execution_correlation:validate_snapshot(First)),
    V2 = ok(praxo_execution_correlation:validate_snapshot(Second)),
    Canonical = praxo_correlation_model:canonical_json(V1) =:=
        praxo_correlation_model:canonical_json(V2),
    Projection = praxo_json:equals(
        ok(praxo_execution_correlation:project(First)),
        ok(praxo_execution_correlation:project(Second))
    ),
    #{
        <<"canonicalStable">> => Canonical,
        <<"projectionStable">> => Projection,
        <<"nativeParityClaimed">> => false
    };
scenario(<<"sampling_unknown">>, _Data) ->
    Unsampled = ok(praxo_execution_correlation:decode_observation(#{
        <<"traceparent">> => <<"00-0123456789abcdef0123456789abcdef-0123456789abcdef-00">>})),
    Sampled = ok(praxo_execution_correlation:decode_observation(#{
        <<"traceparent">> => <<"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01">>})),
    Retry = ok(praxo_execution_correlation:authorize_retry(
        #{<<"effectCertainty">> => <<"unknown">>})),
    #{
        <<"unsampledTraceValid">> => maps:get(<<"traceId">>, Unsampled) =:=
            <<"0123456789abcdef0123456789abcdef">>,
        <<"sampled">> => [maps:get(<<"sampled">>, Unsampled), maps:get(<<"sampled">>, Sampled)],
        <<"unknownRetryAllow">> => maps:get(<<"allowRetry">>, Retry)
    };
scenario(<<"otlp_payload">>, _Data) ->
    #{
        <<"status">> => <<"not-run-in-core-model">>,
        <<"requires">> => <<"adapter lifecycle OTLP collector harness">>
    };
scenario(<<"missing_context">>, _Data) ->
    Observation = code(fun() -> praxo_execution_correlation:decode_observation(#{}) end),
    Worker = code(fun() ->
        praxo_execution_correlation:decode_worker(
            <<"{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}">>)
    end),
    #{<<"observation">> => Observation, <<"worker">> => Worker};
scenario(<<"identity_separation">>, _Data) ->
    First = ok(praxo_execution_correlation:map_eidovela_context(#{
        <<"issuer">> => <<"https://idp-a.example">>,
        <<"namespace">> => <<"ns-a">>,
        <<"subjectRef">> => #{<<"id">> => <<"agent-1">>}
    }, <<"v3">>)),
    Second = ok(praxo_execution_correlation:map_eidovela_context(#{
        <<"issuer">> => <<"https://idp-b.example">>,
        <<"namespace">> => <<"ns-b">>,
        <<"subjectRef">> => #{<<"id">> => <<"agent-1">>}
    }, <<"v3">>)),
    #{
        <<"distinct">> => maps:get(<<"id">>, maps:get(<<"principalRef">>, First)) =/=
            maps:get(<<"id">>, maps:get(<<"principalRef">>, Second)),
        <<"issuers">> => [maps:get(<<"issuer">>, First), maps:get(<<"issuer">>, Second)]
    };
scenario(<<"epoch_change">>, _Data) ->
    First = ok(praxo_execution_correlation:map_ref(<<"nomivela">>, <<"registryAgent">>,
        #{<<"id">> => <<"agent-1">>, <<"version">> => <<"epoch-1">>})),
    Second = ok(praxo_execution_correlation:map_ref(<<"nomivela">>, <<"registryAgent">>,
        #{<<"id">> => <<"agent-1">>, <<"version">> => <<"epoch-2">>})),
    Snap = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    Action = ok(praxo_execution_correlation:start_action(Snap, <<"action-1">>)),
    Attempt1 = ok(praxo_execution_correlation:start_attempt(Action, <<"att-1">>)),
    Attempt2 = ok(praxo_execution_correlation:start_attempt(Action, <<"att-2">>)),
    #{
        <<"distinctEpochRefs">> => case praxo_correlation_model:ref_key(First) =/=
            praxo_correlation_model:ref_key(Second) of true -> 1; false -> 0 end,
        <<"attempts">> => [maps:get(<<"attemptId">>, Attempt1), maps:get(<<"attemptId">>, Attempt2)]
    };
scenario(<<"nomivela_evidence">>, _Data) ->
    Snap0 = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    One = ok(praxo_execution_correlation:map_nomivela_evidence(#{
        <<"source">> => <<"registry-a">>, <<"correlationId">> => <<"c-1">>})),
    Two = ok(praxo_execution_correlation:map_nomivela_evidence(#{
        <<"source">> => <<"registry-b">>, <<"correlationId">> => <<"c-1">>})),
    Snap1 = ok(praxo_execution_correlation:add_domain_ref(
        ok(praxo_execution_correlation:add_domain_ref(Snap0, One)), Two)),
    Distinct = length(maps:get(<<"domainRefs">>, Snap1)),
    Snap2 = ok(praxo_execution_correlation:add_domain_ref(Snap1, One)),
    #{<<"distinctFacts">> => Distinct,
      <<"redeliveryCount">> => length(maps:get(<<"domainRefs">>, Snap2)) - 1};
scenario(<<"eidovela_profiles">>, _Data) ->
    V3 = ok(praxo_execution_correlation:map_eidovela_context(#{
        <<"issuer">> => <<"idp">>,
        <<"namespace">> => <<"ns-1">>,
        <<"subjectRef">> => #{<<"id">> => <<"user-1">>}
    }, <<"v3">>)),
    V2 = ok(praxo_execution_correlation:map_eidovela_context(#{
        <<"issuer">> => <<"idp">>,
        <<"subjectRef">> => #{<<"id">> => <<"user-1">>},
        <<"tenant_id">> => <<"legacy">>
    }, <<"v2">>)),
    Rejected = code(fun() ->
        praxo_execution_correlation:map_eidovela_context(#{
            <<"issuer">> => <<"idp">>,
            <<"namespace">> => <<"ns-1">>,
            <<"tenant_id">> => <<"legacy">>,
            <<"subjectRef">> => #{<<"id">> => <<"user-1">>}
        }, <<"v3">>)
    end),
    #{
        <<"v3Namespace">> => maps:get(<<"namespace">>, V3),
        <<"v2Namespace">> => maps:get(<<"namespace">>, V2),
        <<"v2RawTenant">> => maps:get(<<"rawTenantClaim">>, V2),
        <<"v3LegacyRejected">> => Rejected
    };
scenario(<<"ontovela_twin_agent">>, _Data) ->
    Twin = ok(praxo_execution_correlation:map_ref(<<"ontovela">>, <<"twin">>,
        #{<<"id">> => <<"agent-1">>})),
    Agent = ok(praxo_execution_correlation:map_ref(<<"nomivela">>, <<"registryAgent">>,
        #{<<"id">> => <<"agent-1">>})),
    Observed = code(fun() ->
        praxo_execution_correlation:map_ontovela_assertion(#{
            <<"id">> => <<"assert-1">>,
            <<"source">> => <<"unverified">>,
            <<"stateKind">> => <<"observed">>,
            <<"sourceVerified">> => false,
            <<"sourceClass">> => <<"independent-observer">>,
            <<"evidenceRef">> => ref(<<"kelivela">>, <<"receipt">>, <<"r-1">>, false)
        })
    end),
    #{
        <<"refsDistinct">> =>
            praxo_correlation_model:ref_key(Twin) =/= praxo_correlation_model:ref_key(Agent),
        <<"unauthorizedObserved">> => Observed
    };
scenario(<<"bitemporal_versions">>, _Data) ->
    Snap0 = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    One = ref_version(<<"aegivela">>, <<"policyDecision">>, <<"dec-1">>, <<"1">>),
    Two = ref_version(<<"aegivela">>, <<"policyDecision">>, <<"dec-1">>, <<"2">>),
    Snap1 = ok(praxo_execution_correlation:add_domain_ref(
        ok(praxo_execution_correlation:add_domain_ref(Snap0, One)), Two)),
    Refs = maps:get(<<"domainRefs">>, Snap1),
    #{
        <<"distinctVersions">> => length(Refs),
        <<"versions">> => [maps:get(<<"version">>, R) || R <- Refs]
    };
scenario(<<"approval_state_change">>, _Data) ->
    Snap0 = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    Snap1 = ok(praxo_execution_correlation:add_causal_link(Snap0,
        link(<<"approved-by">>, <<"symbivela">>, <<"approval">>, <<"appr-1">>))),
    Stale = ok(praxo_execution_correlation:map_ontovela_assertion(#{
        <<"id">> => <<"assert-1">>,
        <<"source">> => <<"sensor">>,
        <<"stateKind">> => <<"observed">>,
        <<"basisStatus">> => <<"stale">>,
        <<"sourceVerified">> => true,
        <<"sourceClass">> => <<"independent-observer">>,
        <<"evidenceRef">> => ref(<<"kelivela">>, <<"receipt">>, <<"r-1">>, false)
    })),
    Snap2 = ok(praxo_execution_correlation:add_causal_link(Snap1,
        link(<<"evaluated-by">>, <<"aegivela">>, <<"policyEvaluation">>, <<"eval-2">>))),
    #{
        <<"basisStatus">> => maps:get(<<"basisStatus">>, Stale),
        <<"linkTypes">> => [maps:get(<<"type">>, L) || L <- maps:get(<<"causalLinks">>, Snap2)]
    };
scenario(<<"state_kind_effect">>, _Data) ->
    Mapped = ok(praxo_execution_correlation:map_ontovela_effect(#{
        <<"effectId">> => <<"effect-1">>,
        <<"stateKind">> => <<"simulated">>,
        <<"evidenceRef">> => ref(<<"kelivela">>, <<"receipt">>, <<"r-1">>, false)
    })),
    Retry = ok(praxo_execution_correlation:authorize_retry(
        #{<<"effectCertainty">> => <<"unknown">>})),
    #{
        <<"stateKind">> => maps:get(<<"stateKind">>, Mapped),
        <<"effectType">> => maps:get(<<"type">>, maps:get(<<"effectRef">>, Mapped)),
        <<"unknownRetryAllow">> => maps:get(<<"allowRetry">>, Retry)
    };
scenario(<<"world_ingest">>, _Data) ->
    Mapped = ok(praxo_execution_correlation:map_ontovela_effect(#{
        <<"effectId">> => <<"effect-1">>,
        <<"stateKind">> => <<"reported">>,
        <<"evidenceRef">> => ref(<<"kelivela">>, <<"receipt">>, <<"r-1">>, false)
    })),
    Snap0 = ok(praxo_execution_correlation:start_run(nil, <<"run-1">>)),
    Snap1 = ok(praxo_execution_correlation:add_domain_ref(
        ok(praxo_execution_correlation:add_domain_ref(Snap0,
            maps:get(<<"effectRef">>, Mapped))),
        maps:get(<<"effectRef">>, Mapped))),
    Effects = length(maps:get(<<"domainRefs">>, Snap1)),
    Snap2 = ok(praxo_execution_correlation:add_domain_ref(Snap1,
        ref(<<"ontovela">>, <<"assertion">>, <<"effect:effect-1">>, false))),
    Snap3 = ok(praxo_execution_correlation:add_domain_ref(Snap2,
        ref(<<"ontovela">>, <<"assertion">>, <<"effect:effect-1:alt">>, false))),
    #{
        <<"sameEffectCount">> => Effects,
        <<"assertionCount">> => length(maps:get(<<"domainRefs">>, Snap3)) - Effects
    };
scenario(<<"trace_vs_world">>, _Data) ->
    Decoded = ok(praxo_execution_correlation:decode_observation(#{
        <<"traceparent">> => <<"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01">>})),
    Envelope = ok(praxo_execution_correlation:map_harmovela_envelope(#{
        <<"id">> => <<"env-1">>,
        <<"source">> => <<"symbivela">>,
        <<"causation_id">> => <<"env-0">>,
        <<"correlation_id">> => <<"corr-1">>
    })),
    Links = maps:get(<<"causalLinks">>, Envelope),
    #{
        <<"traceLinks">> => length(maps:get(<<"causalLinks">>, Decoded, [])),
        <<"causationLinks">> => length(Links),
        <<"causationType">> => maps:get(<<"type">>, hd(Links))
    }.

ok({ok, Value}) -> Value;
ok({error, Code}) -> erlang:error({correlation_call_failed, Code}).

code(Fun) ->
    case Fun() of
        {ok, _} -> <<"ok">>;
        {error, Code} -> Code
    end.

ref(Source, Type, Id, Verified) ->
    #{
        <<"source">> => Source,
        <<"type">> => Type,
        <<"id">> => Id,
        <<"verified">> => Verified
    }.

ref_version(Source, Type, Id, Version) ->
    (ref(Source, Type, Id, false))#{<<"version">> => Version}.

link(Type, Source, TargetType, TargetId) ->
    #{
        <<"type">> => Type,
        <<"target">> => #{
            <<"source">> => Source,
            <<"type">> => TargetType,
            <<"id">> => TargetId
        }
    }.
