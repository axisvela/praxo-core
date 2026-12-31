-module(praxo_candidate_tests).

-export([run/0]).

run() ->
    legacy_unchanged(),
    metadata(),
    validation(),
    empty_scope(),
    assembly_snapshot(),
    all_tools_snapshot(),
    retained_scope(),
    retained_require_flags(),
    revalidation(),
    independent_opt_outs(),
    classification(),
    policy_decisions(),
    causes_and_projection(),
    streaming(),
    correlation(),
    io:format("erlang candidate tests passed~n").

check(true, _Label) ->
    ok;
check(false, Label) ->
    erlang:error({candidate_check_failed, Label});
check(Other, Label) ->
    erlang:error({candidate_check_failed, Label, Other}).

allow(_Action) ->
    #{allowed => true, reason => <<>>}.

deny(_Action) ->
    #{allowed => false, reason => <<"denied">>}.

session() ->
    praxo_models:session(<<"candidate">>).

go(Options) ->
    praxo_candidate:run(Options, session(), <<"go">>).

done() ->
    done(<<"done">>).

done(Content) ->
    praxo_models:response(praxo_models:message_assistant(Content)).

tool_request(Name) ->
    praxo_models:response(
        praxo_models:message_assistant(<<>>, [
            praxo_models:tool_call(<<"c1">>, Name, #{})
        ])
    ).

scripted(Calls) ->
    praxo_agent:scripted_model([tool_request(Calls), done()]).

echo_tool(Parent) ->
    praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) ->
        Parent ! {tool_invoked, <<"echo">>},
        Arguments
    end).

late_tool(Parent) ->
    praxo_agent:new_tool(<<"later">>, <<"Later">>, fun(Arguments) ->
        Parent ! {tool_invoked, <<"later">>},
        Arguments
    end).

governed(Model, Tools, Scope) ->
    O0 = praxo_candidate:new_options(Model),
    O1 = O0#{tools => Tools, policy => fun allow/1},
    praxo_candidate:set_scope(O1, Scope).

expect_error(Code, Operation, Result) ->
    case Result of
        {error, Failure, _} ->
            check(
                maps:get(code, Failure) =:= Code,
                {expected_code, Code, maps:get(code, Failure)}
            ),
            case Operation of
                undefined ->
                    ok;
                _ ->
                    check(
                        maps:get(operation, Failure) =:= Operation,
                        {expected_operation, Operation, maps:get(operation, Failure)}
                    )
            end,
            Failure;
        {ok, _Result, _Returned} ->
            erlang:error({expected_error, Code, success})
    end.

check_cause(Failure, Reason, Label) ->
    case maps:get(cause, Failure) of
        {error, Reason, _Stack} ->
            ok;
        Other ->
            erlang:error({cause_mismatch, Label, Reason, Other})
    end.

no_tool_message() ->
    receive
        {tool_invoked, Name} -> erlang:error({unexpected_tool, Name})
    after
        0 ->
            ok
    end.

legacy_unchanged() ->
    {ok, Result, _} = praxo_agent:run_agent(
        praxo_agent:new_agent_options(praxo_agent:static_model(<<"legacy">>)),
        session(),
        <<"go">>
    ),
    check(maps:get(output, Result) =:= <<"legacy">>, legacy_output),
    check(praxo_models:spec_version() =:= <<"0.5.0">>, release_spec_version).

metadata() ->
    check(praxo_candidate:version() =:= <<"0.26.0">>, candidate_version),
    check(
        praxo_candidate:target_spec_version() =:= <<"0.3.0">>,
        candidate_target_spec_version
    ),
    check(
        praxo_candidate:released_spec_version() =:= <<"0.4.0">>,
        candidate_released_spec_version
    ),
    check(praxo_models:sdk_version() =:= <<"0.26.0">>, released_sdk_version).

