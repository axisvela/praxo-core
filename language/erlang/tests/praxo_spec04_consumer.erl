-module(praxo_spec04_consumer).

-export([run/0]).

run() ->
    Install = base_path(os:getenv("PRAXO_ARTIFACT_INSTALL")),
    praxo_spec04_support:check(
        praxo_models:spec_version() =:= <<"0.4.0">>, artifact_spec_version),
    praxo_spec04_support:check(
        praxo_models:sdk_version() =:= <<"0.24.0">>, artifact_version),
    praxo_spec04_support:check(
        praxo_contract04_agent:spec_version() =:= <<"0.4.0">>,
        artifact_agent_spec_version),
    praxo_spec04_support:check(
        praxo_contract04_agent:version() =:= <<"0.24.0">>,
        artifact_agent_version),
    praxo_spec04_support:check(
        praxo_candidate:version() =:= <<"0.24.0">>,
        artifact_candidate_version),
    praxo_spec04_support:check(
        praxo_candidate:target_spec_version() =:= <<"0.3.0">>,
        artifact_candidate_target),
    praxo_spec04_support:check(
        praxo_candidate:released_spec_version() =:= <<"0.4.0">>,
        artifact_candidate_released),
    Modules = [
        praxo_contract04_config,
        praxo_contract04_agent,
        praxo_contract04_assembly,
        praxo_contract04_delegation,
        praxo_contract04_delegation_agent,
        praxo_contract04_delegation_state,
        praxo_contract04_json,
        praxo_contract04_schema,
        praxo_portable_config
    ],
    lists:foreach(fun(Module) ->
        Beam = code:which(Module),
        praxo_spec04_support:check(
            is_list(Beam) andalso lists:prefix(Install, normalize(Beam)),
            {artifact_module_origin, Module, Beam}),
        Source = proplists:get_value(source, Module:module_info(compile)),
        praxo_spec04_support:check(
            is_list(Source) andalso lists:prefix(Install, normalize(Source)),
            {artifact_source_origin, Module, Source})
    end, Modules),
    allow_and_deny(),
    io:format("isolated artifact version/spec/origin and allow/deny passed~n").

allow_and_deny() ->
    Counter = praxo_spec04_support:counter_new(),
    Tool = praxo_agent:new_tool(<<"read">>, <<"read">>, fun(Arguments) ->
        praxo_spec04_support:counter_inc(Counter, tools),
        Arguments
    end),
    Model = praxo_agent:scripted_model([
        praxo_models:response(praxo_models:message_assistant(<<>>, [
            praxo_models:tool_call(<<"c">>, <<"read">>, #{})
        ])),
        praxo_models:response(praxo_models:message_assistant(<<"done">>))
    ]),
    Base = praxo_contract04_agent:set_scope(
        praxo_contract04_agent:new(Model, #{
            tools => [Tool],
            policy => fun praxo_spec04_support:allow/1
        }),
        [<<"read">>]),
    {ok, _, _} = praxo_contract04_agent:run(
        Base, praxo_models:session(<<"artifact">>), <<"go">>),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 1,
        artifact_allow_once),
    Denied = Base#{policy => fun praxo_spec04_support:deny_action/1},
    {error, Failure, _} = praxo_contract04_agent:run(
        Denied, praxo_models:session(<<"artifact-deny">>), <<"go">>),
    praxo_spec04_support:check(
        maps:get(code, Failure) =:= <<"AGENT_POLICY_DENIED">>,
        artifact_deny_code),
    praxo_spec04_support:check(
        praxo_spec04_support:counter_get(Counter, tools) =:= 1,
        artifact_deny_zero_effects).

base_path(false) ->
    erlang:error(missing_artifact_install);
base_path("") ->
    erlang:error(missing_artifact_install);
base_path(Value) ->
    ensure_slash(normalize(Value)).

ensure_slash(Path) ->
    case lists:reverse(Path) of
        "/" ++ _ -> Path;
        _ -> Path ++ "/"
    end.

normalize(Value) when is_binary(Value) ->
    normalize(binary_to_list(Value));
normalize(Value) when is_list(Value) ->
    Lower = string:lowercase(Value),
    [case C of $\\ -> $/; _ -> C end || C <- Lower];
normalize(Value) ->
    erlang:error({invalid_path, Value}).
