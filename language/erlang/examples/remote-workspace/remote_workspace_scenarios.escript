#!/usr/bin/env escript
%%! -smp enable
-mode(compile).

main(Args) ->
    {Base, Token, ScenarioFile} =
        case Args of
            [B, T, S] -> {B, T, S};
            _ ->
                io:format(standard_error, "usage: remote_workspace_scenarios.escript <baseUrl> <token> <scenarios.json>~n", []),
                halt(2)
        end,
    {ok, FixtureBody} = file:read_file(ScenarioFile),
    Fixture = json:decode(FixtureBody),
    Client = client(Base, Token),
    Config = config(Base),
    try
        validate(Config),
        Session = open(Client, Config, <<"scenario-session">>),
        Failures =
            lists:foldl(
                fun(Scenario, Acc) ->
                    Id = text(Scenario, <<"id">>),
                    try
                        Steps = maps:get(<<"steps">>, Scenario, []),
                        lists:foreach(fun(Step) -> run_step(Id, Step, Client, Session) end, Steps),
                        io:format("PASS ~s~n", [Id]),
                        Acc
                    catch
                        throw:{remote_error, Code, Message} ->
                            io:format("FAIL ~s: ~s: ~s~n", [Id, Code, Message]),
                            Acc + 1;
                        Class:Reason:Stack ->
                            io:format("FAIL ~s: ~p:~p~n~p~n", [Id, Class, Reason, Stack]),
                            Acc + 1
                    end
                end,
                0,
                maps:get(<<"scenarios">>, Fixture, [])
            ),
        catch_close(Client, Session),
        halt(case Failures of 0 -> 0; _ -> 1 end)
    catch
        throw:{remote_error, Code, Message} ->
            io:format(standard_error, "~s: ~s~n", [Code, Message]),
            halt(2)
    end.

config(Endpoint) ->
    #{
        endpoint => Endpoint,
        session_mode => <<"create">>,
        session_id => <<>>,
        ttl => 60,
        cleanup => <<"destroy">>,
        files => <<"read-write">>,
        execute => true,
        network => <<"deny">>,
        command_timeout => 30,
        max_output_bytes => 1048576
    }.

validate(Config) ->
    Endpoint = maps:get(endpoint, Config),
    Uri =
        try uri_string:parse(Endpoint)
        catch _:_ -> fail(<<"INVALID_ARGUMENT">>, <<"endpoint is not a valid URL">>)
        end,
    Scheme = to_list(maps:get(scheme, Uri, "")),
    Host = to_list(maps:get(host, Uri, "")),
    case lists:member(Scheme, ["http", "https"]) of
        true -> ok;
        false -> fail(<<"INVALID_ARGUMENT">>, <<"unsupported endpoint scheme">>)
    end,
    case Host of
        "" -> fail(<<"INVALID_ARGUMENT">>, <<"endpoint host is required">>);
        _ -> ok
    end,
    case maps:is_key(userinfo, Uri) of
        true -> fail(<<"INVALID_ARGUMENT">>, <<"endpoint must not embed credentials">>);
        false -> ok
    end,
    case maps:is_key(query, Uri) orelse maps:is_key(fragment, Uri) of
        true -> fail(<<"INVALID_ARGUMENT">>, <<"endpoint must not include query or fragment">>);
        false -> ok
    end,
    case Scheme == "http" andalso not loopback(Host) of
        true -> fail(<<"INVALID_ARGUMENT">>, <<"plain http is limited to loopback">>);
        false -> ok
    end,
    Mode = maps:get(session_mode, Config),
    case lists:member(Mode, [<<"create">>, <<"attach">>]) of
        true -> ok;
        false -> fail(<<"INVALID_ARGUMENT">>, <<"unsupported session mode">>)
    end,
    case Mode == <<"create">> andalso maps:get(session_id, Config) /= <<>> of
        true -> fail(<<"INVALID_ARGUMENT">>, <<"create mode must not set a session id">>);
        false -> ok
    end,
    case Mode == <<"attach">> andalso maps:get(session_id, Config) == <<>> of
        true -> fail(<<"INVALID_ARGUMENT">>, <<"attach mode requires a session id">>);
        false -> ok
    end,
    Ttl = maps:get(ttl, Config),
    case Ttl > 0 andalso Ttl =< 86400 of
        true -> ok;
        false -> fail(<<"INVALID_ARGUMENT">>, <<"ttl is out of range">>)
    end,
    case lists:member(maps:get(files, Config), [<<"read">>, <<"read-write">>]) of
        true -> ok;
        false -> fail(<<"INVALID_ARGUMENT">>, <<"unsupported files mode">>)
    end,
    case maps:get(network, Config) of
        <<"deny">> -> ok;
        _ -> fail(<<"INVALID_ARGUMENT">>, <<"only network deny is supported">>)
    end,
    Timeout = maps:get(command_timeout, Config),
    case Timeout > 0 andalso Timeout =< 3600 of
        true -> ok;
        false -> fail(<<"INVALID_ARGUMENT">>, <<"command timeout is out of range">>)
    end,
    Limit = maps:get(max_output_bytes, Config),
    case Limit > 0 andalso Limit =< 16777216 of
        true -> ok;
        false -> fail(<<"INVALID_ARGUMENT">>, <<"max output bytes is out of range">>)
    end,
    ok.

