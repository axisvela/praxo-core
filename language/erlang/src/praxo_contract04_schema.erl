-module(praxo_contract04_schema).

-export([validate/2, diag/4]).

-define(API_VERSION, <<"praxo.config/v1">>).
-define(MAX_INT, 2147483647).
-define(MIN_INT, -2147483648).

diag(Stage, Code, Path, Message) ->
    #{stage => Stage, code => Code, path => Path, message => Message}.

validate(Document, AllowNoPolicy) ->
    try
        schema(Document),
        lists:sort(semantics(Document, AllowNoPolicy))
    catch
        throw:{schema_invalid, Path, Message} ->
            [diag(<<"schema">>, <<"CONFIG_SCHEMA_INVALID">>, Path, Message)]
    end.

schema(Document) ->
    ensure(is_map(Document), [], <<"configuration must be an object">>),
    ensure_portable_values(Document, []),
    object(Document,
        [<<"apiVersion">>, <<"contractVersion">>, <<"agent">>,
         <<"extensions">>, <<"mcpServers">>],
        [<<"apiVersion">>, <<"contractVersion">>, <<"agent">>],
        []),
    ensure(maps:get(<<"apiVersion">>, Document) =:= ?API_VERSION,
        [<<"apiVersion">>], <<"unsupported apiVersion">>),
    Contract = maps:get(<<"contractVersion">>, Document),
    text(Contract, [<<"contractVersion">>], <<"contractVersion is required">>),
    ensure(matches(<<"^[0-9]+\\.[0-9]+\\.[0-9]+$">>, Contract),
        [<<"contractVersion">>], <<"contractVersion must be a semantic version">>),
    agent(maps:get(<<"agent">>, Document)),
    lists:foreach(fun(Extension) -> extension(Extension) end,
        array(Document, <<"extensions">>, [])),
    lists:foreach(fun(Server) -> server(Server) end,
        array(Document, <<"mcpServers">>, [])).

agent(Agent) ->
    Path = [<<"agent">>],
    object(Agent, [<<"model">>, <<"governance">>, <<"tools">>, <<"limits">>,
        <<"requirements">>], [<<"model">>, <<"governance">>], Path),
    model(maps:get(<<"model">>, Agent)),
    governance(maps:get(<<"governance">>, Agent)),
    Tools = array(Agent, <<"tools">>, []),
    lists:foreach(fun(Tool) ->
        TPath = Path ++ [<<"tools">>],
        object(Tool, [<<"name">>, <<"binding">>], [<<"name">>, <<"binding">>], TPath),
        text(maps:get(<<"name">>, Tool), TPath ++ [<<"name">>], <<"tool name is required">>),
        text(maps:get(<<"binding">>, Tool), TPath ++ [<<"binding">>],
            <<"tool binding is required">>)
    end, Tools),
    case maps:find(<<"limits">>, Agent) of
        error -> ok;
        {ok, Limits} ->
            LPath = Path ++ [<<"limits">>],
            object(Limits, [<<"maxSteps">>], [], LPath),
            case maps:find(<<"maxSteps">>, Limits) of
                error -> ok;
                {ok, Value} ->
                    positive_int(Value, LPath ++ [<<"maxSteps">>],
                        <<"maxSteps is outside the portable range">>)
            end
    end,
    Requirements = array(Agent, <<"requirements">>, []),
    unique(Requirements, Path ++ [<<"requirements">>]),
    lists:foreach(fun(Requirement) ->
        text(Requirement, Path ++ [<<"requirements">>],
            <<"capability identifier is required">>),
        ensure(matches(<<"^[a-z0-9][a-z0-9.\\-]*$">>, Requirement),
            Path ++ [<<"requirements">>], <<"invalid capability identifier">>)
    end, Requirements).

