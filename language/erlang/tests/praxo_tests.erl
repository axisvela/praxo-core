-module(praxo_tests).
-export([run/0]).

run() ->
    test_json(),
    test_toolcall(),
    test_jsonschema(),
    test_portable_pattern(),
    test_plugin(),
    test_plugin_process(),
    test_memory(),
    test_checkpoint(),
    test_context(),
    test_pii(),
    test_paths(),
    test_stream(),
    test_event(),
    test_structured(),
    test_agent(),
    test_agent_guards(),
    test_run_ids(),
    test_correlation(),
    test_agent_tool(),
    test_tool_selection(),
    test_fallback_state(),
    test_custom_model(),
    test_custom_model_error(),
    test_tool_spec_provider(),
    test_agent_pii(),
    test_agent_structured(),
    test_agent_structured_repair_cleanup(),
    test_agent_limits(),
    test_run_state_isolation(),
    test_agent_capacity(),
    test_agent_authorization(),
    test_agent_model_authorization(),
    test_policy_decisions(),
    test_agent_lifecycle(),
    test_agent_cancellation(),
    test_agent_cancellation_projection(),
    test_agent_stream(),
    test_agent_parallel(),
    test_agent_parallel_error(),
    test_agent_hitl(),
    test_sse(),
    test_openai_compatible(),
    test_httpc_chunked_limit(),
    test_anthropic(),
    test_gemini(),
    test_mcp(),
    test_harmovela(),
    test_otel(),
    test_otel_metrics(),
    test_event_redirect_refusal(),
    test_retriever(),
    test_delegation(),
    io:format("erlang tests passed~n").


test_agent_cancellation() ->
    put(cancel, false),
    Model = fun(_Request) ->
        put(cancel, true),
        {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)),
            praxo_agent:failing_model()}
    end,
    Options = (praxo_agent:new_agent_options(Model))#{
        cancellation => fun() -> get(cancel) end,
        events => praxo_sink:new()
    },
    {error, <<"AGENT_CANCELLED">>, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"run.failed">>],
        <<"erlang model cancellation events">>
    ),
    erase(cancel),
    put(tool_cancel, false),
    Tool = praxo_agent:new_tool(<<"wait">>, <<"wait">>, fun(_) ->
        put(tool_cancel, true),
        <<"ok">>
    end),
    ToolModel = fun(Request) ->
        case length(maps:get(messages, Request)) of
            1 ->
                {ok, praxo_models:response(praxo_models:message_assistant(<<>>, [
                    praxo_models:tool_call(<<"c1">>, <<"wait">>, #{})
                ])), praxo_agent:failing_model()};
            _ ->
                {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)),
                    praxo_agent:failing_model()}
        end
    end,
    ToolOptions = (praxo_agent:new_agent_options(ToolModel))#{
        tools => [Tool],
        cancellation => fun() -> get(tool_cancel) end,
        events => praxo_sink:new()
    },
    {error, <<"AGENT_CANCELLED">>, ToolReturned} = praxo_agent:run_agent(
        ToolOptions,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    check(
        praxo_sink:kinds(maps:get(events, ToolReturned)) ==
            [<<"run.started">>, <<"tool.call">>, <<"run.failed">>],
        <<"erlang tool cancellation events">>
    ),
    erase(tool_cancel).

is_cancel_projection_part(Part) when is_map(Part) ->
    maps:get(kind, Part, undefined) =:= <<"values">> andalso
        maps:get(step, Part, undefined) =:= 0 andalso
        maps:get(data, Part, undefined) =:=
            #{<<"status">> => <<"cancelled">>, <<"reason">> => <<"AGENT_CANCELLED">>};
is_cancel_projection_part(_Part) ->
    false.

index_of(Item, List) ->
    index_of(Item, List, 0).

index_of(_Item, [], _Index) ->
    undefined;
index_of(Item, [Item | _Rest], Index) ->
    Index;
index_of(Item, [_Head | Rest], Index) ->
    index_of(Item, Rest, Index + 1).

test_agent_cancellation_projection() ->
    put(cancel_projection_order, []),
    put(cancel_projection_parts, []),
    put(cancel_projection_cancel, false),
    Model = fun(_Request) ->
        put(cancel_projection_cancel, true),
        {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)),
            praxo_agent:failing_model()}
    end,
    Sink = #{
        handler => fun(Event) ->
            Kind = maps:get(kind, Event),
            put(cancel_projection_order,
                get(cancel_projection_order) ++ [{event, Kind}])
        end,
        kinds => []
    },
    Options = (praxo_agent:new_agent_options(Model))#{
        cancellation => fun() -> get(cancel_projection_cancel) end,
        on_stream => fun(Part) ->
            put(cancel_projection_parts,
                get(cancel_projection_parts) ++ [Part]),
            Tag = case is_cancel_projection_part(Part) of
                true -> {cancellation_projection, maps:get(data, Part)};
                false -> {stream, maps:get(kind, Part)}
            end,
            put(cancel_projection_order,
                get(cancel_projection_order) ++ [Tag])
        end,
        events => Sink
    },
    {error, <<"AGENT_CANCELLED">>, Returned} = praxo_agent:run_agent(
        Options, praxo_models:session(<<"s1">>), <<"go">>
    ),
    Projections = [Part || Part <- get(cancel_projection_parts),
        is_cancel_projection_part(Part)],
    check(length(Projections) =:= 1, <<"erlang cancellation projection once">>),
    [Projection] = Projections,
    check(
        maps:get(kind, Projection) =:= <<"values">> andalso
            maps:get(step, Projection) =:= 0 andalso
            maps:get(data, Projection) =:=
                #{<<"status">> => <<"cancelled">>,
                  <<"reason">> => <<"AGENT_CANCELLED">>},
        <<"erlang cancellation projection payload">>
    ),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"run.failed">>],
        <<"erlang cancellation projection terminal events">>
    ),
    Order = get(cancel_projection_order),
    ProjectionIndex = index_of(
        {cancellation_projection,
         #{<<"status">> => <<"cancelled">>, <<"reason">> => <<"AGENT_CANCELLED">>}},
        Order
    ),
    FailedIndex = index_of({event, <<"run.failed">>}, Order),
    check(
        ProjectionIndex =/= undefined andalso FailedIndex =/= undefined andalso
            ProjectionIndex < FailedIndex,
        <<"erlang cancellation projection before run.failed">>
    ),
    put(cancel_projection_cancel, false),
    put(cancel_projection_order, []),
    put(cancel_projection_parts, []),
    FailingOptions = Options#{
        on_stream => fun(Part) ->
            put(cancel_projection_parts,
                get(cancel_projection_parts) ++ [Part]),
            case is_cancel_projection_part(Part) of
                true -> erlang:error(stream_projection_failed);
                false -> ok
            end
        end
    },
    {error, <<"AGENT_CANCELLED">>, FailedReturned} = praxo_agent:run_agent(
        FailingOptions, praxo_models:session(<<"s1">>), <<"go">>
    ),
    check(
        length([Part || Part <- get(cancel_projection_parts),
            is_cancel_projection_part(Part)]) =:= 1,
        <<"erlang failing stream cancellation projection once">>
    ),
    check(
        praxo_sink:kinds(maps:get(events, FailedReturned)) ==
            [<<"run.started">>, <<"run.failed">>],
        <<"erlang failing stream terminal events">>
    ),
    erase(cancel_projection_order),
    erase(cancel_projection_parts),
    erase(cancel_projection_cancel).

test_agent_stream() ->
    put(streams, []),
    Options = (praxo_agent:new_agent_options(praxo_agent:static_model(<<"done">>)))#{
        on_stream => fun(Part) ->
            Kind = maps:get(kind, Part),
            put(streams, get(streams) ++ [Kind]),
            case Kind of
                <<"messages">> -> throw(stream_failed);
                _ -> ok
            end
        end,
        events => praxo_sink:new()
    },
    {error, <<"STREAM_ERROR">>, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    check(get(streams) == [<<"values">>, <<"messages">>], <<"erlang stream parts">>),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"run.failed">>],
        <<"erlang stream failure events">>
    ),
    erase(streams).

test_agent_parallel() ->
    Parent = self(),
    Release = atomics:new(1, []),
    Tool = fun(Name) ->
        praxo_agent:new_tool(Name, Name, fun(_) ->
            Parent ! {started, Name},
            wait_release(Release),
            Name
        end)
    end,
    Model = fun Loop(Request) ->
        case length(maps:get(messages, Request)) of
            1 ->
                Calls = [
                    praxo_models:tool_call(<<"c1">>, <<"a">>, #{}),
                    praxo_models:tool_call(<<"c2">>, <<"b">>, #{})
                ],
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<>>, Calls)
                ), Loop};
            _ ->
                Ids = [
                    maps:get(tool_id, Message)
                 || Message <- maps:get(messages, Request),
                    maps:get(role, Message) == <<"tool">>
                ],
                Parent ! {order, Ids},
                {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)),
                    Loop}
        end
    end,
    Options = (praxo_agent:new_agent_options(Model))#{
        tools => [Tool(<<"a">>), Tool(<<"b">>)],
        max_parallel_tools => 2
    },
    _Pid = spawn(fun() ->
        Result =
            try
                praxo_agent:run_agent(
                    Options,
                    praxo_models:session(<<"s1">>),
                    <<"go">>
                )
            catch
                Class:Reason:Stack -> {crashed, Class, Reason, Stack}
            end,
        Parent ! {agent_result, Result}
    end),
    Started = [receive_started(), receive_started()],
    check(
        lists:sort(Started) == [{started, <<"a">>}, {started, <<"b">>}],
        <<"erlang parallel starts">>
    ),
    atomics:put(Release, 1, 1),
    receive
        {agent_result, {ok, Result, _}} ->
            check(maps:get(output, Result) == <<"done">>, <<"erlang parallel result">>);
        {agent_result, Other} ->
            erlang:error({parallel_agent_failed, Other})
    after
        5000 -> erlang:error(parallel_result_timeout)
    end,
    receive
        {order, Ids} ->
            check(Ids == [<<"c1">>, <<"c2">>], <<"erlang parallel order">>)
    after
        5000 -> erlang:error(parallel_order_timeout)
    end.

receive_started() ->
    receive
        {started, Name} -> {started, Name}
    after
        2000 -> erlang:error(parallel_start_timeout)
    end.

wait_release(Ref) -> wait_release(Ref, 300).

wait_release(_Ref, 0) -> erlang:error(parallel_release_timeout);
wait_release(Ref, Attempts) ->
    case atomics:get(Ref, 1) of
        1 -> ok;
        _ ->
            timer:sleep(10),
            wait_release(Ref, Attempts - 1)
    end.

test_agent_parallel_error() ->
    Parent = self(),
    Release = atomics:new(1, []),
    CrashTool = praxo_agent:new_tool(<<"crash">>, <<"crash">>, fun(_) ->
        exit(worker_failed)
    end),
    BlockTool = praxo_agent:new_tool(<<"block">>, <<"block">>, fun(_) ->
        wait_release(Release),
        Parent ! {finished, block},
        <<"ok">>
    end),
    Model = fun Loop(_Request) ->
        {ok, praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"crash">>, #{}),
                praxo_models:tool_call(<<"c2">>, <<"block">>, #{})
            ])
        ), Loop}
    end,
    Options = (praxo_agent:new_agent_options(Model))#{
        tools => [CrashTool, BlockTool],
        max_parallel_tools => 2
    },
    Result =
        try
            praxo_agent:run_agent(Options, praxo_models:session(<<"s1">>), <<"go">>)
        catch
            Class:Reason:Stack -> {crashed, Class, Reason, Stack}
        end,
    case Result of
        {error, <<"worker_failed">>, _} -> ok;
        {crashed, _, _, _} -> erlang:error({parallel_error_crashed, Result});
        _ -> erlang:error({parallel_error_unexpected, Result})
    end,
    atomics:put(Release, 1, 1),
    receive
        {finished, block} -> erlang:error(parallel_error_orphan_survived)
    after
        300 -> ok
    end,
    flush_mailbox().

test_sse() ->
    check(
        praxo_sse:parse(
            <<"data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"
              "data: [DONE]\n\n">>
        ) == {ok, <<"hi">>},
        <<"erlang sse complete">>
    ),
    check(
        praxo_sse:parse(
            <<"data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n">>
        ) == {error, <<"MODEL_STREAM">>},
        <<"erlang sse truncated">>
    ),
    check(
        praxo_sse:parse(<<"data: {\"choices\"\n\n">>) ==
            {error, <<"MODEL_STREAM">>},
        <<"erlang sse half packet">>
    ).

