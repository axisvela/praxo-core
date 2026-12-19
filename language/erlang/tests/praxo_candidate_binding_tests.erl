-module(praxo_candidate_binding_tests).

-export([run/0]).

run() ->
    Parent = self(),
    lists:foreach(
        fun(Mode) -> binding_mode(Mode, Parent) end,
        [named, all_registered, allow_all]
    ),
    io:format("erlang candidate binding tests passed~n").

allow(_Action) ->
    #{allowed => true, reason => <<>>}.

binding_mode(Mode, Parent) ->
    Key = make_ref(),
    put({Key, original}, 0),
    put({Key, replacement}, 0),
    put({Key, step}, 0),
    Original = praxo_agent:new_tool(<<"echo">>, <<"original">>, fun(_Arguments) ->
        put({Key, original}, get({Key, original}) + 1),
        <<"original">>
    end),
    Replacement = praxo_agent:new_tool(<<"echo">>, <<"replacement">>, fun(_Arguments) ->
        put({Key, replacement}, get({Key, replacement}) + 1),
        <<"replacement">>
    end),
    Model = fun(Request) ->
        model_step(Key, Mode, Parent, Request)
    end,
    Options0 = (praxo_candidate:new_options(Model))#{
        tools => [Original],
        policy => fun allow/1
    },
    Options =
        case Mode of
            named ->
                praxo_candidate:set_scope(Options0, [<<"echo">>]);
            all_registered ->
                praxo_candidate:all_registered_tools(Options0);
            allow_all ->
                praxo_candidate:allow_all_tools(Options0, true)
        end,
    Replaced = Options#{tools => [Replacement]},
    {ok, Result, _Returned} = praxo_candidate:run(
        Replaced,
        praxo_models:session(<<"binding">>),
        <<"go">>
    ),
    check(maps:get(output, Result) =:= <<"done">>, {Mode, binding_output}),
    receive
        {advertised, Mode, Advertised} ->
            check(
                Advertised =:= [{<<"echo">>, <<"original">>}],
                {Mode, binding_specs, Advertised}
            )
    after
        1000 ->
            erlang:error({Mode, advertised_timeout})
    end,
    check(get({Key, original}) =:= 1, {Mode, original_calls}),
    check(get({Key, replacement}) =:= 0, {Mode, replacement_calls}).

model_step(Key, Mode, Parent, Request) ->
    Step = get({Key, step}),
    case Step of
        0 ->
            put({Key, step}, 1),
            Advertised = [
                {maps:get(name, Tool), maps:get(description, Tool)}
             || Tool <- maps:get(tools, Request)
            ],
            Parent ! {advertised, Mode, Advertised},
            Response = praxo_models:response(
                praxo_models:message_assistant(
                    <<>>,
                    [praxo_models:tool_call(<<"c1">>, <<"echo">>, #{})]
                )
            ),
            {ok, Response, fun(NextRequest) -> model_step(Key, Mode, Parent, NextRequest) end};
        _ ->
            Response = praxo_models:response(
                praxo_models:message_assistant(<<"done">>)
            ),
            {ok, Response, fun(NextRequest) -> model_step(Key, Mode, Parent, NextRequest) end}
    end.

check(true, _Label) ->
    ok;
check(false, Label) ->
    erlang:error({binding_check_failed, Label}).
