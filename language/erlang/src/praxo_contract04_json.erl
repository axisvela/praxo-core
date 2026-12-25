-module(praxo_contract04_json).

-export([parse_document/1, parse/1]).

-define(MAX_BYTES, 1048576).
-define(MAX_DEPTH, 64).
-define(NUMBER_PATTERN, <<"^-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?">>).

parse_document(Raw) when is_binary(Raw) ->
    case parse_bytes(Raw) of
        {ok, Value} when is_map(Value) ->
            {ok, Value};
        {ok, _} ->
            {error, <<"CONFIG_JSON_NOT_OBJECT">>,
                <<"configuration must be a JSON object">>};
        {error, Code, Message} ->
            {error, Code, Message}
    end;
parse_document(_) ->
    {error, <<"CONFIG_JSON_INVALID">>,
        <<"configuration input must be bytes">>}.

parse(Raw) ->
    case parse_bytes(Raw) of
        {ok, Value} -> {ok, Value};
        {error, Code, _Message} -> {error, Code}
    end.

parse_bytes(Raw) when is_binary(Raw) ->
    case byte_size(Raw) > ?MAX_BYTES of
        true ->
            {error, <<"CONFIG_JSON_TOO_LARGE">>,
                <<"configuration exceeds the input limit">>};
        false ->
            case valid_utf8(Raw) of
                false ->
                    {error, <<"CONFIG_JSON_INVALID_UTF8">>,
                        <<"input is not valid UTF-8">>};
                true ->
                    try
                        {Value, Rest} = parse_value(skip_ws(Raw), 0),
                        case skip_ws(Rest) of
                            <<>> ->
                                {ok, Value};
                            _ ->
                                fail(<<"CONFIG_JSON_TRAILING">>,
                                    <<"trailing data after JSON value">>)
                        end
                    catch
                        throw:{json_error, Code, Message} ->
                            {error, Code, Message};
                        error:_ ->
                            {error, <<"CONFIG_JSON_INVALID">>,
                                <<"configuration is not valid JSON">>}
                    end
            end
    end;
parse_bytes(_) ->
    {error, <<"CONFIG_JSON_INVALID">>,
        <<"configuration input must be bytes">>}.

valid_utf8(Data) ->
    case unicode:characters_to_binary(Data, utf8, utf8) of
        Bin when is_binary(Bin) -> true;
        _ -> false
    end.

fail(Code, Message) ->
    throw({json_error, Code, Message}).

invalid() ->
    fail(<<"CONFIG_JSON_INVALID">>, <<"configuration is not valid JSON">>).

skip_ws(<<C, Rest/binary>>) when C =:= 32; C =:= 9; C =:= 10; C =:= 13 ->
    skip_ws(Rest);
skip_ws(Bin) ->
    Bin.

parse_value(_Bin, Depth) when Depth > ?MAX_DEPTH ->
    fail(<<"CONFIG_JSON_TOO_DEEP">>, <<"maximum nesting exceeded">>);
parse_value(Bin0, Depth) ->
    Bin = skip_ws(Bin0),
    case Bin of
        <<"{", Rest/binary>> ->
            parse_object(Rest, Depth + 1, #{});
        <<"[", Rest/binary>> ->
            parse_array(Rest, Depth + 1, []);
        <<"\"", _/binary>> ->
            parse_string(Bin);
        <<"true", Rest/binary>> ->
            {true, Rest};
        <<"false", Rest/binary>> ->
            {false, Rest};
        <<"null", Rest/binary>> ->
            {null, Rest};
        <<"-", _/binary>> ->
            parse_number(Bin);
        <<C, _/binary>> when C >= $0, C =< $9 ->
            parse_number(Bin);
        _ ->
            invalid()
    end.

parse_object(Bin0, Depth, Acc) ->
    Bin = skip_ws(Bin0),
    case Bin of
        <<"}", Rest/binary>> ->
            {Acc, Rest};
        _ ->
            parse_object_members(Bin, Depth, Acc)
    end.

parse_object_members(Bin0, Depth, Acc) ->
    Bin = skip_ws(Bin0),
    case Bin of
        <<"\"", _/binary>> ->
            {Key, AfterKey} = parse_string(Bin),
            case maps:is_key(Key, Acc) of
                true ->
                    fail(<<"CONFIG_JSON_DUPLICATE_KEY">>,
                        <<"duplicate JSON object key">>);
                false ->
                    case skip_ws(AfterKey) of
                        <<":", AfterColon/binary>> ->
                            {Value, AfterValue} = parse_value(AfterColon, Depth),
                            Next = skip_ws(AfterValue),
                            Acc1 = Acc#{Key => Value},
                            case Next of
                                <<"}", Rest/binary>> ->
                                    {Acc1, Rest};
                                <<",", Rest/binary>> ->
                                    parse_object_members(Rest, Depth, Acc1);
                                _ ->
                                    invalid()
                            end;
                        _ ->
                            invalid()
                    end
            end;
        _ ->
            invalid()
    end.

parse_array(Bin0, Depth, Acc) ->
    Bin = skip_ws(Bin0),
    case Bin of
        <<"]", Rest/binary>> ->
            {lists:reverse(Acc), Rest};
        _ ->
            parse_array_items(Bin, Depth, Acc)
    end.

parse_array_items(Bin, Depth, Acc) ->
    {Value, AfterValue} = parse_value(Bin, Depth),
    Next = skip_ws(AfterValue),
    case Next of
        <<"]", Rest/binary>> ->
            {lists:reverse([Value | Acc]), Rest};
        <<",", Rest/binary>> ->
            parse_array_items(Rest, Depth, [Value | Acc]);
        _ ->
            invalid()
    end.

parse_string(<<"\"", Rest/binary>>) ->
    string_chars(Rest, []);
parse_string(_) ->
    invalid().

string_chars(<<"\"", Rest/binary>>, Acc) ->
    {iolist_to_binary(lists:reverse(Acc)), Rest};
string_chars(<<"\\", Rest/binary>>, Acc) ->
    escape_char(Rest, Acc);
string_chars(<<C, _/binary>>, _Acc) when C < 16#20 ->
    invalid();
string_chars(<<Cp/utf8, Rest/binary>>, Acc) ->
    string_chars(Rest, [<<Cp/utf8>> | Acc]);
string_chars(_, _Acc) ->
    invalid().

escape_char(<<"\"", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<"\"">> | Acc]);
escape_char(<<"\\", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<"\\">> | Acc]);
escape_char(<<"/", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<"/">> | Acc]);
escape_char(<<"b", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<8>> | Acc]);
escape_char(<<"f", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<12>> | Acc]);
escape_char(<<"n", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<10>> | Acc]);
escape_char(<<"r", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<13>> | Acc]);
escape_char(<<"t", Rest/binary>>, Acc) ->
    string_chars(Rest, [<<9>> | Acc]);
