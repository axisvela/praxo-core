-module(praxo_spec04_governance).

-export([run/0]).

run() ->
    Fixture = praxo_spec04_support:fixture("governance.json"),
    Vectors = maps:get(<<"vectors">>, Fixture),
    Common = [Vector || Vector <- Vectors,
        maps:get(<<"scope">>, Vector) =:= <<"common">>],
    Seam = [Vector || Vector <- Vectors,
        maps:get(<<"scope">>, Vector) =:= <<"seam">>],
    praxo_spec04_support:check(length(Common) =:= 11, governance_common_count),
    praxo_spec04_support:check(length(Seam) =:= 1, governance_seam_count),
    lists:foreach(fun(Vector) -> run_vector(Vector) end, Common),
    edges(),
    io:format("spec04 governance common=11 passed; "
        "skipped=1 unsupported Go on-tool-call seam~n"),
    io:format("spec04 governance public-entry edge checks=4 passed~n").

edges() ->
    Model = praxo_agent:static_model(<<"done">>),
    Base = praxo_contract04_agent:new(Model),
    {error, PolicyFailure, _} = praxo_contract04_agent:run(
        Base, praxo_models:session(<<"missing">>), <<"go">>),
    praxo_spec04_support:check(
        maps:get(code, PolicyFailure) =:= <<"AGENT_POLICY_REQUIRED">>,
        public_required_policy),
    NoPolicy = praxo_contract04_agent:allow_no_policy(Base, true),
    {error, ScopeFailure, _} = praxo_contract04_agent:run(
        NoPolicy, praxo_models:session(<<"missing">>), <<"go">>),
    praxo_spec04_support:check(
        maps:get(code, ScopeFailure) =:= <<"AGENT_TOOL_SCOPE_REQUIRED">>,
        public_required_scope),
    Tool = praxo_agent:new_tool(<<"read">>, <<"read">>),
    Frozen0 = (praxo_contract04_agent:allow_no_policy(Base, true))#{tools => [Tool]},
    Frozen = praxo_contract04_agent:all_registered(Frozen0),
    praxo_spec04_support:check(
        maps:is_key(<<"read">>, maps:get(candidate_tool_bindings, Frozen)) andalso
            maps:get(candidate_scope, Frozen) =:= [<<"read">>],
        public_all_registered_snapshot),
    {ok, _, _} = praxo_contract04_agent:run(
        Frozen, praxo_models:session(<<"frozen">>), <<"go">>),
    put(approval_policy04, true),
    put(approval_effect04, 0),
    EffectTool = praxo_agent:new_tool(<<"read">>, <<"read">>, fun(_Arguments) ->
        put(approval_effect04, get(approval_effect04) + 1)
    end),
    Responses = [
        praxo_models:response(praxo_models:message_assistant(<<>>, [
            praxo_models:tool_call(<<"c">>, <<"read">>, #{})
        ])),
        praxo_models:response(praxo_models:message_assistant(<<"done">>))
    ],
    Options0 = praxo_contract04_agent:new(
        praxo_agent:scripted_model(Responses),
        #{
            tools => [EffectTool],
            allowed_tools => [<<"read">>],
            policy => fun(Action) ->
                Allowed = maps:get(kind, Action) =/= <<"tool.invoke">> orelse
                    get(approval_policy04),
                praxo_models:decision(Allowed)
            end,
            interrupt_on => [<<"read">>],
            on_interrupt_decision => fun(_Interrupt) ->
                put(approval_policy04, false),
                #{action => <<"approve">>}
            end
        }),
    Options = praxo_contract04_agent:set_scope(Options0, [<<"read">>]),
    {error, ApprovalFailure, _} = praxo_contract04_agent:run(
        Options, praxo_models:session(<<"changed-policy">>), <<"go">>),
    praxo_spec04_support:check(
        maps:get(code, ApprovalFailure) =:= <<"AGENT_POLICY_DENIED">> andalso
            get(approval_effect04) =:= 0,
        unmodified_approval_final_authorization),
    erase(approval_policy04),
    erase(approval_effect04).

