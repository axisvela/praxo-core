-module(praxo_portable_config).

-export([validate/2, validate_file/2, load/2, load/3]).

-define(API_VERSION, <<"praxo.config/v1">>).
-define(MAX_INT, 2147483647).
-define(MAX_INPUT_BYTES, 1048576).
-define(MAX_DEPTH, 64).

diag(Stage, Code, Path, Message) ->
    #{stage => Stage, code => Code, path => Path, message => Message}.

validate(Data, AllowNoPolicy) when is_binary(Data) ->
    case parse(Data) of
        {ok, Document} ->
            Diagnostics = schema(Document) ++ semantics(Document, AllowNoPolicy),
            lists:sort(Diagnostics);
        {error, Diagnostic} ->
            [Diagnostic]
    end.

validate_file(Path, AllowNoPolicy) ->
    case read_bounded(Path, ?MAX_INPUT_BYTES + 1) of
        {ok, Data} -> validate(Data, AllowNoPolicy);
        {error, too_large} ->
            [diag(<<"parse">>, <<"CONFIG_JSON_TOO_LARGE">>, [],
                <<"configuration exceeds the input limit">>)];
        {error, _} -> [diag(<<"parse">>, <<"CONFIG_JSON_INVALID">>, [], <<"cannot read file">>)]
    end.

read_bounded(Path, Limit) ->
    case file:open(Path, [read, binary]) of
        {ok, Handle} ->
            try
                case file:read(Handle, Limit) of
                    {ok, Data} ->
                        case byte_size(Data) >= Limit of
                            false -> {ok, Data};
                            true ->
                                case file:read(Handle, 1) of
                                    eof -> {ok, Data};
                                    {ok, _} -> {error, too_large};
                                    {error, Reason} -> {error, Reason}
                                end
                        end;
                    eof -> {ok, <<>>};
                    {error, Reason} -> {error, Reason}
                end
            after
                file:close(Handle)
            end;
        {error, Reason} -> {error, Reason}
    end.