test_openai_compatible() ->
    Parent = self(),
    {ok, Data} = praxo_json:parse(<<
        "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"hello\","
        "\"tool_calls\":[{\"id\":\"call-1\",\"type\":\"function\",\"function\":"
        "{\"name\":\"echo\",\"arguments\":\"{\\\"text\\\":\\\"hi\\\"}\"}}]},"
        "\"finish_reason\":\"tool_calls\"}],"
        "\"usage\":{\"prompt_tokens\":7,\"completion_tokens\":3}}"
    >>),
    Transport = fun(Path, Payload) ->
        Parent ! {openai_path, Path},
        Parent ! {openai_payload, Payload},
        {ok, Data}
    end,
    Adapter = praxo_openai_compatible:new(
        <<"https://example.test/v1/">>,
        <<"test-model">>,
        #{api_key => <<"secret">>, transport => Transport}
    ),
    Request = (praxo_models:request(
        [
            praxo_models:message(<<"system">>, <<"sys">>),
            praxo_models:message(<<"user">>, <<"hi">>),
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"call-1">>, <<"echo">>, #{<<"text">> => <<"hi">>})
            ]),
            praxo_models:message_tool(<<"{\"ok\":true}">>, <<"call-1">>)
        ],
        [praxo_models:tool_spec(<<"echo">>, <<"Echo">>)]
    ))#{tool_choice => <<"auto">>},
    {ok, Response, _} = praxo_openai_compatible:generate(Adapter, Request),
    receive
        {openai_path, Path} ->
            check(Path == <<"/chat/completions">>, <<"openai path">>)
    after 1000 -> erlang:error(openai_path_timeout)
    end,
    receive
        {openai_payload, Payload} ->
            #{<<"model">> := <<"test-model">>,
              <<"messages">> := [System, User, Assistant, Tool],
              <<"tools">> := [ToolSpec],
              <<"tool_choice">> := <<"auto">>} = Payload,
            check(maps:get(<<"content">>, System) == <<"sys">>, <<"openai system">>),
            check(maps:get(<<"content">>, User) == <<"hi">>, <<"openai user">>),
            [Call] = maps:get(<<"tool_calls">>, Assistant),
            #{<<"id">> := <<"call-1">>,
              <<"type">> := <<"function">>,
              <<"function">> := Function} = Call,
            check(maps:get(<<"name">>, Function) == <<"echo">>, <<"openai call name">>),
            {ok, Arguments} = praxo_json:parse(maps:get(<<"arguments">>, Function)),
            check(
                praxo_json:equals(Arguments, #{<<"text">> => <<"hi">>}),
                <<"openai call arguments">>
            ),
            check(maps:get(<<"tool_call_id">>, Tool) == <<"call-1">>, <<"openai tool id">>),
            #{<<"type">> := <<"function">>, <<"function">> := ToolFunction} = ToolSpec,
            check(maps:get(<<"name">>, ToolFunction) == <<"echo">>, <<"openai tool name">>),
            check(
                maps:get(<<"parameters">>, ToolFunction) == #{<<"type">> => <<"object">>},
                <<"openai tool parameters">>
            )
    after 1000 -> erlang:error(openai_payload_timeout)
    end,
    Message = maps:get(message, Response),
    check(maps:get(content, Message) == <<"hello">>, <<"openai response content">>),
    [ResponseCall] = maps:get(tool_calls, Message),
    check(maps:get(id, ResponseCall) == <<"call-1">>, <<"openai response call id">>),
    check(maps:get(name, ResponseCall) == <<"echo">>, <<"openai response call name">>),
    check(
        maps:get(<<"text">>, maps:get(arguments, ResponseCall)) == <<"hi">>,
        <<"openai response arguments">>
    ),
    check(
        praxo_json:equals(maps:get(usage, Response), praxo_models:usage(7, 3)),
        <<"openai response usage">>
    ),
    check(maps:get(finish_reason, Response) == <<"tool_calls">>, <<"openai finish reason">>),
    Model = praxo_openai_compatible:model(
        praxo_openai_compatible:new(<<"https://example.test/v1">>, <<"test-model">>,
            #{transport => fun(_, _) -> {ok, Data} end})
    ),
    {ok, _, _} = Model(Request),
    StreamTransport = fun(Path, Payload) ->
        Parent ! {stream_path, Path},
        Parent ! {stream_payload, Payload},
        {ok, <<
            "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n"
            "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n"
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,"
            "\"id\":\"call-1\",\"function\":{\"name\":\"ec\","
            "\"arguments\":\"{\\\"text\\\":\"}}]}}]}\n\n"
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,"
            "\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}],"
            "\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}\n\n"
            "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n"
            "data: [DONE]\n\n"
        >>}
    end,
    Streaming = praxo_openai_compatible:new(
        <<"https://example.test/v1">>,
        <<"test-model">>,
        #{api_key => <<"secret">>, stream_transport => StreamTransport}
    ),
    OnDelta = fun(Delta) -> Parent ! {delta, Delta} end,
    {ok, StreamResponse, _} =
        praxo_openai_compatible:generate_stream(Streaming, Request, OnDelta),
    receive
        {stream_path, StreamPath} ->
            check(StreamPath == <<"/chat/completions">>, <<"openai stream path">>)
    after 1000 -> erlang:error(openai_stream_path_timeout)
    end,
    receive
        {stream_payload, StreamPayload} ->
            check(maps:get(<<"stream">>, StreamPayload) == true,
                <<"openai stream flag">>)
    after 1000 -> erlang:error(openai_stream_payload_timeout)
    end,
    receive
        {delta, Delta1} -> check(Delta1 == <<"he">>, <<"openai stream delta 1">>)
    after 1000 -> erlang:error(openai_stream_delta_timeout)
    end,
    receive
        {delta, Delta2} -> check(Delta2 == <<"llo">>, <<"openai stream delta 2">>)
    after 1000 -> erlang:error(openai_stream_delta_timeout)
    end,
    StreamMessage = maps:get(message, StreamResponse),
    check(maps:get(content, StreamMessage) == <<"hello">>,
        <<"openai stream content">>),
    [StreamCall] = maps:get(tool_calls, StreamMessage),
    check(maps:get(id, StreamCall) == <<"call-1">>, <<"openai stream call id">>),
    check(maps:get(name, StreamCall) == <<"echo">>, <<"openai stream call name">>),
    check(maps:get(<<"text">>, maps:get(arguments, StreamCall)) == <<"hi">>,
        <<"openai stream arguments">>),
    check(praxo_json:equals(maps:get(usage, StreamResponse), praxo_models:usage(4, 2)),
        <<"openai stream usage">>),
    check(maps:get(finish_reason, StreamResponse) == <<"tool_calls">>,
        <<"openai stream finish reason">>),
    {ok, Invalid} = praxo_json:parse(<<
        "{\"choices\":[{\"message\":{\"content\":\"\",\"tool_calls\":[{\"id\":\"call-1\","
        "\"function\":{\"name\":\"echo\",\"arguments\":\"not json\"}}]}}]}"
    >>),
    {error, <<"PROVIDER_JSON">>, _} = praxo_openai_compatible:generate(
        praxo_openai_compatible:new(<<"https://example.test/v1">>, <<"m">>,
            #{transport => fun(_, _) -> {ok, Invalid} end}),
        Request
    ),
    {error, <<"PROVIDER_HTTP">>, _} = praxo_openai_compatible:generate(
        praxo_openai_compatible:new(<<>>, <<"m">>),
        Request
    ),
    {error, <<"PROVIDER_HTTP">>, _} = praxo_openai_compatible:generate(
        praxo_openai_compatible:new(<<"https://example.test/v1">>, <<"m">>,
            #{transport => fun(_, _) -> {error, <<"PROVIDER_HTTP">>} end}),
        Request
    ).

test_anthropic() ->
    Parent = self(),
    {ok, Data} = praxo_json:parse(<<
        "{\"content\":[{\"type\":\"text\",\"text\":\"hello\"},"
        "{\"type\":\"tool_use\",\"id\":\"tool-1\",\"name\":\"echo\","
        "\"input\":{\"text\":\"hi\"}}],"
        "\"stop_reason\":\"end_turn\","
        "\"usage\":{\"input_tokens\":3,\"output_tokens\":4,"
        "\"cache_read_input_tokens\":2}}"
    >>),
    Transport = fun(Path, Payload) ->
        Parent ! {anthropic_path, Path},
        Parent ! {anthropic_payload, Payload},
        {ok, Data}
    end,
    Adapter = praxo_anthropic:new(
        <<"https://example.test">>,
        <<"claude-test">>,
        #{api_key => <<"ak">>, transport => Transport}
    ),
    Request = (praxo_models:request(
        [
            praxo_models:message(<<"system">>, <<"be brief">>),
            praxo_models:message(<<"user">>, <<"hi">>)
        ],
        [praxo_models:tool_spec(<<"echo">>, <<"Echo">>)]
    ))#{tool_choice => <<"auto">>},
    {ok, Response, _} = praxo_anthropic:generate(Adapter, Request),
    receive
        {anthropic_path, Path} -> check(Path == <<"/v1/messages">>, <<"anthropic path">>)
    after 1000 -> erlang:error(anthropic_path_timeout)
    end,
    receive
        {anthropic_payload, Payload} ->
            check(maps:get(<<"system">>, Payload) == <<"be brief">>, <<"anthropic system">>),
            [Tool] = maps:get(<<"tools">>, Payload),
            check(maps:get(<<"input_schema">>, Tool) == #{<<"type">> => <<"object">>},
                  <<"anthropic tools">>),
            check(maps:get(<<"tool_choice">>, Payload) == #{<<"type">> => <<"auto">>},
                  <<"anthropic tool choice">>)
    after 1000 -> erlang:error(anthropic_payload_timeout)
    end,
    Message = maps:get(message, Response),
    check(maps:get(content, Message) == <<"hello">>, <<"anthropic content">>),
    [Call] = maps:get(tool_calls, Message),
    check(maps:get(id, Call) == <<"tool-1">>, <<"anthropic call id">>),
    check(maps:get(<<"text">>, maps:get(arguments, Call)) == <<"hi">>,
          <<"anthropic arguments">>),

    Events = [
        #{<<"type">> => <<"message_start">>,
          <<"message">> => #{<<"usage">> => #{<<"input_tokens">> => 4,
                                             <<"cache_read_input_tokens">> => 1}}},
        #{<<"type">> => <<"content_block_start">>, <<"index">> => 0,
          <<"content_block">> => #{<<"type">> => <<"text">>, <<"text">> => <<>>}},
        #{<<"type">> => <<"content_block_delta">>, <<"index">> => 0,
          <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => <<"he">>}},
        #{<<"type">> => <<"content_block_delta">>, <<"index">> => 0,
          <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => <<"llo">>}},
        #{<<"type">> => <<"content_block_start">>, <<"index">> => 1,
          <<"content_block">> => #{<<"type">> => <<"tool_use">>, <<"id">> => <<"call-1">>,
                                   <<"name">> => <<"echo">>, <<"input">> => #{}}},
        #{<<"type">> => <<"content_block_delta">>, <<"index">> => 1,
          <<"delta">> => #{<<"type">> => <<"input_json_delta">>,
                           <<"partial_json">> => <<"{\"text\":">>}},
        #{<<"type">> => <<"content_block_delta">>, <<"index">> => 1,
          <<"delta">> => #{<<"type">> => <<"input_json_delta">>,
                           <<"partial_json">> => <<"\"hi\"}">>}},
        #{<<"type">> => <<"message_delta">>,
          <<"delta">> => #{<<"stop_reason">> => <<"tool_use">>},
          <<"usage">> => #{<<"output_tokens">> => 2}},
        #{<<"type">> => <<"message_stop">>}
    ],
    StreamText = iolist_to_binary(lists:join(<<"\n\n">>,
        [<<"data: ", (praxo_json:encode(Event))/binary>> || Event <- Events])),
    StreamTransport = fun(StreamPath, StreamPayload) ->
        Parent ! {anthropic_stream_path, StreamPath},
        Parent ! {anthropic_stream_payload, StreamPayload},
        {ok, StreamText}
    end,
    StreamAdapter = praxo_anthropic:new(
        <<"https://example.test">>,
        <<"claude-test">>,
        #{api_key => <<"ak">>, stream_transport => StreamTransport}
    ),
    {ok, StreamResponse, _} = praxo_anthropic:generate_stream(
        StreamAdapter, Request, fun(Delta) -> Parent ! {anthropic_delta, Delta} end),
    receive
        {anthropic_stream_path, StreamPath} ->
            check(StreamPath == <<"/v1/messages">>, <<"anthropic stream path">>)
    after 1000 -> erlang:error(anthropic_stream_path_timeout)
    end,
    receive
        {anthropic_stream_payload, StreamPayload} ->
            check(maps:get(<<"stream">>, StreamPayload) == true,
                  <<"anthropic stream flag">>)
    after 1000 -> erlang:error(anthropic_stream_payload_timeout)
    end,
    receive
        {anthropic_delta, <<"he">>} -> ok
    after 1000 -> erlang:error(anthropic_stream_delta_timeout)
    end,
    receive
        {anthropic_delta, <<"llo">>} -> ok
    after 1000 -> erlang:error(anthropic_stream_delta_timeout)
    end,
    StreamMessage = maps:get(message, StreamResponse),
    check(maps:get(content, StreamMessage) == <<"hello">>,
          <<"anthropic stream content">>),
    [StreamCall] = maps:get(tool_calls, StreamMessage),
    check(maps:get(id, StreamCall) == <<"call-1">>, <<"anthropic stream call id">>),
    check(maps:get(name, StreamCall) == <<"echo">>, <<"anthropic stream call name">>),
    check(maps:get(<<"text">>, maps:get(arguments, StreamCall)) == <<"hi">>,
          <<"anthropic stream arguments">>),
    check(maps:get(finish_reason, StreamResponse) == <<"tool_use">>,
          <<"anthropic stream finish reason">>).

test_gemini() ->
    Parent = self(),
    {ok, Data} = praxo_json:parse(<<
        "{\"candidates\":[{\"content\":{\"parts\":["
        "{\"text\":\"hello\"},{\"functionCall\":{\"name\":\"echo\","
        "\"args\":{\"text\":\"hi\"}}}]},\"finishReason\":\"STOP\"}],"
        "\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4}}"
    >>),
    Transport = fun(Path, Payload) ->
        Parent ! {gemini_path, Path},
        Parent ! {gemini_payload, Payload},
        {ok, Data}
    end,
    Adapter = praxo_gemini:new(
        <<"https://example.test">>,
        <<"gemini-test">>,
        #{api_key => <<"gk">>, transport => Transport}
    ),
    Request = (praxo_models:request(
        [
            praxo_models:message(<<"system">>, <<"be brief">>),
            praxo_models:message(<<"user">>, <<"hi">>)
        ],
        [praxo_models:tool_spec(<<"echo">>, <<"Echo">>)]
    ))#{tool_choice => <<"auto">>},
    {ok, Response, _} = praxo_gemini:generate(Adapter, Request),
    receive
        {gemini_path, Path} ->
            check(binary:match(Path, <<":generateContent">>) =/= nomatch, <<"gemini path">>)
    after 1000 -> erlang:error(gemini_path_timeout)
    end,
    receive
        {gemini_payload, Payload} ->
            System = maps:get(<<"system_instruction">>, Payload),
            [Part] = maps:get(<<"parts">>, System),
            check(maps:get(<<"text">>, Part) == <<"be brief">>, <<"gemini system">>),
            Config = maps:get(<<"toolConfig">>, Payload),
            Calling = maps:get(<<"functionCallingConfig">>, Config),
            check(maps:get(<<"mode">>, Calling) == <<"AUTO">>, <<"gemini tool mode">>)
    after 1000 -> erlang:error(gemini_payload_timeout)
    end,
    Message = maps:get(message, Response),
    check(maps:get(content, Message) == <<"hello">>, <<"gemini content">>),
    [Call] = maps:get(tool_calls, Message),
    check(maps:get(name, Call) == <<"echo">>, <<"gemini call name">>),
    check(maps:get(<<"text">>, maps:get(arguments, Call)) == <<"hi">>,
          <<"gemini arguments">>),

    StreamTransport = fun(Path, _Payload) ->
        Parent ! {gemini_stream_path, Path},
        {ok, <<
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}"
            "\n\n"
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"},"
            "{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]},"
            "\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":4,"
            "\"candidatesTokenCount\":2}}"
        >>}
    end,
    StreamAdapter = praxo_gemini:new(
        <<"https://example.test">>,
        <<"gemini-test">>,
        #{api_key => <<"gk">>, stream_transport => StreamTransport}
    ),
    {ok, StreamResponse, _} = praxo_gemini:generate_stream(
        StreamAdapter,
        Request,
        fun(Delta) -> Parent ! {gemini_delta, Delta} end
    ),
    receive
        {gemini_stream_path, StreamPath} ->
            check(binary:match(StreamPath, <<":streamGenerateContent?alt=sse">>) =/= nomatch,
                  <<"gemini stream path">>)
    after 1000 -> erlang:error(gemini_stream_path_timeout)
    end,
    receive
        {gemini_delta, <<"he">>} -> ok
    after 1000 -> erlang:error(gemini_delta_he_timeout)
    end,
    receive
        {gemini_delta, <<"llo">>} -> ok
    after 1000 -> erlang:error(gemini_delta_llo_timeout)
    end,
    StreamMessage = maps:get(message, StreamResponse),
    check(maps:get(content, StreamMessage) == <<"hello">>,
          <<"gemini stream content">>),
    [StreamCall] = maps:get(tool_calls, StreamMessage),
    check(maps:get(name, StreamCall) == <<"echo">>, <<"gemini stream call">>),
    StreamUsage = maps:get(usage, StreamResponse),
    check(maps:get(input_tokens, StreamUsage) == 4, <<"gemini stream input">>),
    check(maps:get(output_tokens, StreamUsage) == 2, <<"gemini stream output">>),
    check(maps:get(finish_reason, StreamResponse) == <<"STOP">>,
          <<"gemini stream finish">>).