validation() ->
    Parent = self(),
    Model = fun(_Request) ->
        Parent ! model_accessed,
        {ok, done(), praxo_agent:failing_model()}
    end,
    Sink = #{
        handler => fun(_Event) -> erlang:error(validation_precedes_sink) end,
        kinds => []
    },
    Middleware = [
        #{before_run => fun(_State) -> erlang:error(validation_precedes_callback) end}
    ],
    Raw = (praxo_candidate:new_options(Model))#{
        events => Sink,
        middleware => Middleware
    },
    expect_error(<<"AGENT_POLICY_REQUIRED">>, <<"run.validate">>, go(Raw)),
    check(receive_message(model_accessed) =:= false, missing_controls_skip_model),
    RawNoPolicy = praxo_candidate:allow_no_policy(Raw, true),
    expect_error(<<"AGENT_TOOL_SCOPE_REQUIRED">>, <<"run.validate">>, go(RawNoPolicy)),
    check(receive_message(model_accessed) =:= false, missing_scope_skip_model),
    RawPolicyOnly = praxo_candidate:allow_all_tools(praxo_candidate:allow_no_policy(Raw, false), true),
    expect_error(<<"AGENT_POLICY_REQUIRED">>, <<"run.validate">>, go(RawPolicyOnly)),
    Ready0 = (praxo_candidate:allow_no_policy(Raw, true))#{events => undefined, middleware => []},
    Ready = praxo_candidate:set_scope(Ready0, []),
    {ok, ReadyResult, _} = go(Ready),
    check(maps:get(output, ReadyResult) =:= <<"done">>, independent_opt_out_runs),
    check(receive_message(model_accessed), model_accessed_after_validation),
    NoModel = maps:remove(model, Ready),
    expect_error(<<"AGENT_MODEL_REQUIRED">>, <<"run.validate">>, go(NoModel)),
    BadFlag = (praxo_candidate:allow_no_policy(Ready, <<"yes">>)),
    expect_error(<<"AGENT_INVALID_OPTIONS">>, <<"run.validate">>, go(BadFlag)),
    Conflict = praxo_candidate:allow_all_tools(praxo_candidate:set_scope(Ready, []), true),
    expect_error(<<"AGENT_INVALID_OPTIONS">>, <<"run.validate">>, go(Conflict)),
    BadScope = praxo_candidate:set_scope(Ready, [<<>>]),
    expect_error(<<"AGENT_INVALID_OPTIONS">>, <<"run.validate">>, go(BadScope)),
    NotCandidate = praxo_agent:new_agent_options(praxo_agent:static_model(<<"x">>)),
    expect_error(<<"AGENT_INVALID_OPTIONS">>, <<"run.validate">>, go(NotCandidate)).

receive_message(Message) ->
    receive
        Message -> true
    after
        0 ->
            false
    end.

empty_scope() ->
    Parent = self(),
    Tools = [echo_tool(Parent)],
    Requesting = praxo_candidate:set_scope(
        (praxo_candidate:new_options(scripted(<<"echo">>)))#{
            tools => Tools,
            policy => fun allow/1
        },
        []
    ),
    expect_error(<<"AGENT_TOOL_NOT_ALLOWED">>, <<"tool.authorize">>, go(Requesting)),
    no_tool_message(),
    Capturing = fun(Request) ->
        Parent ! {advertised, maps:get(tools, Request)},
        {ok, done(), praxo_agent:failing_model()}
    end,
    Empty = (praxo_candidate:set_scope(
        (praxo_candidate:new_options(Capturing))#{
            tools => Tools,
            policy => fun allow/1,
            require_tool_scope => true
        },
        []
    )),
    {ok, EmptyResult, _} = go(Empty),
    check(maps:get(output, EmptyResult) =:= <<"done">>, explicit_empty_scope_runs),
    receive
        {advertised, Advertised} ->
            check(Advertised =:= [], empty_scope_advertises_nothing)
    after
        1000 ->
            erlang:error(advertised_timeout)
    end,
    Omitted = (praxo_candidate:new_options(praxo_agent:static_model(<<"x">>)))#{
        policy => fun allow/1
    },
    expect_error(<<"AGENT_TOOL_SCOPE_REQUIRED">>, <<"run.validate">>, go(Omitted)),
    AutomaticallyAllowed = praxo_candidate:allow_all_tools(
        praxo_candidate:allow_no_policy(
            (praxo_candidate:new_options(praxo_agent:static_model(<<"ok">>)))#{
                tools => Tools
            },
            true
        ),
        true
    ),
    {ok, AutoResult, _} = go(AutomaticallyAllowed),
    check(maps:get(output, AutoResult) =:= <<"ok">>, all_tools_opt_out_runs).

