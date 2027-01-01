-module(praxo_correlation_model).

-export([
    spec_version/0,
    invalid_code/0,
    conflict_code/0,
    propagation_kind/0,
    propagation_version/0,
    mcp_meta_key/0,
    ref_types/0,
    causal_edges/0,
    ref_fields/0,
    snapshot_fields/0,
    snapshot_string_fields/0,
    max_snapshot_bytes/0,
    max_envelope_bytes/0,
    max_domain_refs/0,
    max_causal_links/0,
    max_worker_domain_refs/0,
    max_propagation_links/0,
    max_tracestate_bytes/0,
    max_tracestate_members/0,
    own_run_source/0,
    effect_certainties/0,
    world_state_kinds/0,
    world_basis_statuses/0,
    real_basis_kinds/0,
    invalid/1,
    conflict/1,
    has_control/1,
    trimmed/1,
    valid_id/1,
    valid_session_id/1,
    validate_ref/1,
    validate_ref/2,
    validate_ref/3,
    project_ref/1,
    validate_link/1,
    validate_link/2,
    ref_key/1,
    link_key/1,
    validate_snapshot/1,
    validate_snapshot/2,
    deep_copy/1,
    canonical_json/1,
    byte_len/1
]).

spec_version() -> <<"0.5.0">>.
invalid_code() -> <<"AGENT_CORRELATION_INVALID">>.
conflict_code() -> <<"AGENT_CORRELATION_CONFLICT">>.
propagation_kind() -> <<"praxo/correlation">>.
propagation_version() -> <<"0.5.0">>.
mcp_meta_key() -> <<"praxo.correlation/0.5.0">>.
own_run_source() -> <<"praxo-core">>.

ref_types() ->
    [<<"scope">>, <<"correlation">>, <<"session">>, <<"process">>, <<"checkpoint">>,
     <<"run">>, <<"event">>, <<"namespace">>, <<"registryAgent">>, <<"principal">>,
     <<"instance">>, <<"policyEvaluation">>, <<"policyDecision">>, <<"approval">>,
     <<"grant">>, <<"humanDecision">>, <<"effect">>, <<"receipt">>, <<"operation">>,
     <<"twin">>, <<"assertion">>, <<"snapshot">>, <<"sandbox">>, <<"external">>].

causal_edges() ->
    #{
        <<"triggered-by">> => [<<"event">>, <<"operation">>, <<"process">>],
        <<"retry-of">> => [<<"run">>, <<"operation">>],
        <<"resume-of">> => [<<"run">>, <<"checkpoint">>],
        <<"compensates">> => [<<"effect">>, <<"operation">>],
        <<"authorized-by">> => [<<"policyDecision">>],
        <<"approved-by">> => [<<"approval">>],
        <<"human-decided-by">> => [<<"humanDecision">>],
        <<"evaluated-by">> => [<<"policyEvaluation">>],
        <<"observes">> => [<<"effect">>, <<"receipt">>, <<"assertion">>],
        <<"links-run">> => [<<"run">>]
    }.

ref_fields() ->
    [
        {<<"scopeRef">>, [<<"scope">>]},
        {<<"correlationRef">>, [<<"correlation">>]},
        {<<"sessionRef">>, [<<"session">>]},
        {<<"processRef">>, [<<"process">>]},
        {<<"checkpointRef">>, [<<"checkpoint">>]}
    ].

snapshot_fields() ->
    [<<"runId">>, <<"rootRunId">>, <<"parentRunId">>, <<"actionId">>, <<"attemptId">>,
     <<"sessionId">>, <<"scopeRef">>, <<"correlationRef">>, <<"sessionRef">>,
     <<"processRef">>, <<"checkpointRef">>, <<"domainRefs">>, <<"causalLinks">>].

snapshot_string_fields() ->
    [<<"runId">>, <<"rootRunId">>, <<"parentRunId">>, <<"actionId">>, <<"attemptId">>,
     <<"sessionId">>].

max_snapshot_bytes() -> 4096.
max_envelope_bytes() -> 4096.
max_domain_refs() -> 32.
max_causal_links() -> 16.
max_worker_domain_refs() -> 8.
max_propagation_links() -> 8.
max_tracestate_bytes() -> 512.
max_tracestate_members() -> 32.