test_mcp() ->
    Transport = fun(Method, Params, _Timeout) ->
        case Method of
            <<"initialize">> ->
                {ok, #{<<"protocolVersion">> => <<"2024-11-05">>,
                       <<"serverInfo">> => #{<<"name">> => <<"fake">>}}};
            <<"tools/list">> ->
                case maps:get(<<"cursor">>, Params, undefined) of
                    undefined ->
                        {ok, #{<<"tools">> => [#{<<"name">> => <<"add">>}],
                               <<"nextCursor">> => <<"next">>}};
                    _ ->
                        {ok, #{<<"tools">> => [#{<<"name">> => <<"echo">>}]}}
                end;
            <<"tools/call">> ->
                case maps:get(<<"name">>, Params) of
                    <<"echo">> -> {ok, #{<<"structuredContent">> => #{<<"ok">> => true}}};
                    <<"text">> -> {ok, #{<<"content">> => [
                        #{<<"type">> => <<"text">>, <<"text">> => <<"hello">>}]}};
                    <<"fail">> -> {ok, #{<<"isError">> => true}};
                    _ -> {error, <<"MCP_TIMEOUT">>}
                end
        end
    end,
    Client = praxo_mcp:new(#{transport => Transport}),
    {ok, Started} = praxo_mcp:start(Client),
    check(maps:get(protocol_version, Started) == <<"2024-11-05">>,
          <<"mcp protocol version">>),
    {ok, Tools} = praxo_mcp:list_tools(Started),
    check([maps:get(<<"name">>, Tool) || Tool <- Tools] == [<<"add">>, <<"echo">>],
          <<"mcp paginated tools">>),
    {ok, Structured} = praxo_mcp:call_tool(Started, <<"echo">>, #{}),
    check(maps:get(<<"ok">>, Structured) == true, <<"mcp structured tool">>),
    {ok, Text} = praxo_mcp:call_tool(Started, <<"text">>, #{}),
    check(Text == <<"hello">>, <<"mcp text tool">>),
    {error, <<"MCP_TOOL_ERROR">>} = praxo_mcp:call_tool(Started, <<"fail">>, #{}),
    {error, <<"MCP_TIMEOUT">>} = praxo_mcp:call_tool(Started, <<"hang">>, #{}),
    Notified = ets:new(mcp_notified, [set, public]),
    MapTransport = #{
        request => fun
            (<<"initialize">>, _Params, _Timeout) ->
                {ok, #{<<"protocolVersion">> => <<"2025-03-26">>,
                       <<"serverInfo">> => #{}}};
            (_Method, _Params, _Timeout) ->
                {ok, #{}}
        end,
        notify => fun(Method, _Params) ->
            ets:insert(Notified, {Method})
        end,
        close => fun() ->
            ets:insert(Notified, {closed})
        end
    },
    MapClient = praxo_mcp:new(#{
        transport => MapTransport,
        protocol_version => <<"2025-03-26">>
    }),
    {ok, MapStarted} = praxo_mcp:start(MapClient),
    check(maps:get(protocol_version, MapStarted) == <<"2025-03-26">>,
          <<"mcp http protocol version">>),
    check(lists:member({<<"notifications/initialized">>}, ets:tab2list(Notified)),
          <<"mcp http notify">>),
    ok = praxo_mcp:close(MapStarted),
    check(lists:member({closed}, ets:tab2list(Notified)), <<"mcp http close">>),
    ets:delete(Notified),
    ok.

test_harmovela() ->
    Parent = self(),
    Transport = fun(Path, Body, Headers) ->
        Parent ! {harmovela_path, Path},
        Parent ! {harmovela_body, Body},
        Parent ! {harmovela_headers, Headers},
        {ok, 200, <<>>}
    end,
    Sink = praxo_harmovela:new(
        <<"http://example.test/aep/api/">>,
        #{transport => Transport, clock => fun() -> {1700000000, 123456789} end}
    ),
    Event = praxo_models:event(
        <<"tool.call">>, <<"s1">>, <<"run-123">>, #{<<"name">> => <<"echo">>}
    ),
    ok = praxo_harmovela:emit(Sink, Event),
    receive
        {harmovela_path, Path} ->
            check(Path == <<"/events">>, <<"harmovela path">>)
    after 1000 -> erlang:error(harmovela_path_timeout)
    end,
    receive
        {harmovela_headers, Headers} ->
            check(
                lists:member({"content-type", "application/json"}, Headers),
                <<"harmovela content type">>
            )
    after 1000 -> erlang:error(harmovela_headers_timeout)
    end,
    receive
        {harmovela_body, Body} ->
            {ok, Envelope} = praxo_json:parse(Body),
            check(
                praxo_json:get_string(Envelope, <<"spec_version">>) == <<"0.2">>,
                <<"harmovela spec version">>
            ),
            check(
                praxo_json:get_string(Envelope, <<"id">>) ==
                    <<"run-123-1700000000123456789">>,
                <<"harmovela id">>
            ),
            check(
                praxo_json:get_string(Envelope, <<"type">>) == <<"tool.call">>,
                <<"harmovela type">>
            ),
            check(
                praxo_json:get_string(Envelope, <<"source">>) == <<"praxo-core">>,
                <<"harmovela source">>
            ),
            check(
                praxo_json:get_string(Envelope, <<"created_at">>) ==
                    <<"2023-11-14T22:13:20.123456789Z">>,
                <<"harmovela created at">>
            ),
            check(
                praxo_json:equals(
                    praxo_json:get_object(Envelope, <<"payload">>),
                    #{
                        <<"name">> => <<"echo">>,
                        <<"session_id">> => <<"s1">>,
                        <<"run_id">> => <<"run-123">>
                    }
                ),
                <<"harmovela payload">>
            )
    after 1000 -> erlang:error(harmovela_body_timeout)
    end,
    Failed = praxo_harmovela:new(
        <<"http://example.test/aep/api">>,
        #{
            transport => fun(_, _, _) -> {ok, 500, <<"boom">>} end,
            clock => fun() -> {1700000000, 123456789} end
        }
    ),
    check(
        praxo_harmovela:emit(Failed, Event) ==
            {error, {http_status, 500, <<"boom">>}},
        <<"harmovela non-2xx">>
    ),
    AgentSink = praxo_harmovela:new(
        <<"http://example.test/aep/api">>,
        #{transport => fun(_, _, _) -> {ok, 204, <<>>} end}
    ),
    Emitted = praxo_sink:emit(AgentSink, Event),
    check(
        praxo_sink:kinds(Emitted) == [<<"tool.call">>],
        <<"harmovela sink seam">>
    ).

tool_model() ->
    praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"hi">>})
            ]),
            praxo_models:usage(0, 0)
        ),
        praxo_models:response(
            praxo_models:message_assistant(<<"done">>),
            praxo_models:usage(0, 0)
        )
    ]).

test_agent_hitl() ->
    Model = praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>,
                                       #{<<"value">> => <<"original">>})
            ]),
            praxo_models:usage(0, 0)
        ),
        praxo_models:response(
            praxo_models:message_assistant(<<"done">>),
            praxo_models:usage(0, 0)
        )
    ]),
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>),
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{
        tools => [Tool],
        interrupt_on => [<<"echo">>],
        on_interrupt_decision => fun(_Interrupt) ->
            #{action => <<"approve">>}
        end
    },
    {ok, Result, Returned} = praxo_agent:run_agent(
        Options, praxo_models:session(<<"s1">>), <<"go">>
    ),
    check(maps:get(output, Result) == <<"done">>, <<"hitl approve output">>),
    check(maps:get(calls, hd(maps:get(tools, Returned))) == 1,
          <<"hitl approve calls">>),

    Parent = self(),
    Model2 = praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>,
                                       #{<<"value">> => <<"original">>})
            ]),
            praxo_models:usage(0, 0)
        ),
        praxo_models:response(
            praxo_models:message_assistant(<<"done">>),
            praxo_models:usage(0, 0)
        )
    ]),
    Options2 = (praxo_agent:new_agent_options(Model2))#{
        tools => [Tool],
        policy => fun(Action) ->
            case maps:get(kind, Action) of
                <<"tool.invoke">> -> Parent ! hitl_auth;
                _ -> ok
            end,
            #{allowed => true, reason => <<>>}
        end,
        interrupt_on => [<<"echo">>],
        on_interrupt_decision => fun(_Interrupt) ->
            #{action => <<"edit">>,
              arguments => #{<<"value">> => <<"edited">>}}
        end
    },
    {ok, _, _} = praxo_agent:run_agent(
        Options2, praxo_models:session(<<"s1">>), <<"go">>
    ),
    receive hitl_auth -> ok after 0 -> error(missing_hitl_auth) end,
    receive hitl_auth -> ok after 0 -> error(missing_hitl_reauth) end,

    Model3 = praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>,
                                       #{<<"value">> => <<"original">>})
            ]),
            praxo_models:usage(0, 0)
        )
    ]),
    Options3 = (praxo_agent:new_agent_options(Model3))#{
        tools => [Tool],
        interrupt_on => [<<"echo">>],
        on_interrupt_decision => fun(_Interrupt) ->
            #{action => <<"reject">>}
        end
    },
    {error, <<"AGENT_APPROVAL_DENIED">>, _} = praxo_agent:run_agent(
        Options3, praxo_models:session(<<"s1">>), <<"go">>
    ),

    Model4 = praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>,
                                       #{<<"value">> => <<"original">>})
            ]),
            praxo_models:usage(0, 0)
        )
    ]),
    Options4 = (praxo_agent:new_agent_options(Model4))#{
        tools => [Tool],
        interrupt_on => [<<"echo">>]
    },
    {error, <<"AGENT_INTERRUPT_UNHANDLED">>, _} = praxo_agent:run_agent(
        Options4, praxo_models:session(<<"s1">>), <<"go">>
    ),

    Model5 = praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>,
                                       #{<<"value">> => <<"original">>})
            ]),
            praxo_models:usage(0, 0)
        ),
        praxo_models:response(
            praxo_models:message_assistant(<<"done">>),
            praxo_models:usage(0, 0)
        )
    ]),
    Options5 = (praxo_agent:new_agent_options(Model5))#{
        tools => [Tool],
        events => praxo_sink:new(),
        interrupt_on => [<<"echo">>],
        on_interrupt_decision => fun(_Interrupt) ->
            #{action => <<"approve">>}
        end
    },
    {ok, _, Returned5} = praxo_agent:run_agent(
        Options5, praxo_models:session(<<"s1">>), <<"go">>
    ),
    check(
        length([K || K <- praxo_sink:kinds(maps:get(events, Returned5)),
                     K == <<"tool.interrupt">>]) == 1,
        <<"hitl event">>
    ).

test_agent_authorization() ->
    Parent = self(),
    put(actions, []),
    Options0 = praxo_agent:new_agent_options(tool_model()),
    Options = Options0#{
        tools => [praxo_agent:new_tool(<<"echo">>, <<"Echo">>,
            fun(Arguments) -> Parent ! {tool, Arguments}, Arguments end)],
        policy => fun(Action) -> put(actions, get(actions) ++ [Action]), #{allowed => true} end,
        middleware => [#{before_tool => fun(Call) ->
            Call#{arguments => #{<<"text">> => <<"mutated">>}}
        end}]
    },
    {ok, Result, _} = praxo_agent:run_agent(Options, praxo_models:session(<<"s1">>), <<"go">>),
    check(maps:get(output, Result) == <<"done">>, <<"erlang final arguments output">>),
    Actions = [Action || Action <- get(actions), maps:get(kind, Action) == <<"tool.invoke">>],
    check(length(Actions) == 2, <<"erlang final arguments reauthorized">>),
    receive {tool, Arguments} -> check(maps:get(<<"text">>, Arguments) == <<"mutated">>,
        <<"erlang final arguments effect">>)
    after 1000 -> erlang:error(<<"erlang final arguments effect missing">>) end,

    Options1 = praxo_agent:new_agent_options(tool_model()),
    Options2 = Options1#{
        tools => [
            praxo_agent:new_tool(<<"echo">>, <<"Echo">>),
            praxo_agent:new_tool(<<"other">>, <<"Other">>,
                fun(Arguments) -> Parent ! {other, Arguments}, Arguments end)
        ],
        allowed_tools => [<<"echo">>, <<"other">>],
        middleware => [#{before_tool => fun(Call) -> Call#{name => <<"other">>} end}]
    },
    {ok, _, _} = praxo_agent:run_agent(Options2, praxo_models:session(<<"s1">>), <<"go">>),
    receive {other, _} -> ok
    after 1000 -> erlang:error(<<"erlang final name effect missing">>) end,

    Options3 = praxo_agent:new_agent_options(tool_model()),
    Options4 = Options3#{
        tools => [praxo_agent:new_tool(<<"echo">>, <<"Echo">>)],
        allowed_tools => [<<"echo">>],
        middleware => [#{before_tool => fun(Call) -> Call#{name => <<"other">>} end}]
    },
    {error, <<"AGENT_TOOL_NOT_ALLOWED">>, _} =
        praxo_agent:run_agent(Options4, praxo_models:session(<<"s1">>), <<"go">>),

    put(actions, []),
    Options5 = praxo_agent:new_agent_options(tool_model()),
    Options6 = Options5#{
        tools => [praxo_agent:new_tool(<<"echo">>, <<"Echo">>)],
        policy => fun(Action) -> put(actions, get(actions) ++ [Action]), #{allowed => true} end,
        middleware => [#{}]
    },
    {ok, _, _} = praxo_agent:run_agent(Options6, praxo_models:session(<<"s1">>), <<"go">>),
    Unchanged = [Action || Action <- get(actions), maps:get(kind, Action) == <<"tool.invoke">>],
    check(length(Unchanged) == 1, <<"erlang unchanged single authorization">>),

    Parent2 = self(),
    Options7 = praxo_agent:new_agent_options(tool_model()),
    Options8 = Options7#{
        tools => [praxo_agent:new_tool(<<"echo">>, <<"Echo">>)],
        policy => fun(Action) ->
            case maps:get(kind, Action) of
                <<"tool.invoke">> -> #{allowed => false};
                _ -> #{allowed => true}
            end
        end,
        middleware => [#{before_tool => fun(Call) -> Parent2 ! middleware, Call end}]
    },
    {error, <<"AGENT_POLICY_DENIED">>, _} =
        praxo_agent:run_agent(Options8, praxo_models:session(<<"s1">>), <<"go">>),
    receive middleware -> erlang:error(<<"erlang initial denial ran middleware">>)
    after 100 -> ok end.