assembly_snapshot() ->
    Parent = self(),
    Tools = [echo_tool(Parent)],
    Assembled0 = (praxo_candidate:new_options(scripted(<<"later">>)))#{
        tools => Tools,
        policy => fun allow/1
    },
    Assembled = praxo_candidate:all_registered_tools(Assembled0),
    check(
        maps:get(candidate_scope, Assembled) =:= [<<"echo">>],
        assembly_snapshot_names
    ),
    Expanded = Assembled#{tools => Tools ++ [late_tool(Parent)]},
    expect_error(<<"AGENT_TOOL_NOT_ALLOWED">>, <<"tool.authorize">>, go(Expanded)),
    no_tool_message(),
    {ok, _Result, Returned} = go(praxo_candidate:set_scope(
        (praxo_candidate:new_options(praxo_agent:static_model(<<"ok">>)))#{
            tools => Tools,
            policy => fun allow/1
        },
        [<<"echo">>]
    )),
    check(
        maps:get(allowed_tools, Returned) =:= [<<"echo">>],
        effective_scope_resolved
    ),
    check(length(maps:get(tools, Returned)) =:= 1, effective_tools_filtered).

all_tools_snapshot() ->
    Parent = self(),
    Tools = [echo_tool(Parent)],
    Assembled = praxo_candidate:allow_all_tools(
        (praxo_candidate:new_options(scripted(<<"later">>)))#{
            tools => Tools,
            policy => fun allow/1
        },
        true
    ),
    Expanded = Assembled#{tools => Tools ++ [late_tool(Parent)]},
    expect_error(<<"AGENT_TOOL_NOT_ALLOWED">>, <<"tool.authorize">>, go(Expanded)),
    no_tool_message(),
    EmptyAssembly = praxo_candidate:allow_all_tools(
        (praxo_candidate:new_options(scripted(<<"echo">>)))#{
            policy => fun allow/1
        },
        true
    ),
    EmptyExpanded = EmptyAssembly#{tools => Tools},
    expect_error(<<"AGENT_TOOL_NOT_ALLOWED">>, <<"tool.authorize">>, go(EmptyExpanded)),
    no_tool_message(),
    RawFlag = (praxo_candidate:new_options(scripted(<<"echo">>)))#{
        tools => Tools,
        policy => fun allow/1,
        allow_all_tools => true
    },
    expect_error(<<"AGENT_TOOL_NOT_ALLOWED">>, <<"tool.authorize">>, go(RawFlag)),
    no_tool_message().

retained_scope() ->
    Parent = self(),
    Tools = [echo_tool(Parent)],
    Source = (praxo_candidate:new_options(scripted(<<"later">>)))#{
        tools => Tools,
        policy => fun allow/1
    },
    Retained = praxo_candidate:set_scope(Source, [<<"echo">>]),
    _WidenedSource = Source#{tools => Tools ++ [late_tool(Parent)]},
    expect_error(<<"AGENT_TOOL_NOT_ALLOWED">>, <<"tool.authorize">>, go(Retained)),
    no_tool_message(),
    check(maps:get(candidate_scope, Retained) =:= [<<"echo">>], retained_scope_unchanged),
    Wider = praxo_candidate:set_scope(
        (praxo_candidate:new_options(scripted(<<"later">>)))#{
            tools => Tools ++ [late_tool(Parent)],
            policy => fun allow/1
        },
        [<<"echo">>, <<"later">>]
    ),
    {ok, _Result, _} = go(Wider),
    receive
        {tool_invoked, <<"later">>} -> ok
    after
        1000 ->
            erlang:error(retained_widen_timeout)
    end.

