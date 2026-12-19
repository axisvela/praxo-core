-module(praxo_candidate).

-export([
    version/0,
    target_spec_version/0,
    released_spec_version/0,
    new_options/1,
    set_scope/2,
    allow_no_policy/2,
    allow_all_tools/2,
    all_registered_tools/1,
    model_middleware/2,
    on_tool_result/2,
    run/3,
    projection/1,
    effects/1,
    outcome/1,
    metric_labels/1,
    effect_certainties/0,
    execution_states/0
]).

version() ->
    <<"0.19.0">>.

target_spec_version() ->
    <<"0.3.0">>.

released_spec_version() ->
    <<"0.3.0">>.

model_middleware(Options, Middlewares) when is_map(Options), is_list(Middlewares) ->
    Options#{model_middleware => Middlewares}.

on_tool_result(Options, Handler) when is_map(Options) ->
    Options#{on_tool_result => Handler}.

effects(Args) ->
    praxo_candidate_errors:effects(Args).

outcome(Args) ->
    praxo_candidate_errors:outcome(Args).

metric_labels(Args) ->
    praxo_candidate_errors:metric_labels(Args).

effect_certainties() ->
    praxo_candidate_errors:effect_certainties().

execution_states() ->
    praxo_candidate_errors:execution_states().

new_options(Model) ->
    Base = praxo_agent:new_agent_options(Model),
    Base#{
        candidate => true,
        candidate_scope => undefined,
        candidate_tool_bindings => undefined,
        registered_snapshot => undefined,
        allow_no_policy => false,
        allow_all_tools => false
    }.

set_scope(Options, Scope) when is_map(Options) ->
    Options#{
        candidate_scope => Scope,
        candidate_tool_bindings => bind_tools(Options, Scope)
    }.

allow_no_policy(Options, Value) when is_map(Options) ->
    Options#{allow_no_policy => Value}.

allow_all_tools(Options, true) when is_map(Options) ->
    Names = praxo_candidate_runner:tool_names(Options),
    Options#{
        allow_all_tools => true,
        registered_snapshot => Names,
        candidate_tool_bindings => bind_tools(Options, Names)
    };
allow_all_tools(Options, Value) when is_map(Options) ->
    Options#{
        allow_all_tools => Value,
        registered_snapshot => undefined,
        candidate_tool_bindings => undefined
    }.

all_registered_tools(Options) when is_map(Options) ->
    Names = praxo_candidate_runner:tool_names(Options),
    Options#{
        candidate_scope => Names,
        registered_snapshot => Names,
        candidate_tool_bindings => bind_tools(Options, Names)
    }.

projection(Failure) ->
    praxo_candidate_errors:projection(Failure).

run(Options0, Session, Prompt) ->
    case prepare(Options0) of
        {ok, Ref, Effective} ->
            Key = praxo_candidate_runner:stash_key(Ref),
            put(Key, undefined),
            try praxo_agent:run_agent(Effective, Session, Prompt) of
                {ok, Result, Returned} ->
                    erase(Key),
                    {ok, Result, Returned};
                {error, Code, Returned} ->
                    Failure = praxo_candidate_runner:failure_from(Key, Code),
                    erase(Key),
                    {error, Failure, Returned}
            catch
                throw:{praxo_candidate_abort, Ref} ->
                    Failure = praxo_candidate_runner:failure_from(Key, aborted),
                    erase(Key),
                    {error, Failure, Effective};
                Class:Reason:Stack ->
                    Failure =
                        case get(Key) of
                            undefined ->
                                praxo_candidate_runner:classify_exception(
                                    Class,
                                    Reason,
                                    Stack,
                                    <<"run.execute">>
                                );
                            Existing ->
                                Existing
                        end,
                    erase(Key),
                    {error, Failure, Effective}
            end;
        {error, Failure} ->
            {error, Failure, Options0}
    end.

prepare(Source) when is_map(Source) ->
    case maps:get(candidate, Source, false) of
        true ->
            validate(Source);
        _ ->
            invalid(<<"AGENT_INVALID_OPTIONS">>, candidate_options_required)
    end;
prepare(_Other) ->
    invalid(<<"AGENT_INVALID_OPTIONS">>, candidate_options_required).

validate(Source) ->
    case maps:get(model, Source, undefined) of
        undefined ->
            invalid(<<"AGENT_MODEL_REQUIRED">>, model_required);
        _Model ->
            validate_flags(Source)
    end.

validate_flags(Source) ->
    Flags = [allow_no_policy, allow_all_tools, require_policy, require_tool_scope],
    Invalid = lists:any(
        fun(Key) -> not is_flag(maps:get(Key, Source, false)) end,
        Flags
    ),
    case Invalid of
        true ->
            invalid(<<"AGENT_INVALID_OPTIONS">>, flags_must_be_boolean);
        false ->
            case valid_scope(maps:get(candidate_scope, Source, undefined)) of
                false ->
                    invalid(<<"AGENT_INVALID_OPTIONS">>, scope_must_be_names);
                true ->
                    case is_list(maps:get(allowed_tools, Source, [])) of
                        false ->
                            invalid(<<"AGENT_INVALID_OPTIONS">>, legacy_scope_must_be_list);
                        true ->
                            validate_governance(Source)
                    end
            end
    end.

validate_governance(Source) ->
    Policy = maps:get(policy, Source, undefined),
    AllowNoPolicy = maps:get(allow_no_policy, Source, false),
    RequirePolicy = maps:get(require_policy, Source, false),
    Scope = maps:get(candidate_scope, Source, undefined),
    AllowAll = maps:get(allow_all_tools, Source, false),
    RequireScope = maps:get(require_tool_scope, Source, false),
    if
        Policy =:= undefined andalso (not AllowNoPolicy orelse RequirePolicy) ->
            invalid(<<"AGENT_POLICY_REQUIRED">>, policy_required);
        Scope =:= undefined andalso (not AllowAll orelse RequireScope) ->
            invalid(<<"AGENT_TOOL_SCOPE_REQUIRED">>, scope_required);
        AllowAll andalso Scope =/= undefined ->
            invalid(<<"AGENT_INVALID_OPTIONS">>, scope_conflicts_with_all_tools);
        true ->
            praxo_candidate_runner:build(Source)
    end.

invalid(Code, Cause) ->
    {error, praxo_candidate_errors:failure(Code, <<"configuration">>, <<"run.validate">>, Cause)}.

is_flag(true) -> true;
is_flag(false) -> true;
is_flag(_) -> false.

valid_scope(undefined) ->
    true;
valid_scope(Scope) when is_list(Scope) ->
    lists:all(
        fun(Name) -> is_binary(Name) andalso byte_size(Name) > 0 end,
        Scope
    );
valid_scope(_) ->
    false.

bind_tools(Options, Names) when is_map(Options), is_list(Names) ->
    bind_tool_list(maps:get(tools, Options, []), Names);
bind_tools(_Options, _Names) ->
    #{}.

bind_tool_list(Tools, Names) when is_list(Tools) ->
    Wanted = maps:from_list([{Name, true} || Name <- Names]),
    lists:foldl(
        fun(Tool, Acc) when is_map(Tool) ->
                Name = maps:get(name, Tool, undefined),
                case maps:is_key(Name, Wanted) andalso not maps:is_key(Name, Acc) of
                    true -> Acc#{Name => Tool};
                    false -> Acc
                end;
           (_Tool, Acc) ->
                Acc
        end,
        #{},
        Tools
    );
bind_tool_list(_Tools, _Names) ->
    #{}.