load(Data, Bindings) ->
    load(Data, Bindings, #{}).

load(Data, Bindings, Options) ->
    AllowNoPolicy = maps:get(allow_no_policy, Options, false),
    case parse(Data) of
        {error, Diagnostic} ->
            {error, [Diagnostic]};
        {ok, Document} ->
            case maps:get(<<"contractVersion">>, Document, undefined) of
                <<"0.3.0">> ->
                    case validate(Data, AllowNoPolicy) of
                        [] ->
                            try assemble(Document, Bindings, AllowNoPolicy, Options) of
                                Result -> Result
                            catch
                                throw:{portable_error, Diagnostics} -> {error, Diagnostics}
                            end;
                        Diagnostics ->
                            {error, Diagnostics}
                    end;
                _ ->
                    {error, [diag(<<"semantics">>, <<"CONFIG_CONTRACT_UNSUPPORTED">>,
                        [<<"contractVersion">>], <<"legacy loader requires 0.3.0">>)]}
            end
    end.

valid_utf8(Data) ->
    case unicode:characters_to_binary(Data, utf8, utf8) of
        Bin when is_binary(Bin) -> true;
        _ -> false
    end.

is_space(Byte) ->
    Byte =:= 32 orelse Byte =:= 9 orelse Byte =:= 10 orelse Byte =:= 13.

scan(Data) ->
    scan(Data, 1, [], false).

scan(Data, Index, _Stack, Finished) when Index > byte_size(Data) ->
    case Finished of true -> ok; false -> ok end;
scan(Data, Index, Stack, true) ->
    Byte = binary:at(Data, Index - 1),
    case is_space(Byte) of
        true -> scan(Data, Index + 1, Stack, true);
        false -> trailing
    end;
scan(Data, Index, Stack, false) ->
    Byte = binary:at(Data, Index - 1),
    case Byte of
        34 ->
            {Finish, Raw} = string_end(Data, Index + 1, Index),
            case Finish of
                undefined -> ok;
                _ ->
                    case praxo_json:parse(Raw) of
                        {ok, Key} when is_binary(Key) ->
                            Next = Finish + 1,
                            case Stack of
                                [{true, Keys, true} | Rest] ->
                                    Lookahead = skip_space(Data, Next),
                                    case Lookahead =< byte_size(Data) andalso
                                        binary:at(Data, Lookahead - 1) =:= 58 of
                                        true ->
                                            case maps:is_key(Key, Keys) of
                                                true -> duplicate;
                                                false ->
                                                    Updated = {true, Keys#{Key => true}, false},
                                                    scan(Data, Next, [Updated | Rest], false)
                                            end;
                                        false ->
                                            scan(Data, Next, Stack, false)
                                    end;
                                _ ->
                                    scan(Data, Next, Stack, false)
                            end;
                        _ ->
                            ok
                    end
            end;
        123 ->
            push(Data, Index, Stack, true, true);
        91 ->
            push(Data, Index, Stack, false, false);
        125 ->
            pop(Data, Index, Stack);
        93 ->
            pop(Data, Index, Stack);
        44 ->
            case Stack of
                [{true, Keys, _} | Rest] ->
                    scan(Data, Index + 1, [{true, Keys, true} | Rest], false);
                _ ->
                    scan(Data, Index + 1, Stack, false)
            end;
        _ ->
            scan(Data, Index + 1, Stack, false)
    end.

push(Data, Index, Stack, Object, Expect) ->
    case length(Stack) + 1 > ?MAX_DEPTH of
        true -> too_deep;
        false -> scan(Data, Index + 1, [{Object, #{}, Expect} | Stack], false)
    end.

pop(Data, Index, Stack) ->
    Rest = case Stack of [] -> []; [_ | Tail] -> Tail end,
    scan(Data, Index + 1, Rest, Rest =:= []).

string_end(Data, Index, _Start) when Index > byte_size(Data) ->
    {undefined, <<>>};
string_end(Data, Index, Start) ->
    case binary:at(Data, Index - 1) of
        92 -> string_end(Data, Index + 2, Start);
        34 -> {Index, binary:part(Data, Start - 1, Index - Start + 1)};
        _ -> string_end(Data, Index + 1, Start)
    end.

skip_space(Data, Index) when Index > byte_size(Data) ->
    Index;
skip_space(Data, Index) ->
    case is_space(binary:at(Data, Index - 1)) of
        true -> skip_space(Data, Index + 1);
        false -> Index
    end.

parse(Data) when byte_size(Data) > ?MAX_INPUT_BYTES ->
    {error, diag(<<"parse">>, <<"CONFIG_JSON_TOO_LARGE">>, [], <<"configuration exceeds the input limit">>)};
parse(Data) ->
    case valid_utf8(Data) of
        false ->
            {error, diag(<<"parse">>, <<"CONFIG_JSON_INVALID_UTF8">>, [], <<"input is not valid UTF-8">>)};
        true ->
            case scan(Data) of
                duplicate ->
                    {error, diag(<<"parse">>, <<"CONFIG_JSON_DUPLICATE_KEY">>, [], <<"duplicate JSON object key">>)};
                trailing ->
                    {error, diag(<<"parse">>, <<"CONFIG_JSON_TRAILING">>, [], <<"trailing data after the JSON object">>)};
                too_deep ->
                    {error, diag(<<"parse">>, <<"CONFIG_JSON_TOO_DEEP">>, [], <<"configuration exceeds the nesting limit">>)};
                ok ->
                    case praxo_json:parse(Data) of
                        {ok, Document} when is_map(Document) ->
                            {ok, Document};
                        {ok, _Other} ->
                            {error, diag(<<"parse">>, <<"CONFIG_JSON_NOT_OBJECT">>, [], <<"configuration must be a JSON object">>)};
                        {error, _} ->
                            {error, diag(<<"parse">>, <<"CONFIG_JSON_INVALID">>, [], <<"configuration is not valid JSON">>)}
                    end
            end
    end.

has_null(null) -> true;
has_null(Value) when is_map(Value) ->
    lists:any(fun has_null/1, maps:values(Value));
has_null(Value) when is_list(Value) ->
    lists:any(fun has_null/1, Value);
has_null(_) -> false.

nonempty(Value) when is_binary(Value) -> byte_size(Value) > 0;
nonempty(_) -> false.

portable_int(Value) ->
    is_integer(Value) andalso Value >= 1 andalso Value =< ?MAX_INT.

binding_safe(Value) when is_binary(Value) ->
    nonempty(Value) andalso
        binary:match(Value, <<".">>) =/= {0, 1} andalso
        binary:match(Value, <<"://">>) =:= nomatch andalso
        binary:match(Value, <<"/">>) =:= nomatch andalso
        binary:match(Value, <<"\\">>) =:= nomatch andalso
        binary:match(Value, <<" ">>) =:= nomatch andalso
        binary:match(Value, <<"\t">>) =:= nomatch andalso
        binary:match(Value, <<"\n">>) =:= nomatch;
binding_safe(_) -> false.

matches(Pattern, Value) when is_binary(Value) ->
    re:run(Value, Pattern, [{capture, none}]) =:= match;
matches(_, _) -> false.

schema(Document) ->
    Out0 = unknown([], Document,
        [<<"apiVersion">>, <<"contractVersion">>, <<"agent">>, <<"extensions">>, <<"mcpServers">>], []),
    Out1 = case has_null(Document) of
        true -> Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [], <<"null is not a supported value">>)];
        false -> Out0
    end,
    Out2 = case maps:get(<<"apiVersion">>, Document, undefined) of
        ?API_VERSION -> Out1;
        _ -> Out1 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"apiVersion">>], <<"unsupported apiVersion">>)]
    end,
    Contract = maps:get(<<"contractVersion">>, Document, undefined),
    Out3 = case matches(<<"^[0-9]+\\.[0-9]+\\.[0-9]+$">>, Contract) of
        true -> Out2;
        false -> Out2 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"contractVersion">>],
            <<"contractVersion must be a semantic version">>)]
    end,
    case maps:get(<<"agent">>, Document, undefined) of
        Agent when is_map(Agent) -> agent_schema(Document, Agent, Out3);
        _ -> Out3 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"agent">>], <<"agent is required">>)]
    end.