model(Model) ->
    Path = [<<"agent">>, <<"model">>],
    object(Model, [<<"adapter">>, <<"model">>, <<"baseUrl">>, <<"credentials">>,
        <<"timeoutMs">>], [<<"adapter">>, <<"model">>], Path),
    text(maps:get(<<"adapter">>, Model), Path ++ [<<"adapter">>], <<"adapter is required">>),
    text(maps:get(<<"model">>, Model), Path ++ [<<"model">>], <<"model is required">>),
    case maps:find(<<"baseUrl">>, Model) of
        error -> ok;
        {ok, Base} ->
            text(Base, Path ++ [<<"baseUrl">>], <<"baseUrl must be an HTTP(S) URL">>),
            ensure(matches(<<"^https?://">>, Base),
                Path ++ [<<"baseUrl">>], <<"baseUrl must be an HTTP(S) URL">>)
    end,
    case maps:find(<<"credentials">>, Model) of
        error -> ok;
        {ok, Credentials} ->
            CPath = Path ++ [<<"credentials">>],
            object(Credentials, [<<"apiKeyEnv">>], [<<"apiKeyEnv">>], CPath),
            ApiKeyEnv = maps:get(<<"apiKeyEnv">>, Credentials),
            text(ApiKeyEnv, CPath ++ [<<"apiKeyEnv">>], <<"apiKeyEnv is required">>),
            ensure(matches(<<"^[A-Za-z_][A-Za-z0-9_]*$">>, ApiKeyEnv),
                CPath ++ [<<"apiKeyEnv">>], <<"apiKeyEnv must be an environment variable name">>)
    end,
    case maps:find(<<"timeoutMs">>, Model) of
        error -> ok;
        {ok, Timeout} ->
            positive_int(Timeout, Path ++ [<<"timeoutMs">>],
                <<"timeoutMs is outside the portable range">>)
    end.

governance(Governance) ->
    Path = [<<"agent">>, <<"governance">>],
    object(Governance, [<<"policy">>, <<"toolScope">>], [<<"toolScope">>], Path),
    case maps:find(<<"policy">>, Governance) of
        error -> ok;
        {ok, Policy} ->
            PPath = Path ++ [<<"policy">>],
            object(Policy, [<<"mode">>, <<"binding">>], [<<"mode">>], PPath),
            PolicyMode = maps:get(<<"mode">>, Policy),
            ensure(PolicyMode =:= <<"required">> orelse PolicyMode =:= <<"none">>,
                PPath ++ [<<"mode">>], <<"unsupported policy mode">>),
            case PolicyMode of
                <<"required">> ->
                    text(maps:get(<<"binding">>, Policy, undefined),
                        PPath ++ [<<"binding">>], <<"required policy needs a binding">>);
                <<"none">> ->
                    ensure(not maps:is_key(<<"binding">>, Policy),
                        PPath ++ [<<"binding">>], <<"no-policy mode must not set a binding">>)
            end
    end,
    Scope = maps:get(<<"toolScope">>, Governance),
    SPath = Path ++ [<<"toolScope">>],
    object(Scope, [<<"mode">>, <<"names">>], [<<"mode">>], SPath),
    ScopeMode = maps:get(<<"mode">>, Scope),
    ensure(lists:member(ScopeMode, [<<"none">>, <<"named">>, <<"all-registered">>]),
        SPath ++ [<<"mode">>], <<"unsupported tool scope mode">>),
    case ScopeMode of
        <<"named">> ->
            Names = array(Scope, <<"names">>, SPath),
            ensure(Names =/= [], SPath ++ [<<"names">>],
                <<"named scope needs non-empty unique names">>),
            lists:foreach(fun(Name) ->
                text(Name, SPath ++ [<<"names">>], <<"scope name is required">>)
            end, Names),
            unique(Names, SPath ++ [<<"names">>]);
        _ ->
            ensure(not maps:is_key(<<"names">>, Scope),
                SPath ++ [<<"names">>], <<"names are not valid for this scope mode">>)
    end.