retained_require_flags() ->
    Governed = praxo_candidate:set_scope(
        (praxo_candidate:allow_no_policy(
            (praxo_candidate:new_options(praxo_agent:static_model(<<"ok">>)))#{
                policy => fun allow/1,
                require_policy => true
            },
            true
        )),
        []
    ),
    {ok, _Result, Returned} = go(Governed),
    check(maps:get(require_policy, Returned) =:= true, retained_require_policy_flag),
    check(is_function(maps:get(policy, Returned), 1), retained_policy_binding),
    Stripped = maps:remove(policy, Returned),
    expect_error(<<"AGENT_POLICY_REQUIRED">>, <<"run.validate">>, go(Stripped)),
    Scoped = praxo_candidate:set_scope(
        (praxo_candidate:new_options(praxo_agent:static_model(<<"ok">>)))#{
            policy => fun allow/1,
            require_tool_scope => true
        },
        []
    ),
    {ok, _ScopedResult, ScopedReturned} = go(Scoped),
    check(
        maps:get(require_tool_scope, ScopedReturned) =:= true,
        retained_require_scope_flag
    ),
    Unscoped = maps:remove(candidate_scope, ScopedReturned),
    expect_error(<<"AGENT_TOOL_SCOPE_REQUIRED">>, <<"run.validate">>, go(Unscoped)).

revalidation() ->
    Base = governed(praxo_agent:static_model(<<"done">>), [], []),
    {ok, _Result, _} = go(Base),
    expect_error(<<"AGENT_POLICY_REQUIRED">>, <<"run.validate">>, go(Base#{policy => undefined})),
    expect_error(
        <<"AGENT_TOOL_SCOPE_REQUIRED">>,
        <<"run.validate">>,
        go(Base#{candidate_scope => undefined})
    ).

independent_opt_outs() ->
    Parent = self(),
    Tools = [echo_tool(Parent)],
    Denied0 = (praxo_candidate:allow_all_tools(
        praxo_candidate:allow_no_policy(
            (praxo_candidate:new_options(scripted(<<"echo">>)))#{tools => Tools},
            true
        ),
        true
    )),
    Denied = Denied0#{policy => fun deny/1},
    expect_error(<<"AGENT_POLICY_DENIED">>, <<"policy.authorize">>, go(Denied)),
    no_tool_message(),
    RequiredPolicy = (praxo_candidate:allow_no_policy(
        (praxo_candidate:new_options(praxo_agent:static_model(<<"x">>)))#{
            require_policy => true
        },
        true
    )),
    expect_error(<<"AGENT_POLICY_REQUIRED">>, <<"run.validate">>, go(RequiredPolicy)),
    RequiredScope = (praxo_candidate:allow_all_tools(
        (praxo_candidate:allow_no_policy(
            (praxo_candidate:new_options(praxo_agent:static_model(<<"x">>)))#{
                require_tool_scope => true
            },
            true
        )),
        true
    )),
    expect_error(<<"AGENT_TOOL_SCOPE_REQUIRED">>, <<"run.validate">>, go(RequiredScope)),
    Cancelled = (praxo_candidate:set_scope(
        (praxo_candidate:allow_no_policy(
            (praxo_candidate:new_options(praxo_agent:static_model(<<"x">>)))#{
                cancellation => fun() -> true end
            },
            true
        )),
        []
    )),
    expect_error(<<"AGENT_CANCELLED">>, <<"run.execute">>, go(Cancelled)),
    Approval0 = governed(scripted(<<"echo">>), Tools, [<<"echo">>]),
    Approval = Approval0#{interrupt_on => [<<"echo">>]},
    expect_error(
        <<"AGENT_INTERRUPT_UNHANDLED">>,
        <<"approval.decide">>,
        go(Approval)
    ),
    Rejected = Approval#{on_interrupt => fun(_Interrupt) -> false end},
    expect_error(<<"AGENT_APPROVAL_DENIED">>, <<"approval.decide">>, go(Rejected)),
    Raising = Approval#{on_interrupt => fun(_Interrupt) -> erlang:error(approval_boom) end},
    ApprovalFailure = expect_error(<<"HOOK_FAILED">>, <<"hook.invoke">>, go(Raising)),
    check_cause(ApprovalFailure, approval_boom, approval_cause),
    Invalid = Approval#{
        on_interrupt_decision => fun(_Interrupt) -> #{action => <<"invalid">>} end
    },
    expect_error(
        <<"AGENT_INTERRUPT_DECISION_INVALID">>,
        <<"approval.decide">>,
        go(Invalid)
    ).

