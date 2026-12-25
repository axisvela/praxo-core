-module(praxo_spec04_config).

-export([run/0, host/0, host/1]).

run() ->
    manifest(),
    scenarios(),
    legacy(),
    strict_edges(),
    io:format("spec04 config manifest=40 cases=8 passed; "
        "legacy 0.4 rejection passed~n").

host() ->
    host(#{}).

host(Overrides) ->
    maps:merge(#{
        model => fun(_Adapter, _Name) -> praxo_agent:static_model(<<"done">>) end,
        tool => fun(Name, _Binding) ->
            praxo_agent:new_tool(Name, Name, fun(Arguments) -> Arguments end)
        end,
        policy => fun(_Binding) -> fun praxo_spec04_support:allow/1 end,
        supports_capability => fun(_) -> true end,
        supports_extension => fun(_) -> true end,
        extension => fun(_Id, _Config) -> ok end,
        mcp_server => fun(Id, Binding) ->
            #{id => Id, binding => Binding,
              capabilities => [<<"tools.list">>, <<"tools.call">>, <<"tools.read">>]}
        end
    }, Overrides).

manifest() ->
    Manifest = praxo_spec04_support:fixture("config-manifest.json"),
    Cases = maps:get(<<"cases">>, Manifest),
    praxo_spec04_support:check(length(Cases) =:= 40, config_manifest_cardinality),
    PortableRoot = filename:join([praxo_spec04_support:root(), "portable-config"]),
    lists:foreach(fun(Case) ->
        Source = filename:join([PortableRoot, binary_to_list(maps:get(<<"source">>, Case))]),
        SourceDir = filename:dirname(Source),
        File = maps:get(<<"file">>, Case),
        CandidateA = filename:join([SourceDir, binary_to_list(File)]),
        Path = case filelib:is_file(CandidateA) of
            true -> CandidateA;
            false -> filename:join([PortableRoot, binary_to_list(File)])
        end,
        Raw0 = praxo_spec04_support:read(Path),
        Raw = binary:replace(Raw0, <<"\"contractVersion\": \"0.3.0\"">>,
            <<"\"contractVersion\": \"0.4.0\"">>, [global]),
        Allow = maps:get(<<"hostAllowNoPolicy">>, Case, false),
        Outcome = praxo_contract04_config:load(Raw, host(), #{allow_no_policy => Allow}),
        Valid = maps:get(<<"valid">>, Case),
        case Outcome of
            {ok, Handle, _Report} ->
                praxo_spec04_support:check(Valid =:= true, {unexpected_valid, File}),
                smoke(praxo_contract04_assembly:options(Handle)),
                ok = praxo_contract04_assembly:release(Handle);
            {error, Diagnostics} ->
                praxo_spec04_support:check(Valid =:= false,
                    {unexpected_invalid, File, Diagnostics}),
                Pairs = [{maps:get(stage, D), maps:get(code, D)} || D <- Diagnostics],
                lists:foreach(fun(Expected) ->
                    Pair = {maps:get(<<"stage">>, Expected), maps:get(<<"code">>, Expected)},
                    praxo_spec04_support:check(lists:member(Pair, Pairs),
                        {missing_diagnostic, File, Pair, Pairs})
                end, maps:get(<<"expect">>, Case, []))
        end
    end, Cases).

smoke(Options) ->
    {ok, _Result, _} = praxo_contract04_agent:run(
        Options, praxo_models:session(<<"cfg">>), <<"go">>),
    Bindings = maps:get(candidate_tool_bindings, Options, #{}),
    case maps:size(Bindings) > 0 of
        false ->
            ok;
        true ->
            {Name, _Tool} = hd(maps:to_list(Bindings)),
            Counter = praxo_spec04_support:counter_new(),
            WrappedTools = [wrap_tool(Tool, Counter) || Tool <- maps:get(tools, Options, [])],
            WrappedBindings = maps:from_list([{maps:get(name, Tool), Tool}
                || Tool <- WrappedTools]),
            Model = praxo_agent:scripted_model([
                praxo_models:response(praxo_models:message_assistant(<<>>, [
                    praxo_models:tool_call(<<"c">>, Name, #{})
                ])),
                praxo_models:response(praxo_models:message_assistant(<<"done">>))
            ]),
            Base = Options#{
                model => Model,
                tools => WrappedTools,
                candidate_tool_bindings => WrappedBindings
            },
            {ok, _, _} = praxo_contract04_agent:run(
                Base, praxo_models:session(<<"cfg">>), <<"go">>),
            praxo_spec04_support:check(
                praxo_spec04_support:counter_get(Counter, tools) =:= 1,
                config_allow_once),
            Denied = Base#{policy => fun praxo_spec04_support:deny_action/1},
            {error, _, _} = praxo_contract04_agent:run(
                Denied, praxo_models:session(<<"cfg">>), <<"go">>),
            praxo_spec04_support:check(
                praxo_spec04_support:counter_get(Counter, tools) =:= 1,
                config_deny_zero_effects)
    end.

wrap_tool(Tool, Counter) when is_map(Tool) ->
    case maps:get(invoke, Tool, undefined) of
        Fun when is_function(Fun, 1) ->
            Tool#{invoke => fun(Arguments) ->
                praxo_spec04_support:counter_inc(Counter, tools),
                Fun(Arguments)
            end};
        _ ->
            Tool
    end;
wrap_tool(Tool, _Counter) ->
    Tool.

scenarios() ->
    Fixture = praxo_spec04_support:fixture("configuration.json"),
    Document0 = maps:get(<<"document">>, Fixture),
    Binding0 = maps:get(<<"binding">>, Fixture),
    Cases = maps:get(<<"cases">>, Fixture),
    praxo_spec04_support:check(length(Cases) =:= 8, config_cases_cardinality),
    [Server0] = maps:get(<<"mcpServers">>, Document0),
    lists:foreach(fun(Case) ->
        Server1 = case maps:find(<<"required">>, Case) of
            {ok, Required} -> Server0#{<<"required">> => Required};
            error -> Server0
        end,
        Server = case maps:find(<<"inlineCommand">>, Case) of
            {ok, Command} -> Server1#{<<"command">> => Command};
            error -> Server1
        end,
        Document = Document0#{<<"mcpServers">> => [Server]},
        Binding = case maps:get(<<"bindings">>, Case) of
            <<"absent">> ->
                undefined;
            <<"mismatched">> ->
                Binding0#{binding => <<"mcp.other.v1">>};
            <<"missing-capability">> ->
                Binding0#{capabilities => [<<"tools.list">>]};
            _ ->
                #{id => maps:get(<<"id">>, Binding0),
                  binding => maps:get(<<"binding">>, Binding0),
                  capabilities => maps:get(<<"capabilities">>, Binding0)}
        end,
        HostCapabilities = maps:get(<<"hostCapabilities">>, Case,
            [<<"final-tool-reauthorization">>]),
        Host = host(#{
            mcp_server => fun(_Id, _BindingName) -> Binding end,
            supports_capability => fun(Requirement) ->
                lists:member(Requirement, HostCapabilities)
            end
        }),
        Installed = maps:get(<<"installedContract">>, Case, <<"0.4.0">>),
        Raw = praxo_json:encode(Document),
        Actual = case praxo_contract04_config:load(Raw, Host,
            #{installed_contract => Installed}) of
            {ok, Handle, Report} ->
                ok = praxo_contract04_assembly:release(Handle),
                #{
                    <<"decision">> => <<"accepted">>,
                    <<"skipped">> => maps:get(skipped_mcp_servers, Report)
                };
            {error, [Diagnostic | _]} ->
                Decision = case maps:get(stage, Diagnostic) of
                    <<"schema">> -> <<"schema-denied">>;
                    <<"parse">> -> <<"schema-denied">>;
                    _ ->
                        case maps:get(code, Diagnostic) of
                            <<"CONFIG_CONTRACT_UNSUPPORTED">> -> <<"contract-denied">>;
                            <<"CONFIG_CAPABILITY_UNSUPPORTED">> -> <<"capability-denied">>;
                            _ -> <<"binding-denied">>
                        end
                end,
                #{<<"decision">> => Decision, <<"skipped">> => []}
        end,
        Expect = maps:get(<<"expect">>, Case),
        praxo_spec04_support:check(
            maps:get(<<"decision">>, Actual) =:= maps:get(<<"decision">>, Expect) andalso
                maps:get(<<"skipped">>, Actual) =:= maps:get(<<"skipped">>, Expect),
            {config_scenario, maps:get(<<"id">>, Case), actual_was, Actual})
    end, Cases).