extension(Extension) ->
    Path = [<<"extensions">>],
    object(Extension, [<<"id">>, <<"required">>, <<"config">>], [<<"id">>], Path),
    Id = maps:get(<<"id">>, Extension),
    text(Id, Path ++ [<<"id">>], <<"extension id is required">>),
    ensure(matches(<<"^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$">>, Id),
        Path ++ [<<"id">>], <<"extension id must be a versioned stable identifier">>),
    case maps:find(<<"required">>, Extension) of
        error -> ok;
        {ok, Required} ->
            ensure(is_boolean(Required), Path ++ [<<"required">>],
                <<"required must be a boolean">>)
    end,
    case maps:find(<<"config">>, Extension) of
        error -> ok;
        {ok, Config} ->
            ensure(is_map(Config), Path ++ [<<"config">>],
                <<"extension config must be a JSON object">>)
    end.

server(Server) ->
    Path = [<<"mcpServers">>],
    object(Server, [<<"id">>, <<"transport">>, <<"required">>, <<"capabilities">>,
        <<"binding">>], [<<"id">>, <<"transport">>, <<"binding">>], Path),
    Id = maps:get(<<"id">>, Server),
    text(Id, Path ++ [<<"id">>], <<"MCP server id is required">>),
    ensure(matches(<<"^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)*\\.v[0-9]+$">>, Id),
        Path ++ [<<"id">>], <<"MCP server id must be a versioned stable identifier">>),
    ensure(maps:get(<<"transport">>, Server) =:= <<"host-bound">>,
        Path ++ [<<"transport">>], <<"only host-bound MCP transport is supported">>),
    text(maps:get(<<"binding">>, Server), Path ++ [<<"binding">>],
        <<"MCP server binding is required">>),
    case maps:find(<<"required">>, Server) of
        error -> ok;
        {ok, Required} ->
            ensure(is_boolean(Required), Path ++ [<<"required">>],
                <<"required must be a boolean">>)
    end,
    Caps = array(Server, <<"capabilities">>, Path),
    unique(Caps, Path ++ [<<"capabilities">>]),
    lists:foreach(fun(Cap) ->
        ensure(lists:member(Cap, [<<"tools.list">>, <<"tools.call">>,
            <<"tools.read">>]), Path ++ [<<"capabilities">>],
            <<"unsupported MCP capability">>)
    end, Caps).

semantics(Document, AllowNoPolicy) ->
    Agent = maps:get(<<"agent">>, Document),
    Governance = maps:get(<<"governance">>, Agent),
    Policy = maps:get(<<"policy">>, Governance, undefined),
    Tools = maps:get(<<"tools">>, Agent, []),
    Names = [maps:get(<<"name">>, Tool) || Tool <- Tools],
    Bindings0 = [maps:get(<<"binding">>, Tool) || Tool <- Tools] ++
        [maps:get(<<"binding">>, Server) || Server <- maps:get(<<"mcpServers">>, Document, [])],
    Bindings = case Policy of
        #{<<"binding">> := PolicyBinding} -> [PolicyBinding | Bindings0];
        _ -> Bindings0
    end,
    Out0 = add([], Policy =:= undefined, <<"CONFIG_POLICY_REQUIRED">>,
        [<<"agent">>, <<"governance">>, <<"policy">>],
        <<"policy must be explicitly configured or explicitly opted out">>),
    Out1 = add(Out0, Policy =/= undefined andalso
        maps:get(<<"mode">>, Policy, undefined) =:= <<"none">> andalso
        AllowNoPolicy =:= false,
        <<"CONFIG_POLICY_NOT_PERMITTED">>,
        [<<"agent">>, <<"governance">>, <<"policy">>, <<"mode">>],
        <<"no-policy mode requires a trusted host opt-in">>),
    Out2 = add(Out1, lists:any(fun(B) -> not safe_binding(B) end, Bindings),
        <<"CONFIG_BINDING_INVALID">>, [], <<"binding must be a stable identifier">>),
    Out3 = add(Out2, length(lists:usort(Names)) =/= length(Names),
        <<"CONFIG_DUPLICATE_TOOL">>, [<<"agent">>, <<"tools">>],
        <<"duplicate tool name">>),
    Scope = maps:get(<<"toolScope">>, Governance),
    Out4 = case maps:get(<<"mode">>, Scope) of
        <<"named">> ->
            ScopeNames = maps:get(<<"names">>, Scope),
            add(Out3, lists:any(fun(Name) -> not lists:member(Name, Names) end, ScopeNames),
                <<"CONFIG_SCOPE_UNKNOWN_TOOL">>,
                [<<"agent">>, <<"governance">>, <<"toolScope">>, <<"names">>],
                <<"named scope references an undeclared tool">>);
        _ ->
            Out3
    end,
    Extensions = maps:get(<<"extensions">>, Document, []),
    ExtensionIds = [maps:get(<<"id">>, Extension) || Extension <- Extensions],
    Out5 = add(Out4, length(lists:usort(ExtensionIds)) =/= length(ExtensionIds),
        <<"CONFIG_DUPLICATE_EXTENSION">>, [<<"extensions">>], <<"duplicate extension id">>),
    Servers = maps:get(<<"mcpServers">>, Document, []),
    ServerIds = [maps:get(<<"id">>, Server) || Server <- Servers],
    Out6 = add(Out5, length(lists:usort(ServerIds)) =/= length(ServerIds),
        <<"CONFIG_DUPLICATE_MCP_SERVER">>, [<<"mcpServers">>], <<"duplicate MCP server id">>),
    case maps:get(<<"contractVersion">>, Document) of
        <<"0.4.0">> -> Out6;
        _ -> Out6 ++ [diag(<<"semantics">>, <<"CONFIG_CONTRACT_UNSUPPORTED">>,
            [<<"contractVersion">>],
            <<"execution contract is not supported by this implementation">>)]
    end.