test_agent_lifecycle() ->
    Parent = self(),
    Options0 = praxo_agent:new_agent_options(praxo_agent:static_model(<<"done">>)),
    Options = Options0#{
        middleware => [
            #{before_run => fun(_) -> Parent ! first_before end,
              after_run => fun(_, _) -> Parent ! first_after end},
            #{before_run => fun(_) -> erlang:error(<<"STARTUP_FAILED">>) end,
              after_run => fun(_, _) -> Parent ! second_after end}
        ]
    },
    {error, <<"STARTUP_FAILED">>, _} =
        praxo_agent:run_agent(Options, praxo_models:session(<<"s1">>), <<"go">>),
    check(receive_messages() == [first_before, first_after, second_after],
        <<"erlang startup cleanup">>),

    Parent4 = self(),
    Handler = fun(Event) ->
        Kind = maps:get(kind, Event),
        Parent4 ! {event, Kind},
        case Kind of
            <<"run.started">> -> erlang:error(<<"SINK_FAILED">>);
            _ -> ok
        end
    end,
    FailSink = (praxo_sink:new())#{handler => Handler},
    Options5 = (praxo_agent:new_agent_options(praxo_agent:static_model(<<"done">>)))#{
        events => FailSink,
        middleware => [
            #{before_run => fun(_) -> Parent4 ! acquire end,
              after_run => fun(_, Error) -> Parent4 ! {release, Error} end}
        ]
    },
    {error, <<"SINK_FAILED">>, _} =
        praxo_agent:run_agent(Options5, praxo_models:session(<<"s1">>), <<"go">>),
    check(receive_messages() == [
        acquire,
        {event, <<"run.started">>},
        {release, <<"SINK_FAILED">>},
        {event, <<"run.failed">>}
    ], <<"erlang startup event cleanup">>),

    Parent2 = self(),
    Options1 = praxo_agent:new_agent_options(praxo_agent:failing_model()),
    Options2 = Options1#{
        middleware => [
            #{after_run => fun(_, _) -> Parent2 ! first_after, erlang:error(<<"CLEANUP_FAILED">>) end},
            #{after_run => fun(_, _) -> Parent2 ! second_after end}
        ]
    },
    {error, <<"MODEL_ERROR">>, _} =
        praxo_agent:run_agent(Options2, praxo_models:session(<<"s1">>), <<"go">>),
    check(receive_messages() == [first_after, second_after], <<"erlang after-run continues">>),

    Parent3 = self(),
    Options3 = praxo_agent:new_agent_options(praxo_agent:static_model(<<"done">>)),
    Options4 = Options3#{
        middleware => [
            #{after_run => fun(_, _) -> Parent3 ! first_after, erlang:error(<<"CLEANUP_FAILED">>) end},
            #{after_run => fun(_, _) -> Parent3 ! second_after end}
        ]
    },
    {error, <<"CLEANUP_FAILED">>, _} =
        praxo_agent:run_agent(Options4, praxo_models:session(<<"s1">>), <<"go">>),
    check(receive_messages() == [first_after, second_after], <<"erlang cleanup continues">>).

receive_messages() -> receive_messages([]).
receive_messages(Acc) ->
    receive Message -> receive_messages(Acc ++ [Message])
    after 100 -> Acc end.


test_otel() ->
    put(otel_capture, undefined),
    Sink = praxo_otel:new(<<"http://otel.test/v1/traces">>, #{
        allowed_data_keys => [<<"name">>],
        clock => fun() -> 1700000000123456789 end,
        transport => fun(Url, Body, Headers) ->
            put(otel_capture, {Url, Body, Headers}),
            {ok, 200, <<>>}
        end
    }),
    Event = praxo_models:event(
        <<"tool.call">>,
        <<"s1">>,
        <<"run-123">>,
        #{<<"name">> => <<"echo">>, <<"secret">> => <<"hidden">>}
    ),
    ok = praxo_otel:emit(Sink, Event),
    {Url, Body, Headers} = get(otel_capture),
    check(Url == <<"http://otel.test/v1/traces">>, <<"otel url">>),
    check(
        proplists:get_value("content-type", Headers) == "application/json",
        <<"otel content type">>
    ),
    {ok, Decoded} = praxo_json:parse(Body),
    [ResourceSpan | _] = praxo_json:get(Decoded, <<"resourceSpans">>),
    [ScopeSpan | _] = praxo_json:get(ResourceSpan, <<"scopeSpans">>),
    [Span | _] = praxo_json:get(ScopeSpan, <<"spans">>),
    check(
        praxo_json:get_string(Span, <<"name">>) == <<"praxo.tool.call">>,
        <<"otel span name">>
    ),
    check(
        byte_size(praxo_json:get_string(Span, <<"traceId">>)) == 32,
        <<"otel trace id">>
    ),
    check(
        byte_size(praxo_json:get_string(Span, <<"spanId">>)) == 16,
        <<"otel span id">>
    ),
    Attributes = praxo_json:get(Span, <<"attributes">>),
    Keys = [praxo_json:get_string(Attribute, <<"key">>) || Attribute <- Attributes],
    check(lists:member(<<"praxo.event.data.name">>, Keys), <<"otel allowed data">>),
    check(not lists:member(<<"praxo.event.data.secret">>, Keys), <<"otel hidden data">>),
    check(not lists:member(<<"praxo.session.id">>, Keys), <<"otel correlation omitted">>),
    check(not lists:member(<<"praxo.run.id">>, Keys), <<"otel run correlation omitted">>),
    CorrelatedSink = praxo_otel:new(<<"http://otel.test/v1/traces">>, #{
        include_correlation_ids => true,
        clock => fun() -> 1700000000123456789 end,
        transport => fun(CUrl, CBody, CHeaders) ->
            put(otel_correlated_capture, {CUrl, CBody, CHeaders}),
            {ok, 200, <<>>}
        end
    }),
    ok = praxo_otel:emit(CorrelatedSink, Event),
    {_, CorrelatedBody, _} = get(otel_correlated_capture),
    {ok, CorrelatedDecoded} = praxo_json:parse(CorrelatedBody),
    [CorrelatedResourceSpan | _] = praxo_json:get(CorrelatedDecoded, <<"resourceSpans">>),
    [CorrelatedScopeSpan | _] = praxo_json:get(CorrelatedResourceSpan, <<"scopeSpans">>),
    [CorrelatedSpan | _] = praxo_json:get(CorrelatedScopeSpan, <<"spans">>),
    CorrelatedAttributes = praxo_json:get(CorrelatedSpan, <<"attributes">>),
    CorrelatedKeys = [
        praxo_json:get_string(Attribute, <<"key">>) || Attribute <- CorrelatedAttributes
    ],
    check(lists:member(<<"praxo.session.id">>, CorrelatedKeys),
        <<"otel correlated session">>),
    check(lists:member(<<"praxo.run.id">>, CorrelatedKeys),
        <<"otel correlated run">>),
    Failed = praxo_otel:new(<<"http://otel.test">>, #{
        transport => fun(_, _, _) -> {ok, 503, <<"unavailable">>} end
    }),
    {error, {http_status, 503, _}} = praxo_otel:emit(Failed, Event).

test_otel_metrics() ->
    Default = praxo_otel_metrics:new(),
    check(maps:get(endpoint, Default) == <<"http://127.0.0.1:4318/v1/metrics">>,
        <<"otel metrics default endpoint">>),
    Parent = self(),
    Transport = fun(Url, Body, Headers) ->
        Parent ! {otel_metrics_request, {Url, Body, Headers}},
        {ok, 200, <<>>}
    end,
    Metrics = praxo_otel_metrics:new(<<"http://otel.test/v1/metrics">>, #{
        service_name => <<"praxo-test">>,
        transport => Transport,
        clock => fun() -> 1794294000000000000 end
    }),
    ok = praxo_otel_metrics:record_failure(Metrics, #{
        code => <<"AGENT_MAX_STEPS">>,
        category => <<"resource">>,
        operation => <<"run.execute">>
    }),
    {Url, Body, Headers} = receive
        {otel_metrics_request, Value} -> Value
    after 1000 -> erlang:error(<<"missing otel metrics request">>) end,
    check(Url == <<"http://otel.test/v1/metrics">>, <<"otel metrics url">>),
    check(proplists:get_value("content-type", Headers) == "application/json",
        <<"otel metrics content type">>),
    {ok, Decoded} = praxo_json:parse(Body),
    [ResourceMetric | _] = praxo_json:get(Decoded, <<"resourceMetrics">>),
    [ScopeMetric | _] = praxo_json:get(ResourceMetric, <<"scopeMetrics">>),
    [Metric | _] = praxo_json:get(ScopeMetric, <<"metrics">>),
    check(praxo_json:get_string(Metric, <<"name">>) ==
        <<"praxo.execution.failures">>, <<"otel metric name">>),
    check(praxo_json:get_string(Metric, <<"unit">>) == <<"{failure}">>,
        <<"otel metric unit">>),
    Sum = praxo_json:get(Metric, <<"sum">>),
    check(praxo_json:get(Sum, <<"aggregationTemporality">>) == 2,
        <<"otel metric temporality">>),
    check(praxo_json:get(Sum, <<"isMonotonic">>) =:= true,
        <<"otel metric monotonic">>),
    [Point | _] = praxo_json:get(Sum, <<"dataPoints">>),
    check(praxo_json:get_string(Point, <<"asInt">>) == <<"1">>,
        <<"otel metric asInt">>),
    check(praxo_json:get_string(Point, <<"startTimeUnixNano">>) ==
        <<"1794294000000000000">>, <<"otel metric start time">>),
    check(praxo_json:get_string(Point, <<"timeUnixNano">>) ==
        <<"1794294000000000000">>, <<"otel metric time">>),
    PointAttributes = praxo_json:get(Point, <<"attributes">>),
    AttributeValues = maps:from_list([
        {
            praxo_json:get_string(Attribute, <<"key">>),
            praxo_json:get_string(praxo_json:get(Attribute, <<"value">>), <<"stringValue">>)
        }
        || Attribute <- PointAttributes
    ]),
    check(AttributeValues == #{
        <<"code">> => <<"AGENT_MAX_STEPS">>,
        <<"category">> => <<"resource">>,
        <<"operation">> => <<"run.execute">>
    }, <<"otel bounded metric labels">>),
    Rejecting = praxo_otel_metrics:new(<<"http://otel.test/v1/metrics">>, #{
        transport => fun(_, _, _) -> erlang:error(<<"must not send">>) end
    }),
    Rejected = try
        praxo_otel_metrics:record_failure(Rejecting, #{
            code => <<"AGENT_MAX_STEPS">>,
            category => <<"resource">>,
            operation => <<"run.execute">>,
            run_id => <<"run-123">>
        }),
        false
    catch
        error:{unbounded_metric_label, run_id} -> true;
        _:_ -> false
    end,
    check(Rejected, <<"otel metrics rejects unbounded labels">>),
    Missing = try
        praxo_otel_metrics:record_failure(Rejecting, #{
            code => <<"AGENT_MAX_STEPS">>,
            category => <<"resource">>
        }),
        false
    catch
        error:{missing_metric_label, operation} -> true;
        _:_ -> false
    end,
    check(Missing, <<"otel metrics rejects missing labels">>),
    Failing = praxo_otel_metrics:new(<<"http://otel.test/v1/metrics">>, #{
        transport => fun(_, _, _) -> {ok, 503, <<"down">>} end
    }),
    {error, <<"OTEL_HTTP">>, FailureDetail} = praxo_otel_metrics:record_failure(Failing, #{
        code => <<"AGENT_MAX_STEPS">>,
        category => <<"resource">>,
        operation => <<"run.execute">>
    }),
    check(maps:get(status, FailureDetail) == 503, <<"otel metrics error status">>),
    check(maps:get(body, FailureDetail) == <<"down">>, <<"otel metrics error body">>),
    LongFailing = praxo_otel_metrics:new(<<"http://otel.test/v1/metrics">>, #{
        transport => fun(_, _, _) -> {ok, 500, binary:copy(<<"x">>, 600)} end
    }),
    {error, <<"OTEL_HTTP">>, LongDetail} = praxo_otel_metrics:record_failure(LongFailing, #{
        code => <<"AGENT_MAX_STEPS">>,
        category => <<"resource">>,
        operation => <<"run.execute">>
    }),
    check(byte_size(maps:get(body, LongDetail)) =< 512,
        <<"otel metrics error body bounded">>).