classification() ->
    PolicyFailure = (governed(praxo_agent:static_model(<<"x">>), [], []))#{
        policy => fun(_Action) -> erlang:error(policy_boom) end
    },
    F1 = expect_error(<<"AGENT_POLICY_FAILED">>, <<"policy.authorize">>, go(PolicyFailure)),
    check_cause(F1, policy_boom, policy_cause),
    ModelFailure = governed(fun(_Request) -> erlang:error(model_boom) end, [], []),
    F2 = expect_error(<<"AGENT_MODEL_FAILED">>, <<"model.generate">>, go(ModelFailure)),
    check_cause(F2, model_boom, model_cause),
    Trusted = governed(fun(_Request) -> throw({praxo_error, <<"MODEL_HTTP">>}) end, [], []),
    expect_error(<<"MODEL_HTTP">>, <<"model.generate">>, go(Trusted)),
    Spoof = governed(
        fun(_Request) ->
            throw(#{
                code => <<"AGENT_CANCELLED">>,
                category => <<"lifecycle">>,
                operation => <<"run.execute">>,
                cause => spoof
            })
        end,
        [],
        []
    ),
    expect_error(<<"AGENT_MODEL_FAILED">>, <<"model.generate">>, go(Spoof)),
    InvalidResponse = governed(
        fun(_Request) -> {ok, not_a_response, praxo_agent:failing_model()} end,
        [],
        []
    ),
    expect_error(<<"MODEL_RESPONSE">>, <<"model.generate">>, go(InvalidResponse)),
    ToolFailure = governed(
        (scripted(<<"echo">>)),
        [
            praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(_Arguments) ->
                erlang:error(tool_boom)
            end)
        ],
        [<<"echo">>]
    ),
    F3 = expect_error(<<"TOOL_INVOCATION_FAILED">>, <<"tool.invoke">>, go(ToolFailure)),
    check_cause(F3, tool_boom, tool_cause),
    ResultFailure = governed(
        scripted(<<"echo">>),
        [praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(_Arguments) -> fun() -> ok end end)],
        [<<"echo">>]
    ),
    expect_error(<<"TOOL_RESULT">>, <<"tool.result">>, go(ResultFailure)),
    SinkFailure = (governed(praxo_agent:static_model(<<"x">>), [], []))#{
        events => #{handler => fun(_Event) -> erlang:error(sink_boom) end, kinds => []}
    },
    F4 = expect_error(<<"SINK_DELIVERY_FAILED">>, <<"sink.emit">>, go(SinkFailure)),
    check_cause(F4, sink_boom, sink_cause),
    MiddlewareFailure = (governed(praxo_agent:static_model(<<"x">>), [], []))#{
        middleware => [
            #{before_run => fun(_State) -> erlang:error(middleware_boom) end}
        ]
    },
    F5 = expect_error(<<"MIDDLEWARE_FAILED">>, <<"middleware.invoke">>, go(MiddlewareFailure)),
    check_cause(F5, middleware_boom, middleware_cause).