loopback("localhost") -> true;
loopback("::1") -> true;
loopback(Host) -> lists:prefix("127.", Host).

client(Base, Token) ->
    _ = application:ensure_all_started(inets),
    _ = application:ensure_all_started(ssl),
    #{base => string:trim(Base, trailing, "/"), token => Token}.

open(Client, Config, IdempotencyKey) ->
    case maps:get(session_mode, Config) of
        <<"attach">> ->
            Attached = request(Client, get, "/sessions/" ++ url_encode(maps:get(session_id, Config)) ++ "/attach", [], undefined, undefined),
            text(Attached, <<"id">>);
        _ ->
            Caps0 = [<<"files.read">>],
            Caps1 = case maps:get(files, Config) of <<"read-write">> -> Caps0 ++ [<<"files.write">>]; _ -> Caps0 end,
            Caps = case maps:get(execute, Config) of true -> Caps1 ++ [<<"commands.execute">>]; false -> Caps1 end,
            Body = #{
                <<"idempotencyKey">> => IdempotencyKey,
                <<"ttlMs">> => round(maps:get(ttl, Config) * 1000),
                <<"capabilities">> => Caps
            },
            Created = create_session(Client, Body),
            text(Created, <<"id">>)
    end.

create_session(Client, Body) ->
    Key = text(Body, <<"idempotencyKey">>),
    case Key of
        <<>> -> fail(<<"INVALID_ARGUMENT">>, <<"idempotency key is required">>);
        _ -> request(Client, post, "/sessions", [], Body, Key)
    end.

submit_command(Client, SessionId, Body) ->
    Key = text(Body, <<"idempotencyKey">>),
    case Key of
        <<>> -> fail(<<"INVALID_ARGUMENT">>, <<"idempotency key is required">>);
        _ -> request(Client, post, "/sessions/" ++ url_encode(SessionId) ++ "/operations", [], Body, Key)
    end.

get_operation(Client, Id) ->
    request(Client, get, "/operations/" ++ url_encode(Id), [], undefined, undefined).

cancel(Client, Id, Key) ->
    request(Client, post, "/operations/" ++ url_encode(Id) ++ "/cancel", [], undefined, Key).

close_session(Client, Id, Key) ->
    request(Client, post, "/sessions/" ++ url_encode(Id) ++ "/close", [], undefined, Key).

read_file(Client, SessionId, Path) ->
    Payload = request(Client, get, "/sessions/" ++ url_encode(SessionId) ++ "/files", [{"path", Path}], undefined, undefined),
    {base64:decode(text(Payload, <<"contentBase64">>)), Payload}.

write_file(Client, SessionId, Path, Data) ->
    Body = #{<<"contentBase64">> => base64:encode(Data)},
    request(Client, put, "/sessions/" ++ url_encode(SessionId) ++ "/files", [{"path", Path}], Body, undefined).

delete_file(Client, SessionId, Path) ->
    request(Client, delete, "/sessions/" ++ url_encode(SessionId) ++ "/files", [{"path", Path}], undefined, undefined).

list_entries(Client, SessionId, Path) ->
    Payload = request(Client, get, "/sessions/" ++ url_encode(SessionId) ++ "/entries", [{"path", Path}], undefined, undefined),
    maps:get(<<"entries">>, Payload, []).