escape_char(<<"u", Rest/binary>>, Acc) ->
    unicode_escape(Rest, Acc);
escape_char(_, _Acc) ->
    invalid().

unicode_escape(<<Hex:4/binary, Rest/binary>>, Acc) ->
    case hex4(Hex) of
        error ->
            invalid();
        {ok, High} when High >= 16#D800, High =< 16#DBFF ->
            case Rest of
                <<"\\u", LowHex:4/binary, Rest1/binary>> ->
                    case hex4(LowHex) of
                        {ok, Low} when Low >= 16#DC00, Low =< 16#DFFF ->
                            Code = 16#10000 + (High - 16#D800) * 16#400 +
                                (Low - 16#DC00),
                            string_chars(Rest1, [<<Code/utf8>> | Acc]);
                        _ ->
                            invalid()
                    end;
                _ ->
                    invalid()
            end;
        {ok, Low} when Low >= 16#DC00, Low =< 16#DFFF ->
            invalid();
        {ok, Code} ->
            string_chars(Rest, [<<Code/utf8>> | Acc])
    end;
unicode_escape(_, _Acc) ->
    invalid().

hex4(<<A, B, C, D>>) ->
    case {hex_digit(A), hex_digit(B), hex_digit(C), hex_digit(D)} of
        {error, _, _, _} -> error;
        {_, error, _, _} -> error;
        {_, _, error, _} -> error;
        {_, _, _, error} -> error;
        {H1, H2, H3, H4} -> {ok, H1 * 4096 + H2 * 256 + H3 * 16 + H4}
    end.

hex_digit(C) when C >= $0, C =< $9 -> C - $0;
hex_digit(C) when C >= $a, C =< $f -> C - $a + 10;
hex_digit(C) when C >= $A, C =< $F -> C - $A + 10;
hex_digit(_) -> error.

parse_number(Bin) ->
    case re:run(Bin, ?NUMBER_PATTERN, [{capture, [0], binary}]) of
        {match, [Raw]} ->
            Rest = binary:part(Bin, byte_size(Raw), byte_size(Bin) - byte_size(Raw)),
            {number_value(Raw), Rest};
        _ ->
            invalid()
    end.

number_value(Raw) ->
    case binary:match(Raw, [<<".">>, <<"e">>, <<"E">>]) of
        nomatch ->
            try binary_to_integer(Raw) catch error:badarg -> invalid() end;
        _ ->
            Normalized =
                case binary:match(Raw, <<".">>) of
                    nomatch ->
                        {Pos, _} = binary:match(Raw, [<<"e">>, <<"E">>]),
                        Prefix = binary:part(Raw, 0, Pos),
                        Tail = binary:part(Raw, Pos, byte_size(Raw) - Pos),
                        <<Prefix/binary, ".0", Tail/binary>>;
                    _ ->
                        Raw
                end,
            try binary_to_float(Normalized)
            catch
                error:badarg ->
                    fail(<<"CONFIG_JSON_INVALID">>,
                        <<"non-finite or out-of-range numbers are not allowed">>)
            end
    end.
