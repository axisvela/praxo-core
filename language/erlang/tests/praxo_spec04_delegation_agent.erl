-module(praxo_spec04_delegation_agent).

-export([run/0]).

run() ->
    policies_and_budget(),
    failed_calls(),
    empty_scope(),
    queued_cancel(),
    concurrent_admission(),
    running_cancel(),
    terminal_cancel_preserves_snapshot(),
    inherited_final_edit(),
    inherited_policy_error(),
    inherited_malformed_policy(),
    inherited_malformed_final(),
    frozen_child(),
    invalid_roots(),
    io:format("spec04 real Agent tests=11 concurrency=1 invalid-root checks=9 passed~n").

root() ->
    root(#{<<"childRuns">> => 4, <<"modelCalls">> => 8, <<"toolCalls">> => 2}).

root(Limits) ->
    #{
        <<"maxDepth">> => 2,
        <<"limits">> => Limits,
        <<"tools">> => [<<"read">>, <<"write">>],
        <<"delegable">> => [<<"read">>, <<"write">>],
        <<"ceiling">> => [<<"read">>, <<"write">>]
    }.

options(Counter, Name) ->
    Model = fun(Request) -> tool_then_done_model(Counter, Name, Request) end,
    Tool = praxo_agent:new_tool(Name, Name, fun(Arguments) ->
        praxo_spec04_support:counter_inc(Counter, tools),
        Arguments
    end),
    Base = praxo_contract04_agent:new(Model, #{
        tools => [Tool],
        policy => fun praxo_spec04_support:allow/1
    }),
    praxo_contract04_agent:set_scope(Base, [Name]).

tool_then_done_model(Counter, Name, Request) ->
    praxo_spec04_support:counter_inc(Counter, models),
    Messages = maps:get(messages, Request, []),
    HasToolResult = lists:any(fun(Message) ->
        maps:get(role, Message, undefined) =:= <<"tool">>
    end, Messages),
    Response = case HasToolResult of
        true ->
            praxo_models:response(praxo_models:message_assistant(<<"done">>));
        false ->
            praxo_models:response(praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c">>, Name, #{<<"value">> => <<"ok">>})
            ]))
    end,
    {ok, Response, fun(NextRequest) ->
        tool_then_done_model(Counter, Name, NextRequest)
    end}.

done_model(Counter, Request) ->
    _ = Request,
    praxo_spec04_support:counter_inc(Counter, models),
    Response = praxo_models:response(praxo_models:message_assistant(<<"done">>)),
    {ok, Response, fun(NextRequest) -> done_model(Counter, NextRequest) end}.

failing_model(Counter, Request) ->
    _ = Request,
    praxo_spec04_support:counter_inc(Counter, models),
    {error, <<"MODEL_ERROR">>, fun(NextRequest) ->
        failing_model(Counter, NextRequest)
    end}.

submit(Manager, Options, Tools) ->
    Request = #{<<"tools">> => Tools},
    praxo_contract04_delegation:run_child(
        Manager,
        praxo_contract04_delegation:root(Manager),
        Request,
        Options,
        praxo_models:session(<<"child">>),
        <<"go">>
    ).

code({failed, {error, Failure, _}}) ->
    maps:get(code, Failure).

