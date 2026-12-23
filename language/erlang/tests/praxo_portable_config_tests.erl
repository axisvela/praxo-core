-module(praxo_portable_config_tests).

-export([run/0]).

-define(ROOT, "../../spec/proposals/portable-config").

run() ->
    manifest_tests(),
    tool_loop_tests(),
    policy_denial_tests(),
    extension_tests(),
    mcp_binding_tests(),
    input_limit_tests(),
    io:format("erlang portable config tests passed~n").

check(true, _Label) -> ok;
check(false, Label) -> erlang:error({portable_config_check_failed, Label}).

read(Path) ->
    {ok, Data} = file:read_file(Path),
    Data.

tool_request(Name) ->
    praxo_models:response(
        praxo_models:message_assistant(<<>>, [
            praxo_models:tool_call(<<"c1">>, Name, #{})
        ])
    ).

done() ->
    praxo_models:response(praxo_models:message_assistant(<<"done">>)).

allow(_Action) -> #{allowed => true, reason => <<>>}.
deny(Action) ->
    Kind = maps:get(kind, Action, <<>>),
    #{allowed => Kind =/= <<"tool.invoke">>, reason => <<"denied">>}.

manifest_tests() ->
    lists:foreach(fun(ManifestName) ->
        {ok, Manifest} = praxo_json:parse(read(filename:join([?ROOT, "fixtures", ManifestName]))),
        Cases = maps:get(<<"cases">>, Manifest),
        lists:foreach(fun(Case) ->
            File = maps:get(<<"file">>, Case),
            Valid = maps:get(<<"valid">>, Case),
            Allow = maps:get(<<"hostAllowNoPolicy">>, Case, false),
            Diagnostics = praxo_portable_config:validate_file(
                filename:join([?ROOT, binary_to_list(File)]), Allow),
            check((Diagnostics =:= []) =:= Valid, {manifest_valid, File}),
            Codes = [maps:get(code, Item) || Item <- Diagnostics],
            lists:foreach(fun(Expected) ->
                Code = maps:get(<<"code">>, Expected),
                check(lists:member(Code, Codes), {manifest_missing, File, Code})
            end, maps:get(<<"expect">>, Case, []))
        end, Cases)
    end, ["manifest.json", "mcp-manifest.json"]).

tool_loop_tests() ->
    Parent = self(),
    Tool = praxo_agent:new_tool(<<"catalog.lookup">>, <<"catalog.lookup">>,
        fun(Arguments) ->
            Parent ! tool_invoked,
            Arguments
        end),
    Bindings = #{
        model => fun(_Adapter, _Name) ->
            praxo_agent:scripted_model([tool_request(<<"catalog.lookup">>), done()])
        end,
        tool => fun(_Name, _Binding) -> Tool end,
        policy => fun(_Binding) -> fun allow/1 end,
        supports_capability => fun(Id) -> Id =:= <<"final-tool-reauthorization">> end,
        supports_extension => fun(_Id) -> false end,
        extension => fun(_Id, _Config) -> ok end
    },
    {ok, Options, _Report} = praxo_portable_config:load(
        read(filename:join([?ROOT, "example.catalog-read.json"])), Bindings),
    {ok, Result, _} = praxo_candidate:run(
        Options, praxo_models:session(<<"s">>), <<"go">>),
    check(maps:get(output, Result) =:= <<"done">>, tool_loop_output),
    receive tool_invoked -> ok after 0 -> erlang:error(tool_not_invoked) end.

policy_denial_tests() ->
    Tool = praxo_agent:new_tool(<<"catalog.lookup">>, <<"catalog.lookup">>,
        fun(Arguments) -> Arguments end),
    Bindings = #{
        model => fun(_Adapter, _Name) ->
            praxo_agent:scripted_model([tool_request(<<"catalog.lookup">>), done()])
        end,
        tool => fun(_Name, _Binding) -> Tool end,
        policy => fun(_Binding) -> fun deny/1 end,
        supports_capability => fun(Id) -> Id =:= <<"final-tool-reauthorization">> end,
        supports_extension => fun(_Id) -> false end,
        extension => fun(_Id, _Config) -> ok end
    },
    {ok, Options, _Report} = praxo_portable_config:load(
        read(filename:join([?ROOT, "example.catalog-read.json"])), Bindings),
    case praxo_candidate:run(Options, praxo_models:session(<<"s">>), <<"go">>) of
        {error, Failure, _} ->
            check(maps:get(code, Failure) =:= <<"AGENT_POLICY_DENIED">>, policy_denial_code);
        {ok, Result, _} ->
            erlang:error({expected_policy_denial, maps:get(output, Result)})
    end.

