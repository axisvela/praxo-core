-module(praxo_correlation_observation).

-export([
    validate_traceparent/1,
    format_traceparent/3,
    validate_tracestate/1,
    encode_observation/5,
    decode_observation/1
]).

-define(TRACEPARENT_RE, <<"\\A00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})\\z">>).
-define(TRACESTATE_KEY_RE,
    <<"\\A(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})\\z">>).
-define(TRACESTATE_VALUE_RE, <<"\\A[\\x20-\\x2B\\x2D-\\x3C\\x3E-\\x7E]+\\z">>).
validate_traceparent(Value) ->
    case is_binary(Value) andalso byte_size(Value) =< 55 of
        false -> praxo_correlation_model:invalid(
            <<"traceparent must be a string of at most 55 characters">>);
        true ->
            case re:run(Value, ?TRACEPARENT_RE, [{capture, all_but_first, binary}]) of
                {match, [TraceId, SpanId, Flags]} ->
                    case zero_hex(TraceId) of
                        true -> praxo_correlation_model:invalid(
                            <<"traceparent trace-id must not be all zero">>);
                        false -> ok
                    end,
                    case zero_hex(SpanId) of
                        true -> praxo_correlation_model:invalid(
                            <<"traceparent parent-id must not be all zero">>);
                        false -> ok
                    end,
                    FlagValue = binary_to_integer(Flags, 16),
                    Sampled = (FlagValue band 1) =:= 1,
                    #{
                        <<"version">> => <<"00">>,
                        <<"traceId">> => TraceId,
                        <<"spanId">> => SpanId,
                        <<"flags">> => Flags,
                        <<"sampled">> => Sampled
                    };
                nomatch ->
                    praxo_correlation_model:invalid(
                        <<"traceparent must be strict lowercase version 00">>)
            end
    end.

format_traceparent(TraceId, SpanId, FlagsRaw) ->
    Flags = case FlagsRaw of
        undefined -> <<"01">>;
        null -> <<"01">>;
        _ -> FlagsRaw
    end,
    TraceOk = is_binary(TraceId) andalso
        re:run(TraceId, <<"\\A[0-9a-f]{32}\\z">>, [{capture, none}]) =:= match andalso
        not zero_hex(TraceId),
    case TraceOk of
        false -> praxo_correlation_model:invalid(<<"trace-id must be 32 lowercase hex characters">>);
        true -> ok
    end,
    SpanOk = is_binary(SpanId) andalso
        re:run(SpanId, <<"\\A[0-9a-f]{16}\\z">>, [{capture, none}]) =:= match andalso
        not zero_hex(SpanId),
    case SpanOk of
        false -> praxo_correlation_model:invalid(<<"span-id must be 16 lowercase hex characters">>);
        true -> ok
    end,
    FlagsOk = is_binary(Flags) andalso
        re:run(Flags, <<"\\A[0-9a-f]{2}\\z">>, [{capture, none}]) =:= match,
    case FlagsOk of
        false -> praxo_correlation_model:invalid(<<"trace flags must be 2 lowercase hex characters">>);
        true -> ok
    end,
    Value = <<"00-", TraceId/binary, "-", SpanId/binary, "-", Flags/binary>>,
    validate_traceparent(Value),
    Value.

validate_tracestate(Value) ->
    case absent(Value) of
        true -> [];
        false -> validate_tracestate_binary(Value)
    end.