policies_and_budget() ->
    Counter = praxo_spec04_support:counter_new(),
    Policy = fun(Action) ->
        Denied = maps:get(kind, Action, undefined) =:= <<"tool.invoke">> andalso
            maps:get(tool_name, Action, undefined) =:= <<"write">>,
        praxo_models:decision(not Denied)
    end,
    {ok, Manager} = praxo_contract04_delegation:start(
        (root())#{policies => [Policy]}),
    {<<"admitted">>, Denied} = submit(Manager, options(Counter, <<"write">>),
        [<<"write">>]),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Denied)) =:=
            <<"AGENT_POLICY_DENIED">>,
        parent_denial_inherited),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 0,
        parent_deny_effects),
    {<<"admitted">>, Child} = submit(Manager, options(Counter, <<"read">>), [<<"read">>]),
    {completed, {ok, _, _}} = praxo_contract04_delegation:await(Manager, Child),
    {<<"admitted">>, Sibling} = submit(Manager, options(Counter, <<"read">>),
        [<<"read">>]),
    {completed, {ok, _, _}} = praxo_contract04_delegation:await(Manager, Sibling),
    {<<"admitted">>, Exhausted} = submit(Manager, options(Counter, <<"read">>),
        [<<"read">>]),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Exhausted)) =:=
            <<"AGENT_TOOL_CALL_LIMIT">>,
        shared_tool_budget),
    Before = praxo_spec04_support:counter_all(Counter),
    praxo_spec04_support:check(
        submit(Manager, options(Counter, <<"read">>), [<<"read">>]) =:=
            <<"budget-denied">>,
        exhausted_cumulative_admission),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_all(Counter) =:= Before,
        denied_launch_effects),
    praxo_spec04_support:check(
        maps:get(tools, Before) =:= 2 andalso maps:get(models, Before) =:= 6,
        real_shared_model_tool_effects),
    Snapshot = praxo_contract04_delegation:snapshot(Manager),
    praxo_spec04_support:check(
        maps:get(consumed, Snapshot) =:= #{
            <<"childRuns">> => 4, <<"modelCalls">> => 6, <<"toolCalls">> => 2
        },
        shared_ledger),
    praxo_contract04_delegation:stop(Manager).

failed_calls() ->
    Counter = praxo_spec04_support:counter_new(),
    {ok, Manager} = praxo_contract04_delegation:start(
        root(#{<<"childRuns">> => 3, <<"modelCalls">> => 1, <<"toolCalls">> => 1})),
    Model = fun(Request) -> failing_model(Counter, Request) end,
    Base = praxo_contract04_agent:new(Model, #{
        tools => [],
        policy => fun praxo_spec04_support:allow/1
    }),
    Options = praxo_contract04_agent:set_scope(Base, []),
    {<<"admitted">>, First} = submit(Manager, Options, []),
    {failed, _} = praxo_contract04_delegation:await(Manager, First),
    {<<"admitted">>, Second} = submit(Manager, Options, []),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Second)) =:=
            <<"AGENT_MODEL_CALL_LIMIT">>,
        failed_model_debit_retained),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, models) =:= 1,
        zero_extra_model_effect),
    praxo_spec04_support:check(
        maps:get(<<"modelCalls">>,
            maps:get(consumed, praxo_contract04_delegation:snapshot(Manager))) =:= 1,
        model_ledger_not_reset),
    praxo_contract04_delegation:stop(Manager).

empty_scope() ->
    Counter = praxo_spec04_support:counter_new(),
    {ok, Manager} = praxo_contract04_delegation:start(root()),
    Root = praxo_contract04_delegation:root(Manager),
    praxo_spec04_support:check(
        praxo_contract04_delegation:launch(Manager, Root,
            #{<<"tools">> => [<<"admin">>]}) =:= <<"scope-denied">>,
        widen_rejected),
    praxo_spec04_support:check(
        praxo_contract04_delegation:launch(Manager, make_ref(),
            #{<<"tools">> => []}) =:= <<"parent-denied">>,
        opaque_parent),
    praxo_spec04_support:check(
        praxo_contract04_delegation:launch(Manager, Root,
            #{<<"tools">> => [], <<"depth">> => 0}) =:= <<"reset-denied">>,
        depth_reset),
    {<<"admitted">>, Child} = submit(Manager, options(Counter, <<"read">>), []),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Child)) =:=
            <<"AGENT_TOOL_NOT_ALLOWED">>,
        empty_child_scope),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 0,
        empty_scope_effects),
    praxo_contract04_delegation:stop(Manager).

