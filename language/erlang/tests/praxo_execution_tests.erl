-module(praxo_execution_tests).

-export([
    run/0,
    exec01_effective_history/0,
    exec01_hitl_history/0,
    exec01_batch_history/0,
    exec02_model_middleware_order/0,
    exec03_batch_outcome_observation/0,
    exec04_cancellation_commit_ordering/0,
    exec05_primary_error_precedence/0,
    exec06_completion_delivery_failure/0,
    err03_effect_certainty/0,
    obs01_metric_labels/0,
    runtime_deadline_success/0,
    runtime_deadline_expiry/0,
    runtime_cancellation_ledger/0,
    runtime_secondary_retention/0,
    runtime_outcome_validation/0
]).

run() ->
    Tests = [
        {<<"EXEC-01 effective call history">>, fun exec01_effective_history/0},
        {<<"EXEC-01 HITL edit history">>, fun exec01_hitl_history/0},
        {<<"EXEC-01 batch history">>, fun exec01_batch_history/0},
        {<<"EXEC-02 model middleware ordering">>, fun exec02_model_middleware_order/0},
        {<<"EXEC-03 batch outcome observation">>, fun exec03_batch_outcome_observation/0},
        {<<"EXEC-04 cancellation commit ordering">>, fun exec04_cancellation_commit_ordering/0},
        {<<"EXEC-05 primary error precedence">>, fun exec05_primary_error_precedence/0},
        {<<"EXEC-06 completion delivery failure">>, fun exec06_completion_delivery_failure/0},
        {<<"ERR-03 effect certainty">>, fun err03_effect_certainty/0},
        {<<"OBS-01 bounded metric labels">>, fun obs01_metric_labels/0},
        {<<"runtime deadline success">>, fun runtime_deadline_success/0},
        {<<"runtime deadline expiry">>, fun runtime_deadline_expiry/0},
        {<<"runtime cancellation ledger">>, fun runtime_cancellation_ledger/0},
        {<<"runtime secondary retention">>, fun runtime_secondary_retention/0},
        {<<"runtime outcome validation">>, fun runtime_outcome_validation/0}
    ],
    lists:foreach(
        fun({Name, Test}) ->
            Test(),
            io:format("erlang execution test: ~s~n", [Name])
        end,
        Tests
    ).

check(true, _Label) ->
    ok;
check(false, Label) ->
    erlang:error({execution_check_failed, Label});
check(Other, Label) ->
    erlang:error({execution_check_failed, Label, Other}).

allow(_Action) ->
    #{allowed => true, reason => <<>>}.

session() ->
    praxo_models:session(<<"execution">>).

go(Options) ->
    praxo_candidate:run(Options, session(), <<"go">>).

proposal(Calls) ->
    praxo_models:message_assistant(<<"tool proposal">>, Calls).

capture_model(Key, Proposal, Final) ->
    fun Loop(Request) ->
        case get(Key) of
            undefined ->
                put(Key, requested),
                {ok, praxo_models:response(Proposal), Loop};
            requested ->
                self() ! {captured_request, Request},
                {ok, praxo_models:response(praxo_models:message_assistant(Final)), Loop}
        end
    end.

collect_invoked(Acc) ->
    receive
        {invoked, Name, Arguments} -> collect_invoked([{Name, Arguments} | Acc])
    after
        0 ->
            lists:reverse(Acc)
    end.

collect_observed(Acc) ->
    receive
        {observed, Outcome} -> collect_observed([Outcome | Acc])
    after
        0 ->
            lists:reverse(Acc)
    end.

collect_events(Acc) ->
    receive
        {event, Kind} -> collect_events([Kind | Acc])
    after
        0 ->
            lists:reverse(Acc)
    end.

captured_request(Key) ->
    receive
        {captured_request, Request} -> Request
    after
        1000 -> erlang:error({missing_captured_request, Key})
    end.

assistant_calls(Messages) ->
    Assistant = hd([
        Message
     || Message <- Messages,
        maps:get(role, Message) == <<"assistant">>,
        maps:get(tool_calls, Message) =/= []
    ]),
    maps:get(tool_calls, Assistant).

tool_ids(Messages) ->
    [
        maps:get(tool_id, Message)
     || Message <- Messages,
        maps:get(role, Message) == <<"tool">>
    ].

terminal_count(Events) ->
    length([Kind || Kind <- Events, Kind == <<"run.completed">> orelse Kind == <<"run.failed">>]).

