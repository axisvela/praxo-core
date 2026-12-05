-module(praxo_governance_candidate).
-export([run/0]).

run() ->
    Fixture = load_fixture(),
    Vectors = maps:get(<<"vectors">>, Fixture),
    Seams = maps:get(<<"seams">>, Fixture, #{}),
    Required = lists:usort(lists:filtermap(
        fun(Vector) ->
            case praxo_json:get_string(Vector, <<"requiresSeam">>) of
                undefined -> false;
                Seam -> {true, Seam}
            end
        end,
        Vectors
    )),
    lists:foreach(
        fun(Seam) ->
            true = maps:is_key(Seam, Seams),
            case supported_seam(Seam) of
                true -> ok;
                false -> true = seam_reason(Seam) =/= undefined
            end
        end,
        Required
    ),
    {Passed, Skipped} = lists:foldl(
        fun(Vector, {Passed0, Skipped0}) ->
            case skip_vector(Vector) of
                true -> {Passed0, Skipped0 + 1};
                false -> run_vector(Vector), {Passed0 + 1, Skipped0}
            end
        end,
        {0, 0},
        Vectors
    ),
    io:format("erlang governance candidate ok (~p, skipped ~p)~n", [Passed, Skipped]).

load_fixture() ->
    Candidates = [
        "../../internal/spec/testdata/governance-candidate.json",
        "internal/spec/testdata/governance-candidate.json"
    ],
    Path = hd([Candidate || Candidate <- Candidates, filelib:is_file(Candidate)]),
    {ok, Binary} = file:read_file(Path),
    {ok, Fixture} = praxo_json:parse(Binary),
    Fixture.

supported_seam(_Seam) -> false.

seam_reason(<<"on-tool-call">>) ->
    <<"erlang has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization">>;
seam_reason(_Seam) ->
    undefined.

skip_vector(Vector) ->
    case praxo_json:get_string(Vector, <<"requiresSeam">>) of
        undefined -> false;
        Seam -> not supported_seam(Seam)
    end.

run_vector(Vector) ->
    Id = praxo_json:get_string(Vector, <<"id">>),
    ToolNames = praxo_json:get_array(Vector, <<"tools">>),
    Tools = [
        praxo_agent:new_tool(Name, Name, fun(Arguments) ->
            self() ! {invoked, Name, Arguments},
            Arguments
        end)
     || Name <- ToolNames
    ],
    Responses = [script_response(Step) || Step <- praxo_json:get_array(Vector, <<"script">>)],
    Model = praxo_agent:scripted_model(Responses),
    Base = praxo_agent:new_agent_options(Model),
    Options0 = Base#{
        tools => Tools,
        policy => candidate_policy(praxo_json:get_object(Vector, <<"policy">>)),
        middleware => candidate_middleware(praxo_json:get(Vector, <<"beforeToolPatch">>)),
        events => praxo_sink:new(),
        max_steps => praxo_json:get_int(Vector, <<"maxSteps">>, 8)
    },
    Options = apply_interrupt(Options0, Vector, ToolNames),
    Outcome = praxo_agent:run_agent(Options, praxo_models:session(<<"s1">>), <<"go">>),
    check_expectations(Id, praxo_json:get_object(Vector, <<"expect">>), Outcome).

script_response(Step) ->
    Calls = [
        praxo_models:tool_call(
            default_binary(praxo_json:get_string(Call, <<"id">>), <<>>),
            praxo_json:get_string(Call, <<"name">>),
            praxo_json:get_object(Call, <<"arguments">>)
        )
     || Call <- praxo_json:get_array(Step, <<"toolCalls">>)
    ],
    Content = default_binary(praxo_json:get_string(Step, <<"content">>), <<>>),
    praxo_models:response(
        praxo_models:message_assistant(Content, Calls),
        praxo_models:usage(0, 0)
    ).

default_binary(undefined, Default) -> Default;
default_binary(Value, _Default) -> Value.

