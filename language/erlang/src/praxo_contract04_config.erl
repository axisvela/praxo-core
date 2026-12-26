-module(praxo_contract04_config).

-export([load/2, load/3, validate/2]).

validate(Raw, AllowNoPolicy) ->
    case praxo_contract04_json:parse_document(Raw) of
        {error, Code, Message} ->
            [diag(<<"parse">>, Code, [], Message)];
        {ok, Document} ->
            praxo_contract04_schema:validate(Document, AllowNoPolicy)
    end.

load(Raw, Host) ->
    load(Raw, Host, #{}).

load(Raw, Host, Options) when is_map(Host), is_map(Options) ->
    case praxo_contract04_json:parse_document(Raw) of
        {error, Code, Message} ->
            failure(<<"parse">>, Code, [], Message);
        {ok, Document} ->
            AllowNoPolicy = maps:get(allow_no_policy, Options, false),
            case praxo_contract04_schema:validate(Document, AllowNoPolicy) of
                [_ | _] = Diagnostics ->
                    {error, Diagnostics};
                [] ->
                    Installed = maps:get(installed_contract, Options, <<"0.4.0">>),
                    Contract = maps:get(<<"contractVersion">>, Document, undefined),
                    case Contract =:= <<"0.4.0">> andalso Installed =:= <<"0.4.0">> of
                        false ->
                            failure(<<"semantics">>, <<"CONFIG_CONTRACT_UNSUPPORTED">>,
                                [<<"contractVersion">>],
                                <<"execution contract is not supported by this implementation">>);
                        true ->
                            try preflight(Document, Host, Options) of
                                {ok, Handle, Report} -> {ok, Handle, Report};
                                {error, Diagnostics} -> {error, Diagnostics}
                            catch
                                throw:{config_error, Stage, Code, Path, Message} ->
                                    failure(Stage, Code, Path, Message);
                                _:_ ->
                                    failure(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>, [],
                                        <<"host binding failed">>)
                            end
                    end
            end
    end;
load(_Raw, _Host, _Options) ->
    failure(<<"semantics">>, <<"CONFIG_BINDING_UNRESOLVED">>, [],
        <<"host is required">>).

preflight(Document, Host, Options) ->
    Agent = maps:get(<<"agent">>, Document),
    Capabilities = maps:get(<<"requirements">>, Agent, []),
    SupportsCapability = maps:get(supports_capability, Host, fun(_) -> false end),
    case lists:all(fun(Requirement) ->
        SupportsCapability(Requirement) =:= true
    end, Capabilities) of
        false ->
            throw_error(<<"semantics">>, <<"CONFIG_CAPABILITY_UNSUPPORTED">>,
                [<<"agent">>, <<"requirements">>],
                <<"mandatory capability is not supported">>);
        true ->
            ok
    end,
    {Servers, SkippedServers} = resolve_servers(
        maps:get(<<"mcpServers">>, Document, []), Host),
    {ExtensionPlan, SkippedExtensions} = plan_extensions(
        maps:get(<<"extensions">>, Document, []), Host),
    Tools = resolve_tools(maps:get(<<"tools">>, Agent, []), Host),
    Governance = maps:get(<<"governance">>, Agent),
    Policy = resolve_policy(Governance, Host),
    MaxSteps = case maps:get(<<"limits">>, Agent, undefined) of
        Limits when is_map(Limits) -> maps:get(<<"maxSteps">>, Limits, 8);
        _ -> 8
    end,
    Ceiling = maps:get(max_steps_ceiling, Options, 2147483647),
    case MaxSteps > Ceiling of
        true ->
            throw_error(<<"semantics">>, <<"CONFIG_LIMIT_EXCEEDS_CEILING">>,
                [<<"agent">>, <<"limits">>, <<"maxSteps">>],
                <<"maxSteps exceeds the host ceiling">>);
        false ->
            ok
    end,
    ModelSpec = maps:get(<<"model">>, Agent),
    Model = resolve_model(Host, maps:get(<<"adapter">>, ModelSpec),
        maps:get(<<"model">>, ModelSpec)),
    ScopeSpec = maps:get(<<"toolScope">>, Governance),
    DeclaredNames = [maps:get(<<"name">>, Tool) || Tool <- maps:get(<<"tools">>, Agent, [])],
    ScopeNames = case maps:get(<<"mode">>, ScopeSpec) of
        <<"none">> -> [];
        <<"named">> -> maps:get(<<"names">>, ScopeSpec);
        <<"all-registered">> -> DeclaredNames
    end,
    Base0 = praxo_candidate:new_options(Model),
    Base1 = Base0#{tools => Tools, policy => Policy},
    Base2 = praxo_candidate:set_scope(Base1, ScopeNames),
    Base3 = praxo_candidate:allow_no_policy(Base2, Policy =:= undefined),
    Effective = Base3#{max_steps => MaxSteps},
    Timeout = maps:get(cleanup_timeout_ms, Options, 2000),
    ReportBase = #{
        mcp_servers => [maps:get(id, Server) || Server <- Servers],
        skipped_mcp_servers => SkippedServers,
        skipped_extensions => SkippedExtensions
    },
    activate(Servers, ExtensionPlan, Effective, Timeout, ReportBase).