policy_decisions() ->
    Malformed = [
        undefined, false, true, 1, <<"false">>, [], #{},
        #{allowed => <<"false">>}, #{allowed => <<"true">>},
        #{allowed => 1}, #{allowed => 0}, #{allowed => undefined},
        #{allowed => true, reason => 7}, #{allowed => true, reason => ok}
    ],
    lists:foreach(fun(Decision) ->
        lists:foreach(fun(Kind) ->
            put(strict_candidate_model_calls, 0),
            put(strict_candidate_tool_calls, 0),
            Model = fun Loop(_Request) ->
                Count = get(strict_candidate_model_calls) + 1,
                put(strict_candidate_model_calls, Count),
                Response = case Count of
                    1 -> tool_request(<<"echo">>);
                    _ -> done()
                end,
                {ok, Response, Loop}
            end,
            Tool = praxo_agent:new_tool(<<"echo">>, <<"echo">>, fun(Arguments) ->
                put(strict_candidate_tool_calls, get(strict_candidate_tool_calls) + 1),
                Arguments
            end),
            Options = praxo_candidate:set_scope(
                (praxo_candidate:new_options(Model))#{
                    tools => [Tool],
                    policy => fun(Action) ->
                        case maps:get(kind, Action, undefined) of
                            Kind -> Decision;
                            _ -> #{allowed => true, reason => <<>>}
                        end
                    end
                },
                [<<"echo">>]
            ),
            expect_error(
                <<"AGENT_POLICY_FAILED">>,
                <<"policy.authorize">>,
                go(Options)
            ),
            check(
                get(strict_candidate_tool_calls) =:= 0,
                {candidate_malformed_tool_effects, Kind, Decision}
            ),
            ExpectedModels = case Kind of <<"model.generate">> -> 0; _ -> 1 end,
            check(
                get(strict_candidate_model_calls) =:= ExpectedModels,
                {candidate_malformed_model_calls, Kind, Decision}
            )
        end, [<<"model.generate">>, <<"tool.invoke">>])
    end, Malformed),
    erase(strict_candidate_model_calls),
    erase(strict_candidate_tool_calls),
    Denied = (governed(praxo_agent:static_model(<<"x">>), [], []))#{
        policy => fun(_Action) -> #{allowed => false, reason => <<"denied">>} end
    },
    expect_error(<<"AGENT_POLICY_DENIED">>, <<"policy.authorize">>, go(Denied)),
    ok.

causes_and_projection() ->
    Parent = self(),
    Sink = #{
        handler => fun(Event) -> Parent ! {event, Event} end,
        kinds => []
    },
    Model = fun(_Request) -> erlang:error({credential, primary}) end,
    Options = (governed(Model, [], []))#{events => Sink},
    Failure = expect_error(<<"AGENT_MODEL_FAILED">>, <<"model.generate">>, go(Options)),
    check_cause(Failure, {credential, primary}, primary_cause),
    Projection = praxo_candidate_errors:projection(Failure),
    check(
        lists:sort(maps:keys(Projection)) =:= [category, code, operation],
        projection_keys
    ),
    check(not maps:is_key(cause, Projection), projection_excludes_cause),
    check(not maps:is_key(message, Projection), projection_excludes_message),
    Events = collect_events([]),
    Failed = [Event || Event <- Events, maps:get(kind, Event) =:= <<"run.failed">>],
    check(Failed =/= [], failed_event_delivered),
    Last = lists:last(Failed),
    check(maps:get(data, Last) =:= Projection, failed_event_projection),
    Reporting = (governed(
        fun(_Request) -> erlang:error({credential, primary}) end,
        [],
        []
    ))#{
        events => #{
            handler => fun(Event) ->
                case maps:get(kind, Event) of
                    <<"run.failed">> -> erlang:error(report_boom);
                    _ -> ok
                end
            end,
            kinds => []
        }
    },
    Primary = expect_error(<<"AGENT_MODEL_FAILED">>, <<"model.generate">>, go(Reporting)),
    check_cause(Primary, {credential, primary}, reporting_cannot_replace_primary).

collect_events(Acc) ->
    receive
        {event, Event} -> collect_events([Event | Acc])
    after
        0 ->
            lists:reverse(Acc)
    end.

