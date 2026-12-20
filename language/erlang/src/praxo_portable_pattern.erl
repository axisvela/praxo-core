-module(praxo_portable_pattern).
-export([match/2]).

max_repeat() -> 1000.
max_depth() -> 32.
max_overlap() -> 3.

compile_translation(Pattern) when is_binary(Pattern) ->
    try
        Chars = case unicode:characters_to_list(Pattern) of
            List when is_list(List) -> List;
            _ -> invalid()
        end,
        State0 = #{
            chars => list_to_tuple(Chars),
            len => length(Chars),
            index => 0,
            out => [],
            stack => [new_group()],
            last => undefined
        },
        State = run(State0),
        St = flush_atom(State),
        case length(maps:get(stack, St)) of
            1 ->
                {ok, iolist_to_binary(lists:reverse(maps:get(out, St)))};
            _ ->
                {error, invalid_pattern}
        end
    catch
        throw:invalid_pattern ->
            {error, invalid_pattern};
        error:_ ->
            {error, invalid_pattern}
    end.

match(Pattern, Text) when is_binary(Pattern), is_binary(Text) ->
    case compile_translation(Pattern) of
        {ok, Translated} ->
            case re:compile(Translated, [unicode]) of
                {ok, Regex} ->
                    case re:run(Text, Regex, [{capture, none}]) of
                        match -> {ok, true};
                        nomatch -> {ok, false};
                        {error, _} -> {error, invalid_pattern}
                    end;
                {error, _} ->
                    {error, invalid_pattern}
            end;
        {error, Reason} ->
            {error, Reason}
    end.

invalid() -> throw(invalid_pattern).

empty_charset() -> {[], false}.

single_charset(Cp) when Cp < 256 -> {[Cp], false};
single_charset(_Cp) -> {[], true}.

predicate_charset(Chars, Negated) ->
    Codes = ordsets:from_list([C || C <- unicode:characters_to_list(Chars), C < 256]),
    Final = case Negated of
        true -> ordsets:subtract(lists:seq(0, 255), Codes);
        false -> Codes
    end,
    {Final, Negated =:= true}.

dot_charset() -> {lists:delete(10, lists:seq(0, 255)), true}.

union_charset({Left, NLeft}, {Right, NRight}) ->
    {ordsets:union(Left, Right), NLeft orelse NRight}.

overlaps_charset({Left, NLeft}, {Right, NRight}) ->
    (NLeft andalso NRight) orelse
        lists:any(fun(C) -> ordsets:is_element(C, Right) end, Left).

add_range_charset({_Codes, _NonAscii}, Low, High) when High < Low ->
    invalid();
add_range_charset({Codes, NonAscii}, Low, High) ->
    Added = case Low < 256 of
        true -> lists:seq(Low, min(High, 255));
        false -> []
    end,
    {ordsets:union(Codes, Added), NonAscii orelse High >= 256}.

negate_charset({Codes, _NonAscii}) ->
    {ordsets:subtract(lists:seq(0, 255), Codes), true}.

new_atom(Charset) ->
    #{
        charset => Charset,
        first => Charset,
        nullable => false,
        has_variable => false,
        inner_overlap => false,
        ambiguous => false,
        active => none,
        overlap_count => 0,
        group => false
    }.

new_group() ->
    Empty = empty_charset(),
    #{
        first => Empty,
        branch_first => Empty,
        all_chars => Empty,
        nullable => true,
        any_nullable => false,
        has_alternation => false,
        ambiguous => false,
        has_variable => false,
        inner_overlap => false,
        active => Empty,
        overlap_count => 0
    }.

note_branch_first(State, Chars) ->
    case maps:get(nullable, State) of
        false -> State;
        true ->
            Ambiguous = maps:get(ambiguous, State) orelse
                (maps:get(has_alternation, State) andalso
                    overlaps_charset(maps:get(first, State), Chars)),
            State#{
                ambiguous => Ambiguous,
                branch_first => union_charset(maps:get(branch_first, State), Chars)
            }
    end.

