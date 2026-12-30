new_tool(Name, Description) ->
    new_tool(Name, Description, fun(Arguments) -> Arguments end).

new_tool(Name, Description, Invoke) ->
    #{
        name => praxo_util:to_bin(Name),
        description => praxo_util:to_bin(Description),
        calls => 0,
        invoke => Invoke
    }.

new_tool(Name, Description, Invoke, Spec) ->
    (new_tool(Name, Description, Invoke))#{spec => Spec}.

call(Tool, Arguments) ->
    Updated = Tool#{calls => maps:get(calls, Tool) + 1},
    {Updated, (maps:get(invoke, Tool))(Arguments)}.

scripted_model(Steps) ->
    #{mode => scripted, script => Steps, index => 0}.

static_model(Content) ->
    #{mode => static, content => Content, index => 0}.

failing_model() ->
    #{mode => failing, index => 0}.

fallback_model(Primary, Fallback) ->
    #{mode => fallback, primary => Primary, fallback => Fallback, index => 0}.

generate(#{generate := Fun}, Request) when is_function(Fun, 1) ->
    Fun(Request);
generate(Model, Request) when is_function(Model, 1) ->
    Model(Request);
generate(#{mode := fallback, primary := Primary, fallback := Fallback} = Model, Request) ->
    case generate(Primary, Request) of
        {ok, Response, Primary2} ->
            {ok, Response, Model#{primary => Primary2}};
        {error, Code, Primary2} ->
            Model2 = Model#{primary => Primary2},
            case Fallback of
                undefined ->
                    {error, Code, Model2};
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
    {ok, praxo_models:response(praxo_models:message_assistant(Content)), Model};
generate(#{mode := failing} = Model, _Request) ->
    {error, <<"MODEL_ERROR">>, Model};
generate(#{mode := scripted, script := Script, index := Index} = Model, _Request) ->
    case Index >= length(Script) of
        true ->
            {error, <<"MODEL_ERROR">>, Model};
        false ->
            {ok, lists:nth(Index + 1, Script), Model#{index => Index + 1}}
    end.

generate_stream(#{stream := Fun}, Request, OnDelta) when is_function(Fun, 2) ->
    Fun(Request, OnDelta);
generate_stream(Model, Request, OnDelta) when is_function(OnDelta, 1) ->
    case generate(Model, Request) of
        {ok, Response, State} ->
            Message = maps:get(message, Response),
            Content = maps:get(content, Message, <<>>),
            case Content of
                <<>> -> {ok, Response, State};
                _ ->
                    case OnDelta(Content) of
                        {error, Code} -> {error, Code, State};
                        _ -> {ok, Response, State}
                    end
            end;
        Other ->
            Other
    end.

new_agent_options(Model) ->
    #{
        model => Model,
        tools => [],
        tool_selection => undefined,
        pii => false,
        structured_output => undefined,
        call_limit => undefined,
        events => undefined,
        system_prompt => <<>>,
        context => undefined,
        max_steps => 8,
        max_tokens => 0,
        session_id => <<"s1">>,
        policy => undefined,
        middleware => [],
        allowed_tools => [],
        cancellation => undefined,
        on_delta => undefined,
        on_stream => undefined,
        model_middleware => [],
        on_tool_result => undefined,
        failure_recorder => undefined,
        primary_recorder => undefined,
        max_parallel_tools => 1,
        interrupt_on => [],
        on_interrupt_decision => undefined,
        on_interrupt => undefined,
        require_policy => false,
        require_tool_scope => false,
        entered => [],
        deadline => undefined,
        outcome_ledger => undefined
    }.

run_agent(Options0, Session, Prompt) ->
    case validate_options(Options0) of
        ok ->
            RunId = unique_run_id(),
            with_correlation(RunId, maps:get(id, Session, <<>>), fun() ->
                run_agent_with_deadline(Options0, Session, Prompt, RunId)
            end);
        {error, Code} ->
            {error, Code, Options0}
    end.

with_correlation(RunId, SessionId, Fun) ->
    Parent = praxo_execution_correlation:current(),
    {RootRunId, ParentRunId} =
        case Parent of
            #{run_id := ParentId, root_run_id := ParentRoot}
                when is_binary(ParentId), byte_size(ParentId) > 0 ->
                Root =
                    case ParentRoot of
                        Value when is_binary(Value), byte_size(Value) > 0 -> Value;
                        _ -> ParentId
                    end,
                {Root, ParentId};
            _ ->
                {RunId, <<>>}
        end,
    Correlation = #{
        run_id => RunId,
        root_run_id => RootRunId,
        parent_run_id => ParentRunId,
        session_id => SessionId
    },
    Previous = Parent,
    put(?PRAXO_CORRELATION_KEY, Correlation),
    try
        Fun()
    after
        case Previous of
            undefined -> erase(?PRAXO_CORRELATION_KEY);
            _ -> put(?PRAXO_CORRELATION_KEY, Previous)
        end
    end.

with_worker_correlation(undefined, Fun) ->
    Fun();
with_worker_correlation(Correlation, Fun) ->
    put(?PRAXO_CORRELATION_KEY, Correlation),
    try Fun()
    after erase(?PRAXO_CORRELATION_KEY)
    end.

run_agent_with_deadline(Options0, Session, Prompt, RunId) ->
    case normalize_deadline(maps:get(deadline, Options0, undefined)) of
        undefined ->
            run_agent_with_outcome(Options0, Session, Prompt, RunId);
        {error, Code} ->
            Result0 = add_run_id({error, Code, Options0}, RunId),
            maybe_record_core_outcome(Options0, RunId, Result0);
        Timeout ->
            Scope = praxo_execution:enter_deadline(Timeout),
            try
                run_agent_with_outcome(Options0, Session, Prompt, RunId)
            after
                praxo_execution:leave_deadline(Scope)
            end
    end.

normalize_deadline(undefined) ->
    undefined;
normalize_deadline(Deadline) when is_number(Deadline), Deadline =< 0 ->
    {error, <<"AGENT_DEADLINE_EXCEEDED">>};
normalize_deadline(Deadline) when is_number(Deadline) ->
    Timeout = trunc(Deadline),
    case Timeout > 0 of
        true -> Timeout;
        false -> 1
    end;
normalize_deadline(_Other) ->
    {error, <<"AGENT_INVALID_OPTIONS">>}.

run_agent_with_outcome(Options0, Session, Prompt, RunId) ->
    Result =
        try run_agent_validated(Options0, Session, Prompt, RunId)
        catch
            Class:Reason:Stack ->
                Code = classified_exception_code(Reason),
                Failed = add_run_id({error, Code, Options0}, RunId),
                _ = maybe_record_core_outcome(Options0, RunId, Failed),
                erlang:raise(Class, Reason, Stack)
        end,
    Result1 = add_run_id(Result, RunId),
    maybe_record_core_outcome(Options0, RunId, Result1).

classified_exception_code(Reason) ->
    Failure = praxo_candidate_errors:classify(Reason, <<"run.execute">>),
    maps:get(code, Failure, <<"EXECUTION_INTERNAL">>).

add_run_id({ok, Result, Returned}, RunId) when is_map(Returned) ->
    {ok, Result, Returned#{run_id => RunId}};
add_run_id({error, Code, Returned}, RunId) when is_map(Returned) ->
    {error, Code, Returned#{run_id => RunId}};
add_run_id(Other, _RunId) ->
    Other.

maybe_record_core_outcome(Options, _RunId, Result) when not is_map(Options) ->
    Result;
maybe_record_core_outcome(Options, RunId, Result) ->
    case maps:get(candidate, Options, false) of
        true ->
            Result;
        _ ->
            case maps:get(outcome_ledger, Options, undefined) of
                undefined ->
                    Result;
                Ledger ->
                    {State, Reason} = outcome_state(Result),
                    Record = praxo_execution:outcome_record(
                        RunId,
                        maps:get(session_id, Options, <<>>),
                        State,
                        Reason
                    ),
                    case praxo_execution:record_outcome(Ledger, Record) of
                        ok ->
                            Result;
                        {error, LedgerError} ->
                            Secondary = {outcome_ledger_failed, LedgerError},
                            attach_result_secondary(Result, Secondary)
                    end
            end
    end.

attach_result_secondary({ok, Result, Returned}, Secondary) when is_map(Returned) ->
    {ok, Result, praxo_execution:attach_secondary(Returned, Secondary)};
attach_result_secondary({error, Code, Returned}, Secondary) when is_map(Returned) ->
    {error, Code, praxo_execution:attach_secondary(Returned, Secondary)};
attach_result_secondary(Result, _Secondary) ->
    Result.

outcome_state({ok, _Result, _Returned}) ->
    {<<"succeeded">>, <<"OK">>};
outcome_state({error, <<"AGENT_CANCELLED">>, _Returned}) ->
    {<<"cancelled">>, <<"AGENT_CANCELLED">>};
outcome_state({error, <<"AGENT_DEADLINE_EXCEEDED">>, _Returned}) ->
    {<<"failed">>, <<"AGENT_DEADLINE_EXCEEDED">>};
outcome_state({error, Code, _Returned}) ->
    {<<"failed">>, classified_agent_code(Code)};
outcome_state(_Other) ->
    {<<"failed">>, <<"EXECUTION_INTERNAL">>}.

classified_agent_code(Code) when is_binary(Code) ->
    Failure = praxo_candidate_errors:classify(
        {praxo_error, Code},
        run_operation_for_code(Code)
    ),
    maps:get(code, Failure, Code);
classified_agent_code(Other) ->
    to_code(Other).

run_operation_for_code(<<"AGENT_CANCELLED">>) -> <<"run.execute">>;
run_operation_for_code(<<"AGENT_DEADLINE_EXCEEDED">>) -> <<"run.execute">>;
run_operation_for_code(<<"AGENT_STRUCTURED_OUTPUT">>) -> <<"model.generate">>;
run_operation_for_code(<<"AGENT_APPROVAL_DENIED">>) -> <<"approval.decide">>;
run_operation_for_code(<<"AGENT_MODEL_CALL_LIMIT">>) -> <<"model.generate">>;
run_operation_for_code(<<"TOOL_", _/binary>>) -> <<"tool.invoke">>;
run_operation_for_code(<<"MODEL_", _/binary>>) -> <<"model.generate">>;
run_operation_for_code(_Code) -> <<"run.execute">>.

validate_options(Options) ->
    RequirePolicy = maps:get(require_policy, Options, false),
    Policy = maps:get(policy, Options, undefined),
    RequireScope = maps:get(require_tool_scope, Options, false),
    Allowed = maps:get(allowed_tools, Options, []),
    case RequirePolicy andalso Policy =:= undefined of
        true ->
            {error, <<"AGENT_INVALID_OPTIONS">>};
        false ->
            case RequireScope andalso Allowed =:= [] of
                true -> {error, <<"AGENT_INVALID_OPTIONS">>};
                false -> ok
            end
    end.

run_agent_validated(Options0, Session, Prompt, RunId) ->
    Messages0 = maps:get(messages, Session) ++ [praxo_models:message(<<"user">>, Prompt)],
    Messages =
        case maps:get(system_prompt, Options0) of
            <<>> -> Messages0;
            SystemPrompt -> [praxo_models:message(<<"system">>, SystemPrompt) | Messages0]
        end,
    MaxSteps0 = maps:get(max_steps, Options0),
    MaxSteps = case MaxSteps0 > 0 of true -> MaxSteps0; false -> 8 end,
    Limit =
        case maps:get(call_limit, Options0) of
            undefined -> undefined;
            Value -> Value#{models => 0, tools => 0}
        end,
    case before_run(Options0#{entered => []}, RunId, Prompt) of
        {error, Reason, Options1} ->
            Cleanup = after_run(Options1, undefined, Reason),
            Code = to_code(Reason),
            Options2 = attach_secondary_error(Options1, Cleanup, Code),
            {error, Code, Options2};
        {ok, Options1} ->
            case safe_emit(Options1, <<"run.started">>) of
                {error, Reason} ->
                    fail(Options1, RunId, to_code(Reason));
                {ok, Options2} ->
                    case emit_stream(Options2, RunId, <<"values">>, 0, Prompt) of
                        ok ->
                            case compact(Options2, Messages) of
                                {ok, Compacted} ->
                                    loop(Options2, Compacted, RunId, 1, MaxSteps,
                                         praxo_models:usage(), Limit);
                                {error, Code} ->
                                    fail(Options2, RunId, Code)
                            end;
                        {error, Code} ->
                            fail(Options2, RunId, Code)
                    end
            end
    end.

before_run(Options, _RunId, _Prompt, []) -> {ok, Options};
before_run(Options, RunId, Prompt, [Middleware | Rest]) ->
    Options1 = Options#{entered => maps:get(entered, Options) ++ [Middleware]},
    case maps:get(before_run, Middleware, undefined) of
        undefined ->
            before_run(Options1, RunId, Prompt, Rest);
        Fun ->
            try
                Fun(#{run_id => RunId, prompt => Prompt}),
                before_run(Options1, RunId, Prompt, Rest)
            catch
                _:Reason -> {error, Reason, Options1}
            end
    end.

before_run(Options, RunId, Prompt) ->
    before_run(Options, RunId, Prompt, maps:get(middleware, Options)).

after_run(Options, Result, Error) ->
    lists:foldl(
        fun(Middleware, First) ->
            case maps:get(after_run, Middleware, undefined) of
                undefined -> First;
                Fun ->
                    try Fun(Result, Error), First
                    catch _:Caught -> case First of undefined -> Caught; _ -> First end
                    end
            end
        end,
        undefined,
        maps:get(entered, Options, [])
    ).

allowed(Options, Name) ->
    case maps:get(allowed_tools, Options, []) of
        [] -> true;
        Names -> lists:member(Name, Names)
    end.

authorize(Options, _Action) when map_get(policy, Options) == undefined -> ok;
authorize(Options, Action) ->
    Result = try (maps:get(policy, Options))(Action)
    catch _:_ -> invalid
    end,
    case authorize_decision(Result) of
        allow -> ok;
        deny -> {error, <<"AGENT_POLICY_DENIED">>};
        invalid -> {error, <<"AGENT_POLICY_FAILED">>}
    end.

authorize_decision(#{allowed := Allowed} = Decision) when is_boolean(Allowed) ->
    case maps:find(reason, Decision) of
        error ->
            decision_status(Allowed);
        {ok, Reason} when is_binary(Reason) ->
            decision_status(Allowed);
        _ ->
            invalid
    end;
authorize_decision(_) ->
    invalid.

decision_status(true) -> allow;
decision_status(false) -> deny.

to_code(Reason) when is_binary(Reason) -> Reason;
to_code(Reason) -> praxo_util:to_bin(io_lib:format("~p", [Reason])).

compact(Options, Messages) ->
    case maps:get(context, Options, undefined) of
        undefined -> {ok, Messages};
        Budget ->
            case praxo_runtime:compact_context(Budget, Messages) of
                {Compacted, true} -> {ok, Compacted};
                {_Compacted, false} -> {error, <<"AGENT_CONTEXT_BUDGET">>}
            end
    end.

loop(Options, Messages, RunId, Step, MaxSteps, Total, Limit) ->
    case check_stop(Options) of
        {error, Code} ->
            fail(Options, RunId, Code);
        ok ->
            case Step > MaxSteps of
                true ->
                    fail(Options, RunId, <<"AGENT_MAX_STEPS">>);
                false ->
                    case authorize(Options, praxo_models:action(<<"model.generate">>, maps:get(session_id, Options))) of
                        ok ->
                            Specs0 = tool_specs(maps:get(tools, Options)),
                            Specs =
                                case maps:get(tool_selection, Options) of
                                    undefined -> Specs0;
                                    Selection -> praxo_middleware:select_tools(Selection, Specs0)
                                end,
                            RequestMessages =
                                case maps:get(pii, Options) of
                                    true -> [redact_message(Message) || Message <- Messages];
                                    false -> Messages
                                end,
                            Request = praxo_models:request(RequestMessages, Specs),
                            case check_model_limit(Limit) of
                                {error, Code, _} ->
                                    fail(Options, RunId, Code);
                                {ok, NextLimit} ->
                                    run_model(Options, Messages, Request, RunId, Step, MaxSteps, Total, NextLimit)
                            end;
                        {error, Code} ->
                            fail(Options, RunId, Code)
                    end
            end
    end.

run_model(Options, Messages, Request, RunId, Step, MaxSteps, Total, Limit) ->
    CurrentModel = maps:get(model, Options),
    Result = call_model(Options, CurrentModel, Request),
    case praxo_execution:deadline_expired() of
        true ->
            fail(Options, RunId, <<"AGENT_DEADLINE_EXCEEDED">>);
        false ->
            run_model_result(Options, Messages, RunId, Step, MaxSteps, Total, Limit, Result)
    end.

run_model_result(Options, Messages, RunId, Step, MaxSteps, Total, Limit, Result) ->
    case Result of
        {error, Code, Model1} ->
            fail(Options#{model => Model1}, RunId, Code);
        {ok, Response, Model1} ->
            Options1 = Options#{model => Model1},
            case check_cancelled(Options1) of
                {error, Code} ->
                    fail(Options1, RunId, Code);
                ok ->
                    Total1 = praxo_models:add_usage(Total, maps:get(usage, Response)),
                    MaxTokens = maps:get(max_tokens, Options1),
                    Tokens = maps:get(input_tokens, Total1) + maps:get(output_tokens, Total1),
                    case MaxTokens > 0 andalso Tokens > MaxTokens of
                        true ->
                            fail(Options1, RunId, <<"AGENT_MAX_TOKENS">>);
                        false ->
                            Message = maps:get(message, Response),
                            Messages1 = Messages ++ [Message],
                            case maps:get(tool_calls, Message) of
                                [] ->
                                    finish(Options1, Message, RunId, Step, Total1);
                                Calls ->
                                    case invoke_tools(Options1, Calls, Messages1, RunId, Limit) of
                                        {ok, Options2, Messages2, EffectiveCalls, Limit2} ->
                                            Messages3 = rewrite_history(
                                                Options2,
                                                Messages2,
                                                length(Messages),
                                                Message,
                                                EffectiveCalls
                                            ),
                                            loop(
                                                Options2,
                                                Messages3,
                                                RunId,
                                                Step + 1,
                                                MaxSteps,
                                                Total1,
                                                Limit2
                                            );
                                        {error, Code, Options2} ->
                                            {error, Code, Options2}
                                    end
                            end
                    end
            end
    end.

call_model(Options, Model, Request) ->
    OnDelta = maps:get(on_delta, Options, undefined),
    Kind =
        case OnDelta of
            undefined -> generate;
            _ -> stream
        end,
    Base =
        fun(Selected, Req) ->
            case Selected of
                generate -> generate(Model, Req);
                stream -> generate_stream(Model, Req, OnDelta)
            end
        end,
    Composed = compose_model_middleware(maps:get(model_middleware, Options, []), Base),
    case Composed(Kind, Request) of
        {ok, Response, NextModel} -> {ok, Response, NextModel};
        {error, Code, NextModel} -> {error, Code, NextModel};
        {error, Code} -> {error, Code, Model};
        Other -> {error, Other, Model}
    end.

compose_model_middleware([], Handler) ->
    Handler;
compose_model_middleware([Middleware | Rest], Handler) ->
    Middleware(compose_model_middleware(Rest, Handler)).

finish(Options, Message, RunId, Step, Total) ->
    Output = maps:get(content, Message),
    Validated =
        case maps:get(structured_output, Options) of
            undefined -> {ok, Output};
            Config -> praxo_middleware:apply_structured(Config, Output)
        end,
    case Validated of
        {ok, ValidOutput} ->
            case emit_stream(Options, RunId, <<"messages">>, Step, ValidOutput) of
                {error, Code} ->
                    fail(Options, RunId, Code);
                ok ->
                    Result = praxo_models:run_result(RunId, ValidOutput, Step, Total),
                    case after_run(Options, Result, undefined) of
                        undefined ->
                            case check_stop(Options) of
                                {error, Code} ->
                                    terminal_fail(Options, RunId, Code);
                                ok ->
                                    Options1 = emit(Options, <<"run.completed">>, RunId),
                                    {ok, Result, Options1}
                            end;
                        Reason ->
                            Code = to_code(Reason),
                            {Options0, ReportError} =
                                emit_failure(Options, RunId, Code),
                            Options1 = attach_secondary_error(
                                Options0, ReportError, Code),
                            {error, Code, Options1}
                    end
            end;
        {error, Code} when is_binary(Code) ->
            fail(Options, RunId, Code);
        {error, Error} ->
            Cleanup = after_run(Options, undefined, Error),
            record_primary(Options, <<"AGENT_STRUCTURED_OUTPUT">>),
            OptionsA = attach_secondary_error(Options, Cleanup, to_code(Error)),
            {OptionsB, ReportError} = emit_failure(
                OptionsA, RunId, <<"AGENT_STRUCTURED_OUTPUT">>),
            Options1 = attach_secondary_error(
                OptionsB, ReportError, to_code(Error)),
            {error, Error, Options1}
    end.

check_model_limit(undefined) -> {ok, undefined};
check_model_limit(Limit) -> praxo_middleware:model_call(Limit).

check_tool_limit(undefined) -> {ok, undefined};
check_tool_limit(Limit) -> praxo_middleware:tool_call(Limit).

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
    Message#{
        content => praxo_middleware:pii_redact(maps:get(content, Message)),
        content_blocks => Blocks,
        tool_calls => ToolCalls
    }.

tool_specs(Tools) ->
    [tool_spec_for(Tool) || Tool <- Tools].

tool_spec_for(Tool) ->
    case maps:get(spec, Tool, undefined) of
        Fun when is_function(Fun, 0) ->
            Fun();
        Spec when is_map(Spec) ->
            Spec;
        _ ->
            Base = praxo_models:tool_spec(maps:get(name, Tool), maps:get(description, Tool)),
            WithParameters =
                case maps:find(parameters, Tool) of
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