run(Client, SessionId, Argv) ->
    case Argv of
        [] -> fail(<<"INVALID_ARGUMENT">>, <<"argv is required">>);
        _ -> ok
    end,
    Body = #{
        <<"idempotencyKey">> => operation_key("run"),
        <<"argv">> => Argv,
        <<"timeoutMs">> => 30000,
        <<"maxOutputBytes">> => 1048576
    },
    Operation = submit_command(Client, SessionId, Body),
    Final = await(Client, Operation, erlang:monotonic_time(millisecond) + 35000),
    case text(Final, <<"state">>) of
        <<"succeeded">> -> Final;
        _ ->
            Error = maps:get(<<"error">>, Final, #{}),
            Code = text(Error, <<"code">>),
            fail(case Code of <<>> -> <<"UNAVAILABLE">>; _ -> Code end, <<"operation ended">>)
    end.

await(Client, Operation, Deadline) ->
    case lists:member(text(Operation, <<"state">>), [<<"succeeded">>, <<"failed">>, <<"canceled">>, <<"outcome_unknown">>]) of
        true -> Operation;
        false ->
            case erlang:monotonic_time(millisecond) > Deadline of
                true ->
                    try cancel(Client, text(Operation, <<"id">>), operation_key("cancel"))
                    catch _:_ -> ok
                    end,
                    fail(<<"OUTCOME_UNKNOWN">>, <<"command did not finish">>);
                false ->
                    timer:sleep(10),
                    await(Client, get_operation(Client, text(Operation, <<"id">>)), Deadline)
            end
    end.

request(Client, Method, Path, Query, Body, Key) ->
    Base = maps:get(base, Client),
    Url = Base ++ "/workspace/v1" ++ Path ++ query_string(Query),
    Headers0 = [{"authorization", "Bearer " ++ maps:get(token, Client)}],
    Headers = case Key of undefined -> Headers0; _ -> [{"idempotency-key", to_list(Key)} | Headers0] end,
    Request = case Body of
        undefined -> {Url, Headers};
        _ -> {Url, Headers, "application/json", iolist_to_binary(json:encode(Body))}
    end,
    case httpc:request(Method, Request, [{timeout, 10000}, {autoredirect, false}], [{body_format, binary}]) of
        {ok, {{_, Status, _}, _, ResponseBody}} ->
            case Status >= 300 of
                true -> http_error(Status, ResponseBody);
                false -> case ResponseBody of <<>> -> #{}; _ -> json:decode(ResponseBody) end
            end;
        {error, Reason} ->
            fail(<<"UNAVAILABLE">>, io_lib:format("~p", [Reason]))
    end.

http_error(Status, Body) ->
    Decoded = try json:decode(Body) catch _:_ -> invalid end,
    case Decoded of
        #{<<"error">> := #{<<"code">> := Code, <<"message">> := Message}} ->
            fail(Code, Message);
        _ ->
            Codes = #{
                400 => <<"INVALID_ARGUMENT">>,
                401 => <<"UNAUTHENTICATED">>,
                403 => <<"PERMISSION_DENIED">>,
                404 => <<"NOT_FOUND">>,
                409 => <<"CONFLICT">>,
                422 => <<"CAPABILITY_UNSUPPORTED">>,
                429 => <<"RESOURCE_EXHAUSTED">>,
                503 => <<"UNAVAILABLE">>,
                504 => <<"DEADLINE_EXCEEDED">>
            },
            fail(maps:get(Status, Codes, <<"UNAVAILABLE">>), io_lib:format("unexpected status ~p", [Status]))
    end.

query_string([]) -> "";
query_string(Query) ->
    "?" ++ lists:join("&", [url_encode(K) ++ "=" ++ url_encode(V) || {K, V} <- Query]).

url_encode(Value) ->
    lists:flatten(lists:flatmap(
        fun(C) when (C >= $a andalso C =< $z); (C >= $A andalso C =< $Z); (C >= $0 andalso C =< $9);
                    C == $-; C == $_; C == $.; C == $~ ->
                [C];
           (C) ->
                io_lib:format("%~2.16.0B", [C])
        end,
        binary_to_list(to_binary(Value))
    )).