streaming() ->
    Unsupported = (governed(praxo_agent:static_model(<<"x">>), [], []))#{
        on_delta => fun(_Delta) -> ok end
    },
    expect_error(
        <<"MODEL_OPERATION_UNSUPPORTED">>,
        <<"model.stream">>,
        go(Unsupported)
    ),
    Parent = self(),
    DeliveryModel = #{
        stream => fun(_Request, Callback) ->
            Callback(<<"delta">>),
            {ok, done(<<"streamed">>), praxo_agent:failing_model()}
        end
    },
    Delivery = (governed(DeliveryModel, [], []))#{
        on_delta => fun(_Delta) -> erlang:error(delivery_boom) end
    },
    F = expect_error(<<"STREAM_DELIVERY_FAILED">>, <<"stream.deliver">>, go(Delivery)),
    check_cause(F, delivery_boom, stream_delivery_cause),
    SuccessModel = #{
        stream => fun(_Request, Callback) ->
            Callback(<<"delta">>),
            {ok, done(<<"streamed">>), praxo_agent:failing_model()}
        end
    },
    Success = (governed(SuccessModel, [], []))#{
        on_delta => fun(Delta) -> Parent ! {delta, Delta} end
    },
    {ok, Result, _} = go(Success),
    check(maps:get(output, Result) =:= <<"streamed">>, stream_success_output),
    receive
        {delta, <<"delta">>} -> ok
    after
        1000 ->
            erlang:error(stream_delta_timeout)
    end.

