-module(praxo_jsonschema).
-export([validate/2]).

validate(Schema, Data) ->
    validate_shape(Schema, 0),
    visit(Schema, Data, <<"$">>, []).

validate_shape(null, _Depth) -> ok;
validate_shape(_Schema, Depth) when Depth > 64 ->
    erlang:error({invalid_schema, <<"schema nesting exceeds capacity">>});
validate_shape(Schema, Depth) when is_map(Schema) ->
    lists:foreach(fun(Key) -> validate_string_key(Schema, Key) end,
        [<<"type">>, <<"pattern">>, <<"description">>]),
    validate_properties(Schema, Depth),
    validate_items(Schema, Depth),
    validate_required(Schema),
    validate_enum_shape(Schema),
    lists:foreach(fun(Key) -> validate_length_key(Schema, Key) end,
        [<<"minLength">>, <<"maxLength">>]),
    lists:foreach(fun(Key) -> validate_bound_key(Schema, Key) end,
        [<<"minimum">>, <<"maximum">>]),
    ok;
validate_shape(_Schema, _Depth) ->
    erlang:error({invalid_schema, <<"schema must be an object">>}).

validate_string_key(Schema, Key) ->
    case maps:find(Key, Schema) of
        error -> ok;
        {ok, null} -> ok;
        {ok, Value} when is_binary(Value) -> ok;
        {ok, _} -> erlang:error({invalid_schema, <<"invalid schema string">>})
    end.

validate_properties(Schema, Depth) ->
    case maps:find(<<"properties">>, Schema) of
        error -> ok;
        {ok, null} -> ok;
        {ok, Properties} when is_map(Properties) ->
            maps:foreach(fun(_Name, Child) ->
                case Child of
                    null -> ok;
                    Map when is_map(Map) -> validate_shape(Map, Depth + 1);
                    _ -> erlang:error({invalid_schema, <<"invalid schema property">>})
                end
            end, Properties);
        {ok, _} -> erlang:error({invalid_schema, <<"invalid schema properties">>})
    end.

validate_items(Schema, Depth) ->
    case maps:find(<<"items">>, Schema) of
        error -> ok;
        {ok, null} -> ok;
        {ok, Items} when is_map(Items) -> validate_shape(Items, Depth + 1);
        {ok, _} -> erlang:error({invalid_schema, <<"invalid schema items">>})
    end.

validate_required(Schema) ->
    case maps:find(<<"required">>, Schema) of
        error -> ok;
        {ok, null} -> ok;
        {ok, Values} when is_list(Values) ->
            lists:foreach(fun(Item) ->
                case is_binary(Item) of
                    true -> ok;
                    false -> erlang:error({invalid_schema, <<"invalid schema required">>})
                end
            end, Values);
        {ok, _} -> erlang:error({invalid_schema, <<"invalid schema required">>})
    end.

validate_enum_shape(Schema) ->
    case maps:find(<<"enum">>, Schema) of
        error -> ok;
        {ok, null} -> ok;
        {ok, Values} when is_list(Values) -> ok;
        {ok, _} -> erlang:error({invalid_schema, <<"invalid schema enum">>})
    end.

validate_length_key(Schema, Key) ->
    case maps:find(Key, Schema) of
        error -> ok;
        {ok, null} -> ok;
        {ok, Value} when is_integer(Value) -> ok;
        {ok, Value} when is_float(Value), Value == trunc(Value) -> ok;
        {ok, _} -> erlang:error({invalid_schema, <<"invalid schema length">>})
    end.

validate_bound_key(Schema, Key) ->
    case maps:find(Key, Schema) of
        error -> ok;
        {ok, null} -> ok;
        {ok, Value} when is_number(Value) -> ok;
        {ok, _} -> erlang:error({invalid_schema, <<"invalid schema bound">>})
    end.

visit(Schema, Data, Path, Errors) when is_map(Schema) ->
    Kind = praxo_util:default(praxo_json:get_string(Schema, <<"type">>), <<>>),
    case praxo_json:is_null(Data) of
        true ->
            case Kind of
                <<>> -> check_enum(Schema, Data, Path, Errors);
                _ -> add(Errors, Path, <<"expected ", Kind/binary, ", got null">>)
            end;
        false ->
            case Kind of
                <<"object">> ->
                    Errors1 = visit_object(Schema, Data, Path, Errors),
                    case is_map(Data) of
                        true -> check_enum(Schema, Data, Path, Errors1);
                        false -> Errors1
                    end;
                <<"array">> ->
                    Errors1 = visit_array(Schema, Data, Path, Errors),
                    case is_list(Data) of
                        true -> check_enum(Schema, Data, Path, Errors1);
                        false -> Errors1
                    end;
                <<"string">> -> visit_string(Schema, Data, Path, Errors);
                <<"number">> -> visit_number(Schema, Kind, Data, Path, Errors);
                <<"integer">> -> visit_number(Schema, Kind, Data, Path, Errors);
                <<"boolean">> -> visit_boolean(Schema, Data, Path, Errors);
                <<>> -> check_enum(Schema, Data, Path, Errors);
                _ -> Errors
            end
    end;
visit(_, _, _, Errors) ->
    Errors.