extension_tests() ->
    Data = read(filename:join([?ROOT, "valid/with-extensions.json"])),
    Missing = bindings(fun(_Id) -> false end),
    {error, Diagnostics} = praxo_portable_config:load(Data, Missing),
    Codes = [maps:get(code, Item) || Item <- Diagnostics],
    check(lists:member(<<"CONFIG_EXTENSION_UNSUPPORTED">>, Codes), required_extension),
    Optional = bindings(fun(Id) -> Id =:= <<"middleware.pii-redaction.v1">> end),
    {ok, _Options, OptionalReport} = praxo_portable_config:load(Data, Optional),
    check(maps:get(extensions, OptionalReport) =:= [<<"middleware.pii-redaction.v1">>],
        optional_extension_resolved),
    check(maps:get(skipped_extensions, OptionalReport) =:= [<<"memory.vector.v1">>],
        optional_extension_skipped),
    Resolved = bindings(fun(Id) ->
        Id =:= <<"middleware.pii-redaction.v1">> orelse Id =:= <<"memory.vector.v1">>
    end),
    {ok, _Options2, ResolvedReport} = praxo_portable_config:load(Data, Resolved),
    check(maps:get(skipped_extensions, ResolvedReport) =:= [], resolved_skips_none),
    check(lists:member(<<"memory.vector.v1">>, maps:get(extensions, ResolvedReport)),
        resolved_extension_present).

mcp_binding_tests() ->
    Data = read(filename:join([?ROOT, "valid/with-mcp-servers.json"])),
    Missing = (bindings(fun(_Id) -> false end))#{
        supports_capability => fun(Id) -> Id =:= <<"final-tool-reauthorization">> end,
        mcp_server => fun(_Id, _Binding) -> undefined end
    },
    {error, Diagnostics} = praxo_portable_config:load(Data, Missing),
    check(lists:any(fun(Item) ->
        maps:get(stage, Item) =:= <<"binding">> andalso
        maps:get(code, Item) =:= <<"CONFIG_BINDING_UNRESOLVED">>
    end, Diagnostics), required_mcp_binding),
    Resolved = Missing#{
        mcp_server => fun(Id, Binding) ->
            case {Id, Binding} of
                {<<"calendar.calendar-read.v1">>, <<"calendar.remote.v1">>} ->
                    #{id => Id, binding => Binding,
                      capabilities => [<<"tools.list">>, <<"tools.call">>]};
                _ -> undefined
            end
        end
    },
    {ok, _Options, Report} = praxo_portable_config:load(Data, Resolved),
    check(maps:get(mcp_servers, Report) =:= [<<"calendar.calendar-read.v1">>],
        mcp_binding_resolved),
    OptionalData = binary:replace(Data, <<"\"required\": true">>,
        <<"\"required\": false">>, [global]),
    {ok, _Options2, OptionalReport} = praxo_portable_config:load(OptionalData, Missing),
    check(maps:get(mcp_servers, OptionalReport) =:= [], optional_mcp_skipped),
    check(maps:get(skipped_mcp_servers, OptionalReport) =:= [<<"calendar.calendar-read.v1">>],
        optional_mcp_reported).

input_limit_tests() ->
    TooLarge = binary:copy(<<" ">>, 1048577),
    LargeCodes = [maps:get(code, Item) || Item <- praxo_portable_config:validate(TooLarge, false)],
    check(lists:member(<<"CONFIG_JSON_TOO_LARGE">>, LargeCodes), input_limit),
    TempDir = case os:getenv("TMPDIR") of
        false ->
            case os:getenv("TEMP") of
                false -> ".";
                Value -> Value
            end;
        Value -> Value
    end,
    TempPath = filename:join(TempDir, "praxo-portable-large.json"),
    ok = file:write_file(TempPath, TooLarge),
    FileDiagnostics = praxo_portable_config:validate_file(TempPath, false),
    ok = file:delete(TempPath),
    FileCodes = [maps:get(code, Item) || Item <- FileDiagnostics],
    check(lists:member(<<"CONFIG_JSON_TOO_LARGE">>, FileCodes), file_input_limit),
    Deep = <<"{\"agent\":", (binary:copy(<<"[">>, 65))/binary,
        (binary:copy(<<"]">>, 65))/binary, "}">>,
    DeepCodes = [maps:get(code, Item) || Item <- praxo_portable_config:validate(Deep, false)],
    check(lists:member(<<"CONFIG_JSON_TOO_DEEP">>, DeepCodes), depth_limit),
    NoLimits = <<"{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.3.0\","
        "\"agent\":{\"model\":{\"adapter\":\"reference\",\"model\":\"fixture\"},"
        "\"governance\":{\"policy\":{\"mode\":\"none\"},\"toolScope\":{\"mode\":\"none\"}}}}">>,
    {error, Diagnostics} = praxo_portable_config:load(
        NoLimits,
        bindings(fun(_Id) -> false end),
        #{allow_no_policy => true, max_steps_ceiling => 4}
    ),
    CeilingCodes = [maps:get(code, Item) || Item <- Diagnostics],
    check(lists:member(<<"CONFIG_LIMIT_EXCEEDS_CEILING">>, CeilingCodes), default_max_steps_ceiling).

bindings(SupportsExtension) ->
    #{
        model => fun(_Adapter, _Name) -> praxo_agent:static_model(<<"done">>) end,
        tool => fun(_Name, _Binding) ->
            praxo_agent:new_tool(<<"catalog.lookup">>, <<"catalog.lookup">>,
                fun(Arguments) -> Arguments end)
        end,
        policy => fun(_Binding) -> fun allow/1 end,
        supports_capability => fun(_Id) -> false end,
        supports_extension => SupportsExtension,
        extension => fun(_Id, _Config) -> ok end
    }.