queued_cancel() ->
    Counter = praxo_spec04_support:counter_new(),
    {ok, Manager} = praxo_contract04_delegation:start(
        root(#{<<"childRuns">> => 1, <<"modelCalls">> => 8, <<"toolCalls">> => 2}),
        #{paused => true}),
    {<<"admitted">>, Child} = submit(Manager, options(Counter, <<"read">>),
        [<<"read">>]),
    <<"cancelled">> = praxo_contract04_delegation:cancel(Manager, Child),
    praxo_spec04_support:check(
        maps:get(queue, sys:get_state(Manager)) =:= [],
        queued_cancel_queue_released),
    praxo_spec04_support:check(
        submit(Manager, options(Counter, <<"read">>), [<<"read">>]) =:=
            <<"budget-denied">>,
        cancel_admission_no_refund),
    ok = praxo_contract04_delegation:resume(Manager),
    {cancelled, undefined} = praxo_contract04_delegation:await(Manager, Child),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_all(Counter) =:=
            #{models => 0, tools => 0},
        queued_runner_never_entered),
    praxo_spec04_support:check(
        maps:get(<<"childRuns">>,
            maps:get(consumed, praxo_contract04_delegation:snapshot(Manager))) =:= 1,
        cancel_admission_not_refunded),
    praxo_contract04_delegation:stop(Manager).

concurrent_admission() ->
    Counter = praxo_spec04_support:counter_new(),
    {ok, Manager} = praxo_contract04_delegation:start(
        root(#{<<"childRuns">> => 3, <<"modelCalls">> => 3, <<"toolCalls">> => 0}),
        #{paused => true, workers => 2}),
    Model = fun(Request) -> done_model(Counter, Request) end,
    Base = praxo_contract04_agent:new(Model, #{
        tools => [],
        policy => fun praxo_spec04_support:allow/1
    }),
    Options = praxo_contract04_agent:set_scope(Base, []),
    Parent = self(),
    Root = praxo_contract04_delegation:root(Manager),
    lists:foreach(fun(Index) ->
        spawn(fun() ->
            Result = praxo_contract04_delegation:run_child(
                Manager, Root, #{<<"tools">> => []}, Options,
                praxo_models:session(integer_to_binary(Index)), <<"go">>),
            Parent ! {admission_result, Result}
        end)
    end, lists:seq(1, 24)),
    Results = collect_admissions(24, []),
    Admitted = [Node || {<<"admitted">>, Node} <- Results],
    praxo_spec04_support:check(length(Admitted) =:= 3,
        exact_remaining_concurrency_admission),
    praxo_spec04_support:check(
        length([1 || <<"budget-denied">> <- Results]) =:= 21,
        all_excess_denied),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, models) =:= 0,
        admission_before_queue_dispatch),
    ok = praxo_contract04_delegation:resume(Manager),
    lists:foreach(fun(Node) ->
        praxo_spec04_support:check(
            is_completed(praxo_contract04_delegation:await(Manager, Node)),
            accepted_work_completes)
    end, Admitted),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, models) =:= 3,
        no_deny_all_no_oversubscription),
    praxo_contract04_delegation:stop(Manager).

collect_admissions(0, Acc) ->
    Acc;
collect_admissions(Remaining, Acc) ->
    receive
        {admission_result, Result} ->
            collect_admissions(Remaining - 1, [Result | Acc])
    after
        5000 ->
            erlang:error(admission_timeout)
    end.

