-module(praxo_spec04_lifecycle).

-export([run/0]).

run() ->
    preflight_rollback(),
    pins_and_freeze(),
    lists:foreach(fun({Kind, Rollback}) -> live(Kind, Rollback) end,
        [{stdio, false}, {stdio, true}, {http, false}, {http, true}]),
    io:format("spec04 lifecycle checks=6 live stdio+HTTP allow/deny+"
        "rollback+cleanup passed~n").

document() ->
    maps:get(<<"document">>, praxo_spec04_support:fixture("configuration.json")).

preflight_rollback() ->
    Events = praxo_spec04_support:event_log_new(),
    Binding = fun(Id, BindingName) ->
        #{
            id => Id,
            binding => BindingName,
            capabilities => [<<"tools.list">>, <<"tools.call">>],
            open => fun() ->
                praxo_spec04_support:event_record(Events, {open, Id}),
                #{owned => true, close => fun() ->
                    praxo_spec04_support:event_record(Events, {close, Id})
                end}
            end
        }
    end,
    Host = praxo_spec04_config:host(#{mcp_server => Binding}),
    Doc = document(),
    Bad = Doc#{<<"extensions">> => [#{<<"id">> => <<"unsupported.audit.v1">>}]},
    {error, _} = praxo_contract04_config:load(praxo_json:encode(Bad),
        Host#{supports_extension => fun(_) -> false end}),
    praxo_spec04_support:check(
        praxo_spec04_support:event_events(Events) =:= [],
        extension_preflight_before_transport),
    [Server] = maps:get(<<"mcpServers">>, Doc),
    Second = Server#{<<"id">> => <<"second.v1">>,
        <<"binding">> => <<"mcp.second.v1">>},
    Doc2 = Doc#{
        <<"mcpServers">> => [Server, Second],
        <<"extensions">> => [#{<<"id">> => <<"host.audit.v1">>}]
    },
    HostPrimary = Host#{extension => fun(_, _) -> erlang:error(activation_primary) end},
    {error, [Diagnostic]} = praxo_contract04_config:load(
        praxo_json:encode(Doc2), HostPrimary),
    praxo_spec04_support:check(
        maps:get(code, Diagnostic) =:= <<"CONFIG_EXTENSION_UNRESOLVED">>,
        primary_preserved),
    praxo_spec04_support:check(
        praxo_spec04_support:event_events(Events) =:= [
            {open, <<"catalog.v1">>},
            {open, <<"second.v1">>},
            {close, <<"second.v1">>},
            {close, <<"catalog.v1">>}
        ],
        reverse_close_exactly_once),
    ets:delete_all_objects(Events),
    HostCleanupError = Host#{
        mcp_server => fun(Id, BindingName) ->
            (Binding(Id, BindingName))#{
                open => fun() ->
                    #{owned => true, close => fun() ->
                        praxo_spec04_support:event_record(Events, {close_failed, Id}),
                        erlang:error(cleanup_boom)
                    end}
                end
            }
        end,
        extension => fun(_, _) -> erlang:error(activation_primary) end
    },
    {error, [DiagnosticError]} = praxo_contract04_config:load(
        praxo_json:encode(Doc2), HostCleanupError),
    praxo_spec04_support:check(
        maps:get(code, DiagnosticError) =:= <<"CONFIG_EXTENSION_UNRESOLVED">>,
        cleanup_error_preserves_primary),
    praxo_spec04_support:check(
        praxo_spec04_support:event_events(Events) =:= [
            {close_failed, <<"second.v1">>},
            {close_failed, <<"catalog.v1">>}
        ],
        cleanup_continues_after_failure),
    ets:delete_all_objects(Events),
    HostHang = Host#{
        mcp_server => fun(Id, BindingName) ->
            (Binding(Id, BindingName))#{
                open => fun() ->
                    #{owned => true, close => fun() ->
                        praxo_spec04_support:event_record(Events, {close_hang, Id}),
                        timer:sleep(10000)
                    end}
                end
            }
        end,
        extension => fun(_, _) -> erlang:error(activation_primary) end
    },
    Started = erlang:monotonic_time(millisecond),
    {error, [DiagnosticHang]} = praxo_contract04_config:load(
        praxo_json:encode(Doc2), HostHang, #{cleanup_timeout_ms => 50}),
    Elapsed = erlang:monotonic_time(millisecond) - Started,
    praxo_spec04_support:check(
        maps:get(code, DiagnosticHang) =:= <<"CONFIG_EXTENSION_UNRESOLVED">> andalso
            Elapsed < 2000,
        bounded_cleanup_primary),
    praxo_spec04_support:check(
        praxo_spec04_support:event_events(Events) =:= [
            {close_hang, <<"second.v1">>},
            {close_hang, <<"catalog.v1">>}
        ],
        bounded_cleanup_attempts_reverse),
    ets:delete_all_objects(Events),
    Borrowed = fun(Id, BindingName) ->
        #{
            id => Id,
            binding => BindingName,
            capabilities => [<<"tools.list">>, <<"tools.call">>],
            open => fun() ->
                #{owned => false, close => fun() ->
                    praxo_spec04_support:event_record(Events, forbidden)
                end}
            end
        }
    end,
    {ok, Handle, _} = praxo_contract04_config:load(
        praxo_json:encode(Doc), Host#{mcp_server => Borrowed}),
    ok = praxo_contract04_assembly:release(Handle),
    ok = praxo_contract04_assembly:release(Handle),
    praxo_spec04_support:check(
        praxo_spec04_support:event_events(Events) =:= [],
        borrowed_resources_never_close),
    {ok, ToolLessHandle, _} = praxo_contract04_config:load(
        praxo_json:encode(Doc), praxo_spec04_config:host()),
    ToolModel = praxo_agent:scripted_model([
        praxo_models:response(praxo_models:message_assistant(<<>>, [
            praxo_models:tool_call(<<"c">>, <<"echo">>, #{})
        ])),
        praxo_models:response(praxo_models:message_assistant(<<"done">>))
    ]),
    ToolLessOptions = (praxo_contract04_assembly:options(ToolLessHandle))#{
        model => ToolModel
    },
    {error, ToolFailure, _} = praxo_contract04_agent:run(
        ToolLessOptions, praxo_models:session(<<"server-only">>), <<"go">>),
    praxo_spec04_support:check(
        maps:get(code, ToolFailure) =:= <<"AGENT_TOOL_NOT_ALLOWED">>,
        mcp_declaration_grants_no_tool_authority),
    ok = praxo_contract04_assembly:release(ToolLessHandle).

pins_and_freeze() ->
    Owner = self(),
    Store = ets:new(praxo_spec04_store, [set, public]),
    Original = praxo_agent:new_tool(<<"echo">>, <<"original">>, fun(_Arguments) ->
        Owner ! {frozen_value, <<"original">>},
        <<"original">>
    end),
    Replacement = praxo_agent:new_tool(<<"echo">>, <<"replacement">>, fun(_Arguments) ->
        erlang:error(replacement_executed)
    end),
    Admin = praxo_agent:new_tool(<<"admin">>, <<"admin">>, fun(_Arguments) ->
        erlang:error(admin_executed)
    end),
    ets:insert(Store, {tool, Original}),
    Doc0 = document(),
    Agent0 = maps:get(<<"agent">>, Doc0),
    Governance0 = maps:get(<<"governance">>, Agent0),
    Doc = Doc0#{
        <<"agent">> => Agent0#{
            <<"tools">> => [#{
                <<"name">> => <<"echo">>,
                <<"binding">> => <<"tool.echo.v1">>
            }],
            <<"governance">> => Governance0#{
                <<"toolScope">> => #{<<"mode">> => <<"all-registered">>}
            }
        }
    },
    Host = praxo_spec04_config:host(#{
        model => fun(_, _) ->
            fun(Request) -> blocking_model(Owner, Request) end
        end,
        tool => fun(_, _) -> ets:lookup_element(Store, tool, 2) end,
        mcp_server => fun(Id, Binding) ->
            #{
                id => Id,
                binding => Binding,
                capabilities => [<<"tools.list">>, <<"tools.call">>],
                open => fun() ->
                    #{owned => true, close => fun() -> Owner ! pin_closed end}
                end
            }
        end
    }),
    {ok, Handle, _} = praxo_contract04_config:load(praxo_json:encode(Doc), Host),
    Effective = praxo_contract04_assembly:options(Handle),
    FrozenBindings = maps:get(candidate_tool_bindings, Effective),
    FrozenOriginal = maps:get(<<"echo">>, FrozenBindings),
    praxo_spec04_support:check(
        maps:get(description, FrozenOriginal) =:= <<"original">> andalso
            maps:get(candidate_scope, Effective) =:= [<<"echo">>],
        frozen_identity_names),
    ets:insert(Store, {tool, Replacement}),
    Changed = Effective#{tools => [Replacement, Admin]},
    praxo_spec04_support:check(
        maps:get(description,
            maps:get(<<"echo">>, maps:get(candidate_tool_bindings, Changed))) =:=
            <<"original">>,
        changed_view_still_frozen),
    Calls = [
        praxo_models:response(praxo_models:message_assistant(<<>>, [
            praxo_models:tool_call(<<"c">>, <<"echo">>, #{})
        ])),
        praxo_models:response(praxo_models:message_assistant(<<"done">>))
    ],
    {ok, _, _} = praxo_contract04_agent:run(
        Changed#{model => praxo_agent:scripted_model(Calls)},
        praxo_models:session(<<"freeze">>), <<"go">>),
    receive
        {frozen_value, <<"original">>} -> ok
    after
        1000 -> erlang:error(frozen_tool_not_invoked)
    end,
    spawn(fun() ->
        Owner ! {pin_result, self(),
            praxo_contract04_assembly:run(
                Handle, praxo_models:session(<<"pin">>), <<"go">>)}
    end),
    Runner = receive
        {pin_enter, Pid} -> Pid
    after
        2000 -> erlang:error(pin_entry_timeout)
    end,
    ok = praxo_contract04_assembly:release(Handle),
    receive
        pin_closed -> erlang:error(lease_closed_with_pinned_run)
    after
        20 -> ok
    end,
    Runner ! pin_finish,
    Revision = receive
        {pin_result, Runner, {Rev, {ok, _, _}}} -> Rev
    after
        2000 -> erlang:error(pin_run_timeout)
    end,
    praxo_spec04_support:check(is_reference(Revision), pinned_revision),
    receive
        pin_closed -> ok
    after
        2000 -> erlang:error(lease_not_closed)
    end,
    ok = praxo_contract04_assembly:release(Handle),
    receive
        pin_closed -> erlang:error(double_close)
    after
        20 -> ok
    end,
    praxo_spec04_support:check(
        praxo_contract04_assembly:run(
            Handle, praxo_models:session(<<"released">>), <<"go">>) =:=
            {error, released},
        released_handle),
    ets:delete(Store).

blocking_model(Owner, Request) ->
    _ = Request,
    Owner ! {pin_enter, self()},
    receive
        pin_finish -> ok
    end,
    Response = praxo_models:response(praxo_models:message_assistant(<<"done">>)),
    {ok, Response, fun(NextRequest) -> blocking_model(Owner, NextRequest) end}.

live(Kind, Rollback) ->
    Log = log_path(Kind, Rollback),
    State = ets:new(praxo_spec04_live, [set, public]),
    Root = filename:join([praxo_spec04_support:root(),
        "portable-config", "fixtures"]),
    Open = fun() -> open_live(Kind, State, Root, Log) end,
    Tool = praxo_agent:new_tool(<<"echo">>, <<"MCP echo">>, fun(Arguments) ->
        Client = ets:lookup_element(State, client, 2),
        {ok, Value} = praxo_mcp:call_tool(Client, <<"echo">>, Arguments),
        Value
    end),
    Calls = [
        praxo_models:response(praxo_models:message_assistant(<<>>, [
            praxo_models:tool_call(<<"c">>, <<"echo">>, #{<<"text">> => <<"hello">>})
        ])),
        praxo_models:response(praxo_models:message_assistant(<<"done">>))
    ],
    Host = praxo_spec04_config:host(#{
        model => fun(_, _) -> praxo_agent:scripted_model(Calls) end,
        tool => fun(_, _) -> Tool end,
        mcp_server => fun(Id, Binding) ->
            #{
                id => Id,
                binding => Binding,
                capabilities => [<<"tools.list">>, <<"tools.call">>],
                open => Open
            }
        end,
        extension => fun(_, _) -> erlang:error(later_activation_fails) end
    }),
    Doc0 = document(),
    Agent0 = maps:get(<<"agent">>, Doc0),
    Governance0 = maps:get(<<"governance">>, Agent0),
    Doc1 = Doc0#{
        <<"agent">> => Agent0#{
            <<"tools">> => [#{
                <<"name">> => <<"echo">>,
                <<"binding">> => <<"tool.echo.v1">>
            }],
            <<"governance">> => Governance0#{
                <<"toolScope">> => #{
                    <<"mode">> => <<"named">>,
                    <<"names">> => [<<"echo">>]
                }
            }
        }
    },
    case Rollback of
        true ->
            Doc = Doc1#{<<"extensions">> => [#{<<"id">> => <<"host.audit.v1">>}]},
            {error, [Error]} = praxo_contract04_config:load(
                praxo_json:encode(Doc), Host),
            praxo_spec04_support:check(
                maps:get(code, Error) =:= <<"CONFIG_EXTENSION_UNRESOLVED">>,
                live_rollback_primary);
        false ->
            {ok, Handle, _} = praxo_contract04_config:load(
                praxo_json:encode(Doc1), Host),
            {_, {ok, _, _}} = praxo_contract04_assembly:run(
                Handle, praxo_models:session(<<"mcp">>), <<"go">>),
            DeniedOptions = (praxo_contract04_assembly:options(Handle))#{
                policy => fun praxo_spec04_support:deny_action/1
            },
            {error, _, _} = praxo_contract04_agent:run(
                DeniedOptions, praxo_models:session(<<"deny">>), <<"go">>),
            ok = praxo_contract04_assembly:release(Handle),
            ok = praxo_contract04_assembly:release(Handle)
    end,
    praxo_spec04_support:check(
        ets:lookup_element(State, closed, 2) =:= true,
        live_owned_cleanup_completed),
    Client = ets:lookup_element(State, client, 2),
    case Kind of
        stdio ->
            Port = maps:get(port, Client),
            wait_port_closed(Port, 50);
        http ->
            ServerPort = ets:lookup_element(State, server_port, 2),
            receive
                {ServerPort, {exit_status, Status}} ->
                    praxo_spec04_support:check(Status =:= 0, http_exit_status)
            after
                5000 -> erlang:error(http_server_not_reaped)
            end
    end,
    Entries = read_log(Log),
    CallsCount = length([1 || Entry <- Entries,
        maps:get(<<"method">>, Entry, undefined) =:= <<"tools/call">>]),
    ExpectedCalls = case Rollback of true -> 0; false -> 1 end,
    praxo_spec04_support:check(CallsCount =:= ExpectedCalls,
        {live_allow_deny_effects, Kind, Rollback, CallsCount}),
    case Kind of
        http ->
            DeleteCount = length([1 || Entry <- Entries,
                maps:get(<<"method">>, Entry, undefined) =:= <<"DELETE">>]),
            praxo_spec04_support:check(DeleteCount =:= 1, http_delete_once);
        stdio ->
            ok
    end,
    ets:delete(State).