exec01_effective_history() ->
    Parent = self(),
    Key = exec01_step,
    put(Key, undefined),
    Echo = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) ->
        Parent ! {invoked, <<"echo">>, Arguments},
        Arguments
    end),
    Replacement = praxo_agent:new_tool(<<"replacement">>, <<"Replacement">>, fun(Arguments) ->
        Parent ! {invoked, <<"replacement">>, Arguments},
        Arguments
    end),
    Other = praxo_agent:new_tool(<<"other">>, <<"Other">>, fun(Arguments) ->
        Parent ! {invoked, <<"other">>, Arguments},
        Arguments
    end),
    Proposal = proposal([
        praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"original">>}),
        praxo_models:tool_call(<<"c2">>, <<"other">>, #{<<"value">> => <<"untouched">>})
    ]),
    Model = capture_model(Key, Proposal, <<"final">>),
    Middleware = #{
        before_tool => fun(Call) ->
            case maps:get(id, Call) of
                <<"c1">> ->
                    Call#{
                        id => <<"replacement-id">>,
                        name => <<"replacement">>,
                        arguments => #{<<"text">> => <<"edited">>}
                    };
                _ ->
                    Call
            end
        end
    },
    Options = praxo_candidate:set_scope(
        (praxo_candidate:new_options(Model))#{
            tools => [Echo, Replacement, Other],
            policy => fun allow/1,
            middleware => [Middleware]
        },
        [<<"echo">>, <<"replacement">>, <<"other">>]
    ),
    {ok, Result, _} = go(Options),
    check(maps:get(output, Result) =:= <<"final">>, exec01_output),
    Invoked = collect_invoked([]),
    Names = [Name || {Name, _Argument} <- Invoked],
    check(lists:sort(Names) =:= [<<"other">>, <<"replacement">>], exec01_effective_tool),
    ReplacementArguments = hd([A || {<<"replacement">>, A} <- Invoked]),
    check(
        maps:get(<<"text">>, ReplacementArguments) =:= <<"edited">>,
        exec01_effective_arguments
    ),
    [OriginalCall, UntouchedCall] = maps:get(tool_calls, Proposal),
    check(maps:get(id, OriginalCall) =:= <<"c1">>, exec01_proposal_id),
    check(maps:get(name, OriginalCall) =:= <<"echo">>, exec01_proposal_name),
    check(
        maps:get(<<"text">>, maps:get(arguments, OriginalCall)) =:= <<"original">>,
        exec01_proposal_arguments
    ),
    check(maps:get(id, UntouchedCall) =:= <<"c2">>, exec01_proposal_untouched),
    Messages = maps:get(messages, captured_request(Key)),
    [FirstCall, SecondCall] = assistant_calls(Messages),
    check(maps:get(id, FirstCall) =:= <<"replacement-id">>, exec01_history_id),
    check(maps:get(name, FirstCall) =:= <<"replacement">>, exec01_history_name),
    check(
        maps:get(<<"text">>, maps:get(arguments, FirstCall)) =:= <<"edited">>,
        exec01_history_arguments
    ),
    check(maps:get(id, SecondCall) =:= <<"c2">>, exec01_history_untouched),
    check(tool_ids(Messages) =:= [<<"replacement-id">>, <<"c2">>], exec01_result_ids),
    erase(Key).

exec01_hitl_history() ->
    Parent = self(),
    Key = exec01_hitl_step,
    put(Key, undefined),
    Echo = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) ->
        Parent ! {invoked, <<"echo">>, Arguments},
        Arguments
    end),
    Proposal = proposal([
        praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"original">>})
    ]),
    Model = capture_model(Key, Proposal, <<"final">>),
    Options = praxo_candidate:set_scope(
        (praxo_candidate:new_options(Model))#{
            tools => [Echo],
            policy => fun allow/1,
            interrupt_on => [<<"echo">>],
            on_interrupt_decision => fun(_Interrupt) ->
                #{action => <<"edit">>, arguments => #{<<"text">> => <<"approved">>}}
            end
        },
        [<<"echo">>]
    ),
    {ok, Result, _} = go(Options),
    check(maps:get(output, Result) =:= <<"final">>, exec01_hitl_output),
    Invoked = collect_invoked([]),
    check(length(Invoked) =:= 1, exec01_hitl_invoked_once),
    [{<<"echo">>, HitlArguments}] = Invoked,
    check(
        maps:get(<<"text">>, HitlArguments) =:= <<"approved">>,
        exec01_hitl_effective_arguments
    ),
    [ProposalCall] = maps:get(tool_calls, Proposal),
    check(
        maps:get(<<"text">>, maps:get(arguments, ProposalCall)) =:= <<"original">>,
        exec01_hitl_proposal_not_mutated
    ),
    Messages = maps:get(messages, captured_request(Key)),
    [Call] = assistant_calls(Messages),
    check(maps:get(id, Call) =:= <<"c1">>, exec01_hitl_history_id),
    check(maps:get(name, Call) =:= <<"echo">>, exec01_hitl_history_name),
    check(
        maps:get(<<"text">>, maps:get(arguments, Call)) =:= <<"approved">>,
        exec01_hitl_history_arguments
    ),
    check(tool_ids(Messages) =:= [<<"c1">>], exec01_hitl_result_ids),
    erase(Key).