effect_certainties() -> [<<"not-started">>, <<"proven-no-effect">>, <<"committed">>, <<"unknown">>].
world_state_kinds() -> [<<"observed">>, <<"reported">>, <<"derived">>, <<"inferred">>, <<"predicted">>, <<"simulated">>].
world_basis_statuses() -> [<<"ready">>, <<"stale">>, <<"unknown">>, <<"conflicted">>].
real_basis_kinds() -> [<<"observed">>, <<"reported">>, <<"derived">>].

invalid(Detail) ->
    erlang:error({praxo_correlation_error, invalid_code(), Detail}).

conflict(Detail) ->
    erlang:error({praxo_correlation_error, conflict_code(), Detail}).

has_control(Value) when is_binary(Value) ->
    has_control_bytes(Value);
has_control(_) ->
    false.

has_control_bytes(<<>>) -> false;
has_control_bytes(<<C, Rest/binary>>) when C < 32; C =:= 127 ->
    _ = Rest,
    true;
has_control_bytes(<<_, Rest/binary>>) ->
    has_control_bytes(Rest).

trimmed(Value) when is_binary(Value) ->
    string:trim(Value) =:= Value;
trimmed(_) ->
    false.

char_length(Value) ->
    case unicode:characters_to_list(Value) of
        List when is_list(List) -> length(List);
        _ -> byte_size(Value)
    end.

regex_match(Value, Pattern) ->
    re:run(Value, Pattern, [{capture, none}]) =:= match.

valid_id(Value) ->
    case is_binary(Value) andalso Value =/= <<>> andalso trimmed(Value) of
        false -> invalid(<<"id must be a non-empty trimmed string">>);
        true ->
            case char_length(Value) > 128 orelse has_control(Value) of
                true -> invalid(<<"id exceeds length or contains control characters">>);
                false ->
                    case regex_match(Value, <<"\\A[A-Za-z0-9._:-]{1,128}\\z">>) of
                        true -> Value;
                        false -> invalid(<<"id format rejected">>)
                    end
            end
    end.

valid_session_id(Value) ->
    Invalid = not is_binary(Value) orelse Value =:= <<>> orelse
        char_length(Value) > 128 orelse not trimmed(Value) orelse has_control(Value),
    case Invalid of
        true -> invalid(<<"sessionId invalid">>);
        false -> Value
    end.

validate_ref(Value) -> validate_ref(Value, all, false).
validate_ref(Value, Expected) -> validate_ref(Value, Expected, false).

validate_ref(Value, Expected, Untrusted) ->
    case is_map(Value) of
        false -> invalid(<<"ref must be an object">>);
        true ->
            AllowedKeys = [<<"source">>, <<"type">>, <<"id">>, <<"version">>, <<"verified">>],
            Unknown = [Key || Key <- maps:keys(Value), not lists:member(Key, AllowedKeys)],
            case Unknown of
                [_ | _] -> invalid(<<"ref contains unknown fields">>);
                [] -> validate_ref_fields(Value, Expected, Untrusted)
            end
    end.

validate_ref_fields(Value, Expected, Untrusted) ->
    Source = maps:get(<<"source">>, Value, undefined),
    Type = maps:get(<<"type">>, Value, undefined),
    Id = maps:get(<<"id">>, Value, undefined),
    SourceOk = is_binary(Source) andalso
        regex_match(Source, <<"\\A[a-z0-9][a-z0-9._-]{0,63}\\z">>),
    case SourceOk of
        false -> invalid(<<"ref source invalid">>);
        true -> ok
    end,
    TypeOk = is_binary(Type) andalso lists:member(Type, ref_types()) andalso
        regex_match(Type, <<"\\A[a-z][a-zA-Z0-9]{0,63}\\z">>),
    case TypeOk of
        false -> invalid(<<"ref type not in frozen enum">>);
        true -> ok
    end,
    TypeAllowed = Expected =:= all orelse lists:member(Type, Expected),
    case TypeAllowed of
        false -> invalid(<<"ref type not allowed for this field or edge">>);
        true -> ok
    end,
    IdOk = is_binary(Id) andalso Id =/= <<>> andalso trimmed(Id) andalso
        char_length(Id) =< 256 andalso not has_control(Id),
    case IdOk of
        false -> invalid(<<"ref id invalid">>);
        true -> ok
    end,
    Base = #{<<"source">> => Source, <<"type">> => Type, <<"id">> => Id},
    WithVersion = case maps:is_key(<<"version">>, Value) of
        false -> Base;
        true ->
            Version = maps:get(<<"version">>, Value),
            VersionOk = is_binary(Version) andalso Version =/= <<>> andalso
                char_length(Version) =< 64 andalso not has_control(Version),
            case VersionOk of
                false -> invalid(<<"ref version invalid">>);
                true -> Base#{<<"version">> => Version}
            end
    end,
    Verified = case maps:is_key(<<"verified">>, Value) of
        false -> false;
        true ->
            Item = maps:get(<<"verified">>, Value),
            case is_boolean(Item) of
                true -> Item;
                false -> invalid(<<"ref verified must be a boolean">>)
            end
    end,
    Effective = case Untrusted of true -> false; false -> Verified end,
    WithVersion#{<<"verified">> => Effective}.

