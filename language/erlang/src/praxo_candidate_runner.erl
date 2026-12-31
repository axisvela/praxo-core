-module(praxo_candidate_runner).

-export([
    build/1,
    tool_names/1,
    stash_key/1,
    secondary_errors/1,
    clear/1,
    failure_from/2,
    classify_exception/4
]).

build(Source) ->
    Ref = make_ref(),
    Resolved = resolve_scope(Source),
    Bindings = bound_tools(Source, Resolved),
    Tools = sorted_tools(Bindings, Resolved),
    WrappedTools = [wrap_tool(Ref, Tool) || Tool <- Tools],
    Allowed =
        case Resolved of
            [] -> [no_tool_name()];
            _ -> Resolved
        end,
    Effective = Source#{
        model => wrap_model(Ref, maps:get(model, Source)),
        tools => WrappedTools,
        allowed_tools => Allowed,
        policy => wrap_policy(Ref, maps:get(policy, Source, undefined)),
        events => wrap_sink(Ref, maps:get(events, Source, undefined)),
        middleware => [wrap_middleware(Ref, M) || M <- maps:get(middleware, Source, [])],
        model_middleware =>
            [wrap_model_middleware(Ref, M) || M <- maps:get(model_middleware, Source, [])],
        on_tool_result => wrap_tool_result(Ref, maps:get(on_tool_result, Source, undefined)),
        failure_recorder => fun(Failure) -> record(Ref, Failure) end,
        primary_recorder => fun(Code) -> record_code(Ref, Code) end,
        on_delta => wrap_delta(Ref, maps:get(on_delta, Source, undefined)),
        on_stream => wrap_stream(Ref, maps:get(on_stream, Source, undefined)),
        on_interrupt_decision =>
            wrap_decision(Ref, maps:get(on_interrupt_decision, Source, undefined)),
        on_interrupt => wrap_interrupt(Ref, maps:get(on_interrupt, Source, undefined)),
        context => copy(maps:get(context, Source, undefined)),
        structured_output => copy(maps:get(structured_output, Source, undefined)),
        tool_selection => copy(maps:get(tool_selection, Source, undefined)),
        system_prompt => copy(maps:get(system_prompt, Source, <<>>)),
        interrupt_on => copy(maps:get(interrupt_on, Source, []))
    },
    {ok, Ref, Effective}.

resolve_scope(Source) ->
    Scope = maps:get(candidate_scope, Source, undefined),
    AllowAll = maps:get(allow_all_tools, Source, false),
    Resolved0 =
        case Scope of
            undefined ->
                case AllowAll of
                    true ->
                        case maps:get(registered_snapshot, Source, undefined) of
                            undefined -> [];
                            Snapshot -> Snapshot
                        end;
                    false ->
                        []
                end;
            _ ->
                Scope
        end,
    Legacy = maps:get(allowed_tools, Source, []),
    Resolved1 =
        case Legacy of
            [] -> Resolved0;
            _ -> [Name || Name <- Resolved0, lists:member(Name, Legacy)]
        end,
    unique(Resolved1).

wrap_model(Ref, Inner) ->
    #{
        lifecycle_wrapper => true,
        generate => fun(Request) ->
            model_generate(Ref, Inner, Request)
        end,
        stream => fun(Request, OnDelta) ->
            model_stream(Ref, Inner, Request, OnDelta)
        end
    }.

model_generate(Ref, Inner, Request) ->
    try praxo_agent:generate(Inner, Request) of
        {ok, Response, Inner2} ->
            case valid_response(Response) of
                true ->
                    {ok, Response, wrap_model(Ref, Inner2)};
                false ->
                    Failure = invalid_response_failure(Ref, <<"model.generate">>),
                    {error, maps:get(code, Failure), wrap_model(Ref, Inner2)}
            end;
        {error, Code, Inner2} ->
            Failure = failure_at(Ref, {praxo_error, Code}, <<"model.generate">>),
            {error, maps:get(code, Failure), wrap_model(Ref, Inner2)};
        Other ->
            Failure = failure_at(Ref, {unexpected_model_result, Other}, <<"model.generate">>),
            {error, maps:get(code, Failure), wrap_model(Ref, Inner)}
    catch
        Class:Reason:Stack ->
            Failure = failure_at_reason(Ref, Class, Reason, Stack, <<"model.generate">>),
            {error, maps:get(code, Failure), wrap_model(Ref, Inner)}
    end.

