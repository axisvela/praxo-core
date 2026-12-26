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
    <<"0.24.0">>.

target_spec_version() ->
    <<"0.3.0">>.

released_spec_version() ->
    <<"0.4.0">>.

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
                    Secondary = praxo_candidate_runner:secondary_errors(Ref),
                    praxo_candidate_runner:clear(Ref),
                    Returned1 = attach_secondary_list(Returned, Secondary),
                    Returned2 = record_candidate_outcome(
                        Effective, Returned1, <<"succeeded">>, <<"OK">>),
                    {ok, Result, Returned2};
                {error, Code, Returned} ->
                    Failure0 = praxo_candidate_runner:failure_from(Key, Code),
                    Secondary = praxo_candidate_runner:secondary_errors(Ref) ++
                        praxo_execution:secondary_errors(Returned),
                    praxo_candidate_runner:clear(Ref),
                    Failure1 = attach_secondary_list(Failure0, Secondary),
                    Failure2 = record_candidate_failure_outcome(
                        Effective, Returned, Failure1),
                    {error, Failure2, Returned}
            catch
                throw:{praxo_candidate_abort, Ref} ->
                    Failure0 = praxo_candidate_runner:failure_from(Key, aborted),
                    Secondary = praxo_candidate_runner:secondary_errors(Ref),
                    praxo_candidate_runner:clear(Ref),
                    Failure1 = attach_secondary_list(Failure0, Secondary),
                    Failure2 = record_candidate_failure_outcome(
                        Effective, Effective, Failure1),
                    {error, Failure2, Effective};
                Class:Reason:Stack ->
                    Failure0 =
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
                    Secondary = praxo_candidate_runner:secondary_errors(Ref),
                    praxo_candidate_runner:clear(Ref),
                    Failure1 = attach_secondary_list(Failure0, Secondary),
                    Failure2 = record_candidate_failure_outcome(
                        Effective, Effective, Failure1),
                    {error, Failure2, Effective}
            end;
        {error, Failure} ->
            {error, Failure, Options0}
    end.

attach_secondary_list(Target, Items) ->
    lists:foldl(
        fun(Item, Acc) -> praxo_execution:attach_secondary(Acc, Item) end,
        Target,
        Items
    ).

record_candidate_outcome(Effective, Returned, State, Reason) ->
    case maps:get(outcome_ledger, Effective, undefined) of
        undefined ->
            Returned;
        Ledger ->
            Record = praxo_execution:outcome_record(
                candidate_run_id(Returned),
                maps:get(session_id, Effective, <<>>),
                State,
                Reason
            ),
            case praxo_execution:record_outcome(Ledger, Record) of
                ok ->
                    Returned;
                {error, LedgerError} ->
                    praxo_execution:attach_secondary(
                        Returned, {outcome_ledger_failed, LedgerError})
            end
    end.

record_candidate_failure_outcome(Effective, Returned, Failure) ->
    {State, Reason} = outcome_from_failure(Failure),
    case maps:get(outcome_ledger, Effective, undefined) of
        undefined ->
            Failure;
        Ledger ->
            Record = praxo_execution:outcome_record(
                candidate_run_id(Returned),
                maps:get(session_id, Effective, <<>>),
                State,
                Reason
            ),
            case praxo_execution:record_outcome(Ledger, Record) of
                ok ->
                    Failure;
                {error, LedgerError} ->
                    praxo_execution:attach_secondary(
                        Failure, {outcome_ledger_failed, LedgerError})
            end
    end.

outcome_from_failure(#{code := <<"AGENT_CANCELLED">>}) ->
    {<<"cancelled">>, <<"AGENT_CANCELLED">>};
outcome_from_failure(#{code := Code}) when is_binary(Code), byte_size(Code) > 0 ->
    {<<"failed">>, Code};
outcome_from_failure(_Failure) ->
    {<<"failed">>, <<"EXECUTION_INTERNAL">>}.

candidate_run_id(Returned) when is_map(Returned) ->
    case maps:get(run_id, Returned, undefined) of
        RunId when is_binary(RunId), byte_size(RunId) > 0 ->
            RunId;
        _ ->
            fallback_run_id()
    end;
candidate_run_id(_Returned) ->
    fallback_run_id().

fallback_run_id() ->
    Nanos = erlang:system_time(nanosecond),
    Unique = erlang:unique_integer([positive, monotonic]),
    <<"run-", (integer_to_binary(Nanos))/binary, "-",
        (integer_to_binary(Unique))/binary>>.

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