project_ref(Map) when is_map(Map) ->
    Base = #{
        <<"source">> => maps:get(<<"source">>, Map),
        <<"type">> => maps:get(<<"type">>, Map),
        <<"id">> => maps:get(<<"id">>, Map)
    },
    case maps:is_key(<<"version">>, Map) of
        true -> Base#{<<"version">> => maps:get(<<"version">>, Map)};
        false -> Base
    end;
project_ref(_) ->
    invalid(<<"ref must be an object">>).

validate_link(Value) -> validate_link(Value, false).

validate_link(Value, Untrusted) ->
    Exact = is_map(Value) andalso maps:size(Value) =:= 2 andalso
        maps:is_key(<<"type">>, Value) andalso maps:is_key(<<"target">>, Value),
    case Exact of
        false -> invalid(<<"causal link must have exactly type and target">>);
        true ->
            Type = maps:get(<<"type">>, Value),
            Edges = causal_edges(),
            case is_binary(Type) andalso maps:is_key(Type, Edges) of
                false -> invalid(<<"causal edge type not in frozen enum">>);
                true ->
                    Target = validate_ref(maps:get(<<"target">>, Value), maps:get(Type, Edges), Untrusted),
                    #{<<"type">> => Type, <<"target">> => Target}
            end
    end.

ref_key(Ref) ->
    {maps:get(<<"source">>, Ref), maps:get(<<"type">>, Ref), maps:get(<<"id">>, Ref),
     maps:get(<<"version">>, Ref, undefined)}.

link_key(Link) ->
    {maps:get(<<"type">>, Link), ref_key(maps:get(<<"target">>, Link))}.

validate_snapshot(Value) -> validate_snapshot(Value, false).

validate_snapshot(Value, Untrusted) ->
    case is_map(Value) of
        false -> invalid(<<"snapshot must be an object">>);
        true -> validate_snapshot_map(Value, Untrusted)
    end.

validate_snapshot_map(Value, Untrusted) ->
    Fields = snapshot_fields(),
    Unknown = [Key || Key <- maps:keys(Value), not lists:member(Key, Fields)],
    case Unknown of
        [_ | _] -> invalid(<<"snapshot contains unknown fields">>);
        [] -> ok
    end,
    Result0 = lists:foldl(
        fun(Key, Acc) ->
            case maps:is_key(Key, Value) of
                false -> Acc;
                true ->
                    Item = maps:get(Key, Value),
                    Valid = case Key of
                        <<"sessionId">> -> valid_session_id(Item);
                        _ -> valid_id(Item)
                    end,
                    Acc#{Key => Valid}
            end
        end,
        #{},
        snapshot_string_fields()
    ),
    SelfParent = maps:is_key(<<"runId">>, Result0) andalso
        maps:is_key(<<"parentRunId">>, Result0) andalso
        maps:get(<<"runId">>, Result0) =:= maps:get(<<"parentRunId">>, Result0),
    case SelfParent of
        true -> invalid(<<"run cannot be its own parent">>);
        false -> ok
    end,
    Result1 = lists:foldl(
        fun({Key, AllowedTypes}, Acc) ->
            case maps:is_key(Key, Value) of
                false -> Acc;
                true ->
                    Item = maps:get(Key, Value),
                    case Item =:= null orelse Item =:= undefined of
                        true -> invalid(<<Key/binary, " must be omitted when absent, not null">>);
                        false -> Acc#{Key => validate_ref(Item, AllowedTypes, Untrusted)}
                    end
            end
        end,
        Result0,
        ref_fields()
    ),
    Result2 = add_domain_refs(Result1, Value, Untrusted),
    Result3 = add_causal_links(Result2, Value, Untrusted),
    case byte_len(Result3) > max_snapshot_bytes() of
        true -> invalid(<<"snapshot exceeds byte budget">>);
        false -> Result3
    end.