model_stream(Ref, Inner, Request, OnDelta) ->
    case supports_stream(Inner) of
        false ->
            Failure = praxo_candidate_errors:failure(
                <<"MODEL_OPERATION_UNSUPPORTED">>,
                <<"model">>,
                <<"model.stream">>,
                unsupported_streaming
            ),
            record(Ref, Failure),
            {error, <<"MODEL_OPERATION_UNSUPPORTED">>, wrap_model(Ref, Inner)};
        true ->
            try praxo_agent:generate_stream(Inner, Request, OnDelta) of
                {ok, Response, Inner2} ->
                    case valid_response(Response) of
                        true ->
                            {ok, Response, wrap_model(Ref, Inner2)};
                        false ->
                            Failure = invalid_response_failure(Ref, <<"model.stream">>),
                            {error, maps:get(code, Failure), wrap_model(Ref, Inner2)}
                    end;
                {error, Code, Inner2} ->
                    Failure = failure_at(Ref, {praxo_error, Code}, <<"model.stream">>),
                    {error, maps:get(code, Failure), wrap_model(Ref, Inner2)};
                Other ->
                    Failure = failure_at(
                        Ref,
                        {unexpected_model_result, Other},
                        <<"model.stream">>
                    ),
                    {error, maps:get(code, Failure), wrap_model(Ref, Inner)}
            catch
                throw:{praxo_candidate_abort, _} = Abort ->
                    throw(Abort);
                Class:Reason:Stack ->
                    Failure = failure_at_reason(Ref, Class, Reason, Stack, <<"model.stream">>),
                    {error, maps:get(code, Failure), wrap_model(Ref, Inner)}
            end
    end.

supports_stream(Inner) when is_map(Inner) ->
    is_function(maps:get(stream, Inner, undefined), 2);
supports_stream(_Inner) ->
    false.

valid_response(Response) when is_map(Response) ->
    is_map(maps:get(message, Response, undefined)) andalso
        is_map(maps:get(usage, Response, undefined));
valid_response(_Response) ->
    false.

wrap_policy(_Ref, undefined) ->
    undefined;
wrap_policy(Ref, Policy) when is_function(Policy, 1) ->
    fun(Action) ->
        invoke(Ref, fun() -> Policy(Action) end, <<"policy.authorize">>)
    end;
wrap_policy(_Ref, Policy) ->
    Policy.

wrap_delta(_Ref, undefined) ->
    undefined;
wrap_delta(Ref, Handler) when is_function(Handler, 1) ->
    fun(Delta) ->
        invoke(Ref, fun() -> Handler(Delta) end, <<"stream.deliver">>)
    end;
wrap_delta(_Ref, Handler) ->
    Handler.

wrap_stream(_Ref, undefined) ->
    undefined;
wrap_stream(Ref, Handler) when is_function(Handler, 1) ->
    fun(Part) ->
        case is_cancel_projection(Part) of
            true -> Handler(Part);
            false -> invoke(Ref, fun() -> Handler(Part) end, <<"stream.deliver">>)
        end
    end;
wrap_stream(_Ref, Handler) ->
    Handler.

is_cancel_projection(Part) when is_map(Part) ->
    maps:get(kind, Part, undefined) =:= <<"values">> andalso
        maps:get(step, Part, undefined) =:= 0 andalso
        case maps:get(data, Part, undefined) of
            #{<<"status">> := <<"cancelled">>, <<"reason">> := <<"AGENT_CANCELLED">>} ->
                true;
            _ ->
                false
        end;