end_branch(State) ->
    AnyNullable = maps:get(nullable, State) orelse maps:get(any_nullable, State),
    State#{
        any_nullable => AnyNullable,
        first => union_charset(maps:get(first, State), maps:get(branch_first, State))
    }.

add_unquantified(State0, Atom) ->
    State1 = note_branch_first(State0, maps:get(first, Atom)),
    State2 = State1#{
        all_chars => union_charset(maps:get(all_chars, State1), maps:get(charset, Atom)),
        has_variable => maps:get(has_variable, State1) orelse maps:get(has_variable, Atom)
    },
    State3 = case maps:get(active, Atom) of
        none -> State2;
        AtomActive ->
            Active0 = maps:get(active, State2),
            {Active1, Count1} =
                case (not maps:get(nullable, Atom)) andalso
                     (not overlaps_charset(Active0, maps:get(first, Atom))) of
                    true ->
                        {AtomActive, maps:get(overlap_count, Atom)};
                    false ->
                        case overlaps_charset(Active0, AtomActive) of
                            true ->
                                {union_charset(Active0, AtomActive),
                                    max(maps:get(overlap_count, State2),
                                        maps:get(overlap_count, Atom))};
                            false ->
                                {AtomActive, maps:get(overlap_count, Atom)}
                        end
                end,
            case Count1 > max_overlap() of
                true -> invalid();
                false -> State2#{active => Active1, overlap_count => Count1}
            end
    end,
    State3#{nullable => maps:get(nullable, Atom)}.

add_variable(State0, Atom) ->
    case maps:get(group, Atom) of
        true ->
            case maps:get(nullable, Atom) of
                true -> invalid();
                false -> ok
            end,
            case maps:get(has_variable, Atom) andalso maps:get(inner_overlap, Atom) of
                true -> invalid();
                false -> ok
            end,
            case maps:get(ambiguous, Atom) of
                true -> invalid();
                false -> ok
            end;
        false -> ok
    end,
    Chars = case maps:get(group, Atom) andalso maps:get(has_variable, Atom) of
        true -> maps:get(first, Atom);
        false -> maps:get(charset, Atom)
    end,
    State1 = note_branch_first(State0, Chars),
    State2 = State1#{
        all_chars => union_charset(maps:get(all_chars, State1), maps:get(charset, Atom)),
        has_variable => true,
        inner_overlap => maps:get(inner_overlap, State1) orelse
            overlaps_charset(maps:get(branch_first, State1), Chars)
    },
    State3 = case maps:get(group, Atom) andalso maps:get(has_variable, Atom)
             andalso (not overlaps_charset(maps:get(active, State2), Chars)) of
        true -> State2#{active => empty_charset(), overlap_count => 0};
        false -> State2
    end,
    {Active, Count} = case overlaps_charset(maps:get(active, State3), Chars) of
        true ->
            {union_charset(maps:get(active, State3), Chars),
                maps:get(overlap_count, State3) + 1};
        false ->
            {Chars, 1}
    end,
    case Count > max_overlap() of
        true -> invalid();
        false -> State3#{active => Active, overlap_count => Count, nullable => false}
    end.

finish_group(State) ->
    Ended = end_branch(State),
    (new_atom(maps:get(all_chars, Ended)))#{
        first => maps:get(first, Ended),
        nullable => maps:get(any_nullable, Ended),
        has_variable => maps:get(has_variable, Ended),
        inner_overlap => maps:get(inner_overlap, Ended),
        ambiguous => maps:get(ambiguous, Ended),
        active => maps:get(active, Ended),
        overlap_count => maps:get(overlap_count, Ended),
        group => true
    }.

at(State, Index) ->
    Chars = maps:get(chars, State),
    Len = maps:get(len, State),
    case Index >= 0 andalso Index < Len of
        true -> element(Index + 1, Chars);
        false -> undefined
    end.