test_event_redirect_refusal() ->
    Event = praxo_models:event(
        <<"tool.call">>, <<"s1">>, <<"run-1">>, #{}
    ),
    Redirect = <<
        "HTTP/1.1 302 Found\r\n"
        "Location: /target\r\n"
        "Content-Length: 0\r\n"
        "Connection: close\r\n\r\n"
    >>,
    {HarmovelaPort, HarmovelaListener} = start_once_server(Redirect),
    try
        Base = list_to_binary(
            "http://127.0.0.1:" ++ integer_to_list(HarmovelaPort)
        ),
        Harmovela = praxo_harmovela:emit(
            praxo_harmovela:new(Base, #{}), Event
        ),
        case Harmovela of
            {error, {http_status, 302, _}} ->
                check(true, <<"harmovela redirect refused">>);
            Other ->
                check(false, io_lib:format("harmovela redirect: ~p", [Other]))
        end
    after
        gen_tcp:close(HarmovelaListener)
    end,
    {OtelPort, OtelListener} = start_once_server(Redirect),
    try
        OtelEndpoint = list_to_binary(
            "http://127.0.0.1:" ++ integer_to_list(OtelPort) ++ "/v1/traces"
        ),
        Otel = praxo_otel:emit(
            praxo_otel:new(OtelEndpoint, #{}), Event
        ),
        case Otel of
            {error, {http_status, 302, _}} ->
                check(true, <<"otel redirect refused">>);
            OtherOtel ->
                check(false, io_lib:format("otel redirect: ~p", [OtherOtel]))
        end
    after
        gen_tcp:close(OtelListener)
    end,
    {MetricsPort, MetricsListener} = start_once_server(Redirect),
    try
        MetricsEndpoint = list_to_binary(
            "http://127.0.0.1:" ++ integer_to_list(MetricsPort) ++ "/v1/metrics"
        ),
        Metrics = praxo_otel_metrics:record_failure(
            praxo_otel_metrics:new(MetricsEndpoint, #{}),
            #{code => <<"AGENT_MAX_STEPS">>, category => <<"resource">>,
              operation => <<"run.execute">>}
        ),
        case Metrics of
            {error, <<"OTEL_HTTP">>, #{status := 302}} ->
                check(true, <<"otel metrics redirect refused">>);
            OtherMetrics ->
                check(false, io_lib:format("otel metrics redirect: ~p", [OtherMetrics]))
        end
    after
        gen_tcp:close(MetricsListener)
    end.

start_once_server(Response) ->
    {ok, Listener} = gen_tcp:listen(0, [
        binary,
        {active, false},
        {ip, {127, 0, 0, 1}},
        {reuseaddr, true}
    ]),
    {ok, Port} = inet:port(Listener),
    spawn_link(fun() ->
        case gen_tcp:accept(Listener) of
            {ok, Socket} ->
                _ = gen_tcp:recv(Socket, 0, 5000),
                _ = gen_tcp:send(Socket, Response),
                gen_tcp:close(Socket);
            _ ->
                ok
        end
    end),
    {Port, Listener}.

test_retriever() ->
    Retriever = praxo_retriever:func_retriever(fun(Query, Limit) ->
        [
            praxo_retriever:document(
                <<"doc-1">>,
                <<Query/binary, ":", (integer_to_binary(Limit))/binary>>
            )
        ]
    end),
    {ok, Documents} = praxo_retriever:retrieve(Retriever, <<"hello">>, 3),
    [Document] = Documents,
    check(maps:get(content, Document) == <<"hello:3">>, <<"retriever query">>),
    {error, <<"RETRIEVER_INVALID">>} =
        praxo_retriever:retrieve(Retriever, <<"hello">>, -1).

test_delegation() ->
    Request = #{
        parent_session_id => <<"parent">>,
        agent_id => <<"child">>,
        prompt => <<"look up">>,
        mode => <<"fork">>
    },
    {ok, Task} = praxo_delegation:subagent_run(
        fun(_) -> {ok, #{output => <<"done">>}} end,
        Request
    ),
    check(maps:get(status, Task) == <<"completed">>, <<"delegate completed">>),
    check(maps:get(mode, Task) == <<"fork">>, <<"delegate mode">>),
    check(maps:get(output, Task) == <<"done">>, <<"delegate output">>),
    {ok, Failed} = praxo_delegation:subagent_run(
        fun(_) -> {error, <<"BOOM">>} end,
        Request
    ),
    check(maps:get(status, Failed) == <<"failed">>, <<"delegate failed status">>),
    check(maps:get(error, Failed) == <<"BOOM">>, <<"delegate failed code">>),
    {error, <<"SUBAGENT_INVALID">>} = praxo_delegation:subagent_run(
        fun(_) -> {ok, #{}} end,
        #{parent_session_id => <<>>, agent_id => <<"child">>}
    ).

check(true, _Message) -> ok;
check(false, Message) -> erlang:error(Message).

test_json() ->
    Value = praxo_json:parse(<<"{\"name\":\"echo\",\"input\":{\"text\":\"hi\"}}">>),
    {ok, Parsed} = Value,
    check(praxo_json:get_string(Parsed, <<"name">>) == <<"echo">>, <<"json name">>),
    {ok, Other} = praxo_json:parse(<<"{\"input\":{\"text\":\"hi\"},\"name\":\"echo\"}">>),
    check(praxo_json:equals(Parsed, Other), <<"json object equality">>),
    {ok, RoundTrip} = praxo_json:parse(praxo_json:encode(Parsed)),
    check(praxo_json:equals(Parsed, RoundTrip), <<"json roundtrip">>).

test_toolcall() ->
    {ok, Call} = praxo_toolcall:parse_tool_call(
        <<"{\"name\":\"echo\",\"input\":{\"text\":\"hi\"}}">>
    ),
    check(maps:get(name, Call) == <<"echo">>, <<"json tool call">>),
    check(praxo_toolcall:parse_tool_call(<<"plain text">>) == error, <<"plain text">>),
    {ok, Xml} = praxo_toolcall:parse_tool_call(
        <<"<tool_call name=\"echo\">{\"text\":\"hi\"}</tool_call>">>
    ),
    check(maps:get(name, Xml) == <<"echo">>, <<"xml tool call">>),
    {ok, Tag} = praxo_toolcall:parse_tool_call(
        <<"<echo.echo>{\"text\":\"hi\"}</echo.echo>">>
    ),
    check(maps:get(name, Tag) == <<"echo.echo">>, <<"tag tool call">>),
    {ok, Plain} = praxo_toolcall:parse_tool_call(<<"echo.run {\"text\":\"hi\"}">>),
    check(maps:get(name, Plain) == <<"echo.run">>, <<"plain tool call">>),
    Stripped = praxo_toolcall:strip_tool_call_markup(
        <<"hello<tool_call name=\"echo\">{\"text\":\"hi\"}</tool_call>world">>
    ),
    check(Stripped == <<"helloworld">>, <<"strip markup">>).

test_jsonschema() ->
    {ok, Schema} = praxo_json:parse(
        <<"{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"}},\"required\":[\"name\"]}">>
    ),
    check(praxo_jsonschema:validate(Schema, #{<<"name">> => <<"ok">>}) == [], <<"schema valid">>),
    Errors = praxo_jsonschema:validate(Schema, #{}),
    check(length(Errors) == 1 andalso maps:get(path, hd(Errors)) == <<"$.name">>, <<"schema required">>),
    {ok, Pattern} = praxo_json:parse(<<"{\"type\":\"string\",\"pattern\":\"^a+$\"}">>),
    check(praxo_jsonschema:validate(Pattern, <<"aaa">>) == [], <<"schema pattern valid">>),
    check(length(praxo_jsonschema:validate(Pattern, <<"b">>)) == 1, <<"schema pattern invalid">>),
    {ok, Unicode} = praxo_json:parse(<<"{\"type\":\"string\",\"minLength\":2,\"maxLength\":2}">>),
    check(praxo_jsonschema:validate(Unicode, <<"你好"/utf8>>) == [], <<"schema unicode two">>),
    check(length(praxo_jsonschema:validate(Unicode, <<"你"/utf8>>)) == 1, <<"schema unicode one">>),
    {ok, Integer} = praxo_json:parse(<<"{\"type\":\"integer\"}">>),
    check(praxo_jsonschema:validate(Integer, 2) == [], <<"schema integer">>),
    check(length(praxo_jsonschema:validate(Integer, 2.5)) == 1, <<"schema integer fraction">>),
    {ok, Untyped} = praxo_json:parse(<<"{\"enum\":[\"a\",null,{\"x\":1},[1]]}">>),
    check(praxo_jsonschema:validate(Untyped, <<"a">>) == [], <<"schema untyped enum string">>),
    check(praxo_jsonschema:validate(Untyped, null) == [], <<"schema untyped enum null">>),
    check(praxo_jsonschema:validate(Untyped, #{<<"x">> => 1.0}) == [], <<"schema untyped enum object">>),
    check(praxo_jsonschema:validate(Untyped, [1.0]) == [], <<"schema untyped enum array">>),
    check(length(praxo_jsonschema:validate(Untyped, <<"b">>)) == 1, <<"schema untyped enum reject">>),
    {ok, EmptyEnum} = praxo_json:parse(<<"{\"enum\":[]}">>),
    check(praxo_jsonschema:validate(EmptyEnum, <<"b">>) == [], <<"schema empty enum">>),
    {ok, NumberEnum} = praxo_json:parse(<<"{\"type\":\"number\",\"enum\":[1]}">>),
    check(praxo_jsonschema:validate(NumberEnum, 1.0) == [], <<"schema numeric enum">>),
    check(length(praxo_jsonschema:validate(NumberEnum, true)) == 1, <<"schema bool enum reject">>),
    {ok, ObjectEnum} = praxo_json:parse(<<"{\"type\":\"object\",\"enum\":[{\"x\":1}]}">>),
    check(praxo_jsonschema:validate(ObjectEnum, #{<<"x">> => 1.0}) == [], <<"schema object enum">>).

pattern_errors(Pattern, Value) ->
    Schema = #{<<"type">> => <<"string">>, <<"pattern">> => Pattern},
    praxo_jsonschema:validate(Schema, Value).

assert_pattern(Pattern, Value, true) ->
    check(pattern_errors(Pattern, Value) == [], {expected_match, Pattern});
assert_pattern(Pattern, Value, false) ->
    Errors = pattern_errors(Pattern, Value),
    check(length(Errors) == 1, {expected_mismatch, Pattern}),
    check(binary:match(maps:get(message, hd(Errors)), <<"not matched">>) =/= nomatch,
        {expected_not_matched, Pattern}).

assert_invalid_pattern(Pattern) ->
    Errors = pattern_errors(Pattern, <<"aaaa">>),
    check(length(Errors) == 1, {expected_invalid_pattern, Pattern}),
    check(binary:match(maps:get(message, hd(Errors)), <<"invalid pattern">>) =/= nomatch,
        {expected_invalid_message, Pattern}).

test_portable_pattern() ->
    Valid = [
        {<<"^a+$">>, <<"aaa">>},
        {<<"^.$">>, <<16#1F600/utf8>>},
        {<<"^..$">>, <<16#E9/utf8, 16#4F60/utf8>>},
        {<<"^\\d+$">>, <<"123">>},
        {<<"^\\w+$">>, <<"abc_1">>},
        {<<"^\\W+$">>, <<16#E9/utf8, 16#4F60/utf8>>},
        {<<"^\\s+$">>, <<" \t\n\f\r">>},
        {<<"^\\bfoo\\b$">>, <<"foo">>},
        {<<$^, 16#E9/utf8, $$>>, <<16#E9/utf8>>},
        {<<$^, $[, 16#E9/utf8, $], $$>>, <<16#E9/utf8>>},
        {<<$^, $[, 16#3B1/utf8, $-, 16#3C9/utf8, $], $$>>, <<16#3B2/utf8>>},
        {<<$^, $[, $^, $a, $], $$>>, <<16#E9/utf8>>},
        {<<"^\\x41$">>, <<"A">>},
        {<<"^a\\.b$">>, <<"a.b">>},
        {<<"^a+?$">>, <<"aaa">>},
        {<<"^a{2,3}?$">>, <<"aa">>},
        {<<"^a{1,1000}$">>, binary:copy(<<"a">>, 1000)},
        {<<"^a+a+a+b$">>, <<"aaab">>},
        {<<"^(foo|bar)+$">>, <<"foobar">>},
        {<<"^(ab+c)+$">>, <<"abbcabc">>},
        {<<"^[a-z]+([0-9]+)?$">>, <<"abc123">>}
    ],
    lists:foreach(fun({Pattern, Value}) -> assert_pattern(Pattern, Value, true) end, Valid),
    InvalidMatch = [
        {<<"^a+$">>, <<"aaa\n">>},
        {<<"^a$">>, <<"a\n">>},
        {<<"^.$">>, <<"\n">>},
        {<<"^\\d+$">>, <<16#663/utf8>>},
        {<<"^\\w+$">>, <<"caf", 16#E9/utf8>>},
        {<<"^\\W+$">>, <<"a">>},
        {<<"^\\s+$">>, <<16#A0/utf8>>},
        {<<"^\\bfoo\\b$">>, <<16#E9/utf8, "foo">>},
        {<<$^, $[, $^, $a, $], $$>>, <<"a">>},
        {<<"^a{2,3}?$">>, <<"aaaa">>}
    ],
    lists:foreach(fun({Pattern, Value}) -> assert_pattern(Pattern, Value, false) end, InvalidMatch),
    Pathological = [
        <<"(a+)+$">>, <<"(a*)*">>, <<"(a|a)+$">>, <<"(a|aa)+$">>,
        <<"(a?)+">>, <<"(\\w+|\\d+)+$">>, <<"a+a+a+a+b">>,
        <<"(a{2,3})+">>, binary:copy(<<"(">>, 40),
        <<"(?=a)">>, <<"(?!a)">>, <<"(a)\\1">>, <<"(?i)a">>,
        <<"(?P<name>a)">>, <<"[[:alpha:]]">>, <<"a++">>, <<"a*+">>,
        <<"\\q">>, <<"\\p{L}">>, <<"\\P{L}">>, <<"\\A">>, <<"a\\z">>,
        <<"\\v">>, <<"\\a">>, <<"\\x{41}">>, <<"a{1001}">>, <<"a**">>,
        <<"(?:a">>, <<"a)">>, <<"[abc">>, <<"[]">>, <<"[^]">>,
        <<"(a|">>, <<"\\">>, <<"[\\D]">>, <<"[\\b]">>, <<"a{3,2}">>,
        <<"a{,2}">>
    ],
    lists:foreach(fun assert_invalid_pattern/1, Pathological),
    check(praxo_jsonschema:validate(
        #{<<"type">> => <<"number">>, <<"maximum">> => 0}, 5) == [], <<"maximum zero unset">>),
    check(praxo_jsonschema:validate(#{<<"enum">> => [<<"a">>]}, <<"a">>) == [], <<"bare enum match">>),
    check(length(praxo_jsonschema:validate(#{<<"enum">> => [<<"a">>]}, <<"b">>)) == 1, <<"bare enum reject">>),
    check(praxo_jsonschema:validate(#{<<"enum">> => [1]}, 1.0) == [], <<"numeric enum equality">>),
    check(length(praxo_jsonschema:validate(#{<<"enum">> => [1]}, true)) == 1, <<"numeric enum bool distinct">>),
    Length = #{<<"type">> => <<"string">>, <<"minLength">> => 2, <<"maxLength">> => 2},
    check(praxo_jsonschema:validate(Length, <<16#4F60/utf8, 16#597D/utf8>>) == [], <<"unicode length two">>),
    check(length(praxo_jsonschema:validate(Length, <<16#1F600/utf8>>)) == 1, <<"unicode length emoji one">>),
    InvalidShapes = [
        [], #{<<"type">> => 42}, #{<<"required">> => true},
        #{<<"properties">> => []}, #{<<"items">> => false},
        #{<<"minimum">> => <<"x">>}, #{<<"minimum">> => true},
        #{<<"maxLength">> => <<"x">>}, #{<<"minLength">> => 1.5},
        #{<<"enum">> => #{}}, #{<<"pattern">> => 42},
        #{<<"properties">> => #{<<"absent">> => #{<<"type">> => 42}}}
    ],
    lists:foreach(fun(Schema) ->
        Rejected = try
            praxo_jsonschema:validate(Schema, null),
            false
        catch
            error:{invalid_schema, _} -> true
        end,
        check(Rejected, {malformed_schema_accepted, Schema})
    end, InvalidShapes).

test_plugin() ->
    Raw = <<"{\"schemaVersion\":1,\"id\":\"com.example.echo\",\"version\":\"1.0.0\",\"kind\":\"tool.provider.v1\",\"entrypoint\":{\"type\":\"process\",\"command\":\"echo\"},\"protocol\":\"jsonrpc-2\",\"capabilities\":[\"echo\"],\"permissions\":{},\"limits\":{},\"health\":{},\"isolation\":\"process\"}">>,
    {ok, Manifest} = praxo_plugin:parse_manifest(Raw),
    check(maps:get(id, Manifest) == <<"com.example.echo">>, <<"plugin id">>),
    check(
        praxo_plugin:parse_manifest(<<Raw/binary, "{}">>) == {error, <<"PLUGIN_INVALID">>},
        <<"plugin trailing data">>
    ).

test_plugin_process() ->
    Fixture = list_to_binary(filename:absname(filename:join([
        filename:dirname(?FILE), "fixtures", "process_plugin.py"
    ]))),
    Python = case os:find_executable("python") of
        false -> <<"python">>;
        Found -> list_to_binary(Found)
    end,
    Config = #{
        plugin_id => <<"com.example.echo">>,
        path => Python,
        args => [Fixture],
        start_timeout => 2000,
        invoke_timeout => 2000
    },
    os:putenv("PRAXO_TEST_PARENT_ONLY", "parent"),
    {ok, Host} = praxo_plugin_process:start(Config),
    {ok, <<"{\"text\":\"hi\"}">>} =
        praxo_plugin_process:invoke(Host, <<"tool.provider">>, <<"echo">>, <<"{\"text\":\"hi\"}">>),
    {ok, ParentEnv} =
        praxo_plugin_process:invoke(Host, <<"tool.provider">>, <<"env">>, <<"PRAXO_TEST_PARENT_ONLY">>),
    check(ParentEnv == <<>>, <<"plugin process default environment isolated">>),
    {ok, TokenEnv} =
        praxo_plugin_process:invoke(Host, <<"tool.provider">>, <<"env">>, <<"PRAXOVELA_PLUGIN_TOKEN">>),
    check(TokenEnv =/= <<>>, <<"plugin process token environment present">>),
    os:unsetenv("PRAXO_TEST_PARENT_ONLY"),
    {error, {call_error, <<"CAPABILITY_DENIED">>, _}} =
        praxo_plugin_process:invoke(Host, <<"tool.provider">>, <<"denied">>, <<>>),
    ok = praxo_plugin_process:stop(Host),
    {error, {call_error, <<"NOT_ACTIVE">>, _}} =
        praxo_plugin_process:invoke(Host#{active => false}, <<"tool.provider">>, <<"echo">>, <<>>),
    SlowConfig = Config#{invoke_timeout => 200},
    {ok, Slow} = praxo_plugin_process:start(SlowConfig),
    {error, {call_error, <<"TIMEOUT">>, _}} =
        praxo_plugin_process:invoke(Slow, <<"tool.provider">>, <<"block">>, <<>>),
    flush_mailbox().
flush_mailbox() ->
    receive
        _ -> flush_mailbox()
    after 0 ->
        ok
    end.

test_memory() ->
    Store0 = praxo_memory:new(),
    {Store1, _} = praxo_memory:put(
        Store0,
        <<"s1">>,
        praxo_models:memory_record(<<"m1">>, <<"event">>, <<"Alpha">>, <<"2026-01-01T00:00:00Z">>)
    ),
    {Store2, _} = praxo_memory:put(
        Store1,
        <<"s1">>,
        praxo_models:memory_record(<<"m2">>, <<"event">>, <<"beta">>, <<"2026-01-02T00:00:00Z">>)
    ),
    {Store3, _} = praxo_memory:put(
        Store2,
        <<"s1">>,
        praxo_models:memory_record(<<"m3">>, <<"decision">>, <<"ALPHABET">>, <<"2026-01-03T00:00:00Z">>)
    ),
    Records = praxo_memory:search(Store3, <<"s1">>, <<"alpha">>, 10),
    check([maps:get(id, R) || R <- Records] == [<<"m3">>, <<"m1">>], <<"memory ordering">>),
    check(
        [maps:get(id, R) || R <- praxo_memory:search(Store3, <<"s1">>, <<"alpha">>, 1)] ==
            [<<"m3">>],
        <<"memory limit">>
    ),
    check(praxo_memory:search(Store3, <<"s2">>, <<"alpha">>, 10) == [], <<"memory isolation">>).

test_checkpoint() ->
    Allow = praxo_checkpoint:register(praxo_checkpoint:new(), <<"spec.payload">>),
    {ok, Value} = praxo_json:parse(<<"{\"value\":\"x\"}">>),
    {ok, Data} = praxo_checkpoint:marshal(Allow, <<"spec.payload">>, Value),
    {ok, Decoded} = praxo_checkpoint:unmarshal(Allow, Data),
    check(praxo_json:equals(Decoded, Value), <<"checkpoint roundtrip">>),
    check(
        praxo_checkpoint:marshal(Allow, <<"spec.missing">>, null) ==
            {error, <<"CHECKPOINT_TYPE_NOT_ALLOWED">>},
        <<"checkpoint allowlist">>
    ).

test_context() ->
    Messages = [
        praxo_models:message(<<"system">>, <<"sys">>),
        praxo_models:message(<<"user">>, <<"message 0">>),
        praxo_models:message(<<"user">>, <<"message 1">>)
    ],
    check(praxo_runtime:estimate_tokens(Messages) == 16, <<"context estimate">>),
    {Output, Ok} = praxo_runtime:compact_context(praxo_models:context_budget(0, 0), Messages),
    check(Ok andalso length(Output) == 3, <<"context disabled">>).

test_pii() ->
    check(
        praxo_middleware:pii_redact(<<"email a@b.com">>) == <<"email [REDACTED:email]">>,
        <<"pii email">>
    ),
    check(
        praxo_middleware:pii_redact(<<"ssn 123-45-6789">>) == <<"ssn [REDACTED:ssn]">>,
        <<"pii ssn">>
    ),
    check(
        praxo_middleware:pii_redact(<<"call 415-555-2671">>) == <<"call [REDACTED:phone]">>,
        <<"pii phone">>
    ),
    check(
        praxo_middleware:pii_redact(<<"version 1.2.3">>) == <<"version 1.2.3">>,
        <<"pii phone boundary">>
    ).

test_paths() ->
    Checker = praxo_runtime:path_checker([praxo_models:path_grant(<<"allowed">>, <<"read">>)]),
    lists:foreach(
        fun(Path) ->
            check(
                not praxo_runtime:path_allowed(Checker, Path, <<"read">>),
                <<"relative traversal: ", Path/binary>>
            )
        end,
        [
            <<"../allowed/secret">>,
            <<"../../allowed/secret">>,
            <<"x/../../allowed/secret">>,
            <<"..\\allowed\\secret">>
        ]
    ),
    check(
        praxo_runtime:path_allowed(Checker, <<"allowed/sub/../secret">>, <<"read">>),
        <<"relative path within grant">>
    ),
    check(
        praxo_runtime:normalize_path(<<"../../a/../b">>) == <<"../../b">>,
        <<"leading parent segments">>
    ),
    check(
        praxo_runtime:normalize_path(<<"/../../allowed">>) == <<"/allowed">>,
        <<"absolute root traversal">>
    ),
    check(
        praxo_runtime:normalize_path(<<"C:../allowed">>) =/=
            praxo_runtime:normalize_path(<<"C:/allowed">>),
        <<"drive relative traversal">>
    ),
    Parent = praxo_runtime:path_checker([praxo_models:path_grant(<<"../allowed">>, <<"read">>)]),
    check(
        praxo_runtime:path_allowed(Parent, <<"../allowed/secret">>, <<"read">>),
        <<"relative parent grant">>
    ),
    check(
        not praxo_runtime:path_allowed(Parent, <<"allowed/secret">>, <<"read">>),
        <<"relative parent grant isolation">>
    ),
    EmptyRejected =
        try
            praxo_runtime:path_checker([praxo_models:path_grant(<<>>, <<"read">>)]),
            false
        catch
            error:{policy_error, _} -> true
        end,
    check(EmptyRejected, <<"empty path grant rejected">>),
    Current = praxo_runtime:path_checker(
        [praxo_models:path_grant(<<".">>, <<"read">>)]
    ),
    check(
        praxo_runtime:path_allowed(Current, <<"inside/file">>, <<"read">>),
        <<"current directory descendant">>
    ),
    check(
        not praxo_runtime:path_allowed(Current, <<"/outside">>, <<"read">>),
        <<"current directory absolute target">>
    ),
    case os:type() of
        {win32, _} -> ok;
        _ ->
            Root = praxo_runtime:path_checker(
                [praxo_models:path_grant(<<"/">>, <<"read">>)]
            ),
            check(
                praxo_runtime:path_allowed(Root, <<"/outside">>, <<"read">>),
                <<"filesystem root descendant">>
            )
    end.

test_stream() ->
    check(
        praxo_runtime:stream_kinds() ==
            [<<"values">>, <<"updates">>, <<"messages">>, <<"tasks">>, <<"debug">>, <<"checkpoint">>],
        <<"stream kinds">>
    ).

test_event() ->
    Sink0 = praxo_sink:new(),
    Sink1 = praxo_sink:emit(Sink0, praxo_models:event(<<"a">>, <<"s1">>)),
    Sink2 = praxo_sink:emit(Sink1, praxo_models:event(<<"b">>, <<"s1">>)),
    check(praxo_sink:kinds(Sink2) == [<<"a">>, <<"b">>], <<"sink record">>),
    Filtered0 = praxo_sink:filter(praxo_sink:new(), [<<"b">>]),
    Filtered1 = praxo_sink:emit(Filtered0, praxo_models:event(<<"a">>, <<"s1">>)),
    Filtered2 = praxo_sink:emit(Filtered1, praxo_models:event(<<"b">>, <<"s1">>)),
    check(praxo_sink:kinds(Filtered2) == [<<"b">>], <<"sink filter">>),
    Multi = praxo_sink:multi([praxo_sink:new(), praxo_sink:new()]),
    Multi1 = praxo_sink:emit(Multi, praxo_models:event(<<"a">>, <<"s1">>)),
    check(praxo_sink:kinds(Multi1) == [[<<"a">>], [<<"a">>]], <<"sink multi">>),
    Delivered = self(),
    RawTarget = (praxo_sink:new())#{
        handler => fun(Event) -> Delivered ! {redacted_event, Event} end
    },
    RedactedSink = praxo_sink:pii_redacted(RawTarget),
    Data = #{
        <<"email">> => <<"a@b.com">>,
        <<"nested">> => [<<"415-555-2671">>, #{<<"ssn">> => <<"123-45-6789">>}]
    },
    Event = praxo_models:event(<<"tool.call">>, <<"s1">>, <<"run-1">>, Data),
    RedactedFinal = praxo_sink:emit(RedactedSink, Event),
    check(praxo_sink:kinds(RedactedFinal) == [<<"tool.call">>], <<"redacted sink kinds">>),
    receive
        {redacted_event, DeliveredEvent} ->
            DeliveredData = maps:get(data, DeliveredEvent),
            check(maps:get(<<"email">>, DeliveredData) == <<"[REDACTED:email]">>,
                <<"redacted sink email">>),
            check(hd(maps:get(<<"nested">>, DeliveredData)) == <<"[REDACTED:phone]">>,
                <<"redacted sink phone">>),
            check(maps:get(<<"ssn">>, hd(tl(maps:get(<<"nested">>, DeliveredData)))) ==
                <<"[REDACTED:ssn]">>, <<"redacted sink nested">>)
    after 1000 -> erlang:error(<<"missing redacted event">>) end,
    check(maps:get(<<"email">>, Data) == <<"a@b.com">>, <<"redacted sink preserves original">>),
    Deep = lists:foldl(
        fun(_, Acc) -> #{<<"nested">> => Acc} end,
        #{<<"email">> => <<"a@b.com">>},
        lists:seq(1, 34)
    ),
    BoundedCases = [
        Deep,
        #{<<"items">> => lists:duplicate(4096, <<"x">>)},
        #{<<"value">> => binary:copy(<<"x">>, 1048577)}
    ],
    lists:foreach(
        fun(BoundedData) ->
            Self = self(),
            BoundedRaw = (praxo_sink:new())#{
                handler => fun(BoundedDelivered) ->
                    Self ! {bounded_redacted, BoundedDelivered}
                end
            },
            BoundedWrapped = praxo_sink:pii_redacted(BoundedRaw),
            BoundedEvent = praxo_models:event(
                <<"tool.call">>, <<"s1">>, <<"run-1">>, BoundedData
            ),
            BoundedError = try
                praxo_sink:emit(BoundedWrapped, BoundedEvent),
                false
            catch
                error:{policy_error, <<"POLICY_ERROR">>} -> true;
                _:_ -> false
            end,
            check(BoundedError, <<"redacted sink bounded error">>),
            check(
                receive {bounded_redacted, _} -> false after 0 -> true end,
                <<"redacted sink skipped after rejection">>
            )
        end,
        BoundedCases
    ).

test_structured() ->
    Schema = #{
        <<"type">> => <<"object">>,
        <<"required">> => [<<"name">>],
        <<"properties">> => #{<<"name">> => #{<<"type">> => <<"string">>}}
    },
    Config = praxo_middleware:structured_output(
        Schema,
        1,
        fun(_) -> {ok, <<"{\"name\":\"fixed\"}">>} end
    ),
    check(
        praxo_middleware:apply_structured(Config, <<"bad">>) ==
            {ok, <<"{\"name\":\"fixed\"}">>},
        <<"structured repair">>
    ),
    NoRepair = praxo_middleware:structured_output(Schema, 0),
    check(
        praxo_middleware:apply_structured(NoRepair, <<"bad">>) ==
            {error, <<"AGENT_STRUCTURED_OUTPUT">>},
        <<"structured failure">>
    ).

test_agent() ->
    Model = praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<"hello">>),
            praxo_models:usage(0, 0)
        )
    ]),
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{events => praxo_sink:new()},
    {ok, Result, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"hello">>
    ),
    check(maps:get(output, Result) == <<"hello">>, <<"agent output">>),
    check(maps:get(steps, Result) == 1, <<"agent steps">>),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"run.completed">>],
        <<"agent events">>
    ).

test_agent_guards() ->
    Model = praxo_agent:static_model(<<"done">>),
    Policy = fun(_Action) -> #{allowed => true} end,
    PolicyGuard = (praxo_agent:new_agent_options(Model))#{require_policy => true},
    {error, <<"AGENT_INVALID_OPTIONS">>, _} = praxo_agent:run_agent(
        PolicyGuard,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    PolicyConfigured = (praxo_agent:new_agent_options(Model))#{
        require_policy => true,
        policy => Policy
    },
    {ok, _, _} = praxo_agent:run_agent(
        PolicyConfigured,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    ScopeGuard = (praxo_agent:new_agent_options(Model))#{require_tool_scope => true},
    {error, <<"AGENT_INVALID_OPTIONS">>, _} = praxo_agent:run_agent(
        ScopeGuard,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    ScopeConfigured = (praxo_agent:new_agent_options(Model))#{
        require_tool_scope => true,
        allowed_tools => [<<"echo">>]
    },
    {ok, _, _} = praxo_agent:run_agent(
        ScopeConfigured,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    {ok, _, _} = praxo_agent:run_agent(
        praxo_agent:new_agent_options(Model),
        praxo_models:session(<<"s1">>),
        <<"go">>
    ).

test_run_ids() ->
    Model = praxo_agent:static_model(<<"ok">>),
    {ok, First, _} = praxo_agent:run_agent(
        praxo_agent:new_agent_options(Model),
        praxo_models:session(<<"s1">>),
        <<"hi">>
    ),
    {ok, Second, _} = praxo_agent:run_agent(
        praxo_agent:new_agent_options(Model),
        praxo_models:session(<<"s1">>),
        <<"hi">>
    ),
    check(maps:get(run_id, First) =/= maps:get(run_id, Second), <<"run ids distinct">>).

test_correlation() ->
    Parent = self(),
    check(
        praxo_execution_correlation:current() =:= undefined,
        <<"erlang correlation starts undefined">>
    ),
    Model = fun Loop(Request) ->
        Parent ! {model_seen, praxo_execution_correlation:current()},
        case length(maps:get(messages, Request)) of
            1 ->
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<>>, [
                        praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"hi">>})
                    ])
                ), Loop};
            _ ->
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<"done">>)
                ), Loop}
        end
    end,
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) ->
        Parent ! {tool_seen, praxo_execution_correlation:current()},
        Arguments
    end),
    Allow = fun(_Action) -> #{allowed => true} end,
    Options = (praxo_agent:new_agent_options(Model))#{
        tools => [Tool],
        policy => fun(Action) ->
            Parent ! {policy_seen, praxo_execution_correlation:current()},
            Allow(Action)
        end,
        middleware => [#{before_run => fun(_State) ->
            Parent ! {middleware_seen, praxo_execution_correlation:current()}
        end}]
    },
    {ok, Result, _} = praxo_agent:run_agent(
        Options, praxo_models:session(<<"parent-session">>), <<"go">>
    ),
    check(
        praxo_execution_correlation:current() =:= undefined,
        <<"erlang correlation cleared after run">>
    ),
    Messages = receive_messages(),
    ModelSeen = [Value || {model_seen, Value} <- Messages],
    PolicySeen = [Value || {policy_seen, Value} <- Messages],
    ToolSeen = [Value || {tool_seen, Value} <- Messages],
    MiddlewareSeen = [Value || {middleware_seen, Value} <- Messages],
    ParentCorrelation = hd(ModelSeen),
    check(
        maps:get(run_id, ParentCorrelation) == maps:get(run_id, Result),
        <<"erlang correlation run id">>
    ),
    check(
        maps:get(root_run_id, ParentCorrelation) == maps:get(run_id, Result),
        <<"erlang correlation root run id">>
    ),
    check(
        maps:get(parent_run_id, ParentCorrelation) == <<>>,
        <<"erlang correlation root parent">>
    ),
    check(
        maps:get(session_id, ParentCorrelation) == <<"parent-session">>,
        <<"erlang correlation session id">>
    ),
    check(
        length(ModelSeen) == 2 andalso
            lists:all(fun(Value) -> Value =:= ParentCorrelation end, ModelSeen),
        <<"erlang model correlation">>
    ),
    check(
        PolicySeen =/= [] andalso
            lists:all(fun(Value) -> Value =:= ParentCorrelation end, PolicySeen),
        <<"erlang policy correlation">>
    ),
    check(ToolSeen == [ParentCorrelation], <<"erlang tool correlation">>),
    check(MiddlewareSeen == [ParentCorrelation], <<"erlang middleware correlation">>),

    ChildModel = fun Loop(_Request) ->
        Parent ! {child_model, praxo_execution_correlation:current()},
        {ok, praxo_models:response(
            praxo_models:message_assistant(<<"child-done">>)
        ), Loop}
    end,
    ChildOptions = (praxo_agent:new_agent_options(ChildModel))#{policy => Allow},
    NestedModel = fun Loop(_Request) ->
        Before = praxo_execution_correlation:current(),
        {ok, ChildResult, _} = praxo_agent:run_agent(
            ChildOptions, praxo_models:session(<<"child-session">>), <<"child">>
        ),
        After = praxo_execution_correlation:current(),
        Parent ! {nested, Before, After, ChildResult},
        {ok, praxo_models:response(
            praxo_models:message_assistant(<<"nested-done">>)
        ), Loop}
    end,
    NestedOptions = (praxo_agent:new_agent_options(NestedModel))#{policy => Allow},
    {ok, NestedResult, _} = praxo_agent:run_agent(
        NestedOptions, praxo_models:session(<<"outer-session">>), <<"go">>
    ),
    {BeforeChild, AfterChild, ChildResult} = receive
        {nested, BeforeValue, AfterValue, ChildValue} ->
            {BeforeValue, AfterValue, ChildValue}
    after
        1000 -> erlang:error(<<"erlang nested correlation missing">>)
    end,
    ChildCorrelation = receive
        {child_model, ChildObserved} -> ChildObserved
    after
        1000 -> erlang:error(<<"erlang child correlation missing">>)
    end,
    check(
        maps:get(run_id, BeforeChild) == maps:get(run_id, NestedResult),
        <<"erlang nested parent run id">>
    ),
    check(AfterChild =:= BeforeChild, <<"erlang nested restores parent correlation">>),
    check(
        maps:get(run_id, ChildCorrelation) == maps:get(run_id, ChildResult),
        <<"erlang child run id">>
    ),
    check(
        maps:get(run_id, ChildCorrelation) =/= maps:get(run_id, BeforeChild),
        <<"erlang child distinct run id">>
    ),
    check(
        maps:get(root_run_id, ChildCorrelation) == maps:get(run_id, BeforeChild),
        <<"erlang child root run id">>
    ),
    check(
        maps:get(parent_run_id, ChildCorrelation) == maps:get(run_id, BeforeChild),
        <<"erlang child parent run id">>
    ),
    check(
        maps:get(session_id, ChildCorrelation) == <<"child-session">>,
        <<"erlang child session id">>
    ),
    check(
        praxo_execution_correlation:current() =:= undefined,
        <<"erlang correlation cleared after nested run">>
    ),

    ParallelModel = fun Loop(Request) ->
        case length(maps:get(messages, Request)) of
            1 ->
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<>>, [
                        praxo_models:tool_call(<<"c1">>, <<"a">>, #{}),
                        praxo_models:tool_call(<<"c2">>, <<"b">>, #{})
                    ])
                ), Loop};
            _ ->
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<"parallel-done">>)
                ), Loop}
        end
    end,
    ParallelTool = fun(Name) ->
        praxo_agent:new_tool(Name, Name, fun(Arguments) ->
            Parent ! {parallel_tool, praxo_execution_correlation:current()},
            Arguments
        end)
    end,
    ParallelOptions = (praxo_agent:new_agent_options(ParallelModel))#{
        tools => [ParallelTool(<<"a">>), ParallelTool(<<"b">>)],
        max_parallel_tools => 2
    },
    {ok, _, _} = praxo_agent:run_agent(
        ParallelOptions, praxo_models:session(<<"parallel-session">>), <<"go">>
    ),
    ParallelSeen = [
        receive
            {parallel_tool, ParallelObserved} -> ParallelObserved
        after
            1000 -> erlang:error(<<"erlang parallel tool correlation missing">>)
        end
     || _ <- [1, 2]
    ],
    [ParallelFirst | _] = ParallelSeen,
    check(
        lists:all(
            fun(ParallelItem) ->
                ParallelItem =/= undefined andalso
                    maps:get(session_id, ParallelItem) == <<"parallel-session">> andalso
                    maps:get(run_id, ParallelItem) == maps:get(run_id, ParallelFirst)
            end,
            ParallelSeen
        ),
        <<"erlang parallel tool correlation">>
    ),

    ErrorModel = fun(_Request) -> erlang:error(<<"boom">>) end,
    _ = try
        praxo_agent:run_agent(
            praxo_agent:new_agent_options(ErrorModel),
            praxo_models:session(<<"error-session">>),
            <<"go">>
        )
    catch
        _:_ -> ok
    end,
    check(
        praxo_execution_correlation:current() =:= undefined,
        <<"erlang correlation cleared after error">>
    ),

    RunConcurrent = fun(Index, SessionId) ->
        spawn(fun() ->
            ConcurrentModel = fun Loop(_Request) ->
                Parent ! {concurrent_seen, Index, self(),
                    praxo_execution_correlation:current()},
                receive
                    {release, Index} -> ok
                end,
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<"done">>)
                ), Loop}
            end,
            ConcurrentOptions = (praxo_agent:new_agent_options(ConcurrentModel))#{
                policy => Allow
            },
            ConcurrentResult = praxo_agent:run_agent(
                ConcurrentOptions, praxo_models:session(SessionId), <<"go">>
            ),
            Parent ! {concurrent_done, Index, ConcurrentResult}
        end)
    end,
    _ = RunConcurrent(1, <<"session-a">>),
    _ = RunConcurrent(2, <<"session-b">>),
    {Pid1, FirstCorrelation} = receive
        {concurrent_seen, 1, PidValue1, Correlation1} ->
            {PidValue1, Correlation1}
    after
        1000 -> erlang:error(<<"erlang concurrent first correlation missing">>)
    end,
    {Pid2, SecondCorrelation} = receive
        {concurrent_seen, 2, PidValue2, Correlation2} ->
            {PidValue2, Correlation2}
    after
        1000 -> erlang:error(<<"erlang concurrent second correlation missing">>)
    end,
    Pid1 ! {release, 1},
    Pid2 ! {release, 2},
    FirstResult = receive
        {concurrent_done, 1, FirstValue} -> FirstValue
    after
        2000 -> erlang:error(<<"erlang concurrent first result missing">>)
    end,
    SecondResult = receive
        {concurrent_done, 2, SecondValue} -> SecondValue
    after
        2000 -> erlang:error(<<"erlang concurrent second result missing">>)
    end,
    {ok, FirstRun, _} = FirstResult,
    {ok, SecondRun, _} = SecondResult,
    check(
        maps:get(run_id, FirstRun) =/= maps:get(run_id, SecondRun),
        <<"erlang concurrent distinct run ids">>
    ),
    check(
        maps:get(run_id, FirstCorrelation) == maps:get(run_id, FirstRun),
        <<"erlang concurrent first correlation">>
    ),
    check(
        maps:get(run_id, SecondCorrelation) == maps:get(run_id, SecondRun),
        <<"erlang concurrent second correlation">>
    ),
    check(
        maps:get(session_id, FirstCorrelation) == <<"session-a">>,
        <<"erlang concurrent first session">>
    ),
    check(
        maps:get(session_id, SecondCorrelation) == <<"session-b">>,
        <<"erlang concurrent second session">>
    ),
    check(
        praxo_execution_correlation:current() =:= undefined,
        <<"erlang concurrent correlation cleared">>
    ).

test_agent_tool() ->
    Model = praxo_agent:scripted_model([
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"hi">>})
            ]),
            praxo_models:usage(0, 0)
        ),
        praxo_models:response(
            praxo_models:message_assistant(<<"done">>),
            praxo_models:usage(0, 0)
        )
    ]),
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>),
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{tools => [Tool], events => praxo_sink:new()},
    {ok, Result, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"use">>
    ),
    check(maps:get(output, Result) == <<"done">>, <<"agent tool output">>),
    check(maps:get(calls, hd(maps:get(tools, Returned))) == 1, <<"agent tool calls">>),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"tool.call">>, <<"run.completed">>],
        <<"agent tool events">>
    ).

test_tool_selection() ->
    Parent = self(),
    Secret = praxo_agent:new_tool(<<"secret">>, <<"Secret">>, fun(_) -> Parent ! invoked, null end),
    Echo = praxo_agent:new_tool(<<"echo">>, <<"Echo">>),
    Model = fun Loop(Request) ->
        Parent ! {specs, [maps:get(name, Tool) || Tool <- maps:get(tools, Request)]},
        case length(maps:get(messages, Request)) of
            1 ->
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<>>, [
                        praxo_models:tool_call(<<"c1">>, <<"echo">>, #{})
                    ])
                ), Loop};
            _ ->
                {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)), Loop}
        end
    end,
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{
        tools => [Echo, Secret],
        tool_selection => praxo_middleware:tool_selection([<<"echo">>])
    },
    {ok, Result, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"use">>
    ),
    check(maps:get(output, Result) == <<"done">>, <<"selected tool output">>),
    check(maps:get(calls, hd(maps:get(tools, Returned))) == 1, <<"selected tool called">>),
    receive {specs, Names1} -> check(Names1 == [<<"echo">>], <<"selected specs">>) end,
    receive {specs, Names2} -> check(Names2 == [<<"echo">>], <<"selected specs step 2">>) end.