resolve_servers(Servers, Host) ->
    Resolver = maps:get(mcp_server, Host, fun(_Id, _Binding) -> undefined end),
    {Found, Skipped} = lists:foldl(fun(Server, {FoundAcc, SkippedAcc}) ->
        Id = maps:get(<<"id">>, Server),
        Binding = maps:get(<<"binding">>, Server),
        Required = maps:get(<<"required">>, Server, true),
        Instance = try Resolver(Id, Binding) catch _:_ -> error end,
        case Instance of
            undefined ->
                absent_server(Required, Id, FoundAcc, SkippedAcc);
            nil ->
                absent_server(Required, Id, FoundAcc, SkippedAcc);
            error ->
                throw_error(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                    [<<"mcpServers">>], <<"MCP server binding is not supplied by the host">>);
            _ when is_map(Instance) ->
                InstanceId = maps:get(id, Instance, undefined),
                InstanceBinding = maps:get(binding, Instance, undefined),
                Supplied = maps:get(capabilities, Instance, []),
                Requested = maps:get(<<"capabilities">>, Server, []),
                case InstanceId =:= Id andalso InstanceBinding =:= Binding andalso
                    is_list(Supplied) andalso
                    lists:all(fun(Cap) -> lists:member(Cap, Supplied) end, Requested) of
                    true ->
                        {FoundAcc ++ [Instance], SkippedAcc};
                    false ->
                        throw_error(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                            [<<"mcpServers">>, Id], <<"MCP server binding does not match">>)
                end;
            _ ->
                throw_error(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                    [<<"mcpServers">>, Id], <<"MCP server binding is invalid">>)
        end
    end, {[], []}, Servers),
    {Found, Skipped}.

absent_server(true, Id, _FoundAcc, _SkippedAcc) ->
    throw_error(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
        [<<"mcpServers">>, Id], <<"MCP server binding is not supplied by the host">>);
absent_server(false, Id, FoundAcc, SkippedAcc) ->
    {FoundAcc, SkippedAcc ++ [Id]}.