emit(State, Text) ->
    State#{out => [Text | maps:get(out, State)]}.

advance(State, Next) -> State#{index => Next}.

update_top(State, Fun) ->
    [Top | Rest] = maps:get(stack, State),
    State#{stack => [Fun(Top) | Rest]}.

flush_atom(State = #{last := undefined}) -> State;
flush_atom(State = #{last := {NodeInfo}}) ->
    %% Translation output is emitted directly; only metadata is tracked.
    State1 = update_top(State, fun(G) -> add_unquantified(G, NodeInfo) end),
    State1#{last => undefined}.

run(State = #{index := Index, len := Len}) when Index >= Len ->
    flush_atom(State);
run(State) ->
    step(State).

step(State) ->
    Cp = maps:get(index, State),
    Ch = at(State, Cp),
    case Ch of
        92 -> % backslash
            S0 = flush_atom(State),
            {Text, Next, Charset, _Single, Boundary} =
                translate_escape(S0, Cp, false),
            S1 = emit(S0, Text),
            S2 = advance(S1, Next),
            Info = (new_atom(Charset))#{nullable => Boundary},
            run(S2#{last => {Info}});
        91 -> % [
            S0 = flush_atom(State),
            {Text, Next, Charset} = translate_class(S0, Cp),
            S1 = emit(S0, Text),
            S2 = advance(S1, Next),
            run(S2#{last => {new_atom(Charset)}});
        40 -> % (
            S0 = flush_atom(State),
            case length(maps:get(stack, S0)) >= max_depth() of
                true -> invalid();
                false -> ok
            end,
            {Text, Next} =
                case at(S0, Cp + 1) of
                    63 ->
                        case at(S0, Cp + 2) of
                            58 -> {<<"(?:">>, Cp + 3};
                            _ -> invalid()
                        end;
                    _ -> {<<"(">>, Cp + 1}
                end,
            S1 = emit(S0, Text),
            S2 = advance(S1, Next),
            run(S2#{stack => [new_group() | maps:get(stack, S2)]});
        41 -> % )
            case length(maps:get(stack, State)) == 1 of
                true -> invalid();
                false -> ok
            end,
            S0 = flush_atom(State),
            [Top | Rest] = maps:get(stack, S0),
            Finished = finish_group(Top),
            S1 = emit(S0, <<")">>),
            S2 = advance(S1#{stack => Rest}, Cp + 1),
            run(S2#{last => {Finished}});
        124 -> % |
            S0 = flush_atom(State),
            S1 = update_top(S0, fun(G0) ->
                G1 = end_branch(G0),
                G2 = G1#{has_alternation => true},
                G3 = case maps:get(nullable, G2) of
                    true -> G2#{ambiguous => true};
                    false -> G2
                end,
                G3#{
                    branch_first => empty_charset(),
                    nullable => true,
                    active => empty_charset(),
                    overlap_count => 0
                }
            end),
            S2 = emit(S1, <<"|">>),
            run(advance(S2, Cp + 1));
        Q when Q =:= 42; Q =:= 43; Q =:= 63 ->
            Atom = case maps:get(last, State) of
                undefined -> invalid();
                {Info} -> Info
            end,
            S0 = emit(State, unicode:characters_to_binary([Q])),
            S1 = advance(S0, Cp + 1),
            S2 = consume_lazy(S1, maps:get(index, S1)),
            S3 = S2#{last => undefined},
            S4 = case Q of
                63 ->
                    update_top(S3, fun(G) ->
                        add_unquantified(G, Atom#{nullable => true})
                    end);
                _ ->
                    update_top(S3, fun(G) -> add_variable(G, Atom) end)
            end,
            run(S4);
        123 -> % {
            Atom = case maps:get(last, State) of
                undefined -> invalid();
                {Info} -> Info
            end,
            {Text, Next, Minimum, Maximum} = translate_quantifier(State, Cp),
            S0 = emit(State, Text),
            S1 = advance(S0, Next),
            S2 = consume_lazy(S1, maps:get(index, S1)),
            S3 = S2#{last => undefined},
            S4 = case Maximum of
                undefined ->
                    update_top(S3, fun(G) -> add_variable(G, Atom) end);
                Max when Max =< 1 ->
                    Updated = case Minimum of
                        0 -> Atom#{nullable => true};
                        _ -> Atom
                    end,
                    update_top(S3, fun(G) -> add_unquantified(G, Updated) end);
                _ ->
                    update_top(S3, fun(G) -> add_variable(G, Atom) end)
            end,
            run(S4);
        94 -> % ^
            S0 = flush_atom(State),
            S1 = emit(S0, <<"\\A">>),
            run(advance(S1, Cp + 1));
        36 -> % $
            S0 = flush_atom(State),
            S1 = emit(S0, <<"\\z">>),
            run(advance(S1, Cp + 1));
        46 -> % .
            S0 = flush_atom(State),
            S1 = emit(S0, <<"[^\\n]">>),
            S2 = advance(S1, Cp + 1),
            Info = new_atom(dot_charset()),
            run(S2#{last => {Info}});
        93 -> invalid();
        _ ->
            S0 = flush_atom(State),
            S1 = emit(S0, unicode:characters_to_binary([Ch])),
            S2 = advance(S1, Cp + 1),
            Info = new_atom(single_charset(Ch)),
            run(S2#{last => {Info}})
    end.

consume_lazy(State, Index) ->
    case at(State, Index) of
        63 -> advance(State, Index + 1);
        43 -> invalid();
        _ -> State
    end.

ascii_digit(Cp) -> Cp >= $0 andalso Cp =< $9.

is_escape_alnum(Cp) when Cp =< 127 ->
    ascii_digit(Cp) orelse (Cp >= $A andalso Cp =< $Z) orelse
        (Cp >= $a andalso Cp =< $z);
is_escape_alnum(Cp) ->
    (Cp >= 16#00C0 andalso Cp =< 16#02FF) orelse
        (Cp >= 16#0370 andalso Cp =< 16#1FFF) orelse
        (Cp >= 16#2C00 andalso Cp =< 16#2FFF) orelse
        (Cp >= 16#3040 andalso Cp =< 16#30FF) orelse
        (Cp >= 16#3400 andalso Cp =< 16#9FFF) orelse
        (Cp >= 16#AC00 andalso Cp =< 16#D7AF) orelse
        (Cp >= 16#F900 andalso Cp =< 16#FAFF) orelse
        (Cp >= 16#20000 andalso Cp =< 16#2FA1F).

hex_value(Cp) when Cp >= $0, Cp =< $9 -> Cp - $0;
hex_value(Cp) when Cp >= $a, Cp =< $f -> Cp - $a + 10;
hex_value(Cp) when Cp >= $A, Cp =< $F -> Cp - $A + 10;
hex_value(_) -> -1.

single_translation(Cp, Text, Next) ->
    {Text, Next, single_charset(Cp), Cp, false}.

translate_escape(State, Start, InClass) ->
    Next = at(State, Start + 1),
    case Next of
        undefined -> invalid();
        100 -> % d
            {case InClass of true -> <<"0-9">>; false -> <<"[0-9]">> end,
                Start + 2, predicate_charset(<<"0123456789">>, false), none, false};
        68 -> % D
            case InClass of true -> invalid(); false -> ok end,
            {<<"[^0-9]">>, Start + 2,
                predicate_charset(<<"0123456789">>, true), none, false};
        119 -> % w
            Word = <<"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_">>,
            {case InClass of true -> <<"A-Za-z0-9_">>; false -> <<"[A-Za-z0-9_]">> end,
                Start + 2, predicate_charset(Word, false), none, false};
        87 -> % W
            case InClass of true -> invalid(); false -> ok end,
            Word = <<"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_">>,
            {<<"[^A-Za-z0-9_]">>, Start + 2,
                predicate_charset(Word, true), none, false};
        115 -> % s
            Space = <<" \t\n\f\r">>,
            {case InClass of true -> <<" \\t\\n\\f\\r">>; false -> <<"[ \\t\\n\\f\\r]">> end,
                Start + 2, predicate_charset(Space, false), none, false};
        83 -> % S
            case InClass of true -> invalid(); false -> ok end,
            Space = <<" \t\n\f\r">>,
            {<<"[^ \\t\\n\\f\\r]">>, Start + 2,
                predicate_charset(Space, true), none, false};
        98 -> % b
            case InClass of true -> invalid(); false -> ok end,
            {<<"(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))">>,
                Start + 2, empty_charset(), none, true};
        66 -> % B
            case InClass of true -> invalid(); false -> ok end,
            {<<"(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))">>,
                Start + 2, empty_charset(), none, true};
        110 -> single_translation(10, <<"\\n">>, Start + 2);
        114 -> single_translation(13, <<"\\r">>, Start + 2);
        116 -> single_translation(9, <<"\\t">>, Start + 2);
        102 -> single_translation(12, <<"\\f">>, Start + 2);
        120 -> % x
            C1 = at(State, Start + 2),
            C2 = at(State, Start + 3),
            case C1 =:= undefined orelse C2 =:= undefined of
                true -> invalid();
                false -> ok
            end,
            H = hex_value(C1),
            L = hex_value(C2),
            case H < 0 orelse L < 0 of
                true -> invalid();
                false -> ok
            end,
            Value = (H bsl 4) bor L,
            Text = <<$\\, $x, C1, C2>>,
            single_translation(Value, Text, Start + 4);
        _ ->
            case is_escape_alnum(Next) orelse Next =:= $_ of
                true -> invalid();
                false -> ok
            end,
            ClassPunct = lists:member(Next, [91, 93, 92, 94, 45]),
            OutsidePunct = lists:member(Next, [46, 91, 93, 123, 125, 40, 41, 42, 43, 63, 94, 36, 124, 92]),
            Text = case InClass of
                true ->
                    case ClassPunct of
                        true -> <<$\\, Next/utf8>>;
                        false -> unicode:characters_to_binary([Next])
                    end;
                false ->
                    case OutsidePunct of
                        true -> <<$\\, Next/utf8>>;
                        false -> unicode:characters_to_binary([Next])
                    end
            end,
            single_translation(Next, Text, Start + 2)
    end.

translate_class(State, Start) ->
    Cursor0 = Start + 1,
    Negated = at(State, Cursor0) =:= $^,
    Cursor1 = case Negated of true -> Cursor0 + 1; false -> Cursor0 end,
    Parts0 = [<<"[">>],
    Parts1 = case Negated of true -> [<<"^">> | Parts0]; false -> Parts0 end,
    class_loop(State, Cursor1, Negated, Parts1, false, empty_charset(), none).

class_loop(State, Cursor, Negated, Parts, Content, Accumulated, Previous) ->
    Ch = at(State, Cursor),
    case Ch of
        undefined -> invalid();
        93 -> % ]
            case Content of
                false -> invalid();
                true -> ok
            end,
            Text = iolist_to_binary(lists:reverse([<<"]">> | Parts])),
            Final = case Negated of
                true -> negate_charset(Accumulated);
                false -> Accumulated
            end,
            {Text, Cursor + 1, Final};
        45 -> % -
            case (Previous =/= none) andalso (at(State, Cursor + 1) =/= undefined)
                 andalso (at(State, Cursor + 1) =/= $]) of
                true ->
                    NextCh = at(State, Cursor + 1),
                    {High, HighText, NewCursor} =
                        case NextCh of
                            92 ->
                                {EscText, EscNext, _EscCharset, EscSingle, _Boundary} =
                                    translate_escape(State, Cursor + 1, true),
                                case EscSingle of
                                    none -> invalid();
                                    _ -> ok
                                end,
                                {EscSingle, EscText, EscNext};
                            _ ->
                                {NextCh, unicode:characters_to_binary([NextCh]), Cursor + 2}
                        end,
                    {_PrevText, _PrevCharset, PrevSingle} = Previous,
                    case PrevSingle of
                        none -> invalid();
                        _ -> ok
                    end,
                    case High < PrevSingle of
                        true -> invalid();
                        false -> ok
                    end,
                    NewAccumulated = add_range_charset(Accumulated, PrevSingle, High),
                    class_loop(State, NewCursor, Negated,
                        [HighText, <<"-">> | Parts], true, NewAccumulated, none);
                false ->
                    {Text, NewCharset, NewCursor} = class_atom(State, Cursor),
                    class_loop(State, NewCursor, Negated,
                        [Text | Parts], true,
                        union_charset(Accumulated, NewCharset),
                        {Text, NewCharset, Ch})
            end;
        _ ->
            {Text, NewCharset, NewCursor, NewSingle} =
                case Ch of
                    92 ->
                        {EscText, EscNext, EscCharset, EscSingle, _Boundary} =
                            translate_escape(State, Cursor, true),
                        {EscText, EscCharset, EscNext, EscSingle};
                    _ ->
                        {unicode:characters_to_binary([Ch]),
                            single_charset(Ch), Cursor + 1, Ch}
                end,
            class_loop(State, NewCursor, Negated,
                [Text | Parts], true,
                union_charset(Accumulated, NewCharset),
                {Text, NewCharset, NewSingle})
    end.

class_atom(State, Cursor) ->
    Ch = at(State, Cursor),
    case Ch of
        92 ->
            {EscText, EscNext, EscCharset, _EscSingle, _Boundary} =
                translate_escape(State, Cursor + 1, true),
            {EscText, EscCharset, EscNext};
        _ ->
            {unicode:characters_to_binary([Ch]), single_charset(Ch), Cursor + 1}
    end.

parse_repeat(State, Start, Finish) ->
    parse_repeat_loop(State, Start, Finish, 0).

parse_repeat_loop(_State, Index, Finish, Acc) when Index >= Finish -> Acc;
parse_repeat_loop(State, Index, Finish, Acc) ->
    Cp = at(State, Index),
    Value = Acc * 10 + (Cp - $0),
    Capped = case Value > max_repeat() of true -> max_repeat() + 1; false -> Value end,
    parse_repeat_loop(State, Index + 1, Finish, Capped).

translate_quantifier(State, Start) ->
    Cursor0 = Start + 1,
    StartMin = Cursor0,
    Cursor1 = skip_digits(State, Cursor0),
    case Cursor1 == StartMin of true -> invalid(); false -> ok end,
    Minimum = parse_repeat(State, StartMin, Cursor1),
    {Cursor2, Maximum} =
        case at(State, Cursor1) of
            $, ->
                C0 = Cursor1 + 1,
                StartMax = C0,
                C1 = skip_digits(State, C0),
                case C1 > StartMax of
                    true -> {C1, parse_repeat(State, StartMax, C1)};
                    false -> {C1, undefined}
                end;
            _ -> {Cursor1, Minimum}
        end,
    case at(State, Cursor2) of
        $} -> ok;
        _ -> invalid()
    end,
    case Minimum > max_repeat() orelse
         (Maximum =/= undefined andalso Maximum > max_repeat()) of
        true -> invalid();
        false -> ok
    end,
    case Maximum =/= undefined andalso Maximum < Minimum of
        true -> invalid();
        false -> ok
    end,
    Text = unicode:characters_to_binary([
        at(State, I) || I <- lists:seq(Start, Cursor2)
    ]),
    {Text, Cursor2 + 1, Minimum, Maximum}.

skip_digits(State, Index) ->
    case at(State, Index) of
        Cp when Cp =/= undefined ->
            case ascii_digit(Cp) of
                true -> skip_digits(State, Index + 1);
                false -> Index
            end;
        undefined -> Index
    end.