test_fallback_state() ->
    Steps = [
        praxo_models:response(
            praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>, #{})
            ])
        ),
        praxo_models:response(praxo_models:message_assistant(<<"done">>))
    ],
    Models = [
        praxo_agent:fallback_model(
            praxo_agent:scripted_model(Steps),
            praxo_agent:failing_model()
        ),
        praxo_agent:fallback_model(
            praxo_agent:failing_model(),
            praxo_agent:scripted_model(Steps)
        )
    ],
    lists:foreach(
        fun(Model) ->
            Options0 = praxo_agent:new_agent_options(Model),
            Options = Options0#{tools => [praxo_agent:new_tool(<<"echo">>, <<"Echo">>)]},
            {ok, Result, Returned} = praxo_agent:run_agent(
                Options,
                praxo_models:session(<<"s1">>),
                <<"use">>
            ),
            check(maps:get(output, Result) == <<"done">>, <<"fallback output">>),
            check(maps:get(steps, Result) == 2, <<"fallback steps">>),
            Child =
                case maps:get(mode, Model) of
                    fallback ->
                        case maps:get(mode, maps:get(primary, Model)) of
                            scripted -> maps:get(primary, maps:get(model, Returned));
                            _ -> maps:get(fallback, maps:get(model, Returned))
                        end
                end,
            check(maps:get(index, Child) == 2, <<"fallback child state">>)
        end,
        Models
    ),
    Nested = praxo_agent:fallback_model(
        praxo_agent:scripted_model([]),
        praxo_agent:scripted_model([])
    ),
    Model = praxo_agent:fallback_model(Nested, undefined),
    {error, <<"MODEL_ERROR">>, Updated} = praxo_agent:generate(
        Model,
        praxo_models:request([])
    ),
    check(maps:get(primary, Updated) == Nested, <<"nested failure state">>).