is_cancel_projection(_Part) ->
    false.

wrap_decision(_Ref, undefined) ->
    undefined;
wrap_decision(Ref, Handler) when is_function(Handler, 1) ->
    fun(Interrupt) ->
        invoke(Ref, fun() -> Handler(Interrupt) end, <<"hook.invoke">>)
    end;
wrap_decision(_Ref, Handler) ->
    Handler.

wrap_interrupt(_Ref, undefined) ->
    undefined;
wrap_interrupt(Ref, Handler) when is_function(Handler, 1) ->
    fun(Interrupt) ->
        invoke(Ref, fun() -> Handler(Interrupt) end, <<"hook.invoke">>)
    end;
wrap_interrupt(_Ref, Handler) ->
    Handler.

wrap_middleware(Ref, Middleware) when is_map(Middleware) ->
    M1 =
        case maps:get(before_run, Middleware, undefined) of
            BeforeRun when is_function(BeforeRun, 1) ->
                Middleware#{
                    before_run =>
                        fun(State) ->
                            invoke(Ref, fun() -> BeforeRun(State) end, <<"middleware.invoke">>)
                        end
                };
            _ ->
                Middleware
        end,
    M2 =
        case maps:get(before_tool, M1, undefined) of
            BeforeTool when is_function(BeforeTool, 1) ->
                M1#{
                    before_tool =>
                        fun(Call) ->
                            invoke(Ref, fun() -> BeforeTool(Call) end, <<"middleware.invoke">>)
                        end
                };
            _ ->
                M1
        end,
    case maps:get(after_run, M2, undefined) of
        AfterRun when is_function(AfterRun, 2) ->
            M2#{
                after_run =>
                    fun(Result, Error) ->
                        try
                            AfterRun(Result, Error)
                        catch
                            throw:{praxo_candidate_abort, _} = Abort ->
                                throw(Abort);
                            Class:Reason:Stack ->
                                Failure = classify_exception(
                                    Class, Reason, Stack, <<"middleware.invoke">>),
                                record_or_secondary(Ref, Failure),
                                abort(Ref)
                        end
                    end
            };
        _ ->
            M2
    end;
wrap_middleware(_Ref, Middleware) ->
    Middleware.

wrap_model_middleware(Ref, Factory) when is_function(Factory, 1) ->
    fun(Next) ->
        WrappedNext = fun(Kind, Request) ->
            invoke(Ref, fun() -> Next(Kind, Request) end, <<"middleware.invoke">>)
        end,
        Handler = invoke(Ref, fun() -> Factory(WrappedNext) end, <<"middleware.invoke">>),
        fun(Kind, Request) ->
            invoke(Ref, fun() -> Handler(Kind, Request) end, <<"middleware.invoke">>)
        end
    end;
wrap_model_middleware(_Ref, Factory) ->
    Factory.

wrap_tool_result(_Ref, undefined) ->
    undefined;
wrap_tool_result(Ref, Handler) when is_function(Handler, 3) ->
    fun(Call, Value, Error) ->
        invoke(Ref, fun() -> Handler(Call, Value, Error) end, <<"hook.invoke">>)
    end;
wrap_tool_result(_Ref, Handler) ->
    Handler.

wrap_tool(Ref, Tool) when is_map(Tool) ->
    case maps:get(invoke, Tool, undefined) of
        Invoke when is_function(Invoke, 1) ->
            Tool#{
                invoke =>
                    fun(Arguments) ->
                        case invoke_tool_candidate(Invoke, Arguments) of
                            {ok, Value} -> Value;
                            {error, Failure} -> {praxo_candidate_tool_failure, Ref, Failure}
                        end
                    end
            };
        _ ->
            Tool
    end;
wrap_tool(_Ref, Tool) ->
    Tool.