open_live(stdio, State, Root, Log) ->
    Python = python(),
    Client0 = praxo_mcp:new(#{
        command => Python,
        args => [filename:join([Root, "fake_mcp_server.py"]), "--mode", "contract"],
        env => [{"PRAXO_FAKE_MCP_LOG", Log}],
        timeout => 3000
    }),
    {ok, Client} = praxo_mcp:start(Client0),
    {ok, Discovered} = praxo_mcp:list_tools(Client),
    praxo_spec04_support:check(
        lists:any(fun(Tool) -> maps:get(<<"name">>, Tool) =:= <<"echo">> end, Discovered),
        stdio_native_discovery),
    ets:insert(State, [{client, Client}, {discovered, Discovered}]),
    #{
        owned => true,
        close => fun() ->
            ok = praxo_mcp:close(Client),
            ets:insert(State, {closed, true})
        end
    };
open_live(http, State, Root, Log) ->
    Python = python(),
    Port = open_port({spawn_executable, Python}, [
        binary,
        exit_status,
        {line, 1048576},
        {args, [filename:join([Root, "fake_mcp_http_server.py"]),
            "--exit-on-delete"]},
        {env, [{"PRAXO_FAKE_MCP_LOG", Log}]}
    ]),
    Endpoint = receive
        {Port, {data, {eol, Line}}} ->
            {ok, StartedLine} = praxo_json:parse(Line),
            maps:get(<<"url">>, StartedLine)
    after
        5000 -> erlang:error(http_fake_server_startup)
    end,
    ets:insert(State, {server_port, Port}),
    Transport = praxo_mcp_http:transport(Endpoint, #{
        protocol_version => <<"2025-03-26">>,
        timeout => 3000
    }),
    Client0 = praxo_mcp:new(#{
        transport => Transport,
        protocol_version => <<"2025-03-26">>,
        timeout => 3000
    }),
    {ok, Client} = praxo_mcp:start(Client0),
    {ok, Discovered} = praxo_mcp:list_tools(Client),
    praxo_spec04_support:check(
        lists:any(fun(Tool) -> maps:get(<<"name">>, Tool) =:= <<"echo">> end, Discovered),
        http_native_discovery),
    ets:insert(State, [{client, Client}, {discovered, Discovered}]),
    #{
        owned => true,
        close => fun() ->
            ok = praxo_mcp:close(Client),
            ets:insert(State, {closed, true})
        end
    }.