test_custom_model() ->
    Model = fun Loop(Request) ->
        check(
            [maps:get(name, Tool) || Tool <- maps:get(tools, Request)] == [<<"echo">>],
            <<"custom model tool specs">>
        ),
        case maps:get(messages, Request) of
            [
                #{role := <<"system">>, content := <<"system">>},
                #{role := <<"user">>, content := <<"use">>}
            ] ->
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<>>, [
                        praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"hi">>})
                    ]),
                    praxo_models:usage(1, 2)
                ), Loop};
            [
                #{role := <<"system">>},
                #{role := <<"user">>},
                #{role := <<"assistant">>},
                #{role := <<"tool">>, tool_id := <<"c1">>, content := Content}
            ] ->
                {ok, Parsed} = praxo_json:parse(Content),
                check(praxo_json:equals(Parsed, #{<<"text">> => <<"hi">>}), <<"tool result">>),
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<"done">>),
                    praxo_models:usage(3, 4)
                ), Loop}
        end
    end,
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{
        tools => [praxo_agent:new_tool(<<"echo">>, <<"Echo">>)],
        system_prompt => <<"system">>,
        events => praxo_sink:new()
    },
    {ok, Result, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"use">>
    ),
    check(maps:get(output, Result) == <<"done">>, <<"custom model output">>),
    check(maps:get(steps, Result) == 2, <<"custom model steps">>),
    check(
        praxo_json:equals(maps:get(usage, Result), praxo_models:usage(4, 6)),
        <<"custom model usage">>
    ),
    check(maps:get(calls, hd(maps:get(tools, Returned))) == 1, <<"custom tool call">>),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"tool.call">>, <<"run.completed">>],
        <<"custom model events">>
    ).

test_custom_model_error() ->
    Model = fun(_) -> {error, <<"PROVIDER_ERROR">>, failed_model} end,
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{events => praxo_sink:new()},
    {error, <<"PROVIDER_ERROR">>, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"use">>
    ),
    check(maps:get(model, Returned) == failed_model, <<"custom model retained">>),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"run.failed">>],
        <<"custom model failure event">>
    ),
    Fallback = praxo_agent:fallback_model(Model, praxo_agent:static_model(<<"recovered">>)),
    {ok, Result, _} = praxo_agent:run_agent(
        praxo_agent:new_agent_options(Fallback),
        praxo_models:session(<<"s1">>),
        <<"use">>
    ),
    check(maps:get(output, Result) == <<"recovered">>, <<"custom model fallback">>).

test_tool_spec_provider() ->
    Parent = self(),
    Model = fun(Request) ->
        Parent ! {spec_tools, maps:get(tools, Request)},
        {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)),
            praxo_agent:failing_model()}
    end,
    Parameters = #{<<"type">> => <<"object">>},
    Spec = #{
        name => <<"custom">>,
        description => <<"Custom">>,
        parameters => Parameters,
        risk => <<"read">>
    },
    Tool = praxo_agent:new_tool(<<"custom">>, <<"Custom">>,
        fun(Arguments) -> Arguments end, Spec),
    Options = (praxo_agent:new_agent_options(Model))#{tools => [Tool]},
    {ok, _, _} = praxo_agent:run_agent(
        Options, praxo_models:session(<<"s1">>), <<"go">>
    ),
    receive
        {spec_tools, [Returned]} ->
            check(maps:get(parameters, Returned) == Parameters,
                <<"spec provider parameters">>),
            check(maps:get(risk, Returned) == <<"read">>,
                <<"spec provider risk">>)
    after 1000 -> erlang:error(missing_spec_tools)
    end.

