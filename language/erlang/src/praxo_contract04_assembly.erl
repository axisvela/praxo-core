-module(praxo_contract04_assembly).

-behaviour(gen_server).

-export([
    start/3,
    start/4,
    run/3,
    release/1,
    options/1,
    report/1,
    cleanup/1,
    cleanup/2
]).

-export([
    init/1,
    handle_call/3,
    handle_cast/2,
    handle_info/2,
    terminate/2,
    code_change/3
]).

start(Options, Leases, Report) ->
    start(Options, Leases, Report, 2000).

start(Options, Leases, Report, Timeout) ->
    gen_server:start(?MODULE, {Options, Leases, Report, Timeout}, []).

run(Handle, Session, Prompt) ->
    case gen_server:call(Handle, pin, infinity) of
        {ok, Options, Revision} ->
            try praxo_contract04_agent:run(Options, Session, Prompt) of
                Result -> {Revision, Result}
            after
                gen_server:call(Handle, unpin, infinity)
            end;
        released ->
            {error, released}
    end.

release(Handle) ->
    gen_server:call(Handle, release, infinity).

options(Handle) ->
    gen_server:call(Handle, options, infinity).

report(Handle) ->
    gen_server:call(Handle, report, infinity).

cleanup(Leases) ->
    cleanup(Leases, 2000).

cleanup(Leases, Timeout) ->
    close_list(lists:reverse(Leases), Timeout).

init({Options, Leases, Report, Timeout}) ->
    {ok, #{
        options => Options,
        leases => Leases,
        report => Report,
        pins => 0,
        released => false,
        revision => make_ref(),
        timeout => Timeout
    }}.

handle_call(options, _From, State) ->
    {reply, maps:get(options, State), State};
handle_call(report, _From, State) ->
    {reply, maps:get(report, State), State};
handle_call(pin, _From, #{released := true} = State) ->
    {reply, released, State};
handle_call(pin, _From, State) ->
    Revision = maps:get(revision, State),
    Options = maps:get(options, State),
    {reply, {ok, Options, Revision}, State#{pins => maps:get(pins, State) + 1}};
handle_call(unpin, _From, State) ->
    Pins = maps:get(pins, State) - 1,
    {reply, ok, close_if_ready(State#{pins => Pins})};
handle_call(release, _From, State) ->
    {reply, ok, close_if_ready(State#{released => true})};
handle_call(_Request, _From, State) ->
    {reply, {error, unsupported}, State}.

handle_cast(_Message, State) ->
    {noreply, State}.

handle_info(_Message, State) ->
    {noreply, State}.

terminate(_Reason, State) ->
    case maps:get(leases, State, []) of
        [] -> ok;
        Leases ->
            close_list(lists:reverse(Leases), maps:get(timeout, State, 2000))
    end,
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

close_if_ready(#{released := true, pins := 0, leases := Leases} = State)
        when Leases =/= [] ->
    close_list(lists:reverse(Leases), maps:get(timeout, State, 2000)),
    State#{leases => []};
close_if_ready(State) ->
    State.

close_list([], _Timeout) ->
    ok;
close_list([Lease | Rest], Timeout) when is_map(Lease) ->
    case {maps:get(owned, Lease, false), maps:get(close, Lease, undefined)} of
        {true, Fun} when is_function(Fun, 0) ->
            run_bounded(Fun, Timeout);
        _ ->
            ok
    end,
    close_list(Rest, Timeout);
close_list([_Lease | Rest], Timeout) ->
    close_list(Rest, Timeout).

run_bounded(Fun, Timeout) ->
    Effective = case is_integer(Timeout) andalso Timeout > 0 of
        true -> Timeout;
        false -> 1
    end,
    {Pid, Monitor} = spawn_monitor(fun() ->
        try Fun() catch _:_ -> ok end
    end),
    receive
        {'DOWN', Monitor, process, Pid, _Reason} ->
            ok
    after Effective ->
        exit(Pid, kill),
        receive
            {'DOWN', Monitor, process, Pid, _Reason} -> ok
        after 100 ->
            ok
        end
    end.
