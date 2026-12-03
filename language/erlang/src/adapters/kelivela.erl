-module(kelivela).
-export([open/5, attach/4, tools/1, close/1]).

open(Endpoint, Token, TemplateId, TemplateVersion, Key) ->
    true = byte_size(Key) > 0,
    Client = kelivela_open:new(Endpoint, Token),
    Sandbox = kelivela_open:create_sandbox(Client, Key, #{
        <<"templateId">> => TemplateId,
        <<"templateVersion">> => TemplateVersion,
        <<"ttlSeconds">> => 60,
        <<"capabilities">> => [<<"files.read">>, <<"files.write">>, <<"commands.execute">>],
        <<"requirements">> => #{<<"network">> => <<"deny">>, <<"isolation">> => <<"none">>}
    }),
    Ready = kelivela_open:wait_sandbox(Client, maps:get(<<"id">>, Sandbox), 30000, false),
    <<"ready">> = maps:get(<<"state">>, Ready),
    #{client => Client, sandbox => Ready, cleanup => destroy}.

attach(Endpoint, Token, SandboxId, Cleanup) ->
    Client = kelivela_open:new(Endpoint, Token),
    #{client => Client, sandbox => kelivela_open:attach_sandbox(Client, SandboxId),
      cleanup => Cleanup}.

tools(Session) ->
    [
        tool(<<"fs.read">>, <<"Read a UTF-8 file from the remote sandbox.">>, fun(Args) ->
            Path = maps:get(<<"path">>, Args),
            {Data, _} = kelivela_open:read_file(maps:get(client, Session),
                maps:get(<<"id">>, maps:get(sandbox, Session)), Path),
            #{<<"path">> => Path, <<"content">> => Data}
        end),
        tool(<<"fs.write">>, <<"Write a UTF-8 file in the remote sandbox.">>, fun(Args) ->
            kelivela_open:write_file(maps:get(client, Session),
                maps:get(<<"id">>, maps:get(sandbox, Session)),
                maps:get(<<"path">>, Args), maps:get(<<"content">>, Args))
        end),
        tool(<<"fs.list">>, <<"List files in a remote sandbox directory.">>, fun(Args) ->
            Entries = kelivela_open:list_entries(maps:get(client, Session),
                maps:get(<<"id">>, maps:get(sandbox, Session)), maps:get(<<"path">>, Args, <<>>)),
            #{<<"entries">> => Entries}
        end),
        tool(<<"fs.delete">>, <<"Delete a file or directory in the remote sandbox.">>, fun(Args) ->
            Path = maps:get(<<"path">>, Args),
            kelivela_open:delete_file(maps:get(client, Session),
                maps:get(<<"id">>, maps:get(sandbox, Session)),
                Path, maps:get(<<"recursive">>, Args, false)),
            #{<<"path">> => Path, <<"status">> => <<"deleted">>}
        end),
        tool(<<"fs.execute">>, <<"Execute a command in the remote sandbox.">>, fun(Args) ->
            Body = #{<<"kind">> => <<"command">>, <<"argv">> => maps:get(<<"command">>, Args),
                     <<"timeoutMs">> => maps:get(<<"timeoutMs">>, Args, 30000)},
            Key = integer_to_binary(erlang:unique_integer([positive])),
            Operation = kelivela_open:submit_operation(maps:get(client, Session),
                maps:get(<<"id">>, maps:get(sandbox, Session)), Key, Body),
            Result = kelivela_open:wait_operation(maps:get(client, Session),
                maps:get(<<"id">>, Operation), 35000),
            #{<<"exitCode">> => maps:get(<<"exitCode">>, Result, 0),
              <<"stdout">> => maps:get(<<"stdout">>, Result, <<>>),
              <<"stderr">> => maps:get(<<"stderr">>, Result, <<>>)}
        end)
    ].

close(#{cleanup := detach} = Session) -> maps:get(sandbox, Session);
close(Session) ->
    Key = integer_to_binary(erlang:unique_integer([positive])),
    kelivela_open:close_sandbox(maps:get(client, Session),
        maps:get(<<"id">>, maps:get(sandbox, Session)), Key),
    kelivela_open:wait_sandbox_closed(maps:get(client, Session),
        maps:get(<<"id">>, maps:get(sandbox, Session)), 30000).

tool(Name, Description, Invoke) ->
    #{name => Name, description => Description, invoke => Invoke}.