correlation() ->
    Parent = self(),
    check(
        praxo_execution_correlation:current() =:= undefined,
        candidate_correlation_starts_undefined
    ),
    Policy = fun(_Action) ->
        Parent ! {candidate_policy_seen, praxo_execution_correlation:current()},
        #{allowed => true, reason => <<>>}
    end,
    Model = fun Loop(Request) ->
        Parent ! {candidate_model_seen, praxo_execution_correlation:current()},
        case length(maps:get(messages, Request)) of
            1 ->
                {ok, praxo_models:response(praxo_models:message_assistant(<<>>, [
                    praxo_models:tool_call(<<"c1">>, <<"echo">>, #{})
                ])), Loop};
            _ ->
                {ok, done(), Loop}
        end
    end,
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) ->
        Parent ! {candidate_tool_seen, praxo_execution_correlation:current()},
        Arguments
    end),
    Middleware = #{
        before_run => fun(_State) ->
            Parent ! {candidate_middleware_seen, praxo_execution_correlation:current()}
        end,
        before_tool => fun(Call) ->
            Parent ! {candidate_middleware_seen, praxo_execution_correlation:current()},
            Call
        end,
        after_run => fun(_Result, _Error) ->
            Parent ! {candidate_middleware_seen, praxo_execution_correlation:current()},
            ok
        end
    },
    Options = (governed(Model, [Tool], [<<"echo">>]))#{
        policy => Policy,
        middleware => [Middleware]
    },
    {ok, _Result, Returned} = go(Options),
    RunId = maps:get(run_id, Returned),
    check(
        praxo_execution_correlation:current() =:= undefined,
        candidate_correlation_cleared
    ),
    Messages = candidate_correlation_messages(),
    ModelSeen = [Value || {model, Value} <- Messages],
    PolicySeen = [Value || {policy, Value} <- Messages],
    MiddlewareSeen = [Value || {middleware, Value} <- Messages],
    ToolSeen = [Value || {tool, Value} <- Messages],
    ParentCorrelation = hd(ModelSeen),
    check(maps:get(run_id, ParentCorrelation) =:= RunId, candidate_correlation_run_id),
    check(
        maps:get(root_run_id, ParentCorrelation) =:= RunId,
        candidate_correlation_root_run_id
    ),
    check(
        maps:get(parent_run_id, ParentCorrelation) =:= <<>>,
        candidate_correlation_root_parent
    ),
    check(
        maps:get(session_id, ParentCorrelation) =:= <<"candidate">>,
        candidate_correlation_session_id
    ),
    check(
        length(ModelSeen) =:= 2 andalso
            lists:all(fun(Value) -> Value =:= ParentCorrelation end, ModelSeen),
        candidate_model_correlation
    ),
    check(
        PolicySeen =/= [] andalso
            lists:all(fun(Value) -> Value =:= ParentCorrelation end, PolicySeen),
        candidate_policy_correlation
    ),
    check(
        MiddlewareSeen =/= [] andalso
            lists:all(fun(Value) -> Value =:= ParentCorrelation end, MiddlewareSeen),
        candidate_middleware_correlation
    ),
    check(ToolSeen =:= [ParentCorrelation], candidate_tool_correlation),

    ChildModel = fun Loop(_Request) ->
        Parent ! {candidate_child_model_seen, praxo_execution_correlation:current()},
        {ok, done(<<"candidate-child">>), Loop}
    end,
    ChildOptions = praxo_candidate:set_scope(
        (praxo_candidate:new_options(ChildModel))#{policy => fun allow/1},
        []
    ),
    NestedModel = fun Loop(_Request) ->
        Before = praxo_execution_correlation:current(),
        {ok, ChildResult, ChildReturned} = praxo_candidate:run(
            ChildOptions,
            praxo_models:session(<<"candidate-child-session">>),
            <<"child">>
        ),
        After = praxo_execution_correlation:current(),
        Parent ! {candidate_nested, Before, After, ChildResult, ChildReturned},
        {ok, done(<<"candidate-parent">>), Loop}
    end,
    NestedOptions = praxo_candidate:set_scope(
        (praxo_candidate:new_options(NestedModel))#{policy => fun allow/1},
        []
    ),
    {ok, _NestedResult, NestedReturned} = praxo_candidate:run(
        NestedOptions,
        praxo_models:session(<<"candidate-parent-session">>),
        <<"parent">>
    ),
    check(
        praxo_execution_correlation:current() =:= undefined,
        candidate_correlation_cleared_after_nested
    ),
    {Before, After, _ChildResult, ChildReturned} = receive
        {candidate_nested, BeforeValue, AfterValue, ChildResultValue, ChildReturnedValue} ->
            {BeforeValue, AfterValue, ChildResultValue, ChildReturnedValue}
    after
        1000 -> erlang:error(candidate_nested_correlation_missing)
    end,
    ChildCorrelation = receive
        {candidate_child_model_seen, ChildObserved} -> ChildObserved
    after
        1000 -> erlang:error(candidate_child_correlation_missing)
    end,
    NestedRunId = maps:get(run_id, NestedReturned),
    ChildRunId = maps:get(run_id, ChildReturned),
    check(maps:get(run_id, Before) =:= NestedRunId, candidate_nested_parent_run_id),
    check(After =:= Before, candidate_nested_restores_parent_correlation),
    check(maps:get(run_id, ChildCorrelation) =:= ChildRunId, candidate_child_run_id),
    check(
        maps:get(run_id, ChildCorrelation) =/= NestedRunId,
        candidate_child_distinct_run_id
    ),
    check(
        maps:get(root_run_id, ChildCorrelation) =:= NestedRunId,
        candidate_child_root_run_id
    ),
    check(
        maps:get(parent_run_id, ChildCorrelation) =:= NestedRunId,
        candidate_child_parent_run_id
    ),
    check(
        maps:get(session_id, ChildCorrelation) =:= <<"candidate-child-session">>,
        candidate_child_session_id
    ),

    ErrorModel = fun(_Request) -> erlang:error(candidate_correlation_boom) end,
    ErrorOptions = praxo_candidate:set_scope(
        (praxo_candidate:new_options(ErrorModel))#{policy => fun allow/1},
        []
    ),
    {error, _Failure, _ErrorReturned} = go(ErrorOptions),
    check(
        praxo_execution_correlation:current() =:= undefined,
        candidate_correlation_cleared_after_error
    ).

candidate_correlation_messages() ->
    candidate_correlation_messages([]).

candidate_correlation_messages(Acc) ->
    receive
        {candidate_model_seen, Value} ->
            candidate_correlation_messages([{model, Value} | Acc]);
        {candidate_policy_seen, Value} ->
            candidate_correlation_messages([{policy, Value} | Acc]);
        {candidate_middleware_seen, Value} ->
            candidate_correlation_messages([{middleware, Value} | Acc]);
        {candidate_tool_seen, Value} ->
            candidate_correlation_messages([{tool, Value} | Acc])
    after
        0 -> lists:reverse(Acc)
    end.