exec01_batch_history() ->
    Parent = self(),
    Key = exec01_batch_step,
    put(Key, undefined),
    Echo = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) ->
        Parent ! {invoked, <<"echo">>, Arguments},
        Arguments
    end),
    Replacement = praxo_agent:new_tool(<<"replacement">>, <<"Replacement">>, fun(Arguments) ->
        Parent ! {invoked, <<"replacement">>, Arguments},
        Arguments
    end),
    Other = praxo_agent:new_tool(<<"other">>, <<"Other">>, fun(Arguments) ->
        Parent ! {invoked, <<"other">>, Arguments},
        Arguments
    end),
    Proposal = proposal([
        praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"original">>}),
        praxo_models:tool_call(<<"c2">>, <<"other">>, #{<<"value">> => <<"untouched">>})
    ]),
    Model = capture_model(Key, Proposal, <<"final">>),
    Middleware = #{
        before_tool => fun(Call) ->
            case maps:get(id, Call) of
                <<"c1">> ->
                    Call#{
                        id => <<"replacement-id">>,
                        name => <<"replacement">>,
                        arguments => #{<<"text">> => <<"edited">>}
                    };
                _ ->
                    Call
            end
        end
    },
    Options = praxo_candidate:set_scope(
        (praxo_candidate:new_options(Model))#{
            tools => [Echo, Replacement, Other],
            policy => fun allow/1,
            middleware => [Middleware],
            max_parallel_tools => 2
        },
        [<<"echo">>, <<"replacement">>, <<"other">>]
    ),
    {ok, Result, _} = go(Options),
    check(maps:get(output, Result) =:= <<"final">>, exec01_batch_output),
    Invoked = collect_invoked([]),
    Names = [Name || {Name, _Argument} <- Invoked],
    check(lists:sort(Names) =:= [<<"other">>, <<"replacement">>], exec01_batch_effective_tool),
    Messages = maps:get(messages, captured_request(Key)),
    [FirstCall, SecondCall] = assistant_calls(Messages),
    check(maps:get(id, FirstCall) =:= <<"replacement-id">>, exec01_batch_history_id),
    check(maps:get(name, FirstCall) =:= <<"replacement">>, exec01_batch_history_name),
    check(
        maps:get(<<"text">>, maps:get(arguments, FirstCall)) =:= <<"edited">>,
        exec01_batch_history_arguments
    ),
    check(maps:get(id, SecondCall) =:= <<"c2">>, exec01_batch_history_untouched),
    check(tool_ids(Messages) =:= [<<"replacement-id">>, <<"c2">>], exec01_batch_result_ids),
    erase(Key).

exec02_model_middleware_order() ->
    Key = exec02_order,
    put(Key, []),
    Entry = fun(Name) ->
        fun(Next) ->
            fun(Kind, Request) ->
                put(Key, get(Key) ++ [{Name, Kind}]),
                Next(Kind, Request)
            end
        end
    end,
    Model = #{
        generate => fun(_Request) ->
            {ok, praxo_models:response(praxo_models:message_assistant(<<"non-stream">>)),
                praxo_agent:failing_model()}
        end,
        stream => fun(_Request, Callback) ->
            Callback(<<"delta">>),
            {ok, praxo_models:response(praxo_models:message_assistant(<<"streamed">>)),
                praxo_agent:failing_model()}
        end
    },
    Plain = praxo_candidate:set_scope(
        (praxo_candidate:model_middleware(
            (praxo_candidate:new_options(Model))#{policy => fun allow/1},
            [Entry(<<"first">>), Entry(<<"second">>)]
        )),
        []
    ),
    {ok, PlainResult, _} = go(Plain),
    check(maps:get(output, PlainResult) =:= <<"non-stream">>, exec02_plain_output),
    check(
        get(Key) =:= [{<<"first">>, generate}, {<<"second">>, generate}],
        exec02_plain_order
    ),
    put(Key, []),
    Streaming = praxo_candidate:set_scope(
        (praxo_candidate:model_middleware(
            (praxo_candidate:new_options(Model))#{
                policy => fun allow/1,
                on_delta => fun(_Delta) -> ok end
            },
            [Entry(<<"first">>), Entry(<<"second">>)]
        )),
        []
    ),
    {ok, StreamResult, _} = go(Streaming),
    check(maps:get(output, StreamResult) =:= <<"streamed">>, exec02_stream_output),
    check(
        get(Key) =:= [{<<"first">>, stream}, {<<"second">>, stream}],
        exec02_stream_order
    ),
    erase(Key).