agent_schema(Document, Agent, Out0) ->
    Out1 = unknown(Out0, Agent,
        [<<"model">>, <<"governance">>, <<"tools">>, <<"limits">>, <<"requirements">>], [<<"agent">>]),
    Model = case maps:get(<<"model">>, Agent, undefined) of
        ModelMap when is_map(ModelMap) -> ModelMap;
        _ -> #{}
    end,
    Out2 = case maps:get(<<"model">>, Agent, undefined) of
        ModelValue when is_map(ModelValue) -> Out1;
        _ -> Out1 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"agent">>, <<"model">>], <<"model is required">>)]
    end,
    Out3 = unknown(Out2, Model,
        [<<"adapter">>, <<"model">>, <<"baseUrl">>, <<"credentials">>, <<"timeoutMs">>],
        [<<"agent">>, <<"model">>]),
    Out4 = required_string(Out3, Model, <<"adapter">>, [<<"agent">>, <<"model">>, <<"adapter">>], <<"adapter is required">>),
    Out5 = required_string(Out4, Model, <<"model">>, [<<"agent">>, <<"model">>, <<"model">>], <<"model is required">>),
    Out6 = case maps:get(<<"baseUrl">>, Model, undefined) of
        undefined -> Out5;
        Base when is_binary(Base) ->
            case binary:match(Base, <<"http://">>) =:= {0, 7} orelse binary:match(Base, <<"https://">>) =:= {0, 8} of
                true -> Out5;
                false -> Out5 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                    [<<"agent">>, <<"model">>, <<"baseUrl">>], <<"baseUrl must be an HTTP(S) URL">>)]
            end;
        _ -> Out5 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
            [<<"agent">>, <<"model">>, <<"baseUrl">>], <<"baseUrl must be an HTTP(S) URL">>)]
    end,
    Out7 = case maps:get(<<"credentials">>, Model, undefined) of
        undefined -> Out6;
        Credentials when is_map(Credentials) ->
            Out = unknown(Out6, Credentials, [<<"apiKeyEnv">>], [<<"agent">>, <<"model">>, <<"credentials">>]),
            case matches(<<"^[A-Za-z_][A-Za-z0-9_]*$">>, maps:get(<<"apiKeyEnv">>, Credentials, undefined)) of
                true -> Out;
                false -> Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                    [<<"agent">>, <<"model">>, <<"credentials">>, <<"apiKeyEnv">>],
                    <<"apiKeyEnv must be an environment variable name">>)]
            end;
        _ -> Out6 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
            [<<"agent">>, <<"model">>, <<"credentials">>], <<"credentials must be an object">>)]
    end,
    Out8 = case maps:is_key(<<"timeoutMs">>, Model) of
        true ->
            case portable_int(maps:get(<<"timeoutMs">>, Model)) of
                true -> Out7;
                false -> Out7 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                    [<<"agent">>, <<"model">>, <<"timeoutMs">>], <<"timeoutMs is outside the portable range">>)]
            end;
        false -> Out7
    end,
    Governance = case maps:get(<<"governance">>, Agent, undefined) of
        GovernanceMap when is_map(GovernanceMap) -> GovernanceMap;
        _ -> #{}
    end,
    Out9 = case maps:get(<<"governance">>, Agent, undefined) of
        GovernanceValue when is_map(GovernanceValue) -> Out8;
        _ -> Out8 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"agent">>, <<"governance">>], <<"governance is required">>)]
    end,
    Out10 = unknown(Out9, Governance, [<<"policy">>, <<"toolScope">>], [<<"agent">>, <<"governance">>]),
    Out11 = policy_schema(Governance, Out10),
    Out12 = scope_schema(Governance, Out11),
    Out13 = tools_schema(Agent, Out12),
    Out14 = limits_schema(Agent, Out13),
    Out15 = requirements_schema(Agent, Out14),
    Out16 = extensions_schema(Document, Out15),
    mcp_servers_schema(Document, Out16).

