#!/usr/bin/env escript
%%! -noshell

main(_) ->
    Script = escript:script_name(),
    Root = filename:dirname(filename:dirname(filename:dirname(filename:dirname(filename:dirname(Script))))),
    code:add_pathz(filename:join([Root, "language", "erlang", "build", "ebin"])),
    code:add_pathz(filename:join([Root, "kelivela-open", "sdk", "erlang", "ebin"])),
    Transport = fun fake_transport/4,
    Client = kelivela_open:new(<<"http://127.0.0.1:18080">>, <<"demo-token">>, Transport),
    Session = #{
        client => Client,
        sandbox => #{<<"id">> => <<"sbx-demo">>, <<"state">> => <<"ready">>},
        cleanup => destroy
    },
    Tools = kelivela:tools(Session),
    true = length(Tools) =:= 5,
    Write = tool(<<"fs.write">>, Tools),
    Write(#{<<"path">> => <<"notes.txt">>, <<"content">> => <<"hello from KELIVELA">>}),
    Read = tool(<<"fs.read">>, Tools),
    #{<<"content">> := <<"hello from KELIVELA">>} =
        Read(#{<<"path">> => <<"notes.txt">>}),
    Execute = tool(<<"fs.execute">>, Tools),
    #{<<"stdout">> := <<"ok\n">>} =
        Execute(#{<<"command">> => [<<"sh">>, <<"-c">>, <<"printf ok">>]}),
    io:format("kelivela example: ok~n").

tool(Name, Tools) ->
    [Tool] = [Item || #{name := ToolName} = Item <- Tools, ToolName =:= Name],
    maps:get(invoke, Tool).

fake_transport(post, Url, _Headers, _Body) ->
    case string:find(Url, "/operations") of
        nomatch -> {202, <<"{\"id\":\"sbx-demo\",\"state\":\"creating\"}">>};
        _ -> {202, <<"{\"id\":\"op-demo\",\"state\":\"queued\"}">>}
    end;
fake_transport(get, Url, _Headers, _Body) ->
    case string:find(Url, "/operations/") of
        nomatch ->
            case string:find(Url, "/entries") of
                nomatch ->
                    case string:find(Url, "/files") of
                        nomatch ->
                            {200, <<"{\"id\":\"sbx-demo\",\"state\":\"ready\"}">>};
                        _ ->
                            Target = target(Url),
                            Data = case erlang:get({file, Target}) of
                                undefined -> <<>>;
                                Value -> Value
                            end,
                            {200, iolist_to_binary(io_lib:format(
                                "{\"path\":\"~s\",\"name\":\"~s\",\"contentBase64\":\"~s\"}",
                                [Target, Target, Data]))}
                    end;
                _ -> {200, <<"{\"entries\":[]}">>}
            end;
        _ -> {200, <<"{\"id\":\"op-demo\",\"state\":\"succeeded\",\"exitCode\":0,\"stdout\":\"ok\\n\"}">>}
    end;
fake_transport(put, Url, _Headers, Body) ->
    Target = target(Url),
    Payload = json:decode(Body),
    erlang:put({file, Target}, maps:get(<<"contentBase64">>, Payload)),
    {200, iolist_to_binary(io_lib:format(
        "{\"path\":\"~s\",\"name\":\"~s\",\"size\":19}", [Target, Target]))};
fake_transport(delete, _Url, _Headers, _Body) ->
    {204, <<>>};
fake_transport(Method, _Url, _Headers, _Body) ->
    {404, iolist_to_binary(io_lib:format(
        "{\"error\":{\"code\":\"NOT_FOUND\",\"message\":\"~p\"}}", [Method]))}.

target(Url) ->
    [_, Query] = string:split(Url, "?"),
    [_, Value] = string:split(Query, "="),
    Value.