running_cancel() ->
    Owner = self(),
    Model = fun(_Request) ->
        Owner ! {entered04, self()},
        receive
            finish04 -> ok
        end,
        Response = praxo_models:response(praxo_models:message_assistant(<<"done">>)),
        {ok, Response, fun(_NextRequest) ->
            {ok, Response, fun(_) -> {ok, Response, undefined} end}
        end}
    end,
    Base = praxo_contract04_agent:new(Model, #{
        tools => [],
        policy => fun praxo_spec04_support:allow/1
    }),
    Options = praxo_contract04_agent:set_scope(Base, []),
    {ok, Manager} = praxo_contract04_delegation:start(root()),
    {<<"admitted">>, Child} = submit(Manager, Options, []),
    Worker = receive
        {entered04, Pid} -> Pid
    after
        2000 -> erlang:error(runner_entry_timeout)
    end,
    {<<"admitted">>, Grandchild} = praxo_contract04_delegation:launch(
        Manager, Child, #{<<"tools">> => []}),
    <<"cancelled">> = praxo_contract04_delegation:cancel(Manager, Child),
    praxo_spec04_support:check(
        praxo_contract04_delegation:status(Manager, Child) =:=
            {running, undefined},
        cancel_request_keeps_running_status),
    praxo_spec04_support:check(
        praxo_contract04_delegation:status(Manager, Grandchild) =:=
            {cancelled, undefined},
        cancel_propagates),
    Worker ! finish04,
    praxo_spec04_support:check(
        praxo_contract04_delegation:await(Manager, Child) =:= {cancelled, undefined},
        cancel_completion_one_terminal),
    praxo_spec04_support:check(
        maps:get(<<"modelCalls">>,
            maps:get(consumed, praxo_contract04_delegation:snapshot(Manager))) =:= 1,
        inflight_no_refund),
    praxo_contract04_delegation:stop(Manager).

terminal_cancel_preserves_snapshot() ->
    Counter = praxo_spec04_support:counter_new(),
    {ok, Manager} = praxo_contract04_delegation:start(root()),
    {<<"admitted">>, Completed} = submit(Manager,
        options(Counter, <<"read">>), [<<"read">>]),
    CompletedResult = praxo_contract04_delegation:await(Manager, Completed),
    praxo_spec04_support:check(
        element(1, CompletedResult) =:= completed,
        completed_before_cancel),
    <<"cancelled">> = praxo_contract04_delegation:cancel(Manager, Completed),
    praxo_spec04_support:check(
        praxo_contract04_delegation:status(Manager, Completed) =:=
            CompletedResult,
        completed_snapshot_preserved),
    FailOptions = praxo_contract04_agent:set_scope(
        praxo_contract04_agent:new(
            fun(Request) -> failing_model(Counter, Request) end,
            #{tools => [], policy => fun praxo_spec04_support:allow/1}),
        []),
    {<<"admitted">>, Failed} = submit(Manager, FailOptions, []),
    FailedResult = praxo_contract04_delegation:await(Manager, Failed),
    praxo_spec04_support:check(
        element(1, FailedResult) =:= failed,
        failed_before_cancel),
    <<"cancelled">> = praxo_contract04_delegation:cancel(Manager, Failed),
    praxo_spec04_support:check(
        praxo_contract04_delegation:status(Manager, Failed) =:=
            FailedResult,
        failed_snapshot_preserved),
    praxo_contract04_delegation:stop(Manager).

inherited_final_edit() ->
    Counter = praxo_spec04_support:counter_new(),
    Policy = fun(Action) ->
        Denied = maps:get(kind, Action, undefined) =:= <<"tool.invoke">> andalso
            maps:get(<<"value">>, maps:get(arguments, Action, #{}), undefined) =/=
                <<"ok">>,
        praxo_models:decision(not Denied)
    end,
    {ok, Manager} = praxo_contract04_delegation:start((root())#{policies => [Policy]}),
    Options = (options(Counter, <<"read">>))#{
        interrupt_on => [<<"read">>],
        on_interrupt_decision => fun(_Interrupt) ->
            #{action => <<"edit">>, arguments => #{<<"value">> => <<"blocked">>}}
        end
    },
    {<<"admitted">>, Node} = submit(Manager, Options, [<<"read">>]),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Node)) =:=
            <<"AGENT_POLICY_DENIED">>,
        inherited_policy_checks_final_edit),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 0,
        final_parent_deny_zero_effects),
    praxo_spec04_support:check(
        maps:get(<<"toolCalls">>,
            maps:get(consumed, praxo_contract04_delegation:snapshot(Manager))) =:= 0,
        denied_final_call_not_charged),
    praxo_contract04_delegation:stop(Manager).

inherited_policy_error() ->
    Counter = praxo_spec04_support:counter_new(),
    Policy = fun(Action) ->
        case maps:get(kind, Action, undefined) of
            <<"tool.invoke">> -> erlang:error(parent_backend);
            _ -> praxo_models:decision(true)
        end
    end,
    {ok, Manager} = praxo_contract04_delegation:start((root())#{policies => [Policy]}),
    {<<"admitted">>, Node} = submit(Manager, options(Counter, <<"read">>),
        [<<"read">>]),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Node)) =:=
            <<"AGENT_POLICY_FAILED">>,
        parent_policy_error_fail_closed),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 0,
        parent_error_zero_effects),
    praxo_contract04_delegation:stop(Manager).