legacy() ->
    Fixture = praxo_spec04_support:fixture("configuration.json"),
    Document = maps:get(<<"document">>, Fixture),
    Raw = praxo_json:encode(Document),
    Host = host(),
    {error, Diagnostics} = praxo_portable_config:load(Raw, Host),
    Codes = [maps:get(code, D) || D <- Diagnostics],
    praxo_spec04_support:check(
        lists:member(<<"CONFIG_CONTRACT_UNSUPPORTED">>, Codes),
        legacy_loader_rejects_040),
    OldDocument = maps:remove(<<"mcpServers">>,
        Document#{<<"contractVersion">> => <<"0.3.0">>}),
    OldRaw = praxo_json:encode(OldDocument),
    {ok, _Options, _Report} = praxo_portable_config:load(OldRaw, Host),
    ok.

strict_edges() ->
    Document = maps:get(<<"document">>, praxo_spec04_support:fixture("configuration.json")),
    lists:foreach(fun(Value) ->
        Bad = Document#{
            <<"agent">> => (maps:get(<<"agent">>, Document))#{
                <<"limits">> => #{<<"maxSteps">> => Value}
            }
        },
        {error, Diagnostics} = praxo_contract04_config:load(
            praxo_json:encode(Bad), host()),
        Codes = [maps:get(code, D) || D <- Diagnostics],
        praxo_spec04_support:check(
            lists:member(<<"CONFIG_SCHEMA_INVALID">>, Codes),
            {max_steps_edge, Value})
    end, [true, false, 0, -1, 1.5, 2147483648]),
    Encoded = praxo_json:encode(Document),
    Trimmed = binary:part(Encoded, 0, byte_size(Encoded) - 1),
    lists:foreach(fun(Value) ->
        Raw = <<Trimmed/binary,
            ",\"extensions\":[{\"id\":\"host.audit.v1\",",
            "\"config\":{\"nested\":[", Value/binary, "]}}]}">>,
        {error, [Diagnostic]} = praxo_contract04_config:load(Raw, host()),
        praxo_spec04_support:check(
            maps:get(stage, Diagnostic) =:= <<"parse">> andalso
                maps:get(code, Diagnostic) =:= <<"CONFIG_JSON_INVALID">>,
            {nested_nonfinite, Value})
    end, [<<"NaN">>, <<"Infinity">>, <<"-Infinity">>, <<"1e99999">>]),
    lists:foreach(fun(Raw) ->
        {error, <<"CONFIG_JSON_INVALID">>, _} =
            praxo_contract04_json:parse_document(Raw)
    end, [
        <<"{\"a\":\"\\u+001\"}">>,
        <<"{\"a\":\"\\uD800x\"}">>,
        <<"{\"a\":1,}">>,
        <<"{\"a\":[1,]}">>
    ]),
    TooLarge = binary:copy(<<" ">>, 1048577),
    {error, <<"CONFIG_JSON_TOO_LARGE">>, _} =
        praxo_contract04_json:parse_document(TooLarge),
    Deep = <<(binary:copy(<<"[">>, 70))/binary, "0",
        (binary:copy(<<"]">>, 70))/binary>>,
    {error, <<"CONFIG_JSON_TOO_DEEP">>, _} =
        praxo_contract04_json:parse_document(Deep),
    io:format("spec04 strict input edge checks=16 passed~n").
