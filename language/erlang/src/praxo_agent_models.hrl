new_tool(Name, Description) ->
    new_tool(Name, Description, fun(Arguments) -> Arguments end).

new_tool(Name, Description, Invoke) ->
    #{name => praxo_util:to_bin(Name), description => praxo_util:to_bin(Description),
        calls => 0, invoke => Invoke}.

new_tool(Name, Description, Invoke, Spec) ->
    (new_tool(Name, Description, Invoke))#{spec => Spec}.

call(Tool, Arguments) ->
    Updated = Tool#{calls => maps:get(calls, Tool) + 1},
    {Updated, (maps:get(invoke, Tool))(Arguments)}.

scripted_model(Steps) -> #{mode => scripted, script => Steps, index => 0}.
static_model(Content) -> #{mode => static, content => Content, index => 0}.
failing_model() -> #{mode => failing, index => 0}.
fallback_model(Primary, Fallback) ->
    #{mode => fallback, primary => Primary, fallback => Fallback, index => 0}.

generate(#{lifecycle_wrapper := true, generate := Fun}, Request) when is_function(Fun, 1) ->
    Fun(Request);
generate(#{generate := Fun}, Request) when is_function(Fun, 1) ->
    praxo_lifecycle:within(modelAttempt, fun() -> Fun(Request) end);
generate(Model, Request) when is_function(Model, 1) ->
    praxo_lifecycle:within(modelAttempt, fun() -> Model(Request) end);
generate(#{mode := fallback, primary := Primary, fallback := Fallback} = Model, Request) ->
    case generate(Primary, Request) of
        {ok, Response, Primary2} ->
            {ok, Response, Model#{primary => Primary2}};
        {error, Code, Primary2} ->
            Model2 = Model#{primary => Primary2},
            case Fallback of
                undefined -> {error, Code, Model2};
                _ ->
                    case generate(Fallback, Request) of
                        {ok, Response, Fallback2} ->
                            {ok, Response, Model2#{fallback => Fallback2}};
                        {error, FallbackCode, Fallback2} ->
                            {error, FallbackCode, Model2#{fallback => Fallback2}}
                    end
            end
    end;
generate(#{mode := static, content := Content} = Model, _Request) ->
    praxo_lifecycle:within(modelAttempt, fun() ->
        {ok, praxo_models:response(praxo_models:message_assistant(Content)), Model}
    end);
generate(#{mode := failing} = Model, _Request) ->
    praxo_lifecycle:within(modelAttempt, fun() -> {error, <<"MODEL_ERROR">>, Model} end);
generate(#{mode := scripted, script := Script, index := Index} = Model, _Request) ->
    praxo_lifecycle:within(modelAttempt, fun() -> case Index >= length(Script) of
        true -> {error, <<"MODEL_ERROR">>, Model};
        false -> {ok, lists:nth(Index + 1, Script), Model#{index => Index + 1}}
    end end).

generate_stream(#{stream := Fun}, Request, OnDelta) when is_function(Fun, 2) ->
    praxo_lifecycle:within(modelAttempt, fun() -> Fun(Request, OnDelta) end);
generate_stream(Model, Request, OnDelta) when is_function(OnDelta, 1) ->
    case generate(Model, Request) of
        {ok, Response, State} ->
            Content = maps:get(content, maps:get(message, Response), <<>>),
            case Content of
                <<>> -> {ok, Response, State};
                _ ->
                    case OnDelta(Content) of
                        {error, Code} -> {error, Code, State};
                        _ -> {ok, Response, State}
                    end
            end;
        Other -> Other
    end.

new_agent_options(Model) ->
    #{model => Model, tools => [], tool_selection => undefined, pii => false,
        structured_output => undefined, call_limit => undefined, events => undefined,
        system_prompt => <<>>, context => undefined, max_steps => 8, max_tokens => 0,
        session_id => <<"s1">>, policy => undefined, middleware => [], allowed_tools => [],
        cancellation => undefined, on_delta => undefined, on_stream => undefined,
        model_middleware => [], on_tool_result => undefined, failure_recorder => undefined,
        primary_recorder => undefined, max_parallel_tools => 1, interrupt_on => [],
        on_interrupt_decision => undefined, on_interrupt => undefined, require_policy => false,
        require_tool_scope => false, entered => [], deadline => undefined,
        outcome_ledger => undefined}.

redact_message(Message) ->
    Blocks = [
        case maps:get(text, Block) of
            Text when is_binary(Text) -> Block#{text => praxo_middleware:pii_redact(Text)};
            _ -> Block
        end
     || Block <- maps:get(content_blocks, Message)
    ],
    ToolCalls = [
        Call#{arguments => praxo_middleware:redact_value(maps:get(arguments, Call))}
     || Call <- maps:get(tool_calls, Message)
    ],
    Message#{content => praxo_middleware:pii_redact(maps:get(content, Message)),
        content_blocks => Blocks, tool_calls => ToolCalls}.

tool_specs(Tools) -> [tool_spec_for(Tool) || Tool <- Tools].

tool_spec_for(Tool) ->
    case maps:get(spec, Tool, undefined) of
        Fun when is_function(Fun, 0) -> Fun();
        Spec when is_map(Spec) -> Spec;
        _ ->
            Base = praxo_models:tool_spec(maps:get(name, Tool), maps:get(description, Tool)),
            WithParameters = case maps:find(parameters, Tool) of
                {ok, Parameters} -> Base#{parameters => Parameters};
                error -> Base
            end,
            case maps:find(risk, Tool) of
                {ok, Risk} -> WithParameters#{risk => Risk};
                error -> WithParameters
            end
    end.

unique_run_id() ->
    Nanos = erlang:system_time(nanosecond),
    Unique = erlang:unique_integer([positive, monotonic]),
    <<"run-", (integer_to_binary(Nanos))/binary, "-", (integer_to_binary(Unique))/binary>>.