visit_object(Schema, Data, Path, Errors) ->
    case is_map(Data) of
        false ->
            add(Errors, Path, <<"expected object">>);
        true ->
            Errors1 = lists:foldl(
                fun(Name, Acc) ->
                    case is_binary(Name) andalso not maps:is_key(Name, Data) of
                        true -> add(Acc, <<Path/binary, ".", Name/binary>>, <<"required field missing">>);
                        false -> Acc
                    end
                end,
                Errors,
                praxo_json:get_array(Schema, <<"required">>)
            ),
            Properties = praxo_json:get_object(Schema, <<"properties">>),
            maps:fold(
                fun(Name, Child, Acc) ->
                    case maps:is_key(Name, Data) andalso is_map(Child) of
                        true ->
                            visit(Child, maps:get(Name, Data), <<Path/binary, ".", Name/binary>>, Acc);
                        false ->
                            Acc
                    end
                end,
                Errors1,
                Properties
            )
    end.

visit_array(Schema, Data, Path, Errors) ->
    case is_list(Data) of
        false ->
            add(Errors, Path, <<"expected array">>);
        true ->
            case praxo_json:get(Schema, <<"items">>) of
                Items when is_map(Items) ->
                    {_, Result} = lists:foldl(
                        fun(Value, {Index, Acc}) ->
                            {
                                Index + 1,
                                visit(
                                    Items,
                                    Value,
                                    <<Path/binary, "[", (integer_to_binary(Index))/binary, "]">>,
                                    Acc
                                )
                            }
                        end,
                        {0, Errors},
                        Data
                    ),
                    Result;
                _ ->
                    Errors
            end
    end.

visit_string(Schema, Data, Path, Errors) ->
    case is_binary(Data) of
        false ->
            add(Errors, Path, <<"expected string">>);
        true ->
            Length = codepoint_length(Data),
            Minimum = praxo_json:get_int(Schema, <<"minLength">>, 0),
            Maximum = praxo_json:get_int(Schema, <<"maxLength">>, 0),
            Errors1 =
                case Minimum > 0 andalso Length < Minimum of
                    true ->
                        add(
                            Errors,
                            Path,
                            <<"min length ",
                                (integer_to_binary(Minimum))/binary,
                                ", got ",
                                (integer_to_binary(Length))/binary>>
                        );
                    false ->
                        Errors
                end,
            Errors2 =
                case Maximum > 0 andalso Length > Maximum of
                    true ->
                        add(
                            Errors1,
                            Path,
                            <<"max length ",
                                (integer_to_binary(Maximum))/binary,
                                ", got ",
                                (integer_to_binary(Length))/binary>>
                        );
                    false ->
                        Errors1
                end,
            Errors3 =
                case praxo_json:get_string(Schema, <<"pattern">>) of
                    undefined ->
                        Errors2;
                    Pattern ->
                        case praxo_portable_pattern:match(Pattern, Data) of
                            {ok, true} ->
                                Errors2;
                            {ok, false} ->
                                add(Errors2, Path, <<"pattern '", Pattern/binary, "' not matched">>);
                            {error, _} ->
                                add(Errors2, Path, <<"invalid pattern '", Pattern/binary, "'">>)
                        end
                end,
            check_enum(Schema, Data, Path, Errors3)
    end.

visit_number(Schema, Kind, Data, Path, Errors) ->
    case is_integer(Data) orelse is_float(Data) of
        false ->
            add(Errors, Path, <<"expected number">>);
        true ->
            case Kind == <<"integer">> andalso is_float(Data) andalso Data /= trunc(Data) of
                true ->
                    add(
                        Errors,
                        Path,
                        <<"expected integer, got ", (float_to_binary(Data))/binary>>
                    );
                false ->
                    Errors1 = check_enum(Schema, Data, Path, Errors),
                    Errors2 =
                        case praxo_json:get(Schema, <<"minimum">>) of
                            Minimum when is_integer(Minimum); is_float(Minimum) ->
                                case Minimum /= 0 andalso Data < Minimum of
                                    true -> add(Errors1, Path, <<"value below minimum">>);
                                    false -> Errors1
                                end;
                            _ ->
                                Errors1
                        end,
                    case praxo_json:get(Schema, <<"maximum">>) of
                        Maximum when is_integer(Maximum); is_float(Maximum) ->
                            case Maximum /= 0 andalso Data > Maximum of
                                true -> add(Errors2, Path, <<"value above maximum">>);
                                false -> Errors2
                            end;
                        _ ->
                            Errors2
                    end
            end
    end.

visit_boolean(Schema, Data, Path, Errors) ->
    case is_boolean(Data) of
        false -> add(Errors, Path, <<"expected boolean">>);
        true -> check_enum(Schema, Data, Path, Errors)
    end.

check_enum(Schema, Data, Path, Errors) ->
    Values = praxo_json:get_array(Schema, <<"enum">>),
    case Values of
        [] ->
            Errors;
        _ ->
            case lists:any(fun(Value) -> praxo_json:equals(Value, Data) end, Values) of
                true -> Errors;
                false -> add(Errors, Path, <<"value not in enum">>)
            end
    end.

add(Errors, Path, Message) ->
    Errors ++ [#{path => Path, message => Message}].

codepoint_length(Value) ->
    case unicode:characters_to_list(Value) of
        List when is_list(List) -> length(List);
        _ -> byte_size(Value)
    end.
