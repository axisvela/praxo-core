-module(praxo_plugin_process).
-export([start/1, invoke/4, invoke/5, stop/1]).

-define(PROTOCOL_VERSION, 1).
-define(CONTROL_SERVICE, <<"host.control">>).
-define(DEFAULT_TOKEN_ENV, <<"PRAXOVELA_PLUGIN_TOKEN">>).

start(Config) ->
    PluginId = maps:get(plugin_id, Config),
    Path0 = maps:get(path, Config),
    Resolved = case os:find_executable(binary_to_list(Path0)) of
        false -> binary_to_list(Path0);
        Found -> Found
    end,
    Args0 = [binary_to_list(Arg) || Arg <- maps:get(args, Config, [])],
    {Executable, Args, ProcessGroup} = case {element(1, os:type()),
                                              os:find_executable("setsid")} of
        {unix, Setsid} when is_list(Setsid) ->
            {Setsid, [Resolved | Args0], true};
        _ ->
            {Resolved, Args0, false}
    end,
    Token = case maps:get(token, Config, <<>>) of
        <<>> -> hex(32);
        Value -> Value
    end,
    TokenEnv = maps:get(token_env_var, Config, ?DEFAULT_TOKEN_ENV),
    TokenEnvList = binary_to_list(TokenEnv),
    TokenKey = string:uppercase(TokenEnvList),
    ClearEnv = [{Name, false} ||
        Entry <- os:getenv(),
        [Name | _] <- [string:split(Entry, "=", leading)],
        string:uppercase(Name) =/= TokenKey],
    Port = open_port({spawn_executable, Executable}, [
        binary,
        {line, 8 * 1024 * 1024},
        {args, Args},
        {env, [{TokenEnvList, binary_to_list(Token)} | ClearEnv]}
    ]),
    OsPid = case erlang:port_info(Port, os_pid) of
        {os_pid, Pid} -> Pid;
        undefined -> undefined
    end,
    State = #{port => Port, plugin_id => PluginId, token => Token, seq => 0,
              process_group => ProcessGroup, os_pid => OsPid},
    case call(State, ?CONTROL_SERVICE, <<"health">>, <<>>,
              maps:get(start_timeout, Config, 10000)) of
        {ok, _Payload} -> {ok, State#{active => true}};
        {error, Error} -> terminate_port(State), {error, Error}
    end.

invoke(#{active := true} = State, Service, Method, Payload) ->
    call(State, Service, Method, Payload, 30000);
invoke(_State, _Service, _Method, _Payload) ->
    {error, {call_error, <<"NOT_ACTIVE">>, <<"plugin: host is not active">>}}.

invoke(#{active := true} = State, Service, Method, Payload, Timeout) ->
    call(State, Service, Method, Payload, Timeout);
invoke(_State, _Service, _Method, _Payload, _Timeout) ->
    {error, {call_error, <<"NOT_ACTIVE">>, <<"plugin: host is not active">>}}.

stop(State) ->
    _ = case maps:get(active, State, false) of
        true -> call(State, ?CONTROL_SERVICE, <<"shutdown">>, <<>>, 5000);
        false -> ok
    end,
    terminate_port(State),
    ok.

terminate_port(State) ->
    OsPid = maps:get(os_pid, State, undefined),
    _ = try port_close(maps:get(port, State)) catch _:_ -> ok end,
    kill_tree(OsPid, maps:get(process_group, State, false)),
    ok.

kill_tree(undefined, _) -> ok;
kill_tree(Pid, ProcessGroup) when is_integer(Pid), Pid > 0 ->
    case os:type() of
        {unix, _} when ProcessGroup ->
            case os:find_executable("kill") of
                false -> ok;
                Kill -> _ = os:cmd(Kill ++ " -9 -" ++ integer_to_list(Pid)), ok
            end;
        {win32, _} ->
            _ = os:cmd("taskkill /PID " ++ integer_to_list(Pid) ++
                       " /T /F >NUL 2>&1"),
            ok;
        _ -> ok
    end;
kill_tree(_, _) -> ok.

call(State, Service, Method, Payload, Timeout) ->
    Port = maps:get(port, State),
    Seq = maps:get(seq, State) + 1,
    Id = iolist_to_binary(["req-", integer_to_binary(Seq)]),
    Frame = #{
        <<"id">> => Id,
        <<"version">> => ?PROTOCOL_VERSION,
        <<"plugin_id">> => maps:get(plugin_id, State),
        <<"service">> => to_bin(Service),
        <<"method">> => to_bin(Method),
        <<"token">> => maps:get(token, State),
        <<"payload">> => base64:encode(to_bin(Payload))
    },
    Port ! {self(), {command, [praxo_json:encode(Frame), <<"\n">>]}},
    Deadline = erlang:monotonic_time(millisecond) + Timeout,
    await(State, Id, Deadline).

await(State, Id, Deadline) ->
    Port = maps:get(port, State),
    Remaining = Deadline - erlang:monotonic_time(millisecond),
    case Remaining =< 0 of
        true ->
            await_timeout(State, Id);
        false ->
            receive
                {Port, {data, {eol, Line}}} ->
                    case praxo_json:parse(Line) of
                        {ok, Response} when is_map(Response) ->
                            case maps:get(<<"id">>, Response, undefined) of
                                Id ->
                                    case maps:get(<<"ok">>, Response, false) of
                                        true ->
                                            case base64:decode(maps:get(<<"payload">>, Response, <<>>)) of
                                                Payload -> {ok, Payload}
                                            end;
                                        _ ->
                                            Code = normalize(maps:get(<<"code">>, Response, <<"INTERNAL">>)),
                                            Message = maps:get(<<"message">>, Response, <<>>),
                                            {error, {call_error, Code, Message}}
                                    end;
                                _ -> await(State, Id, Deadline)
                            end;
                        _ -> await(State, Id, Deadline)
                    end;
                {Port, {exit_status, Status}} ->
                    {error, {call_error, <<"INTERNAL">>,
                        iolist_to_binary(io_lib:format("plugin: process exited ~p", [Status]))}}
            after Remaining ->
                await_timeout(State, Id)
            end
    end.

await_timeout(State, Id) ->
    cancel(State, Id),
    terminate_port(State),
    {error, {call_error, <<"TIMEOUT">>, <<"plugin: invocation timed out">>}}.

cancel(#{port := Port}, Id) ->
    Frame = #{
        <<"id">> => Id,
        <<"version">> => ?PROTOCOL_VERSION,
        <<"service">> => ?CONTROL_SERVICE,
        <<"method">> => <<"cancel">>
    },
    _ = try Port ! {self(), {command, [praxo_json:encode(Frame), <<"\n">>]}} catch _:_ -> ok end,
    ok.

normalize(Code) ->
    Known = [<<"CAPABILITY_DENIED">>, <<"NOT_ACTIVE">>, <<"NOT_FOUND">>,
        <<"INVALID_REQUEST">>, <<"TIMEOUT">>, <<"INTERNAL">>, <<"CANCELED">>],
    case lists:member(Code, Known) of
        true -> Code;
        false -> <<"INTERNAL">>
    end.

to_bin(Value) when is_binary(Value) -> Value;
to_bin(Value) when is_list(Value) -> list_to_binary(Value);
to_bin(Value) -> iolist_to_binary(io_lib:format("~p", [Value])).

hex(Bytes) ->
    binary:encode_hex(crypto:strong_rand_bytes(Bytes), lowercase).