operation_key(Prefix) ->
    iolist_to_binary([Prefix, "-", integer_to_list(erlang:unique_integer([positive]))]).

run_step(ScenarioId, Step, Client, Session) ->
    Operation = text(Step, <<"op">>),
    Expected = optional(Step, <<"errorCode">>),
    case Operation of
        <<"write">> ->
            Data = base64:decode(text(Step, <<"contentBase64">>)),
            Path = text(Step, <<"path">>),
            case Expected of
                undefined -> write_file(Client, Session, Path, Data);
                _ -> expect_error(Expected, fun() -> write_file(Client, Session, Path, Data) end)
            end;
        <<"read">> ->
            Path = text(Step, <<"path">>),
            case Expected of
                undefined ->
                    {Actual, _} = read_file(Client, Session, Path),
                    case Actual == base64:decode(text(Step, <<"contentBase64">>)) of
                        true -> ok;
                        false -> fail(<<"UNAVAILABLE">>, <<"file content differs">>)
                    end;
                _ -> expect_error(Expected, fun() -> read_file(Client, Session, Path) end)
            end;
        <<"list">> ->
            Paths = [text(Entry, <<"path">>) || Entry <- list_entries(Client, Session, text(Step, <<"path">>))],
            case Paths == maps:get(<<"paths">>, Step, []) of
                true -> ok;
                false -> fail(<<"UNAVAILABLE">>, <<"paths differ">>)
            end;
        <<"delete">> ->
            delete_file(Client, Session, text(Step, <<"path">>));
        <<"run">> ->
            Result = run(Client, Session, maps:get(<<"argv">>, Step, [])),
            State = case optional(Step, <<"state">>) of undefined -> <<"succeeded">>; S -> S end,
            case text(Result, <<"state">>) == State of
                true -> ok;
                false -> fail(<<"UNAVAILABLE">>, <<"state differs">>)
            end,
            case maps:is_key(<<"exitCode">>, Step) of
                true ->
                    case integer(Result, <<"exitCode">>) == integer(Step, <<"exitCode">>) of
                        true -> ok;
                        false -> fail(<<"UNAVAILABLE">>, <<"exit code differs">>)
                    end;
                false -> ok
            end,
            case maps:is_key(<<"stdout">>, Step) of
                true ->
                    case text(Result, <<"stdout">>) == text(Step, <<"stdout">>) of
                        true -> ok;
                        false -> fail(<<"UNAVAILABLE">>, <<"stdout differs">>)
                    end;
                false -> ok
            end;
        <<"idempotent">> ->
            Body = #{<<"idempotencyKey">> => <<ScenarioId/binary, "-key">>, <<"argv">> => maps:get(<<"argv">>, Step, [])},
            First = submit_command(Client, Session, Body),
            Second = submit_command(Client, Session, Body),
            case text(First, <<"id">>) == text(Second, <<"id">>) of
                true -> ok;
                false -> fail(<<"UNAVAILABLE">>, <<"idempotent operation id changed">>)
            end;
        _ ->
            fail(<<"UNAVAILABLE">>, <<"unknown scenario operation">>)
    end.

expect_error(Code, Action) ->
    try
        Action(),
        fail(<<"UNAVAILABLE">>, <<"expected error">>)
    catch
        throw:{remote_error, Actual, Message} ->
            case Actual == Code of
                true -> ok;
                false -> fail(Actual, Message)
            end
    end.

text(Map, Key) when is_map(Map) -> maps:get(Key, Map, <<>>).
optional(Map, Key) when is_map(Map) -> maps:get(Key, Map, undefined).
integer(Map, Key) when is_map(Map) -> maps:get(Key, Map, -1).

to_binary(Value) when is_binary(Value) -> Value;
to_binary(Value) when is_list(Value) -> list_to_binary(Value);
to_binary(Value) -> list_to_binary(io_lib:format("~p", [Value])).

to_list(Value) when is_binary(Value) -> binary_to_list(Value);
to_list(Value) when is_list(Value) -> Value;
to_list(Value) -> lists:flatten(io_lib:format("~p", [Value])).

fail(Code, Message) ->
    throw({remote_error, to_binary(Code), to_binary(Message)}).

catch_close(Client, Session) ->
    try close_session(Client, Session, <<"scenario-close">>)
    catch throw:{remote_error, _, _} -> ok
    end.