policy_schema(Governance, Out0) ->
    case maps:get(<<"policy">>, Governance, undefined) of
        undefined -> Out0;
        Policy when is_map(Policy) ->
            Out = unknown(Out0, Policy, [<<"mode">>, <<"binding">>], [<<"agent">>, <<"governance">>, <<"policy">>]),
            case maps:get(<<"mode">>, Policy, undefined) of
                <<"required">> ->
                    case nonempty(maps:get(<<"binding">>, Policy, undefined)) of
                        true -> Out;
                        false -> Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                            [<<"agent">>, <<"governance">>, <<"policy">>, <<"binding">>],
                            <<"required policy needs a binding">>)]
                    end;
                <<"none">> ->
                    case nonempty(maps:get(<<"binding">>, Policy, undefined)) of
                        true -> Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                            [<<"agent">>, <<"governance">>, <<"policy">>, <<"binding">>],
                            <<"no-policy mode must not set a binding">>)];
                        false -> Out
                    end;
                _ ->
                    Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                        [<<"agent">>, <<"governance">>, <<"policy">>, <<"mode">>], <<"unsupported policy mode">>)]
            end;
        _ ->
            Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                [<<"agent">>, <<"governance">>, <<"policy">>], <<"policy must be an object">>)]
    end.

scope_schema(Governance, Out0) ->
    case maps:get(<<"toolScope">>, Governance, undefined) of
        Scope when is_map(Scope) ->
            Out = unknown(Out0, Scope, [<<"mode">>, <<"names">>], [<<"agent">>, <<"governance">>, <<"toolScope">>]),
            Mode = maps:get(<<"mode">>, Scope, undefined),
            Names = maps:get(<<"names">>, Scope, undefined),
            case Mode of
                <<"none">> -> names_forbidden(Out, Names);
                <<"all-registered">> -> names_forbidden(Out, Names);
                <<"named">> ->
                    case is_list(Names) andalso Names =/= [] andalso
                        lists:all(fun(N) -> nonempty(N) end, Names) andalso
                        length(lists:usort(Names)) =:= length(Names) of
                        true -> Out;
                        false -> Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                            [<<"agent">>, <<"governance">>, <<"toolScope">>, <<"names">>],
                            <<"named scope needs non-empty unique names">>)]
                    end;
                _ ->
                    Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                        [<<"agent">>, <<"governance">>, <<"toolScope">>, <<"mode">>],
                        <<"unsupported tool scope mode">>)]
            end;
        _ ->
            Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                [<<"agent">>, <<"governance">>, <<"toolScope">>], <<"toolScope is required">>)]
    end.

names_forbidden(Out, Names) when is_list(Names), Names =/= [] ->
    Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
        [<<"agent">>, <<"governance">>, <<"toolScope">>, <<"names">>],
        <<"names are not valid for this scope mode">>)];
names_forbidden(Out, _) -> Out.

tools_schema(Agent, Out0) ->
    case maps:get(<<"tools">>, Agent, undefined) of
        undefined -> Out0;
        Tools when is_list(Tools) ->
            lists:foldl(fun({Index, Tool}, Out) ->
                Path = [<<"agent">>, <<"tools">>, integer_to_binary(Index - 1)],
                case is_map(Tool) of
                    true ->
                        Out1 = unknown(Out, Tool, [<<"name">>, <<"binding">>], Path),
                        Out2 = required_string(Out1, Tool, <<"name">>, Path ++ [<<"name">>], <<"tool name is required">>),
                        required_string(Out2, Tool, <<"binding">>, Path ++ [<<"binding">>], <<"tool binding is required">>);
                    false ->
                        Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, Path, <<"tool entry must be an object">>)]
                end
            end, Out0, lists:zip(lists:seq(1, length(Tools)), Tools));
        _ ->
            Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"agent">>, <<"tools">>], <<"tools must be an array">>)]
    end.

limits_schema(Agent, Out0) ->
    case maps:get(<<"limits">>, Agent, undefined) of
        undefined -> Out0;
        Limits when is_map(Limits) ->
            Out = unknown(Out0, Limits, [<<"maxSteps">>], [<<"agent">>, <<"limits">>]),
            case maps:is_key(<<"maxSteps">>, Limits) of
                true ->
                    case portable_int(maps:get(<<"maxSteps">>, Limits)) of
                        true -> Out;
                        false -> Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                            [<<"agent">>, <<"limits">>, <<"maxSteps">>], <<"maxSteps is outside the portable range">>)]
                    end;
                false -> Out
            end;
        _ ->
            Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"agent">>, <<"limits">>], <<"limits must be an object">>)]
    end.