candidate_policy(Spec) ->
    AllowArgument = praxo_json:get_string(Spec, <<"allowArgument">>),
    AllowValues = praxo_json:get_array(Spec, <<"allowValues">>),
    DenyTools = praxo_json:get_array(Spec, <<"denyTools">>),
    fun(Action) ->
        case maps:get(kind, Action) of
            <<"model.generate">> ->
                #{allowed => true, reason => <<>>};
            <<"tool.invoke">> ->
                ToolName = maps:get(tool_name, Action, <<>>),
                Arguments = maps:get(arguments, Action, #{}),
                case lists:member(ToolName, DenyTools) of
                    true ->
                        #{allowed => false, reason => <<"candidate deny">>};
                    false ->
                        policy_value(AllowArgument, AllowValues, Arguments)
                end;
            _Other ->
                #{allowed => false, reason => <<"unsupported action">>}
        end
    end.

policy_value(undefined, _AllowValues, _Arguments) ->
    #{allowed => true, reason => <<>>};
policy_value(AllowArgument, AllowValues, Arguments) ->
    Value = maps:get(AllowArgument, Arguments, undefined),
    case lists:member(Value, AllowValues) of
        true -> #{allowed => true, reason => <<>>};
        false -> #{allowed => false, reason => <<"candidate value denied">>}
    end.

candidate_middleware(Patch) when is_map(Patch) ->
    [
        #{
            before_tool => fun(Call) ->
                Arguments = maps:get(arguments, Call, #{}),
                Call#{arguments => maps:merge(Arguments, Patch)}
            end
        }
    ];
candidate_middleware(_Other) ->
    [].

apply_interrupt(Options, Vector, ToolNames) ->
    case praxo_json:get_string(Vector, <<"interrupt">>) of
        undefined ->
            Options;
        Action ->
            ToolName =
                case praxo_json:get_string(Vector, <<"interruptTool">>) of
                    undefined -> hd(ToolNames);
                    Name -> Name
                end,
            Arguments = praxo_json:get_object(Vector, <<"interruptArguments">>),
            Options#{
                interrupt_on => [ToolName],
                on_interrupt_decision => fun(_Interrupt) ->
                    interrupt_decision(Action, Arguments)
                end
            }
    end.

interrupt_decision(<<"approve">>, _Arguments) ->
    #{action => <<"approve">>};
interrupt_decision(<<"edit">>, Arguments) ->
    #{action => <<"edit">>, arguments => Arguments};
interrupt_decision(<<"reject">>, _Arguments) ->
    #{action => <<"reject">>, reason => <<"candidate reject">>};
interrupt_decision(<<"respond">>, _Arguments) ->
    #{action => <<"respond">>, response => <<"human answer">>}.

check_expectations(Id, Expect, Outcome) ->
    case praxo_json:get_bool(Expect, <<"error">>, false) of
        true ->
            case Outcome of
                {error, Code, _Returned} ->
                    case praxo_json:get_string(Expect, <<"errorCode">>) of
                        undefined -> ok;
                        Expected -> true = (Code =:= Expected)
                    end;
                {ok, _Result, _Returned} ->
                    erlang:error({Id, expected_error})
            end;
        false ->
            case Outcome of
                {ok, Result, Returned} ->
                    check_success(Expect, Result, Returned);
                {error, Code, _Returned} ->
                    erlang:error({Id, unexpected_error, Code})
            end
    end.

check_success(Expect, Result, Returned) ->
    case praxo_json:get_string(Expect, <<"output">>) of
        undefined -> ok;
        Output -> true = (maps:get(output, Result) =:= Output)
    end,
    ExpectedCalls = praxo_json:get_int(Expect, <<"toolInvocations">>, 0),
    ActualCalls = lists:sum([maps:get(calls, Tool) || Tool <- maps:get(tools, Returned)]),
    true = (ActualCalls =:= ExpectedCalls),
    case praxo_json:get(Expect, <<"events">>) of
        Events when is_list(Events) ->
            true = (praxo_sink:kinds(maps:get(events, Returned)) =:= Events);
        _Other ->
            ok
    end.
