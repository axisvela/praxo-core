-module(praxo_contract04_delegation).

-behaviour(gen_server).

-export([
    start/1,
    start/2,
    stop/1,
    root/1,
    launch/3,
    reserve/6,
    dispatch/2,
    release/2,
    cancel/2,
    call/4,
    call/5,
    run_child/6,
    await/2,
    await/3,
    status/2,
    snapshot/1,
    resume/1
]).

-export([
    init/1,
    handle_call/3,
    handle_cast/2,
    handle_info/2,
    terminate/2,
    code_change/3
]).

start(Root) ->
    start(Root, #{}).

start(Root, Options) when is_map(Options) ->
    Workers = maps:get(workers, Options, 2),
    Paused = maps:get(paused, Options, false),
    case praxo_contract04_delegation_state:new(Root) of
        error ->
            {error, invalid_root};
        {ok, State} ->
            case is_integer(Workers) andalso Workers > 0 andalso Workers =< 128 andalso
                is_boolean(Paused) of
                false ->
                    {error, invalid_options};
                true ->
                    gen_server:start(?MODULE,
                        State#{workers => Workers, paused => Paused}, [])
            end
    end;
start(_Root, _Options) ->
    {error, invalid_root}.

stop(Manager) ->
    try gen_server:stop(Manager) catch _:_ -> ok end.

root(Manager) ->
    gen_server:call(Manager, root, infinity).

launch(Manager, Parent, Request) ->
    gen_server:call(Manager, {launch, Parent, Request}, infinity).

reserve(Manager, Node, Unit, Tool, Arguments, Id) ->
    gen_server:call(Manager, {reserve, Node, Unit, Tool, Arguments, Id}, infinity).

dispatch(Manager, Id) ->
    gen_server:call(Manager, {dispatch, Id}, infinity).

release(Manager, Id) ->
    gen_server:call(Manager, {release, Id}, infinity).

cancel(Manager, Node) ->
    gen_server:call(Manager, {cancel, Node}, infinity).

call(Manager, Node, Unit, Tool) ->
    call(Manager, Node, Unit, Tool, #{}).

call(Manager, Node, Unit, Tool, Arguments) ->
    case reserve(Manager, Node, Unit, Tool, Arguments, undefined) of
        {<<"reserved">>, Id} ->
            dispatch(Manager, Id);
        Reason ->
            Reason
    end.

run_child(Manager, Parent, Request, Options, Session, Prompt) ->
    case launch(Manager, Parent, Request) of
        {<<"admitted">>, Node} ->
            ok = gen_server:call(Manager, {queue, Node, Options, Session, Prompt}, infinity),
            {<<"admitted">>, Node};
        Reason ->
            Reason
    end.

await(Manager, Node) ->
    await(Manager, Node, 5000).

await(Manager, Node, Timeout) ->
    Deadline = erlang:monotonic_time(millisecond) + Timeout,
    await_loop(Manager, Node, Deadline).

await_loop(Manager, Node, Deadline) ->
    case status(Manager, Node) of
        {completed, Result} ->
            {completed, Result};
        {failed, Result} ->
            {failed, Result};
        {cancelled, _Result} ->
            {cancelled, undefined};
        _ ->
            case erlang:monotonic_time(millisecond) >= Deadline of
                true ->
                    {error, timeout};
                false ->
                    timer:sleep(2),
                    await_loop(Manager, Node, Deadline)
            end
    end.

status(Manager, Node) ->
    gen_server:call(Manager, {status, Node}, infinity).

snapshot(Manager) ->
    gen_server:call(Manager, snapshot, infinity).

resume(Manager) ->
    gen_server:call(Manager, resume, infinity).

init(State) ->
    {ok, State}.

handle_call(root, _From, State) ->
    {reply, maps:get(root, State), State};
handle_call(snapshot, _From, State) ->
    {reply, praxo_contract04_delegation_state:snapshot(State), State};
handle_call({status, Node}, _From, State) ->
    {reply, praxo_contract04_delegation_state:status(State, Node), State};
handle_call({launch, Parent, Request}, _From, State) ->
    {Result, State1} = praxo_contract04_delegation_state:launch(State, Parent, Request),
    {reply, Result, State1};
handle_call({reserve, Node, Unit, Tool, Arguments, Id}, _From, State) ->
    {Result, State1} = praxo_contract04_delegation_state:reserve(
        State, Node, Unit, Tool, Arguments, Id),
    {reply, Result, State1};
handle_call({dispatch, Id}, _From, State) ->
    {Result, State1} = praxo_contract04_delegation_state:dispatch(State, Id),
    {reply, Result, State1};
handle_call({release, Id}, _From, State) ->
    {Result, State1} = praxo_contract04_delegation_state:release(State, Id),
    {reply, Result, State1};
handle_call({cancel, Node}, _From, State) ->
    {Result, State1} = praxo_contract04_delegation_state:cancel(State, Node),
    Nodes = maps:get(nodes, State1),
    Queue = [Item || {QueuedNode, _, _, _} = Item <- maps:get(queue, State1),
        case maps:find(QueuedNode, Nodes) of
            {ok, NodeState} -> not maps:get(cancelled, NodeState);
            error -> false
        end],
    {reply, Result, State1#{queue => Queue}};
handle_call({cancelled, Node}, _From, State) ->
    Reply = case maps:find(Node, maps:get(nodes, State)) of
        {ok, NodeState} -> maps:get(cancelled, NodeState);
        error -> false
    end,
    {reply, Reply, State};
handle_call({queue, Node, Options, Session, Prompt}, _From, State) ->
    Queue = maps:get(queue, State) ++ [{Node, Options, Session, Prompt}],
    {reply, ok, schedule(State#{queue => Queue})};
handle_call(resume, _From, State) ->
    {reply, ok, schedule(State#{paused => false})};
handle_call(_Request, _From, State) ->
    {reply, {error, unsupported}, State}.

handle_cast(_Message, State) ->
    {noreply, State}.

handle_info({done, Node, Result}, State) ->
    Nodes = maps:get(nodes, State),
    Nodes1 = case maps:find(Node, Nodes) of
        error ->
            Nodes;
        {ok, NodeState} ->
            case maps:get(status, NodeState) of
                completed ->
                    Nodes;
                failed ->
                    Nodes;
                _ ->
                    case maps:get(cancelled, NodeState) of
                        true ->
                            Nodes#{Node => NodeState#{
                                status => cancelled, result => undefined}};
                        false ->
                            Status = case Result of
                                {ok, _, _} -> completed;
                                _ -> failed
                            end,
                            Nodes#{Node => NodeState#{
                                status => Status, result => Result}}
                    end
            end
    end,
    State1 = State#{
        nodes => Nodes1,
        active => maps:remove(Node, maps:get(active, State))
    },
    {noreply, schedule(State1)};
handle_info(_Message, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

schedule(State) ->
    case maps:get(paused, State) of
        true ->
            State;
        false ->
            Queue = maps:get(queue, State),
            Active = maps:get(active, State),
            case Queue =/= [] andalso maps:size(Active) < maps:get(workers, State) of
                false ->
                    State;
                true ->
                    [{Node, Options, Session, Prompt} | Rest] = Queue,
                    State1 = State#{queue => Rest},
                    Nodes = maps:get(nodes, State1),
                    case maps:find(Node, Nodes) of
                        error ->
                            schedule(State1);
                        {ok, NodeState} ->
                            case maps:get(cancelled, NodeState) of
                                true ->
                                    schedule(State1);
                                false ->
                                    Manager = self(),
                                    Pid = spawn(fun() ->
                                        Result = try
                                            praxo_contract04_delegation_agent:run(
                                                Manager, Node, Options, Session, Prompt)
                                        catch
                                            Class:Reason:Stack ->
                                                Failure = #{
                                                    code => <<"EXECUTION_INTERNAL">>,
                                                    category => <<"internal">>,
                                                    operation => <<"run.execute">>,
                                                    cause => {Class, Reason, Stack}
                                                },
                                                {error, Failure, Options}
                                        end,
                                        Manager ! {done, Node, Result}
                                    end),
                                    State2 = State1#{
                                        nodes => Nodes#{Node => NodeState#{
                                            status => running, result => undefined}},
                                        active => Active#{Node => Pid}
                                    },
                                    schedule(State2)
                            end
                    end
            end
    end.