exec03_batch_outcome_observation() ->
    Parent = self(),
    Fail = praxo_agent:new_tool(<<"fail">>, <<"Fail">>, fun(_Arguments) ->
        Parent ! {invoked, <<"fail">>, #{}},
        erlang:error(tool_failed)
    end),
    Ok = praxo_agent:new_tool(<<"ok">>, <<"Ok">>, fun(_Arguments) ->
        Parent ! {invoked, <<"ok">>, #{}},
        <<"ok-result">>
    end),
    Model = fun(_Request) ->
        {ok, praxo_models:response(proposal([
            praxo_models:tool_call(<<"one">>, <<"fail">>, #{}),
            praxo_models:tool_call(<<"two">>, <<"ok">>, #{})
        ])), praxo_agent:failing_model()}
    end,
    Options = praxo_candidate:set_scope(
        (praxo_candidate:on_tool_result(
            (praxo_candidate:new_options(Model))#{
                tools => [Fail, Ok],
                policy => fun allow/1,
                max_parallel_tools => 2
            },
            fun(Call, Value, Error) ->
                Parent ! {observed, {maps:get(name, Call), Value, Error}}
            end
        )),
        [<<"fail">>, <<"ok">>]
    ),
    {error, Failure, _} = go(Options),
    check(maps:get(code, Failure) =:= <<"TOOL_INVOCATION_FAILED">>, exec03_primary_code),
    case maps:get(cause, Failure) of
        {error, tool_failed, _Stack} -> ok;
        Other -> erlang:error({exec03_cause, Other})
    end,
    Invoked = collect_invoked([]),
    Names = [Name || {Name, _Arguments} <- Invoked],
    check(lists:sort(Names) =:= [<<"fail">>, <<"ok">>], exec03_both_executed),
    Observed = collect_observed([]),
    check(length(Observed) =:= 2, exec03_every_outcome_observed),
    [{FailName, FailValue, FailError}, {OkName, OkValue, OkError}] = Observed,
    check(FailName =:= <<"fail">>, exec03_failed_name),
    check(FailValue =:= undefined, exec03_failed_value),
    check(
        is_map(FailError) andalso maps:get(code, FailError) =:= <<"TOOL_INVOCATION_FAILED">>,
        exec03_failed_observed
    ),
    check(OkName =:= <<"ok">>, exec03_later_name),
    check(OkValue =:= <<"ok-result">>, exec03_later_value),
    check(OkError =:= undefined, exec03_later_observed).

exec04_cancellation_commit_ordering() ->
    Key = exec04_events,
    CancelKey = exec04_cancel,
    put(CancelKey, false),
    put(Key, []),
    Handler = fun(Event) ->
        put(Key, get(Key) ++ [maps:get(kind, Event)]),
        ok
    end,
    Base = fun(Middleware) ->
        praxo_candidate:set_scope(
            (praxo_candidate:new_options(praxo_agent:static_model(<<"done">>)))#{
                policy => fun allow/1,
                cancellation => fun() -> get(CancelKey) end,
                events => #{handler => Handler, kinds => []},
                middleware => Middleware
            },
            []
        )
    end,
    PreCommit = Base([#{after_run => fun(_Result, _Error) -> put(CancelKey, true) end}]),
    {error, PreFailure, _} = go(PreCommit),
    check(maps:get(code, PreFailure) =:= <<"AGENT_CANCELLED">>, exec04_pre_commit_code),
    PreEvents = get(Key),
    check(
        PreEvents =:= [<<"run.started">>, <<"run.failed">>],
        {exec04_pre_commit_terminal, PreEvents}
    ),
    check(terminal_count(PreEvents) =:= 1, exec04_pre_commit_single_terminal),
    put(CancelKey, false),
    put(Key, []),
    CommittedHandler = fun(Event) ->
        Kind = maps:get(kind, Event),
        put(Key, get(Key) ++ [Kind]),
        case Kind of
            <<"run.completed">> -> put(CancelKey, true), ok;
            _ -> ok
        end
    end,
    Committed = praxo_candidate:set_scope(
        (praxo_candidate:new_options(praxo_agent:static_model(<<"done">>)))#{
            policy => fun allow/1,
            cancellation => fun() -> get(CancelKey) end,
            events => #{handler => CommittedHandler, kinds => []}
        },
        []
    ),
    {ok, CommittedResult, _} = go(Committed),
    check(maps:get(output, CommittedResult) =:= <<"done">>, exec04_committed_output),
    CommittedEvents = get(Key),
    check(
        CommittedEvents =:= [<<"run.started">>, <<"run.completed">>],
        {exec04_committed_terminal, CommittedEvents}
    ),
    check(terminal_count(CommittedEvents) =:= 1, exec04_committed_single_terminal),
    ProjectionKey = exec04_projection_calls,
    put(ProjectionKey, 0),
    put(CancelKey, false),
    put(Key, []),
    ProjectionHandler = fun(Event) ->
        put(Key, get(Key) ++ [maps:get(kind, Event)])
    end,
    ProjectionStream = fun(Part) ->
        IsProjection = maps:get(kind, Part, undefined) =:= <<"values">> andalso
            maps:get(step, Part, undefined) =:= 0 andalso
            maps:get(data, Part, undefined) =:=
                #{<<"status">> => <<"cancelled">>,
                  <<"reason">> => <<"AGENT_CANCELLED">>},
        case IsProjection of
            true ->
                put(ProjectionKey, get(ProjectionKey) + 1),
                erlang:error(stream_projection_failed);
            false ->
                ok
        end
    end,
    ProjectionOptions = praxo_candidate:set_scope(
        (praxo_candidate:new_options(praxo_agent:static_model(<<"done">>)))#{
            policy => fun allow/1,
            cancellation => fun() -> get(CancelKey) end,
            events => #{handler => ProjectionHandler, kinds => []},
            on_stream => ProjectionStream,
            middleware => [
                #{after_run => fun(_Result, _Error) -> put(CancelKey, true) end}
            ]
        },
        []
    ),
    {error, ProjectionFailure, _} = go(ProjectionOptions),
    check(
        maps:get(code, ProjectionFailure) =:= <<"AGENT_CANCELLED">>,
        exec04_projection_code
    ),
    check(get(ProjectionKey) =:= 1, exec04_projection_once),
    ProjectionEvents = get(Key),
    check(
        ProjectionEvents =:= [<<"run.started">>, <<"run.failed">>],
        {exec04_projection_events, ProjectionEvents}
    ),
    check(
        terminal_count(ProjectionEvents) =:= 1,
        exec04_projection_single_terminal
    ),
    erase(ProjectionKey),
    erase(Key),
    erase(CancelKey).

exec05_primary_error_precedence() ->
    Parent = self(),
    Tool = praxo_agent:new_tool(<<"boom">>, <<"Boom">>, fun(_Arguments) ->
        erlang:error(tool_failed)
    end),
    Model = fun(_Request) ->
        {ok, praxo_models:response(proposal([
            praxo_models:tool_call(<<"one">>, <<"boom">>, #{})
        ])), praxo_agent:failing_model()}
    end,
    Handler = fun(Event) ->
        Kind = maps:get(kind, Event),
        Parent ! {event, Kind},
        case Kind of
            <<"run.failed">> -> erlang:error(report_failed);
            _ -> ok
        end
    end,
    Options = praxo_candidate:set_scope(
        (praxo_candidate:new_options(Model))#{
            tools => [Tool],
            policy => fun allow/1,
            events => #{handler => Handler, kinds => []},
            middleware => [
                #{after_run => fun(_Result, _Error) -> erlang:error(cleanup_failed) end}
            ]
        },
        [<<"boom">>]
    ),
    {error, Failure, _} = go(Options),
    check(maps:get(code, Failure) =:= <<"TOOL_INVOCATION_FAILED">>, exec05_primary_code),
    case maps:get(cause, Failure) of
        {error, tool_failed, _Stack} -> ok;
        Other -> erlang:error({exec05_cause, Other})
    end,
    Events = collect_events([]),
    check(
        Events =:= [<<"run.started">>, <<"tool.call">>, <<"run.failed">>],
        {exec05_terminal_after_report_failure, Events}
    ).

exec06_completion_delivery_failure() ->
    Parent = self(),
    Handler = fun(Event) ->
        Kind = maps:get(kind, Event),
        Parent ! {event, Kind},
        case Kind of
            <<"run.completed">> -> erlang:error(delivery_failed);
            _ -> ok
        end
    end,
    Options = praxo_candidate:set_scope(
        (praxo_candidate:new_options(praxo_agent:static_model(<<"done">>)))#{
            policy => fun allow/1,
            events => #{handler => Handler, kinds => []}
        },
        []
    ),
    {error, Failure, _} = go(Options),
    check(maps:get(code, Failure) =:= <<"SINK_DELIVERY_FAILED">>, exec06_delivery_code),
    Events = collect_events([]),
    check(
        Events =:= [<<"run.started">>, <<"run.completed">>],
        exec06_no_opposite_terminal
    ),
    check(terminal_count(Events) =:= 1, exec06_single_terminal).