requirements_schema(Agent, Out0) ->
    case maps:get(<<"requirements">>, Agent, undefined) of
        undefined -> Out0;
        Requirements when is_list(Requirements) ->
            lists:foldl(fun({Index, Requirement}, Out) ->
                Path = [<<"agent">>, <<"requirements">>, integer_to_binary(Index - 1)],
                case matches(<<"^[a-z0-9][a-z0-9.\\-]*$">>, Requirement) of
                    true -> Out;
                    false -> Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, Path, <<"invalid capability identifier">>)]
                end
            end, Out0, lists:zip(lists:seq(1, length(Requirements)), Requirements));
        _ ->
            Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"agent">>, <<"requirements">>], <<"requirements must be an array">>)]
    end.

extensions_schema(Document, Out0) ->
    case maps:get(<<"extensions">>, Document, undefined) of
        undefined -> Out0;
        Extensions when is_list(Extensions) ->
            lists:foldl(fun({Index, Extension}, Out) ->
                Path = [<<"extensions">>, integer_to_binary(Index - 1)],
                case is_map(Extension) of
                    true ->
                        Out1 = unknown(Out, Extension, [<<"id">>, <<"required">>, <<"config">>], Path),
                        Out2 = case matches(<<"^[a-z][a-z0-9\\-]*(\\.[a-z0-9][a-z0-9\\-]*)+\\.[v][0-9]+$">>,
                            maps:get(<<"id">>, Extension, undefined)) of
                            true -> Out1;
                            false -> Out1 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                Path ++ [<<"id">>], <<"extension id must be a versioned stable identifier">>)]
                        end,
                        Out3 = case maps:is_key(<<"required">>, Extension) andalso
                            not is_boolean(maps:get(<<"required">>, Extension)) of
                            true -> Out2 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                Path ++ [<<"required">>], <<"required must be a boolean">>)];
                            false -> Out2
                        end,
                        case maps:is_key(<<"config">>, Extension) andalso
                            not is_map(maps:get(<<"config">>, Extension)) of
                            true -> Out3 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                Path ++ [<<"config">>], <<"extension config must be a JSON object">>)];
                            false -> Out3
                        end;
                    false ->
                        Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, Path, <<"extension entry must be an object">>)]
                end
            end, Out0, lists:zip(lists:seq(1, length(Extensions)), Extensions));
        _ ->
            Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"extensions">>], <<"extensions must be an array">>)]
    end.

mcp_servers_schema(Document, Out0) ->
    case maps:get(<<"mcpServers">>, Document, undefined) of
        undefined -> Out0;
        Servers when is_list(Servers) ->
            lists:foldl(fun({Index, Server}, Out) ->
                Path = [<<"mcpServers">>, integer_to_binary(Index - 1)],
                case is_map(Server) of
                    true ->
                        Out1 = unknown(Out, Server,
                            [<<"id">>, <<"transport">>, <<"required">>, <<"capabilities">>, <<"binding">>], Path),
                        Out2 = case matches(<<"^[a-z][a-z0-9\\-]*(\\.[a-z0-9][a-z0-9\\-]*)+\\.[v][0-9]+$">>,
                            maps:get(<<"id">>, Server, undefined)) of
                            true -> Out1;
                            false -> Out1 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                Path ++ [<<"id">>], <<"MCP server id must be a versioned stable identifier">>)]
                        end,
                        Out3 = case maps:get(<<"transport">>, Server, undefined) of
                            <<"host-bound">> -> Out2;
                            _ -> Out2 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                Path ++ [<<"transport">>], <<"only host-bound MCP transport is supported">>)]
                        end,
                        Out4 = case maps:is_key(<<"required">>, Server) andalso
                            not is_boolean(maps:get(<<"required">>, Server)) of
                            true -> Out3 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                Path ++ [<<"required">>], <<"required must be a boolean">>)];
                            false -> Out3
                        end,
                        Out5 = required_string(Out4, Server, <<"binding">>, Path ++ [<<"binding">>],
                            <<"MCP server binding is required">>),
                        case maps:is_key(<<"capabilities">>, Server) of
                            true ->
                                case maps:get(<<"capabilities">>, Server) of
                                    Caps when is_list(Caps) ->
                                        lists:foldl(fun({CapIndex, Cap}, Acc) ->
                                            CapPath = Path ++ [<<"capabilities">>, integer_to_binary(CapIndex - 1)],
                                            case lists:member(Cap, [<<"tools.list">>, <<"tools.call">>, <<"tools.read">>]) of
                                                true ->
                                                    case length([C || C <- Caps, C =:= Cap]) > 1 of
                                                        true -> Acc ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                                            CapPath, <<"duplicate MCP capability">>)];
                                                        false -> Acc
                                                    end;
                                                false -> Acc ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                                    CapPath, <<"unsupported MCP capability">>)]
                                            end
                                        end, Out5, lists:zip(lists:seq(1, length(Caps)), Caps));
                                    _ -> Out5 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>,
                                        Path ++ [<<"capabilities">>], <<"capabilities must be an array">>)]
                                end;
                            false -> Out5
                        end;
                    false ->
                        Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, Path, <<"MCP server entry must be an object">>)]
                end
            end, Out0, lists:zip(lists:seq(1, length(Servers)), Servers));
        _ ->
            Out0 ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, [<<"mcpServers">>], <<"mcpServers must be an array">>)]
    end.