inherited_malformed_policy() ->
    Counter = praxo_spec04_support:counter_new(),
    Policy = fun(Action) ->
        case maps:get(kind, Action, undefined) of
            <<"tool.invoke">> -> #{allowed => <<"false">>};
            _ -> praxo_models:decision(true)
        end
    end,
    {ok, Manager} = praxo_contract04_delegation:start((root())#{policies => [Policy]}),
    {<<"admitted">>, Node} = submit(Manager, options(Counter, <<"read">>),
        [<<"read">>]),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Node)) =:=
            <<"AGENT_POLICY_FAILED">>,
        parent_malformed_policy_fail_closed),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 0,
        parent_malformed_policy_zero_effects),
    praxo_contract04_delegation:stop(Manager).

inherited_malformed_final() ->
    Counter = praxo_spec04_support:counter_new(),
    Policy = fun(Action) ->
        case {maps:get(kind, Action, undefined),
              maps:get(<<"value">>, maps:get(arguments, Action, #{}), undefined)} of
            {<<"tool.invoke">>, <<"blocked">>} -> #{allowed => <<"false">>};
            _ -> praxo_models:decision(true)
        end
    end,
    {ok, Manager} = praxo_contract04_delegation:start((root())#{policies => [Policy]}),
    Options = (options(Counter, <<"read">>))#{
        interrupt_on => [<<"read">>],
        on_interrupt_decision => fun(_Interrupt) ->
            #{action => <<"edit">>, arguments => #{<<"value">> => <<"blocked">>}}
        end
    },
    {<<"admitted">>, Node} = submit(Manager, Options, [<<"read">>]),
    praxo_spec04_support:check(
        code(praxo_contract04_delegation:await(Manager, Node)) =:=
            <<"AGENT_POLICY_FAILED">>,
        inherited_malformed_policy_checks_final_edit),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 0,
        final_malformed_parent_zero_effects),
    praxo_spec04_support:check(
        maps:get(<<"toolCalls">>,
            maps:get(consumed, praxo_contract04_delegation:snapshot(Manager))) =:= 0,
        malformed_final_call_not_charged),
    praxo_contract04_delegation:stop(Manager).

frozen_child() ->
    Counter = praxo_spec04_support:counter_new(),
    Options0 = options(Counter, <<"read">>),
    Replacement = praxo_agent:new_tool(<<"read">>, <<"replacement">>, fun(_Arguments) ->
        erlang:error(replacement_executed)
    end),
    Options = Options0#{tools => [Replacement]},
    {ok, Manager} = praxo_contract04_delegation:start(root()),
    {<<"admitted">>, Node} = submit(Manager, Options, [<<"read">>]),
    praxo_spec04_support:check(
        is_completed(praxo_contract04_delegation:await(Manager, Node)),
        frozen_child_binding_retained),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 1,
        frozen_child_original_called),
    praxo_contract04_delegation:stop(Manager).

invalid_roots() ->
    Base = root(),
    BadLimits = [
        undefined,
        #{},
        #{<<"childRuns">> => true, <<"modelCalls">> => 1, <<"toolCalls">> => 1},
        #{<<"childRuns">> => 1.5, <<"modelCalls">> => 1, <<"toolCalls">> => 1},
        #{<<"childRuns">> => -1, <<"modelCalls">> => 0, <<"toolCalls">> => 0},
        #{<<"childRuns">> => 2147483648, <<"modelCalls">> => 0, <<"toolCalls">> => 0}
    ],
    lists:foreach(fun(Bad) ->
        praxo_spec04_support:check(
            is_error_result(praxo_contract04_delegation:start(
                Base#{<<"limits">> => Bad})),
            invalid_explicit_ledger)
    end, BadLimits),
    lists:foreach(fun(Depth) ->
        praxo_spec04_support:check(
            is_error_result(praxo_contract04_delegation:start(
                Base#{<<"maxDepth">> => Depth})),
            invalid_depth)
    end, [true, -1, 2147483648]).

is_completed({completed, {ok, _, _}}) ->
    true;
is_completed(_) ->
    false.

is_error_result({error, _}) ->
    true;
is_error_result(_) ->
    false.