plan_extensions(Extensions, Host) ->
    Supports = maps:get(supports_extension, Host, fun(_) -> false end),
    ExtensionFun = maps:get(extension, Host, fun(_Id, _Config) -> ok end),
    {Plan, Skipped} = lists:foldl(fun(Extension, {PlanAcc, SkippedAcc}) ->
        Id = maps:get(<<"id">>, Extension),
        Config = maps:get(<<"config">>, Extension, #{}),
        Required = maps:get(<<"required">>, Extension, true),
        case Supports(Id) =:= true of
            true ->
                {PlanAcc ++ [{Id, Config, ExtensionFun}], SkippedAcc};
            false ->
                case Required of
                    true ->
                        throw_error(<<"semantics">>, <<"CONFIG_EXTENSION_UNSUPPORTED">>,
                            [<<"extensions">>],
                            <<"required extension is not supported">>);
                    false ->
                        {PlanAcc, SkippedAcc ++ [Id]}
                end
        end
    end, {[], []}, Extensions),
    {Plan, Skipped}.

resolve_tools(Tools, Host) ->
    Resolver = maps:get(tool, Host, fun(_Name, _Binding) -> undefined end),
    lists:map(fun(Item) ->
        Name = maps:get(<<"name">>, Item),
        Binding = maps:get(<<"binding">>, Item),
        Tool = try Resolver(Name, Binding) catch _:_ -> undefined end,
        case is_map(Tool) andalso maps:get(name, Tool, undefined) =:= Name of
            true ->
                Tool;
            false ->
                throw_error(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                    [<<"agent">>, <<"tools">>],
                    <<"declared tool binding is not supplied by the host">>)
        end
    end, Tools).

resolve_policy(Governance, Host) ->
    case maps:get(<<"policy">>, Governance, undefined) of
        undefined ->
            undefined;
        #{<<"mode">> := <<"none">>} ->
            undefined;
        #{<<"binding">> := Binding} ->
            Resolver = maps:get(policy, Host, fun(_) -> undefined end),
            Policy = try Resolver(Binding) catch _:_ -> undefined end,
            case is_function(Policy, 1) of
                true ->
                    Policy;
                false ->
                    throw_error(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                        [<<"agent">>, <<"governance">>, <<"policy">>],
                        <<"policy binding is not supplied by the host">>)
            end
    end.

resolve_model(Host, Adapter, Name) ->
    Resolver = maps:get(model, Host, fun(_Adapter, _Name) -> undefined end),
    Model = try Resolver(Adapter, Name) catch _:_ -> undefined end,
    case Model =:= undefined orelse Model =:= nil of
        true ->
            throw_error(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                [<<"agent">>, <<"model">>],
                <<"model binding is not supplied by the host">>);
        false ->
            Model
    end.

activate(Servers, ExtensionPlan, Effective, Timeout, ReportBase) ->
    case open_servers(Servers, [], Timeout) of
        {ok, Leases} ->
            case run_extensions(ExtensionPlan) of
                ok ->
                    Report = ReportBase#{extensions => [Id || {Id, _, _} <- ExtensionPlan]},
                    {ok, Handle} = praxo_contract04_assembly:start(
                        Effective, Leases, Report, Timeout),
                    {ok, Handle, Report};
                error ->
                    praxo_contract04_assembly:cleanup(Leases, Timeout),
                    failure(<<"semantics">>, <<"CONFIG_EXTENSION_UNRESOLVED">>,
                        [<<"extensions">>], <<"extension activation failed">>)
            end;
        {error, Diagnostics} ->
            {error, Diagnostics}
    end.

open_servers([], Acc, _Timeout) ->
    {ok, lists:reverse(Acc)};
open_servers([Server | Rest], Acc, Timeout) ->
    Result = try open_lease(Server) catch _:_ -> error end,
    case Result of
        Lease when is_map(Lease) ->
            open_servers(Rest, [Lease | Acc], Timeout);
        _ ->
            praxo_contract04_assembly:cleanup(lists:reverse(Acc), Timeout),
            {error, [diag(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                [<<"mcpServers">>], <<"MCP transport could not be opened">>)]}
    end.

open_lease(Server) ->
    case maps:get(open, Server, undefined) of
        undefined ->
            #{owned => false};
        Fun when is_function(Fun, 0) ->
            Lease = Fun(),
            case is_map(Lease) of
                true -> Lease;
                false -> error
            end;
        _ ->
            error
    end.

run_extensions([]) ->
    ok;
run_extensions([{Id, Config, Fun} | Rest]) ->
    Result = try Fun(Id, Config) catch _:_ -> error end,
    case Result of
        {error, _} -> error;
        error -> error;
        _ -> run_extensions(Rest)
    end.

failure(Stage, Code, Path, Message) ->
    {error, [diag(Stage, Code, Path, Message)]}.

throw_error(Stage, Code, Path, Message) ->
    throw({config_error, Stage, Code, Path, Message}).

diag(Stage, Code, Path, Message) ->
    praxo_contract04_schema:diag(Stage, Code, Path, Message).