add_domain_refs(Result, Value, Untrusted) ->
    case maps:is_key(<<"domainRefs">>, Value) of
        false -> Result;
        true ->
            Raw = maps:get(<<"domainRefs">>, Value),
            case is_list(Raw) andalso length(Raw) =< max_domain_refs() of
                false -> invalid(<<"domainRefs exceeds limit">>);
                true ->
                    {_Seen, Ordered} = lists:foldl(
                        fun(Item, {Seen, Acc}) ->
                            Ref = validate_ref(Item, all, Untrusted),
                            Key = ref_key(Ref),
                            case maps:is_key(Key, Seen) of
                                true -> {Seen, Acc};
                                false -> {Seen#{Key => true}, Acc ++ [Ref]}
                            end
                        end,
                        {#{}, []},
                        Raw
                    ),
                    case Ordered of
                        [] -> Result;
                        _ -> Result#{<<"domainRefs">> => Ordered}
                    end
            end
    end.

add_causal_links(Result, Value, Untrusted) ->
    case maps:is_key(<<"causalLinks">>, Value) of
        false -> Result;
        true ->
            Raw = maps:get(<<"causalLinks">>, Value),
            case is_list(Raw) andalso length(Raw) =< max_causal_links() of
                false -> invalid(<<"causalLinks exceeds limit">>);
                true ->
                    {_Seen, Ordered} = lists:foldl(
                        fun(Item, {Seen, Acc}) ->
                            Link = validate_link(Item, Untrusted),
                            Key = link_key(Link),
                            case maps:is_key(Key, Seen) of
                                true -> {Seen, Acc};
                                false -> {Seen#{Key => true}, Acc ++ [Link]}
                            end
                        end,
                        {#{}, []},
                        Raw
                    ),
                    case Ordered of
                        [] -> Result;
                        _ -> Result#{<<"causalLinks">> => Ordered}
                    end
            end
    end.

deep_copy(Value) when is_map(Value) ->
    maps:from_list([{K, deep_copy(V)} || {K, V} <- maps:to_list(Value)]);
deep_copy(Value) when is_list(Value) ->
    [deep_copy(V) || V <- Value];
deep_copy(Value) -> Value.

canonical_json(Value) ->
    iolist_to_binary(encode_canonical(Value)).

byte_len(Value) when is_binary(Value) -> byte_size(Value);
byte_len(Value) -> byte_size(canonical_json(Value)).

encode_canonical(null) -> <<"null">>;
encode_canonical(undefined) -> <<"null">>;
encode_canonical(true) -> <<"true">>;
encode_canonical(false) -> <<"false">>;
encode_canonical(Value) when is_integer(Value) -> integer_to_binary(Value);
encode_canonical(Value) when is_float(Value) ->
    iolist_to_binary(io_lib:format("~p", [Value]));
encode_canonical(Value) when is_binary(Value) ->
    [<<"\"">>, escape_binary(Value), <<"\"">>];
encode_canonical(Value) when is_atom(Value) ->
    encode_canonical(atom_to_binary(Value, utf8));
encode_canonical(Value) when is_list(Value) ->
    Parts = lists:join(<<",">>, [encode_canonical(Item) || Item <- Value]),
    [<<"[">>, Parts, <<"]">>];
encode_canonical(Value) when is_map(Value) ->
    Pairs = lists:sort([
        {key_binary(Key), Item}
        || {Key, Item} <- maps:to_list(Value)
    ]),
    Parts = lists:join(
        <<",">>,
        [
            [<<"\"">>, escape_binary(Key), <<"\":">>, encode_canonical(Item)]
            || {Key, Item} <- Pairs
        ]
    ),
    [<<"{">>, Parts, <<"}">>].

key_binary(Key) when is_binary(Key) -> Key;
key_binary(Key) when is_atom(Key) -> atom_to_binary(Key, utf8);
key_binary(Key) -> iolist_to_binary(io_lib:format("~p", [Key])).

escape_binary(Value) ->
    escape_bytes(Value).

escape_bytes(<<>>) -> [];
escape_bytes(<<C, Rest/binary>>) ->
    Part = case C of
        34 -> <<"\\\"">>;
        92 -> <<"\\\\">>;
        8 -> <<"\\b">>;
        12 -> <<"\\f">>;
        10 -> <<"\\n">>;
        13 -> <<"\\r">>;
        9 -> <<"\\t">>;
        _ when C < 32 ->
            io_lib:format("\\u~4.16.0b", [C]);
        _ ->
            <<C>>
    end,
    [Part | escape_bytes(Rest)].