test_agent_pii() ->
    Parent = self(),
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(Arguments) ->
        Parent ! {arguments, Arguments},
        #{<<"nested">> => [<<"a@b.com">>, #{<<"ssn">> => <<"123-45-6789">>}]}
    end),
    Model = fun Loop(Request) ->
        Parent ! {request, Request},
        case length(maps:get(messages, Request)) of
            3 ->
                {ok, praxo_models:response(
                    praxo_models:message_assistant(<<"a@b.com">>, [
                        praxo_models:tool_call(<<"c">>, <<"echo">>, #{<<"email">> => <<"a@b.com">>})
                    ])
                ), Loop};
            _ ->
                {ok, praxo_models:response(praxo_models:message_assistant(<<"a@b.com">>)), Loop}
        end
    end,
    History = (praxo_models:message(<<"user">>, <<"a@b.com">>))#{
        content_blocks => [praxo_models:content_block(<<"text">>, <<"123-45-6789">>)]
    },
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{
        tools => [Tool],
        system_prompt => <<"a@b.com">>,
        pii => true
    },
    {ok, Result, _} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>, [History]),
        <<"a@b.com">>
    ),
    check(maps:get(output, Result) == <<"a@b.com">>, <<"pii final output">>),
    receive
        {request, FirstRequest} ->
            [System, Past, Prompt] = maps:get(messages, FirstRequest),
            check(maps:get(content, System) == <<"[REDACTED:email]">>, <<"pii system">>),
            check(maps:get(content, Past) == <<"[REDACTED:email]">>, <<"pii history">>),
            check(maps:get(content, Prompt) == <<"[REDACTED:email]">>, <<"pii prompt">>),
            [Block] = maps:get(content_blocks, Past),
            check(maps:get(text, Block) == <<"[REDACTED:ssn]">>, <<"pii block">>)
    after 0 -> erlang:error(<<"missing pii request">>) end,
    receive
        {arguments, Arguments} ->
            check(maps:get(<<"email">>, Arguments) == <<"a@b.com">>, <<"pii tool arguments">>)
    after 0 -> erlang:error(<<"missing tool arguments">>) end,
    receive
        {request, SecondRequest} ->
            Messages = maps:get(messages, SecondRequest),
            Assistant = lists:nth(4, Messages),
            check(maps:get(content, Assistant) == <<"[REDACTED:email]">>, <<"pii assistant">>),
            [AssistantCall] = maps:get(tool_calls, Assistant),
            check(
                maps:get(<<"email">>, maps:get(arguments, AssistantCall)) == <<"[REDACTED:email]">>,
                <<"pii assistant tool call">>
            ),
            {ok, Value} = praxo_json:parse(maps:get(content, lists:last(Messages))),
            check(
                praxo_json:equals(
                    Value,
                    #{<<"nested">> => [<<"[REDACTED:email]">>, #{<<"ssn">> => <<"[REDACTED:ssn]">>}]}
                ),
                <<"pii tool result">>
            )
    after 0 -> erlang:error(<<"missing second pii request">>) end,
    check(maps:get(content, History) == <<"a@b.com">>, <<"pii session unchanged">>).

test_agent_structured() ->
    Schema = #{
        <<"type">> => <<"object">>,
        <<"required">> => [<<"name">>],
        <<"properties">> => #{<<"name">> => #{<<"type">> => <<"string">>}}
    },
    Config = praxo_middleware:structured_output(
        Schema,
        1,
        fun(_) -> {ok, <<"{\"name\":\"fixed\"}">>} end
    ),
    Options0 = praxo_agent:new_agent_options(praxo_agent:static_model(<<"bad">>)),
    {ok, Result, _} = praxo_agent:run_agent(
        Options0#{structured_output => Config},
        praxo_models:session(<<"s1">>),
        <<"x">>
    ),
    check(maps:get(output, Result) == <<"{\"name\":\"fixed\"}">>, <<"structured repair">>),
    NoRepair = praxo_middleware:structured_output(Schema, 0),
    {error, <<"AGENT_STRUCTURED_OUTPUT">>, _} = praxo_agent:run_agent(
        Options0#{structured_output => NoRepair},
        praxo_models:session(<<"s1">>),
        <<"x">>
    ).

test_agent_structured_repair_cleanup() ->
    Parent = self(),
    Schema = #{
        <<"type">> => <<"object">>,
        <<"required">> => [<<"name">>],
        <<"properties">> => #{<<"name">> => #{<<"type">> => <<"string">>}}
    },
    Config = praxo_middleware:structured_output(
        Schema,
        1,
        fun(_) -> erlang:error(repair_failed) end
    ),
    Options0 = praxo_agent:new_agent_options(praxo_agent:static_model(<<"bad">>)),
    Options = Options0#{
        structured_output => Config,
        events => praxo_sink:new(),
        middleware => [#{after_run => fun(_, Error) -> Parent ! {cleaned, Error} end}]
    },
    {error, Error, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"x">>
    ),
    check(is_tuple(Error), <<"erlang repair exception preserved">>),
    receive
        {cleaned, CleanError} ->
            check(CleanError =:= Error, <<"erlang repair after_run sees error">>)
    after
        1000 -> erlang:error(repair_cleanup_timeout)
    end,
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"run.failed">>],
        <<"erlang repair failure events">>
    ).

test_agent_limits() ->
    put(tool_invocations, 0),
    put(model_invocations, 0),
    Tool = praxo_agent:new_tool(<<"echo">>, <<"Echo">>, fun(_) ->
        put(tool_invocations, get(tool_invocations) + 1),
        <<"ok">>
    end),
    Calls = [
        praxo_models:tool_call(<<"1">>, <<"echo">>, #{}),
        praxo_models:tool_call(<<"2">>, <<"echo">>, #{})
    ],
    Model = fun(_) ->
        put(model_invocations, get(model_invocations) + 1),
        {ok, praxo_models:response(praxo_models:message_assistant(<<>>, Calls)), praxo_agent:failing_model()}
    end,
    Options0 = praxo_agent:new_agent_options(Model),
    Options = Options0#{
        tools => [Tool],
        call_limit => praxo_middleware:call_limit(0, 1),
        events => praxo_sink:new()
    },
    {error, <<"AGENT_TOOL_CALL_LIMIT">>, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"x">>
    ),
    check(maps:get(calls, hd(maps:get(tools, Returned))) == 1, <<"tool budget">>),
    check(get(tool_invocations) == 1, <<"tool invocation count">>),
    check(get(model_invocations) == 1, <<"model invocation count">>),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"tool.call">>, <<"run.failed">>],
        <<"limit events">>
    ),
    erase(tool_invocations),
    erase(model_invocations).

test_run_state_isolation() ->
    First = praxo_middleware:call_limit(1, 0),
    Second = praxo_middleware:call_limit(1, 0),
    {ok, FirstUsed} = praxo_middleware:model_call(First),
    {ok, SecondUsed} = praxo_middleware:model_call(Second),
    {error, <<"AGENT_MODEL_CALL_LIMIT">>, _} =
        praxo_middleware:model_call(FirstUsed),
    check(maps:get(models, SecondUsed) == 1, <<"run state isolation">>).

test_agent_capacity() ->
    Options0 = praxo_agent:new_agent_options(praxo_agent:static_model(<<"done">>)),
    Options = Options0#{
        system_prompt => binary:copy(<<"x">>, 1000),
        context => praxo_models:context_budget(10, 0),
        events => praxo_sink:new()
    },
    {error, <<"AGENT_CONTEXT_BUDGET">>, Returned} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    check(
        praxo_sink:kinds(maps:get(events, Returned)) ==
            [<<"run.started">>, <<"run.failed">>],
        <<"capacity fail-closed events">>
    ).

test_agent_model_authorization() ->
    erase(model_called),
    Model = fun(_Request) ->
        put(model_called, true),
        {ok, praxo_models:response(praxo_models:message_assistant(<<"done">>)), undefined}
    end,
    Policy = fun(Action) ->
        case maps:get(kind, Action) of
            <<"model.generate">> -> #{allowed => false};
            _ -> #{allowed => true}
        end
    end,
    Options = (praxo_agent:new_agent_options(Model))#{policy => Policy},
    {error, <<"AGENT_POLICY_DENIED">>, _} = praxo_agent:run_agent(
        Options,
        praxo_models:session(<<"s1">>),
        <<"go">>
    ),
    check(get(model_called) =:= undefined, <<"denied model is not called">>).

test_policy_decisions() ->
    Malformed = [
        undefined, false, true, 1, <<"false">>, [], #{},
        #{allowed => <<"false">>}, #{allowed => <<"true">>},
        #{allowed => 1}, #{allowed => 0}, #{allowed => undefined},
        #{allowed => true, reason => 7}, #{allowed => true, reason => ok}
    ],
    lists:foreach(fun(Decision) ->
        lists:foreach(fun(Kind) ->
            put(strict_tool_calls, 0),
            Model = praxo_agent:scripted_model([
                praxo_models:response(praxo_models:message_assistant(<<>>, [
                    praxo_models:tool_call(<<"c1">>, <<"echo">>, #{})
                ])),
                praxo_models:response(praxo_models:message_assistant(<<"done">>))
            ]),
            Tool = praxo_agent:new_tool(<<"echo">>, <<"echo">>, fun(Arguments) ->
                put(strict_tool_calls, get(strict_tool_calls) + 1),
                Arguments
            end),
            Policy = fun(Action) ->
                case maps:get(kind, Action, undefined) of
                    Kind -> Decision;
                    _ -> #{allowed => true, reason => <<>>}
                end
            end,
            Options = (praxo_agent:new_agent_options(Model))#{
                tools => [Tool],
                allowed_tools => [<<"echo">>],
                policy => Policy
            },
            {error, <<"AGENT_POLICY_FAILED">>, Returned} =
                praxo_agent:run_agent(Options, praxo_models:session(<<"strict">>), <<"go">>),
            check(get(strict_tool_calls) =:= 0, {malformed_policy_tool_effects, Kind, Decision}),
            ExpectedIndex = case Kind of <<"model.generate">> -> 0; _ -> 1 end,
            check(
                maps:get(index, maps:get(model, Returned)) =:= ExpectedIndex,
                {malformed_policy_model_calls, Kind, Decision}
            )
        end, [<<"model.generate">>, <<"tool.invoke">>])
    end, Malformed),
    erase(strict_tool_calls),
    Model = praxo_agent:static_model(<<"done">>),
    DeniedOptions = (praxo_agent:new_agent_options(Model))#{
        policy => fun(_Action) -> #{allowed => false, reason => <<"no">>} end
    },
    {error, <<"AGENT_POLICY_DENIED">>, _} =
        praxo_agent:run_agent(DeniedOptions, praxo_models:session(<<"denied">>), <<"go">>),
    {error, <<"AGENT_POLICY_FAILED">>, _} =
        praxo_agent:run_agent(
            (praxo_agent:new_agent_options(Model))#{
                policy => fun(_Action) -> erlang:error(policy_backend) end
            },
            praxo_models:session(<<"error">>),
            <<"go">>
        ),
    lists:foreach(fun(Mode) ->
        put(strict_tool_calls, 0),
        Script = praxo_agent:scripted_model([
            praxo_models:response(praxo_models:message_assistant(<<>>, [
                praxo_models:tool_call(<<"c1">>, <<"echo">>, #{<<"text">> => <<"original">>})
            ])),
            praxo_models:response(praxo_models:message_assistant(<<"done">>))
        ]),
        EditTool = praxo_agent:new_tool(<<"echo">>, <<"echo">>, fun(Arguments) ->
            put(strict_tool_calls, get(strict_tool_calls) + 1),
            Arguments
        end),
        Policy = fun(Action) ->
            case {maps:get(kind, Action, undefined),
                  maps:get(<<"text">>, maps:get(arguments, Action, #{}), undefined)} of
                {<<"tool.invoke">>, <<"changed">>} -> #{allowed => <<"false">>};
                _ -> #{allowed => true, reason => <<>>}
            end
        end,
        Base = (praxo_agent:new_agent_options(Script))#{
            tools => [EditTool],
            allowed_tools => [<<"echo">>],
            policy => Policy
        },
        Options = case Mode of
            middleware -> Base#{
                middleware => [#{before_tool => fun(Call) ->
                    Call#{arguments => #{<<"text">> => <<"changed">>}}
                end}]
            };
            hitl -> Base#{
                interrupt_on => [<<"echo">>],
                on_interrupt_decision => fun(_Interrupt) -> #{
                    action => <<"edit">>,
                    arguments => #{<<"text">> => <<"changed">>}
                } end
            }
        end,
        {error, <<"AGENT_POLICY_FAILED">>, _} =
            praxo_agent:run_agent(Options, praxo_models:session(<<"final">>), <<"go">>),
        check(get(strict_tool_calls) =:= 0, {malformed_final_policy_effects, Mode})
    end, [middleware, hitl]),
    erase(strict_tool_calls),
    ok.

test_httpc_chunked_limit() ->
    {Port, Listener} = start_chunked_server(),
    try
        BaseUrl = list_to_binary("http://127.0.0.1:" ++ integer_to_list(Port)),
        Adapter = praxo_openai_compatible:new(
            BaseUrl,
            <<"test-model">>,
            #{timeout => 5000}
        ),
        Request = praxo_models:request(
            [praxo_models:message(<<"user">>, <<"hi">>)],
            []
        ),
        case praxo_openai_compatible:generate(Adapter, Request) of
            {error, <<"PROVIDER_HTTP">>, _} ->
                check(true, <<"erlang chunked response budget">>);
            Other ->
                check(false, io_lib:format("chunked response budget: ~p", [Other]))
        end
    after
        gen_tcp:close(Listener)
    end.

start_chunked_server() ->
    {ok, Listener} = gen_tcp:listen(0, [
        binary,
        {active, false},
        {ip, {127, 0, 0, 1}},
        {reuseaddr, true}
    ]),
    {ok, Port} = inet:port(Listener),
    spawn_link(fun() -> serve_chunked(Listener) end),
    {Port, Listener}.

serve_chunked(Listener) ->
    case gen_tcp:accept(Listener) of
        {ok, Socket} ->
            _ = gen_tcp:recv(Socket, 0, 5000),
            Head = <<
                "HTTP/1.1 200 OK\r\n"
                "Content-Type: application/json\r\n"
                "Transfer-Encoding: chunked\r\n\r\n"
            >>,
            case gen_tcp:send(Socket, Head) of
                ok ->
                    Chunk = binary:copy(<<"x">>, 1048576),
                    send_chunks(Socket, Chunk, 17),
                    _ = gen_tcp:send(Socket, <<"0\r\n\r\n">>);
                _ ->
                    ok
            end,
            gen_tcp:close(Socket);
        _ ->
            ok
    end.

send_chunks(_Socket, _Chunk, 0) ->
    ok;
send_chunks(Socket, Chunk, Remaining) ->
    Size = integer_to_binary(byte_size(Chunk), 16),
    case gen_tcp:send(Socket, [Size, <<"\r\n">>, Chunk, <<"\r\n">>]) of
        ok -> send_chunks(Socket, Chunk, Remaining - 1);
        _ -> ok
    end.