invoke_tool_candidate(Invoke, Arguments) ->
    try Invoke(Arguments) of
        Value ->
            case encodable(Value) of
                true ->
                    {ok, Value};
                false ->
                    Failure = praxo_candidate_errors:failure(
                        <<"TOOL_RESULT">>,
                        <<"tool">>,
                        <<"tool.result">>,
                        unencodable_result
                    ),
                    {error, Failure}
            end
    catch
        Class:Reason:Stack ->
            {error, classify_exception(Class, Reason, Stack, <<"tool.invoke">>)}
    end.

encodable(Value) ->
    try praxo_json:encode(Value) of
        _ -> true
    catch
        _:_ -> false
    end.

wrap_sink(_Ref, undefined) ->
    undefined;
wrap_sink(Ref, Sink) ->
    #{
        handler => fun(Event) -> handle_event(Ref, Sink, Event) end,
        kinds => []
    }.

handle_event(Ref, Sink, Event) ->
    Kind = maps:get(kind, Event),
    Event2 =
        case Kind of
            <<"run.failed">> ->
                Event#{data => failed_projection(Ref, Event)};
            _ ->
                Event
        end,
    try praxo_sink:emit(Sink, Event2) of
        _ -> ok
    catch
        Class:Reason:Stack ->
            Failure = classify_exception(Class, Reason, Stack, <<"sink.emit">>),
            record_or_secondary(Ref, Failure),
            abort(Ref)
    end.

failed_projection(Ref, Event) ->
    case get(stash_key(Ref)) of
        undefined ->
            Code = event_code(Event),
            praxo_candidate_errors:projection(
                praxo_candidate_errors:classify(event_error(Code), run_operation(Code))
            );
        Failure ->
            praxo_candidate_errors:projection(Failure)
    end.

event_code(Event) ->
    case maps:get(data, Event, undefined) of
        #{<<"error">> := Code} when is_binary(Code) -> Code;
        _ -> undefined
    end.

event_error(undefined) ->
    {unexpected, run_failed};
event_error(Code) ->
    {praxo_error, Code}.

invoke(Ref, Fun, Operation) ->
    try Fun() of
        Value ->
            Value
    catch
        throw:{praxo_candidate_abort, _} = Abort ->
            throw(Abort);
        Class:Reason:Stack ->
            _ = failure_at_reason(Ref, Class, Reason, Stack, Operation),
            abort(Ref)
    end.

failure_at(Ref, Error, Operation) ->
    Failure = praxo_candidate_errors:classify(Error, Operation),
    record(Ref, Failure),
    Failure.

invalid_response_failure(Ref, Operation) ->
    Failure = praxo_candidate_errors:failure(
        <<"MODEL_RESPONSE">>,
        <<"model">>,
        Operation,
        invalid_response
    ),
    record(Ref, Failure),
    Failure.

failure_at_reason(Ref, Class, Reason, Stack, Operation) ->
    Failure = classify_exception(Class, Reason, Stack, Operation),
    record(Ref, Failure),
    Failure.

classify_exception(Class, Reason, Stack, Operation) ->
    (praxo_candidate_errors:classify(Reason, Operation))#{
        cause => {Class, Reason, Stack}
    }.

record(Ref, Failure) ->
    Key = stash_key(Ref),
    case get(Key) of
        undefined -> put(Key, Failure);
        _ -> ok
    end.

record_or_secondary(Ref, Failure) ->
    Key = stash_key(Ref),
    case get(Key) of
        undefined -> put(Key, Failure);
        _ -> add_secondary(Ref, Failure)
    end.

add_secondary(Ref, Failure) ->
    Key = secondary_key(Ref),
    Existing = case get(Key) of
        undefined -> [];
        List -> List
    end,
    case lists:any(fun(Item) -> Item =:= Failure end, Existing) of
        true ->
            ok;
        false ->
            put(Key, Existing ++ [Failure]),
            ok
    end.

secondary_errors(Ref) ->
    case get(secondary_key(Ref)) of
        undefined -> [];
        List -> List
    end.