add(Out, true, Code, Path, Message) ->
    Out ++ [diag(<<"semantics">>, Code, Path, Message)];
add(Out, false, _Code, _Path, _Message) ->
    Out.

object(Map, Allowed, Required, Path) ->
    ensure(is_map(Map), Path, <<"value must be an object">>),
    Keys = maps:keys(Map),
    lists:foreach(fun(Key) ->
        ensure(lists:member(Key, Allowed), Path ++ [Key], <<"unknown field">>)
    end, Keys),
    lists:foreach(fun(Key) ->
        ensure(maps:is_key(Key, Map), Path ++ [Key], <<"required field is missing">>)
    end, Required).

array(Map, Key, Path) ->
    Value = maps:get(Key, Map, []),
    ensure(is_list(Value), Path ++ [Key], <<"value must be an array">>),
    Value.

text(Value, Path, Message) ->
    ensure(is_binary(Value) andalso byte_size(Value) > 0, Path, Message).

positive_int(Value, Path, Message) ->
    ensure(is_integer(Value) andalso Value >= 1 andalso Value =< ?MAX_INT, Path, Message).

unique(List, Path) ->
    ensure(length(lists:usort(List)) =:= length(List), Path,
        <<"array entries must be unique">>).

ensure(true, _Path, _Message) ->
    ok;
ensure(false, Path, Message) ->
    throw({schema_invalid, Path, Message}).

matches(Pattern, Value) when is_binary(Value) ->
    re:run(Value, Pattern, [{capture, none}]) =:= match;
matches(_Pattern, _Value) ->
    false.

safe_binding(Value) when is_binary(Value), byte_size(Value) > 0 ->
    binary:match(Value, <<".">>) =/= {0, 1} andalso
        binary:match(Value, <<"://">>) =:= nomatch andalso
        binary:match(Value, <<"/">>) =:= nomatch andalso
        binary:match(Value, <<"\\">>) =:= nomatch andalso
        re:run(Value, <<"\\s">>, [{capture, none}]) =/= match;
safe_binding(_) ->
    false.

ensure_portable_values(Value, Path) when is_integer(Value) ->
    ensure(Value >= ?MIN_INT andalso Value =< ?MAX_INT, Path,
        <<"integer is outside the portable range">>);
ensure_portable_values(Value, Path) when is_map(Value) ->
    lists:foreach(fun({Key, Item}) ->
        ensure_portable_values(Item, Path ++ [Key])
    end, maps:to_list(Value));
ensure_portable_values(Value, Path) when is_list(Value) ->
    lists:foreach(fun(Item) -> ensure_portable_values(Item, Path) end, Value);
ensure_portable_values(_Value, _Path) ->
    ok.