required_string(Out, Map, Key, Path, Message) ->
    case nonempty(maps:get(Key, Map, undefined)) of
        true -> Out;
        false -> Out ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, Path, Message)]
    end.

unknown(Out, Value, Allowed, Path) when is_map(Value) ->
    lists:foldl(fun(Key, Acc) ->
        case lists:member(Key, Allowed) of
            true -> Acc;
            false -> Acc ++ [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, Path ++ [Key], <<"unknown field">>)]
        end
    end, Out, maps:keys(Value));
unknown(Out, _, _, _) -> Out.

semantics(Document, AllowNoPolicy) ->
    Agent = case maps:get(<<"agent">>, Document, undefined) of
        AgentMap when is_map(AgentMap) -> AgentMap;
        _ -> #{}
    end,
    Governance = case maps:get(<<"governance">>, Agent, undefined) of
        GovernanceMap when is_map(GovernanceMap) -> GovernanceMap;
        _ -> #{}
    end,
    Out0 = policy_semantics(Governance, AllowNoPolicy),
    {Out1, Declared} = tools_semantics(Agent, Out0),
    Out2 = scope_semantics(Governance, Declared, Out1),
    Out3 = extensions_semantics(Document, Out2),
    mcp_servers_semantics(Document, Out3).

mcp_servers_semantics(Document, Out0) ->
    Servers = case maps:get(<<"mcpServers">>, Document, undefined) of
        List when is_list(List) -> List;
        _ -> []
    end,
    {Out1, Ids} = lists:foldl(fun({Index, Server}, {Out, Seen}) ->
        case is_map(Server) of
            true ->
                Id = maps:get(<<"id">>, Server, undefined),
                case nonempty(Id) of
                    true -> ok;
                    false -> ok
                end,
                Binding = maps:get(<<"binding">>, Server, undefined),
                OutNext = case nonempty(Binding) andalso not binding_safe(Binding) of
                    true -> Out ++ [diag(<<"semantics">>, <<"CONFIG_BINDING_INVALID">>,
                        [<<"mcpServers">>, integer_to_binary(Index - 1), <<"binding">>],
                        <<"binding must be a stable identifier, not a URL or path">>)];
                    false -> Out
                end,
                SeenNext = case nonempty(Id) of true -> [Id | Seen]; false -> Seen end,
                {OutNext, SeenNext};
            false -> {Out, Seen}
        end
    end, {Out0, []}, lists:zip(lists:seq(1, length(Servers)), Servers)),
    case length(Ids) =/= length(lists:usort(Ids)) of
        true -> Out1 ++ [diag(<<"semantics">>, <<"CONFIG_DUPLICATE_MCP_SERVER">>, [<<"mcpServers">>],
            <<"duplicate MCP server id">>)];
        false -> Out1
    end.

policy_semantics(Governance, AllowNoPolicy) ->
    case maps:get(<<"policy">>, Governance, undefined) of
        undefined ->
            [diag(<<"semantics">>, <<"CONFIG_POLICY_REQUIRED">>,
                [<<"agent">>, <<"governance">>, <<"policy">>],
                <<"policy must be explicitly configured or explicitly opted out">>)];
        Policy when is_map(Policy) ->
            Out0 = case maps:get(<<"mode">>, Policy, undefined) =:= <<"none">> andalso AllowNoPolicy =:= false of
                true -> [diag(<<"semantics">>, <<"CONFIG_POLICY_NOT_PERMITTED">>,
                    [<<"agent">>, <<"governance">>, <<"policy">>, <<"mode">>],
                    <<"no-policy mode requires a trusted host opt-in">>)];
                false -> []
            end,
            Binding = maps:get(<<"binding">>, Policy, undefined),
            case nonempty(Binding) andalso not binding_safe(Binding) of
                true -> Out0 ++ [diag(<<"semantics">>, <<"CONFIG_BINDING_INVALID">>,
                    [<<"agent">>, <<"governance">>, <<"policy">>, <<"binding">>],
                    <<"binding must be a stable identifier, not a URL or path">>)];
                false -> Out0
            end;
        _ -> []
    end.