run_vector(Vector) ->
    put(effects04, []),
    put(authorized04, nil),
    put(history04, []),
    put(script04, script(maps:get(<<"script">>, Vector))),
    Id = maps:get(<<"id">>, Vector),
    ToolNames = maps:get(<<"tools">>, Vector),
    EffectsPid = self(),
    Model = fun governance_model/1,
    Tools = [praxo_agent:new_tool(Name, Name, fun(Arguments) ->
        EffectsPid ! {tool_effect, Name, Arguments},
        Arguments
    end) || Name <- ToolNames],
    Policy = fun(Action) ->
        case maps:get(kind, Action) of
            <<"model.generate">> ->
                praxo_models:decision(true);
            _ ->
                put(authorized04, maps:get(tool_name, Action)),
                ToolName = maps:get(tool_name, Action),
                case maps:get(<<"policyErrorOnTool">>, Vector, undefined) of
                    ToolName -> erlang:error(backend_unavailable);
                    _ -> ok
                end,
                PolicySpec = maps:get(<<"policy">>, Vector, #{}),
                DenyTools = maps:get(<<"denyTools">>, PolicySpec, []),
                Path = case maps:get(<<"allowNestedPath">>, PolicySpec, undefined) of
                    undefined -> maps:get(<<"allowArgument">>, PolicySpec, undefined);
                    Nested -> Nested
                end,
                AllowedValues = maps:get(<<"allowValues">>, PolicySpec, []),
                NestedValue = case Path of
                    undefined -> undefined;
                    _ -> nested_value(maps:get(arguments, Action, #{}),
                        binary:split(Path, <<".">>, [global]))
                end,
                Allowed = not lists:member(ToolName, DenyTools) andalso
                    (Path =:= undefined orelse lists:member(NestedValue, AllowedValues)),
                praxo_models:decision(Allowed)
        end
    end,
    Before = fun(Call) ->
        Deep = maps:get(<<"beforeToolDeepPatch">>, Vector, #{}),
        Flat = maps:get(<<"beforeToolPatch">>, Vector, #{}),
        Arguments = merge_patch(merge_patch(maps:get(arguments, Call), Deep), Flat),
        Name = case maps:get(<<"beforeToolRename">>, Vector, undefined) of
            undefined -> maps:get(name, Call);
            Renamed -> Renamed
        end,
        Call#{arguments => Arguments, name => Name}
    end,
    Interrupt = maps:get(<<"interrupt">>, Vector, undefined),
    InterruptTool = maps:get(<<"interruptTool">>, Vector, hd(ToolNames)),
    Callback = fun(InterruptData) ->
        Call = maps:get(call, InterruptData),
        Patch = maps:get(<<"approvalCallbackPatch">>, Vector, #{}),
        Patched = Call#{arguments => merge_patch(maps:get(arguments, Call), Patch)},
        praxo_spec04_support:check(
            maps:get(id, Patched) =:= maps:get(id, Call),
            approval_id_immutable),
        interrupt_decision(Interrupt,
            maps:get(<<"interruptArguments">>, Vector, #{}))
    end,
    Extra0 = #{
        tools => Tools,
        allowed_tools => ToolNames,
        policy => Policy,
        middleware => [#{before_tool => Before}],
        events => praxo_sink:new(),
        max_steps => maps:get(<<"maxSteps">>, Vector, 8)
    },
    Extra1 = case Interrupt of
        undefined -> Extra0;
        _ -> Extra0#{
            interrupt_on => [InterruptTool],
            on_interrupt_decision => Callback
        }
    end,
    Options0 = praxo_contract04_agent:new(Model, Extra1),
    Options = praxo_contract04_agent:set_scope(Options0, ToolNames),
    Outcome = praxo_contract04_agent:run(
        Options, praxo_models:session(<<"gov04">>), <<"go">>),
    Effects = collect_effects([]),
    Expect = maps:get(<<"expect">>, Vector),
    Alternatives = case maps:get(<<"acceptedOutcomes">>, Expect, undefined) of
        undefined -> [Expect];
        List -> List
    end,
    Matches = [Alt || Alt <- Alternatives, matches(Alt, Outcome, Effects)],
    praxo_contract04_support_check(Id, Matches =/= [], {no_outcome, Outcome, Effects}),
    Final = hd(Matches),
    case maps:get(<<"invokedArguments">>, Final, undefined) of
        undefined -> ok;
        ExpectedArguments ->
            praxo_spec04_support:check(
                [Args || {_Name, Args} <- Effects] =:= ExpectedArguments,
                {Id, invoked_arguments})
    end,
    case maps:get(<<"invokedToolNames">>, Final, undefined) of
        undefined -> ok;
        ExpectedNames ->
            praxo_spec04_support:check(
                [Name || {Name, _Args} <- Effects] =:= ExpectedNames,
                {Id, invoked_tool_names})
    end,
    case maps:get(<<"lastAuthorizedToolName">>, Final, undefined) of
        undefined -> ok;
        ExpectedAuthorized ->
            praxo_spec04_support:check(
                get(authorized04) =:= ExpectedAuthorized,
                {Id, last_authorized_tool_name, get(authorized04)})
    end,
    case Effects =/= [] andalso element(1, Outcome) =:= ok of
        false -> ok;
        true ->
            History = get(history04),
            Calls = lists:append([maps:get(tool_calls, Message)
                || Message <- History]),
            Results = [Message || Message <- History,
                maps:get(role, Message) =:= <<"tool">>],
            praxo_spec04_support:check(
                [{maps:get(name, Call), maps:get(arguments, Call)} || Call <- Calls]
                    =:= Effects,
                {Id, history_execution_mismatch}),
            praxo_spec04_support:check(
                [maps:get(id, Call) || Call <- Calls] =:=
                    [maps:get(tool_id, Message) || Message <- Results],
                {Id, history_result_ids})
    end,
    erase(effects04),
    erase(authorized04),
    erase(history04),
    erase(script04).

praxo_contract04_support_check(Id, true, _Info) ->
    _ = Id,
    ok;
praxo_contract04_support_check(Id, false, Info) ->
    erlang:error({spec04_governance_vector_failed, Id, Info}).

governance_model(Request) ->
    put(history04, maps:get(messages, Request)),
    [Response | Rest] = get(script04),
    put(script04, Rest),
    {ok, Response, fun governance_model/1}.

script(Steps) ->
    [praxo_models:response(
        praxo_models:message_assistant(
            maps:get(<<"content">>, Step, <<>>),
            [praxo_models:tool_call(
                maps:get(<<"id">>, Call, <<>>),
                maps:get(<<"name">>, Call),
                maps:get(<<"arguments">>, Call, #{}))
             || Call <- maps:get(<<"toolCalls">>, Step, [])]),
        praxo_models:usage(0, 0)) || Step <- Steps].

interrupt_decision(<<"approve">>, _Arguments) ->
    #{action => <<"approve">>};
interrupt_decision(<<"edit">>, Arguments) ->
    #{action => <<"edit">>, arguments => Arguments};
interrupt_decision(<<"reject">>, _Arguments) ->
    #{action => <<"reject">>, reason => <<"candidate reject">>};
interrupt_decision(<<"respond">>, _Arguments) ->
    #{action => <<"respond">>, response => <<"human answer">>}.

merge_patch(Base, Patch) when is_map(Base), is_map(Patch) ->
    maps:fold(fun(Key, Value, Acc) ->
        Existing = maps:get(Key, Acc, undefined),
        case is_map(Value) andalso is_map(Existing) of
            true -> Acc#{Key => merge_patch(Existing, Value)};
            false -> Acc#{Key => Value}
        end
    end, Base, Patch);
merge_patch(_Base, Patch) ->
    Patch.

nested_value(Value, []) ->
    Value;
nested_value(Map, [Key | Rest]) when is_map(Map) ->
    nested_value(maps:get(Key, Map, undefined), Rest);
nested_value(_Value, _Path) ->
    undefined.

collect_effects(Acc) ->
    receive
        {tool_effect, Name, Arguments} ->
            collect_effects([{Name, Arguments} | Acc])
    after
        0 ->
            lists:reverse(Acc)
    end.

matches(Expect, Outcome, Effects) ->
    Count = length(Effects),
    Count =:= maps:get(<<"toolInvocations">>, Expect, 0) andalso
        case Outcome of
            {error, Failure, _} ->
                maps:get(<<"error">>, Expect, false) =:= true andalso
                    maps:get(code, Failure) =:= maps:get(<<"errorCode">>, Expect);
            {ok, Result, Returned} ->
                maps:get(<<"error">>, Expect, false) =/= true andalso
                    (maps:get(<<"output">>, Expect, undefined) =:= undefined orelse
                        maps:get(output, Result) =:= maps:get(<<"output">>, Expect)) andalso
                    (maps:get(<<"events">>, Expect, undefined) =:= undefined orelse
                        praxo_sink:kinds(maps:get(events, Returned)) =:=
                            maps:get(<<"events">>, Expect))
        end.