validate_tracestate_binary(Value) ->
    case is_binary(Value) of
        false -> praxo_correlation_model:invalid(<<"tracestate must be a string">>);
        true -> ok
    end,
    case praxo_correlation_model:has_control(Value) of
        true -> praxo_correlation_model:invalid(<<"tracestate contains control characters">>);
        false -> ok
    end,
    case byte_size(Value) > praxo_correlation_model:max_tracestate_bytes() of
        true -> praxo_correlation_model:invalid(<<"tracestate exceeds byte limit">>);
        false -> ok
    end,
    case string:trim(Value) of
        <<>> -> praxo_correlation_model:invalid(<<"tracestate must not be empty when present">>);
        _ -> ok
    end,
    Members = binary:split(Value, <<",">>, [global]),
    case length(Members) > praxo_correlation_model:max_tracestate_members() of
        true -> praxo_correlation_model:invalid(<<"tracestate exceeds member limit">>);
        false -> parse_tracestate_members(Members, #{}, [])
    end.

parse_tracestate_members([], _Seen, Acc) ->
    lists:reverse(Acc);
parse_tracestate_members([Member | Rest], Seen, Acc) ->
    Text = string:trim(Member),
    case binary:match(Text, <<"=">>) of
        nomatch -> praxo_correlation_model:invalid(<<"tracestate member missing '='">>);
        {Pos, 1} ->
            Key = binary:part(Text, 0, Pos),
            Val = binary:part(Text, Pos + 1, byte_size(Text) - Pos - 1),
            KeyOk = re:run(Key, ?TRACESTATE_KEY_RE, [{capture, none}]) =:= match,
            case KeyOk of
                false -> praxo_correlation_model:invalid(<<"tracestate key invalid">>);
                true -> ok
            end,
            case maps:is_key(Key, Seen) of
                true -> praxo_correlation_model:invalid(<<"duplicate tracestate key">>);
                false -> ok
            end,
            ValueOk = Val =/= <<>> andalso
                re:run(Val, ?TRACESTATE_VALUE_RE, [{capture, none}]) =:= match andalso
                binary:first(Val) =/= 32 andalso
                binary:last(Val) =/= 32,
            case ValueOk of
                false -> praxo_correlation_model:invalid(<<"tracestate value invalid">>);
                true ->
                    parse_tracestate_members(
                        Rest,
                        Seen#{Key => true},
                        [#{<<"key">> => Key, <<"value">> => Val} | Acc]
                    )
            end
    end.

encode_observation(TraceIdIn, SpanIdIn, FlagsIn, Tracestate, TraceParent) ->
    {TraceId, SpanId, Flags} = case absent(TraceParent) of
        false ->
            Parsed = validate_traceparent(TraceParent),
            case not absent(TraceIdIn) orelse not absent(SpanIdIn) of
                true -> praxo_correlation_model:invalid(
                    <<"provide traceparent or trace_id/span_id, not both">>);
                false -> ok
            end,
            {
                maps:get(<<"traceId">>, Parsed),
                maps:get(<<"spanId">>, Parsed),
                maps:get(<<"flags">>, Parsed)
            };
        true ->
            EffectiveFlags = case absent(FlagsIn) of
                true -> <<"01">>;
                false -> FlagsIn
            end,
            {TraceIdIn, SpanIdIn, EffectiveFlags}
    end,
    TraceParentValue = format_traceparent(TraceId, SpanId, Flags),
    Headers0 = #{<<"traceparent">> => TraceParentValue},
    case absent(Tracestate) of
        true -> Headers0;
        false ->
            ParsedState = validate_tracestate(Tracestate),
            case ParsedState of
                [] -> Headers0;
                _ ->
                    Normalized = join_state(ParsedState),
                    Headers0#{<<"tracestate">> => Normalized}
            end
    end.

join_state(Members) ->
    iolist_to_binary(lists:join(<<",">>, [
        <<(maps:get(<<"key">>, Item))/binary, "=", (maps:get(<<"value">>, Item))/binary>>
        || Item <- Members
    ])).

decode_observation(Headers) ->
    case is_map(Headers) of
        false -> praxo_correlation_model:invalid(<<"headers must be an object">>);
        true -> ok
    end,
    Lowered = maps:fold(
        fun(Key, Value, Acc) ->
            case is_binary(Key) andalso is_binary(Value) of
                false -> praxo_correlation_model:invalid(
                    <<"header names and values must be strings">>);
                true -> ok
            end,
            case praxo_correlation_model:has_control(Value) of
                true -> praxo_correlation_model:invalid(
                    <<"header value contains control characters">>);
                false -> Acc#{string:lowercase(Key) => Value}
            end
        end,
        #{},
        Headers
    ),
    case maps:is_key(<<"traceparent">>, Lowered) of
        false -> praxo_correlation_model:invalid(<<"traceparent header is required">>);
        true -> ok
    end,
    Parsed = validate_traceparent(maps:get(<<"traceparent">>, Lowered)),
    Tracestate = case maps:is_key(<<"tracestate">>, Lowered) of
        false -> null;
        true ->
            ParsedState = validate_tracestate(maps:get(<<"tracestate">>, Lowered)),
            case ParsedState of
                [] -> null;
                _ -> join_state(ParsedState)
            end
    end,
    #{
        <<"traceId">> => maps:get(<<"traceId">>, Parsed),
        <<"spanId">> => maps:get(<<"spanId">>, Parsed),
        <<"flags">> => maps:get(<<"flags">>, Parsed),
        <<"sampled">> => maps:get(<<"sampled">>, Parsed),
        <<"tracestate">> => Tracestate
    }.

absent(undefined) -> true;
absent(null) -> true;
absent(nil) -> true;
absent(_) -> false.

zero_hex(Value) when is_binary(Value) ->
    lists:all(fun(C) -> C =:= $0 end, binary_to_list(Value)).