tools_semantics(Agent, Out0) ->
    Tools = case maps:get(<<"tools">>, Agent, undefined) of
        List when is_list(List) -> List;
        _ -> []
    end,
    {Out1, Declared, Names} = lists:foldl(fun({Index, Tool}, {Out, Declared0, Names0}) ->
        case is_map(Tool) of
            true ->
                Name = maps:get(<<"name">>, Tool, undefined),
                Declared1 = case nonempty(Name) of true -> [Name | Declared0]; false -> Declared0 end,
                Names1 = case nonempty(Name) of true -> [Name | Names0]; false -> Names0 end,
                Binding = maps:get(<<"binding">>, Tool, undefined),
                OutNext = case nonempty(Binding) andalso not binding_safe(Binding) of
                    true -> Out ++ [diag(<<"semantics">>, <<"CONFIG_BINDING_INVALID">>,
                        [<<"agent">>, <<"tools">>, integer_to_binary(Index - 1), <<"binding">>],
                        <<"binding must be a stable identifier, not a URL or path">>)];
                    false -> Out
                end,
                {OutNext, Declared1, Names1};
            false -> {Out, Declared0, Names0}
        end
    end, {Out0, [], []}, lists:zip(lists:seq(1, length(Tools)), Tools)),
    Duplicates = Names -- lists:usort(Names),
    Out2 = lists:foldl(fun(_Name, Acc) ->
        Acc ++ [diag(<<"semantics">>, <<"CONFIG_DUPLICATE_TOOL">>, [<<"agent">>, <<"tools">>], <<"duplicate tool name">>)]
    end, Out1, lists:usort(Duplicates)),
    {Out2, Declared}.

scope_semantics(Governance, Declared, Out0) ->
    case maps:get(<<"toolScope">>, Governance, undefined) of
        Scope when is_map(Scope) ->
            case maps:get(<<"mode">>, Scope, undefined) of
                <<"named">> ->
                    Names = maps:get(<<"names">>, Scope, []),
                    case is_list(Names) of
                        true ->
                            lists:foldl(fun({Index, Name}, Out) ->
                                case is_binary(Name) andalso not lists:member(Name, Declared) of
                                    true -> Out ++ [diag(<<"semantics">>, <<"CONFIG_SCOPE_UNKNOWN_TOOL">>,
                                        [<<"agent">>, <<"governance">>, <<"toolScope">>, <<"names">>, integer_to_binary(Index - 1)],
                                        <<"named scope references an undeclared tool">>)];
                                    false -> Out
                                end
                            end, Out0, lists:zip(lists:seq(1, length(Names)), Names));
                        false -> Out0
                    end;
                _ -> Out0
            end;
        _ -> Out0
    end.

extensions_semantics(Document, Out0) ->
    Extensions = case maps:get(<<"extensions">>, Document, undefined) of
        List when is_list(List) -> List;
        _ -> []
    end,
    Ids = [maps:get(<<"id">>, Extension) || Extension <- Extensions, is_map(Extension),
        nonempty(maps:get(<<"id">>, Extension, undefined))],
    case length(Ids) =/= length(lists:usort(Ids)) of
        true -> Out0 ++ [diag(<<"semantics">>, <<"CONFIG_DUPLICATE_EXTENSION">>, [<<"extensions">>], <<"duplicate extension id">>)];
        false -> Out0
    end.