wait_port_closed(Port, 0) ->
    erlang:error({stdio_port_not_closed, Port});
wait_port_closed(Port, Attempts) ->
    case erlang:port_info(Port) of
        undefined ->
            ok;
        _ ->
            timer:sleep(20),
            wait_port_closed(Port, Attempts - 1)
    end.

log_path(Kind, Rollback) ->
    Base = case os:getenv("PRAXO_SPEC04_TMP") of
        false -> filename:join([".", "build", "spec04"]);
        "" -> filename:join([".", "build", "spec04"]);
        Value -> Value
    end,
    ok = filelib:ensure_dir(filename:join([Base, "x"])),
    Unique = integer_to_list(erlang:unique_integer([positive, monotonic])),
    KindText = atom_to_list(Kind),
    RollbackText = atom_to_list(Rollback),
    Pid = os:getpid(),
    filename:join([Base, KindText ++ "-" ++ RollbackText ++ "-" ++ Pid ++ "-" ++
        Unique ++ ".jsonl"]).

read_log(Path) ->
    Data = praxo_spec04_support:read(Path),
    Lines = binary:split(Data, <<"\n">>, [global]),
    [Entry || Line0 <- Lines,
        Line <- [trim_cr(Line0)],
        Line =/= <<>>,
        {ok, Entry} <- [praxo_json:parse(Line)]].

trim_cr(Line) ->
    case byte_size(Line) > 0 andalso binary:last(Line) =:= $\r of
        true -> binary:part(Line, 0, byte_size(Line) - 1);
        false -> Line
    end.

python() ->
    case os:getenv("PYTHON") of
        false -> find_python(["python", "python3"]);
        "" -> find_python(["python", "python3"]);
        Value -> Value
    end.

find_python([]) ->
    erlang:error(python_required);
find_python([Name | Rest]) ->
    case os:find_executable(Name) of
        false -> find_python(Rest);
        Path -> Path
    end.