err03_effect_certainty() ->
    Cancelled = praxo_candidate:effects(#{code => <<"AGENT_CANCELLED">>}),
    check(maps:get(effect_certainty, Cancelled) =:= <<"unknown">>, err03_cancel_unknown),
    check(maps:get(retry_authorized, Cancelled) =:= false, err03_cancel_no_retry),
    Deadline = praxo_candidate:effects(#{code => <<"AGENT_DEADLINE_EXCEEDED">>}),
    check(maps:get(effect_certainty, Deadline) =:= <<"unknown">>, err03_deadline_unknown),
    Committed = praxo_candidate:effects(#{effect_verified => true}),
    check(maps:get(effect_certainty, Committed) =:= <<"committed">>, err03_committed),
    check(maps:get(retry_authorized, Committed) =:= false, err03_committed_no_retry),
    NoEffect = praxo_candidate:effects(#{pre_effect_verified => true}),
    check(maps:get(effect_certainty, NoEffect) =:= <<"no-effect">>, err03_no_effect),
    Contradictory = expect_raise(fun() ->
        praxo_candidate:effects(#{effect_verified => true, pre_effect_verified => true})
    end),
    check(Contradictory =:= contradictory_effect_evidence, err03_contradictory_evidence),
    Retry = praxo_candidate:effects(#{effect_verified => true, retry_safe => true}),
    check(maps:get(effect_certainty, Retry) =:= <<"committed">>, err03_retry_committed),
    check(maps:get(retry_authorized, Retry) =:= true, err03_retry_authorized),
    RetryWithoutEvidence = praxo_candidate:effects(#{retry_safe => true}),
    check(
        maps:get(effect_certainty, RetryWithoutEvidence) =:= <<"unknown">>,
        err03_retry_needs_evidence
    ),
    check(
        maps:get(retry_authorized, RetryWithoutEvidence) =:= false,
        err03_retry_not_authorized
    ),
    Failure = praxo_candidate_errors:classify(
        {praxo_error, <<"AGENT_CANCELLED">>},
        <<"run.execute">>
    ),
    Primary = praxo_candidate:effects(#{primary => Failure}),
    check(maps:get(effect_certainty, Primary) =:= <<"unknown">>, err03_code_not_effect),
    Verified = praxo_candidate:effects(#{primary => Failure#{effect_certainty => <<"committed">>}}),
    check(maps:get(effect_certainty, Verified) =:= <<"committed">>, err03_explicit_primary),
    Outcome = praxo_candidate:outcome(#{
        execution_state => <<"failed">>,
        reason_code => <<"AGENT_CANCELLED">>
    }),
    check(maps:get(execution_state, Outcome) =:= <<"failed">>, err03_outcome_state),
    check(maps:get(reason_code, Outcome) =:= <<"AGENT_CANCELLED">>, err03_outcome_reason),
    check(maps:get(effect_certainty, Outcome) =:= <<"unknown">>, err03_outcome_unknown),
    check(maps:get(retry_authorized, Outcome) =:= false, err03_outcome_no_retry),
    Completed = praxo_candidate:outcome(#{
        execution_state => <<"completed">>,
        reason_code => <<"TOOL_RESULT">>,
        effect_verified => true,
        retry_safe => true
    }),
    check(maps:get(effect_certainty, Completed) =:= <<"committed">>, err03_outcome_committed),
    check(maps:get(retry_authorized, Completed) =:= true, err03_outcome_retry),
    States = praxo_candidate:execution_states(),
    check(lists:sort(States) =:= [<<"cancelled">>, <<"completed">>, <<"failed">>], err03_states),
    Certainties = praxo_candidate:effect_certainties(),
    check(
        lists:sort(Certainties) =:= [<<"committed">>, <<"no-effect">>, <<"unknown">>],
        err03_certainties
    ),
    check(
        expect_raise(fun() ->
            praxo_candidate:outcome(#{execution_state => <<"unknown">>})
        end) =/= ok,
        err03_invalid_state
    ),
    check(
        expect_raise(fun() ->
            praxo_candidate:outcome(#{execution_state => <<"failed">>})
        end) =/= ok,
        err03_missing_reason
    ).

obs01_metric_labels() ->
    Labels = praxo_candidate:metric_labels(#{
        code => <<"AGENT_MAX_STEPS">>,
        category => <<"resource">>,
        operation => <<"run.execute">>
    }),
    check(maps:get(code, Labels) =:= <<"AGENT_MAX_STEPS">>, obs01_code),
    check(maps:get(category, Labels) =:= <<"resource">>, obs01_category),
    check(maps:get(operation, Labels) =:= <<"run.execute">>, obs01_operation),
    check(
        lists:sort(maps:keys(Labels)) =:= [category, code, operation],
        obs01_bounded_keys
    ),
    Base = #{
        code => <<"AGENT_MAX_STEPS">>,
        category => <<"resource">>,
        operation => <<"run.execute">>
    },
    lists:foreach(
        fun(Name) ->
            check(
                expect_raise(fun() -> praxo_candidate:metric_labels(Base#{Name => <<"unbounded">>}) end)
                    =/= ok,
                {obs01_unbounded_rejected, Name}
            )
        end,
        [run_id, session_id, message, tool_name, url, arguments, cause]
    ),
    check(
        expect_raise(fun() ->
            praxo_candidate:metric_labels(#{code => <<"AGENT_MAX_STEPS">>, category => <<"resource">>})
        end) =/= ok,
        obs01_missing_rejected
    ),
    check(
        expect_raise(fun() ->
            praxo_candidate:metric_labels(Base#{category => <<"governance">>})
        end) =/= ok,
        obs01_category_mismatch
    ),
    check(
        expect_raise(fun() ->
            praxo_candidate:metric_labels(Base#{operation => <<"tool.invoke">>})
        end) =/= ok,
        obs01_operation_mismatch
    ),
    check(
        expect_raise(fun() ->
            praxo_candidate:metric_labels(Base#{code => <<"NOT_A_CATALOG_CODE">>})
        end) =/= ok,
        obs01_unknown_code
    ),
    First = praxo_candidate:metric_labels(Base),
    Second = praxo_candidate:metric_labels(Base),
    check(First =:= Second, obs01_unique_run_ids_do_not_create_series),
    FailureA = praxo_candidate_errors:classify(
        {praxo_error, <<"AGENT_MODEL_FAILED">>},
        <<"model.generate">>
    ),
    FailureB = praxo_candidate_errors:classify(
        {praxo_error, <<"AGENT_MODEL_FAILED">>},
        <<"model.generate">>
    ),
    ProjectionA = praxo_candidate_errors:projection(FailureA),
    ProjectionB = praxo_candidate_errors:projection(FailureB),
    check(ProjectionA =:= ProjectionB, obs01_messages_do_not_change_series).

runtime_go(Model, Extra) ->
    Base = (praxo_candidate:new_options(Model))#{policy => fun allow/1},
    praxo_candidate:set_scope(maps:merge(Base, Extra), []).

runtime_deadline_success() ->
    Parent = self(),
    Ledger = praxo_execution:new_memory_outcome_ledger(),
    Model = fun(_Request) ->
        Parent ! {deadline_probe, praxo_execution:remaining_time(),
            praxo_execution:deadline_owned()},
        {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)),
            praxo_agent:failing_model()}
    end,
    Options = runtime_go(Model, #{deadline => 1000, outcome_ledger => Ledger}),
    {ok, Result, Returned} = go(Options),
    check(maps:get(output, Result) =:= <<"done">>, runtime_deadline_output),
    receive
        {deadline_probe, Remaining, Owned} ->
            check(is_integer(Remaining) andalso Remaining > 0,
                runtime_deadline_remaining),
            check(Owned =:= true, runtime_deadline_owned)
    after
        1000 -> erlang:error(runtime_deadline_probe_missing)
    end,
    check(praxo_execution:remaining_time() =:= undefined,
        runtime_deadline_cleared),
    check(not praxo_execution:deadline_expired(), runtime_deadline_not_expired),
    [Record] = praxo_execution:memory_outcome_ledger_records(Ledger),
    check(maps:get(state, Record) =:= <<"succeeded">>, runtime_success_state),
    check(maps:get(reason, Record) =:= <<"OK">>, runtime_success_reason),
    check(maps:get(effect_certainty, Record) =:= <<"unknown">>,
        runtime_success_certainty),
    check(maps:get(retry_authorized, Record) =:= false,
        runtime_success_retry),
    check(maps:get(run_id, Record) =:= maps:get(run_id, Returned),
        runtime_success_run_id),
    {ok, Loaded} = praxo_execution:memory_outcome_ledger_load(
        Ledger, maps:get(run_id, Record)),
    check(Loaded =:= Record, runtime_success_load),
    praxo_execution:delete_memory_outcome_ledger(Ledger).

runtime_deadline_expiry() ->
    Ledger = praxo_execution:new_memory_outcome_ledger(),
    Model = fun(_Request) ->
        timer:sleep(60),
        {ok, praxo_models:response(praxo_models:message_assistant(<<"late">>)),
            praxo_agent:failing_model()}
    end,
    Options = runtime_go(Model, #{deadline => 20, outcome_ledger => Ledger}),
    {error, Failure, _} = go(Options),
    check(maps:get(code, Failure) =:= <<"AGENT_DEADLINE_EXCEEDED">>,
        runtime_deadline_code),
    check(maps:get(category, Failure) =:= <<"lifecycle">>,
        runtime_deadline_category),
    check(maps:get(operation, Failure) =:= <<"run.execute">>,
        runtime_deadline_operation),
    check(praxo_execution:remaining_time() =:= undefined,
        runtime_deadline_expiry_cleared),
    check(not praxo_execution:deadline_expired(),
        runtime_deadline_expiry_not_expired),
    [Record] = praxo_execution:memory_outcome_ledger_records(Ledger),
    check(maps:get(state, Record) =:= <<"failed">>, runtime_deadline_state),
    check(maps:get(reason, Record) =:= <<"AGENT_DEADLINE_EXCEEDED">>,
        runtime_deadline_reason),
    check(maps:get(effect_certainty, Record) =:= <<"unknown">>,
        runtime_deadline_certainty),
    praxo_execution:delete_memory_outcome_ledger(Ledger),
    Parent = self(),
    RejectedLedger = praxo_execution:new_memory_outcome_ledger(),
    RejectedModel = fun(_Request) ->
        Parent ! model_called,
        {ok, praxo_models:response(praxo_models:message_assistant(<<"x">>)),
            praxo_agent:failing_model()}
    end,
    Rejected = runtime_go(RejectedModel,
        #{deadline => 0, outcome_ledger => RejectedLedger}),
    {error, RejectedFailure, _} = go(Rejected),
    check(maps:get(code, RejectedFailure) =:= <<"AGENT_DEADLINE_EXCEEDED">>,
        runtime_rejected_deadline_code),
    receive
        model_called -> erlang:error(runtime_rejected_deadline_called_model)
    after
        100 -> ok
    end,
    [RejectedRecord] = praxo_execution:memory_outcome_ledger_records(
        RejectedLedger),
    check(maps:get(state, RejectedRecord) =:= <<"failed">>,
        runtime_rejected_deadline_state),
    check(maps:get(reason, RejectedRecord) =:= <<"AGENT_DEADLINE_EXCEEDED">>,
        runtime_rejected_deadline_reason),
    praxo_execution:delete_memory_outcome_ledger(RejectedLedger).

runtime_cancellation_ledger() ->
    Ledger = praxo_execution:new_memory_outcome_ledger(),
    CancelKey = runtime_cancel_key,
    put(CancelKey, false),
    Options = runtime_go(praxo_agent:static_model(<<"done">>), #{
        cancellation => fun() -> get(CancelKey) end,
        outcome_ledger => Ledger,
        middleware => [
            #{after_run => fun(_Result, _Error) -> put(CancelKey, true) end}
        ]
    }),
    {error, Failure, _} = go(Options),
    erase(CancelKey),
    check(maps:get(code, Failure) =:= <<"AGENT_CANCELLED">>,
        runtime_cancel_code),
    [Record] = praxo_execution:memory_outcome_ledger_records(Ledger),
    check(maps:get(state, Record) =:= <<"cancelled">>, runtime_cancel_state),
    check(maps:get(reason, Record) =:= <<"AGENT_CANCELLED">>,
        runtime_cancel_reason),
    check(maps:get(effect_certainty, Record) =:= <<"unknown">>,
        runtime_cancel_certainty),
    praxo_execution:delete_memory_outcome_ledger(Ledger).

runtime_secondary_retention() ->
    PrimaryLedger = praxo_execution:new_memory_outcome_ledger(),
    PrimaryModel = fun(_Request) -> erlang:error(primary_boom) end,
    FailingLedger = fun(_Record) -> {error, ledger_down} end,
    Options = runtime_go(PrimaryModel, #{
        outcome_ledger => FailingLedger,
        middleware => [
            #{after_run => fun(_Result, _Error) -> erlang:error(cleanup_failed) end}
        ],
        events => #{
            handler => fun(Event) ->
                case maps:get(kind, Event) of
                    <<"run.failed">> -> erlang:error(report_failed);
                    _ -> ok
                end
            end,
            kinds => []
        }
    }),
    {error, Failure, _} = go(Options),
    check(maps:get(code, Failure) =:= <<"AGENT_MODEL_FAILED">>,
        runtime_primary_code_preserved),
    case maps:get(cause, Failure) of
        {error, primary_boom, _} -> ok;
        Other -> erlang:error({runtime_primary_cause, Other})
    end,
    Secondary = praxo_execution:secondary_errors(Failure),
    check(has_secondary_code(Secondary, <<"MIDDLEWARE_FAILED">>),
        runtime_cleanup_secondary),
    check(has_secondary_code(Secondary, <<"SINK_DELIVERY_FAILED">>),
        runtime_report_secondary),
    check(lists:any(
        fun(Item) -> Item =:= {outcome_ledger_failed, ledger_down} end,
        Secondary), runtime_ledger_secondary),
    check(length(Secondary) =:= 3, runtime_secondary_dedupe),
    check(not maps:is_key(secondary_errors,
        praxo_candidate:projection(Failure)), runtime_projection_excludes_secondary),
    PrimaryOptions = runtime_go(PrimaryModel, #{outcome_ledger => PrimaryLedger}),
    {error, PrimaryFailure, _} = go(PrimaryOptions),
    [Record] = praxo_execution:memory_outcome_ledger_records(PrimaryLedger),
    check(maps:get(code, PrimaryFailure) =:= <<"AGENT_MODEL_FAILED">>,
        runtime_ledger_primary_code),
    check(maps:get(state, Record) =:= <<"failed">>, runtime_ledger_state),
    check(maps:get(reason, Record) =:= <<"AGENT_MODEL_FAILED">>,
        runtime_ledger_reason),
    praxo_execution:delete_memory_outcome_ledger(PrimaryLedger).

has_secondary_code(Items, Code) ->
    lists:any(
        fun(Item) when is_map(Item) -> maps:get(code, Item, undefined) =:= Code;
           (_) -> false
        end,
        Items).

runtime_outcome_validation() ->
    Valid = praxo_execution:outcome_record(
        <<"run-1">>, <<"s1">>, <<"succeeded">>, <<"OK">>),
    check(praxo_execution:validate_outcome_record(Valid) =:= ok,
        runtime_valid_outcome),
    check(maps:get(effect_certainty, Valid) =:= <<"unknown">>,
        runtime_valid_certainty),
    check(maps:get(retry_authorized, Valid) =:= false,
        runtime_valid_retry),
    lists:foreach(
        fun(Record) ->
            check(praxo_execution:validate_outcome_record(Record) =/= ok,
                {runtime_invalid_outcome, Record})
        end,
        [
            Valid#{run_id => <<>>},
            Valid#{state => <<"completed">>},
            Valid#{reason => <<>>},
            Valid#{effect_certainty => <<"bogus">>},
            Valid#{retry_authorized => true}
        ]
    ),
    Committed = Valid#{effect_certainty => <<"committed">>,
        retry_authorized => true},
    check(praxo_execution:validate_outcome_record(Committed) =:= ok,
        runtime_retry_committed),
    Ledger = praxo_execution:new_memory_outcome_ledger(),
    RejectedFun = maps:get(record_outcome, Ledger),
    check(RejectedFun(Valid#{run_id => <<>>}) =/= ok,
        runtime_memory_rejects_invalid),
    check(praxo_execution:memory_outcome_ledger_records(Ledger) =:= [],
        runtime_memory_invalid_not_stored),
    ok = praxo_execution:record_outcome(Ledger, Valid),
    check(praxo_execution:record_outcome(Ledger, Valid#{state => <<"completed">>})
        =/= ok, runtime_record_rejects_invalid),
    [Stored] = praxo_execution:memory_outcome_ledger_records(Ledger),
    check(Stored =:= Valid, runtime_memory_stored),
    {ok, Loaded} = praxo_execution:memory_outcome_ledger_load(Ledger, <<"run-1">>),
    check(Loaded =:= Valid, runtime_memory_load),
    check(praxo_execution:memory_outcome_ledger_load(Ledger, <<"missing">>)
        =:= not_found, runtime_memory_missing),
    Second = praxo_execution:outcome_record(
        <<"run-2">>, <<"s1">>, <<"failed">>, <<"AGENT_DEADLINE_EXCEEDED">>),
    ok = praxo_execution:record_outcome(Ledger, Second),
    Replacement = Valid#{reason => <<"AGENT_CANCELLED">>, state => <<"cancelled">>},
    ok = praxo_execution:record_outcome(Ledger, Replacement),
    Records = praxo_execution:memory_outcome_ledger_records(Ledger),
    check(length(Records) =:= 2, runtime_memory_count),
    {ok, Replaced} = praxo_execution:memory_outcome_ledger_load(Ledger, <<"run-1">>),
    check(maps:get(reason, Replaced) =:= <<"AGENT_CANCELLED">>,
        runtime_memory_replaced),
    praxo_execution:delete_memory_outcome_ledger(Ledger).

expect_raise(Fun) ->
    try Fun() of
        Value -> {no_error, Value}
    catch
        error:Reason -> Reason;
        Class:Reason -> {Class, Reason}
    end.