clear(Ref) ->
    erase(stash_key(Ref)),
    erase(secondary_key(Ref)),
    ok.

secondary_key(Ref) ->
    {praxo_candidate_secondary_errors, Ref}.

record_code(Ref, Code) ->
    case get(stash_key(Ref)) of
        undefined ->
            Failure = praxo_candidate_errors:classify({praxo_error, Code}, run_operation(Code)),
            record(Ref, Failure);
        _ ->
            ok
    end.

abort(Ref) ->
    throw({praxo_candidate_abort, Ref}).

stash_key(Ref) ->
    {praxo_candidate_failure, Ref}.

failure_from(Key, Code) ->
    case get(Key) of
        undefined ->
            praxo_candidate_errors:classify(
                {praxo_error, Code},
                run_operation(Code)
            );
        Failure ->
            Failure
    end.

run_operation(<<"AGENT_CANCELLED">>) -> <<"run.execute">>;
run_operation(<<"AGENT_DEADLINE_EXCEEDED">>) -> <<"run.execute">>;
run_operation(<<"AGENT_STRUCTURED_OUTPUT">>) -> <<"model.generate">>;
run_operation(<<"AGENT_APPROVAL_DENIED">>) -> <<"approval.decide">>;
run_operation(<<"AGENT_MODEL_CALL_LIMIT">>) -> <<"model.generate">>;
run_operation(<<"MODEL_HTTP">>) -> <<"model.generate">>;
run_operation(<<"MODEL_RESPONSE">>) -> <<"model.generate">>;
run_operation(<<"MODEL_STREAM">>) -> <<"model.stream">>;
run_operation(<<"MODEL_OPERATION_UNSUPPORTED">>) -> <<"model.stream">>;
run_operation(<<"AGENT_MODEL_FAILED">>) -> <<"model.generate">>;
run_operation(_) -> <<"run.execute">>.

tool_names(Options) ->
    Tools = maps:get(tools, Options, []),
    Names = [
        maps:get(name, Tool)
     || Tool <- Tools,
        is_map(Tool),
        maps:is_key(name, Tool)
    ],
    unique(Names).

unique(List) ->
    unique(List, []).

unique([], Acc) ->
    lists:reverse(Acc);
unique([Item | Rest], Acc) ->
    case lists:member(Item, Acc) of
        true -> unique(Rest, Acc);
        false -> unique(Rest, [Item | Acc])
    end.

copy(Value) when is_map(Value) ->
    maps:from_list([{copy(Key), copy(Item)} || {Key, Item} <- maps:to_list(Value)]);
copy(Value) when is_list(Value) ->
    [copy(Item) || Item <- Value];
copy(Value) ->
    Value.

bound_tools(Source, Resolved) ->
    case maps:get(candidate_tool_bindings, Source, undefined) of
        Bindings when is_map(Bindings) -> Bindings;
        _ -> bind_tool_list(maps:get(tools, Source, []), Resolved)
    end.

bind_tool_list(Tools, Names) when is_list(Tools) ->
    Wanted = maps:from_list([{Name, true} || Name <- Names]),
    lists:foldl(
        fun(Tool, Acc) when is_map(Tool) ->
                Name = maps:get(name, Tool, undefined),
                case maps:is_key(Name, Wanted) andalso not maps:is_key(Name, Acc) of
                    true -> Acc#{Name => Tool};
                    false -> Acc
                end;
           (_Tool, Acc) -> Acc
        end, #{}, Tools);
bind_tool_list(_Tools, _Names) -> #{}.

sorted_tools(Bindings, Resolved) ->
    Tools = [maps:get(Name, Bindings) || Name <- Resolved, maps:is_key(Name, Bindings)],
    lists:sort(fun(Left, Right) ->
        maps:get(name, Left, <<>>) =< maps:get(name, Right, <<>>)
    end, Tools).

no_tool_name() ->
    <<"__praxo_candidate_no_tools__">>.