assemble(Document, Bindings, _AllowNoPolicy, Options) ->
    Agent = maps:get(<<"agent">>, Document),
    Report0 = #{extensions => [], skipped_extensions => [],
        mcp_servers => [], skipped_mcp_servers => []},
    McpResolver = maps:get(mcp_server, Bindings, fun(_Id, _Binding) -> undefined end),
    ReportM = lists:foldl(fun({Index, Server}, Report) ->
        Id = maps:get(<<"id">>, Server),
        Binding = maps:get(<<"binding">>, Server),
        Required = maps:get(<<"required">>, Server, true),
        Instance = McpResolver(Id, Binding),
        Matched = is_map(Instance) andalso maps:get(id, Instance, undefined) =:= Id
            andalso maps:get(binding, Instance, undefined) =:= Binding,
        case Matched of
            true ->
                Supplied = maps:get(capabilities, Instance, []),
                Requested = maps:get(<<"capabilities">>, Server, []),
                Missing = lists:any(fun(Cap) -> not lists:member(Cap, Supplied) end, Requested),
                case Missing of
                    true ->
                        case Required of
                            true -> throw({portable_error, [diag(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                                [<<"mcpServers">>, integer_to_binary(Index - 1), <<"capabilities">>],
                                <<"MCP server capability is not supplied by the host">>)]});
                            false -> Report#{skipped_mcp_servers => maps:get(skipped_mcp_servers, Report) ++ [Id]}
                        end;
                    false ->
                        Report#{mcp_servers => maps:get(mcp_servers, Report) ++ [Id]}
                end;
            false ->
                case Required of
                    true -> throw({portable_error, [diag(<<"binding">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                        [<<"mcpServers">>, integer_to_binary(Index - 1)],
                        <<"MCP server binding is not supplied by the host">>)]});
                    false -> Report#{skipped_mcp_servers => maps:get(skipped_mcp_servers, Report) ++ [Id]}
                end
        end
    end, Report0, lists:zip(lists:seq(1, length(maps:get(<<"mcpServers">>, Document, []))),
        maps:get(<<"mcpServers">>, Document, []))),
    Requirements = maps:get(<<"requirements">>, Agent, []),
    lists:foreach(fun(Requirement) ->
        case (maps:get(supports_capability, Bindings))(Requirement) of
            true -> ok;
            false -> throw({portable_error, [diag(<<"semantics">>, <<"CONFIG_CAPABILITY_UNSUPPORTED">>,
                [<<"agent">>, <<"requirements">>], <<"mandatory capability is not supported by the selected implementation">>)]})
        end
    end, Requirements),
    {Report1, Pending} = lists:foldl(fun(Extension, {Report, Acc}) ->
        Id = maps:get(<<"id">>, Extension),
        Required = maps:get(<<"required">>, Extension, true),
        case (maps:get(supports_extension, Bindings))(Id) of
            true ->
                {Report, Acc ++ [{Id, maps:get(<<"config">>, Extension, #{})}]};
            false ->
                case Required of
                    true -> throw({portable_error, [diag(<<"semantics">>, <<"CONFIG_EXTENSION_UNSUPPORTED">>,
                        [<<"extensions">>], <<"required extension is not supported by the selected implementation">>)]});
                    false -> {Report#{skipped_extensions => maps:get(skipped_extensions, Report) ++ [Id]}, Acc}
                end
        end
    end, {ReportM, []}, maps:get(<<"extensions">>, Document, [])),
    ModelSpec = maps:get(<<"model">>, Agent),
    Model = (maps:get(model, Bindings))(maps:get(<<"adapter">>, ModelSpec), maps:get(<<"model">>, ModelSpec)),
    Tools = lists:map(fun(Item) ->
        Name = maps:get(<<"name">>, Item),
        Tool = (maps:get(tool, Bindings))(Name, maps:get(<<"binding">>, Item)),
        case maps:get(name, Tool) =:= Name of
            true -> Tool;
            false -> throw({portable_error, [diag(<<"semantics">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                [<<"agent">>, <<"tools">>], <<"declared tool binding is not supplied by the host">>)]})
        end
    end, maps:get(<<"tools">>, Agent, [])),
    Governance = maps:get(<<"governance">>, Agent),
    PolicySpec = maps:get(<<"policy">>, Governance, undefined),
    Policy = case PolicySpec of
        #{<<"mode">> := <<"required">>} = Spec ->
            case (maps:get(policy, Bindings))(maps:get(<<"binding">>, Spec)) of
                undefined -> throw({portable_error, [diag(<<"semantics">>, <<"CONFIG_BINDING_UNRESOLVED">>,
                    [<<"agent">>, <<"governance">>, <<"policy">>], <<"policy binding is not supplied by the host">>)]});
                Hook -> Hook
            end;
        _ -> undefined
    end,
    ScopeSpec = maps:get(<<"toolScope">>, Governance),
    {Scope, AllowAll} = case maps:get(<<"mode">>, ScopeSpec) of
        <<"none">> -> {[], false};
        <<"named">> -> {maps:get(<<"names">>, ScopeSpec), false};
        _ -> {undefined, true}
    end,
    Base = praxo_candidate:new_options(Model),
    Options1 = Base#{tools => Tools, policy => Policy},
    Options2 = praxo_candidate:set_scope(Options1, Scope),
    Options3 = praxo_candidate:allow_no_policy(Options2,
        PolicySpec =:= undefined orelse maps:get(<<"mode">>, PolicySpec, undefined) =:= <<"none">>),
    Options4 = case AllowAll of
        true -> praxo_candidate:allow_all_tools(Options3, true);
        false -> Options3
    end,
    Limit = case maps:get(<<"limits">>, Agent, undefined) of
        Limits when is_map(Limits) -> maps:get(<<"maxSteps">>, Limits, 8);
        _ -> 8
    end,
    Options5 = case maps:get(max_steps_ceiling, Options, undefined) of
        Ceiling when is_integer(Ceiling), Limit > Ceiling ->
            throw({portable_error, [diag(<<"semantics">>, <<"CONFIG_LIMIT_EXCEEDS_CEILING">>,
                [<<"agent">>, <<"limits">>, <<"maxSteps">>], <<"maxSteps exceeds the host ceiling">>)]});
        _ -> Options4#{max_steps => Limit}
    end,
    Report2 = lists:foldl(fun({Id, Config}, Report) ->
        ok = (maps:get(extension, Bindings))(Id, Config),
        Report#{extensions => maps:get(extensions, Report) ++ [Id]}
    end, Report1, Pending),
    {ok, Options5, Report2}.
