defmodule Praxo.PortablePattern do
  alias Praxo.PortablePattern.{AtomInfo, CharSet, GroupState, Quantifier, Translation}

  @max_repeat 1000
  @max_depth 32
  @class_punctuation "[]\\^-"
  @outside_punctuation ".[]{}()*+?^$|\\"
  @word_chars "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_"
  @space_chars " \t\n\f\r"
  @word_boundary ~S"(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))"
  @non_word_boundary ~S"(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))"

  def compile(pattern) when is_binary(pattern) do
    try do
      source = translate(String.to_charlist(pattern))
      Regex.compile(source, "u")
    rescue
      ArgumentError -> {:error, :invalid_pattern}
    end
  end

  defp translate(codepoints) do
    state = %{
      chars: List.to_tuple(codepoints),
      index: 0,
      out: [],
      stack: [GroupState.new()],
      last: nil
    }

    state = run(state)

    if length(state.stack) != 1 do
      raise ArgumentError, "unbalanced '('"
    end

    state.out |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp at(chars, index)
       when is_tuple(chars) and index >= 0 and index < tuple_size(chars),
       do: elem(chars, index)

  defp at(_chars, _index), do: nil

  defp emit(state, text), do: %{state | out: [text | state.out]}
  defp advance(state, next), do: %{state | index: next}

  defp update_top(state, fun) do
    [top | rest] = state.stack
    %{state | stack: [fun.(top) | rest]}
  end

  defp flush_atom(%{last: nil} = state), do: state

  defp flush_atom(state) do
    atom = state.last
    state = update_top(state, &GroupState.add_unquantified(&1, atom))
    %{state | last: nil}
  end

  defp run(state) do
    if state.index >= tuple_size(state.chars) do
      flush_atom(state)
    else
      step(state)
    end
  end

  defp step(state) do
    ch = elem(state.chars, state.index)

    cond do
      ch == ?\\ ->
        state = flush_atom(state)
        escaped = translate_escape(state.chars, state.index, false)
        state = state |> emit(escaped.text) |> advance(escaped.next)
        info = %AtomInfo{charset: escaped.charset, first: escaped.charset, nullable: escaped.boundary}
        run(%{state | last: info})

      ch == ?[ ->
        state = flush_atom(state)
        translated = translate_class(state.chars, state.index)
        state = state |> emit(translated.text) |> advance(translated.next)
        run(%{state | last: %AtomInfo{charset: translated.charset, first: translated.charset}})

      ch == ?( ->
        state = flush_atom(state)
        if length(state.stack) >= @max_depth do
          raise ArgumentError, "group nesting exceeds 32"
        end

        chars = state.chars
        index = state.index

        state =
          cond do
            at(chars, index + 1) == ?? and at(chars, index + 2) == ?: ->
              state |> emit("(?:") |> advance(index + 3)

            at(chars, index + 1) == ?? ->
              raise ArgumentError, "unsupported regex syntax: '(?' construct"

            true ->
              state |> emit("(") |> advance(index + 1)
          end

        run(%{state | stack: [GroupState.new() | state.stack]})

      ch == ?) ->
        if length(state.stack) == 1 do
          raise ArgumentError, "unbalanced ')'"
        end

        state = flush_atom(state)
        [group | rest] = state.stack
        finished = GroupState.finish(group)
        state = %{state | stack: rest, last: finished} |> emit(")") |> advance(state.index + 1)
        run(state)

      ch == ?| ->
        state = flush_atom(state)

        state =
          update_top(state, fn group ->
            group = GroupState.end_branch(group)
            group = %{group | has_alternation: true}
            group = if group.nullable, do: %{group | ambiguous: true}, else: group

            %{
              group
              | branch_first: CharSet.empty(),
                nullable: true,
                active: CharSet.empty(),
                overlap_count: 0
            }
          end)

        state |> emit("|") |> advance(state.index + 1) |> run()

      ch == ?* or ch == ?+ or ch == ?? ->
        atom =
          case state.last do
            %AtomInfo{} = atom -> atom
            _ -> raise ArgumentError, "quantifier has no target"
          end

        state = state |> emit(<<ch::utf8>>) |> advance(state.index + 1)
        {suffix, next} = consume_lazy(state.chars, state.index)
        state = state |> emit(suffix) |> advance(next) |> Map.put(:last, nil)

        state =
          if ch == ?? do
            update_top(state, fn group ->
              GroupState.add_unquantified(group, %AtomInfo{atom | nullable: true})
            end)
          else
            update_top(state, &GroupState.add_variable(&1, atom))
          end

        run(state)

      ch == ?{ ->
        atom =
          case state.last do
            %AtomInfo{} = atom -> atom
            _ -> raise ArgumentError, "quantifier has no target"
          end

        quantifier = translate_quantifier(state.chars, state.index)
        state = state |> emit(quantifier.text) |> advance(quantifier.next)
        {suffix, next} = consume_lazy(state.chars, state.index)
        state = state |> emit(suffix) |> advance(next) |> Map.put(:last, nil)

        state =
          if quantifier.maximum != nil and quantifier.maximum <= 1 do
            updated =
              if quantifier.minimum == 0 do
                %AtomInfo{atom | nullable: true}
              else
                atom
              end

            update_top(state, &GroupState.add_unquantified(&1, updated))
          else
            update_top(state, &GroupState.add_variable(&1, atom))
          end

        run(state)

      ch == ?^ ->
        state = flush_atom(state)
        state |> emit(~S"\A") |> advance(state.index + 1) |> run()

      ch == ?$ ->
        state = flush_atom(state)
        state |> emit(~S"\z") |> advance(state.index + 1) |> run()

      ch == ?. ->
        state = flush_atom(state)
        state = state |> emit(~S"[^\n]") |> advance(state.index + 1)
        info = %AtomInfo{charset: CharSet.dot(), first: CharSet.dot()}
        run(%{state | last: info})

      ch == ?] ->
        raise ArgumentError, "unmatched ']'"

      true ->
        state = flush_atom(state)
        charset = CharSet.single(ch)
        state = state |> emit(<<ch::utf8>>) |> advance(state.index + 1)
        run(%{state | last: %AtomInfo{charset: charset, first: charset}})
    end
  end

  defp consume_lazy(chars, index) do
    case at(chars, index) do
      ?? -> {"?", index + 1}
      ?+ -> raise ArgumentError, "possessive quantifiers are unsupported"
      _ -> {"", index}
    end
  end

  defp translate_quantifier(chars, start) do
    size = tuple_size(chars)
    start_min = start + 1

    cursor =
      Enum.reduce_while(start_min..max(start_min, size - 1)//1, start_min, fn position, _acc ->
        if position < size and is_ascii_digit(at(chars, position)) do
          {:cont, position + 1}
        else
          {:halt, position}
        end
      end)

    if cursor == start_min do
      raise ArgumentError, "invalid '{' quantifier"
    end

    minimum = parse_repeat(chars, start_min, cursor)

    {cursor, maximum} =
      if at(chars, cursor) == ?, do
        cursor = cursor + 1
        start_max = cursor

        cursor =
          Enum.reduce_while(start_max..max(start_max, size - 1)//1, start_max, fn position, _acc ->
            if position < size and is_ascii_digit(at(chars, position)) do
              {:cont, position + 1}
            else
              {:halt, position}
            end
          end)

        value =
          if cursor > start_max do
            parse_repeat(chars, start_max, cursor)
          else
            nil
          end

        {cursor, value}
      else
        {cursor, minimum}
      end

    if at(chars, cursor) != ?} do
      raise ArgumentError, "unterminated '{' quantifier"
    end

    if minimum > @max_repeat or (maximum != nil and maximum > @max_repeat) do
      raise ArgumentError, "repeat count exceeds 1000"
    end

    if maximum != nil and maximum < minimum do
      raise ArgumentError, "invalid repeat range"
    end

    text =
      (start..cursor)
      |> Enum.map(&<<at(chars, &1)::utf8>>)
      |> IO.iodata_to_binary()

    %Quantifier{text: text, next: cursor + 1, minimum: minimum, maximum: maximum}
  end

  defp parse_repeat(chars, start, finish) do
    Enum.reduce(start..(finish - 1), 0, fn position, acc ->
      value = acc * 10 + (at(chars, position) - ?0)
      if value > @max_repeat, do: @max_repeat + 1, else: value
    end)
  end

  defp is_ascii_digit(nil), do: false
  defp is_ascii_digit(code), do: code >= ?0 and code <= ?9

  defp is_escape_alnum(code) do
    cond do
      code == nil -> false
      code < 128 -> is_ascii_digit(code) or (code >= ?A and code <= ?Z) or (code >= ?a and code <= ?z)
      true ->
        (code >= 0x00C0 and code <= 0x02FF) or
          (code >= 0x0370 and code <= 0x1FFF) or
          (code >= 0x2C00 and code <= 0x2FFF) or
          (code >= 0x3040 and code <= 0x30FF) or
          (code >= 0x3400 and code <= 0x9FFF) or
          (code >= 0xAC00 and code <= 0xD7AF) or
          (code >= 0xF900 and code <= 0xFAFF) or
          (code >= 0x20000 and code <= 0x2FA1F)
    end
  end

  defp hex_value(code) do
    cond do
      code >= ?0 and code <= ?9 -> code - ?0
      code >= ?a and code <= ?f -> code - ?a + 10
      code >= ?A and code <= ?F -> code - ?A + 10
      true -> -1
    end
  end

  defp translate_escape(chars, start, in_class) do
    next = at(chars, start + 1)
    if next == nil, do: raise(ArgumentError, "trailing backslash")

    cond do
      next == ?d ->
        %Translation{
          text: if(in_class, do: "0-9", else: "[0-9]"),
          next: start + 2,
          charset: CharSet.predicate("0123456789")
        }

      next == ?D ->
        if in_class, do: raise(ArgumentError, "unsupported negated shorthand inside class")

        %Translation{
          text: "[^0-9]",
          next: start + 2,
          charset: CharSet.predicate("0123456789", true)
        }

      next == ?w ->
        %Translation{
          text: if(in_class, do: "A-Za-z0-9_", else: "[A-Za-z0-9_]"),
          next: start + 2,
          charset: CharSet.predicate(@word_chars)
        }

      next == ?W ->
        if in_class, do: raise(ArgumentError, "unsupported negated shorthand inside class")

        %Translation{
          text: "[^A-Za-z0-9_]",
          next: start + 2,
          charset: CharSet.predicate(@word_chars, true)
        }

      next == ?s ->
        %Translation{
          text: if(in_class, do: " \\t\\n\\f\\r", else: "[ \\t\\n\\f\\r]"),
          next: start + 2,
          charset: CharSet.predicate(@space_chars)
        }

      next == ?S ->
        if in_class, do: raise(ArgumentError, "unsupported negated shorthand inside class")

        %Translation{
          text: "[^ \\t\\n\\f\\r]",
          next: start + 2,
          charset: CharSet.predicate(@space_chars, true)
        }

      next == ?b or next == ?B ->
        if in_class, do: raise(ArgumentError, "word boundary inside class unsupported")

        %Translation{
          text: if(next == ?b, do: @word_boundary, else: @non_word_boundary),
          next: start + 2,
          charset: CharSet.empty(),
          boundary: true
        }

      next == ?n ->
        %Translation{text: ~S"\n", next: start + 2, charset: CharSet.single(10), single: 10}

      next == ?r ->
        %Translation{text: ~S"\r", next: start + 2, charset: CharSet.single(13), single: 13}

      next == ?t ->
        %Translation{text: ~S"\t", next: start + 2, charset: CharSet.single(9), single: 9}

      next == ?f ->
        %Translation{text: ~S"\f", next: start + 2, charset: CharSet.single(12), single: 12}

      next == ?x ->
        if start + 4 > tuple_size(chars) do
          raise ArgumentError, "invalid hex escape"
        end

        high = hex_value(at(chars, start + 2))
        low = hex_value(at(chars, start + 3))

        if high < 0 or low < 0 do
          raise ArgumentError, "invalid hex escape"
        end

        value = Bitwise.bor(Bitwise.bsl(high, 4), low)
        text = "\\x" <> <<at(chars, start + 2)::utf8, at(chars, start + 3)::utf8>>

        %Translation{
          text: text,
          next: start + 4,
          charset: CharSet.single(value),
          single: value
        }

      is_escape_alnum(next) or next == ?_ ->
        raise ArgumentError, "unsupported regex escape"

      true ->
        char = <<next::utf8>>

        text =
          cond do
            in_class and String.contains?(@class_punctuation, char) -> "\\" <> char
            in_class -> char
            String.contains?(@outside_punctuation, char) -> "\\" <> char
            true -> char
          end

        %Translation{
          text: text,
          next: start + 2,
          charset: CharSet.single(next),
          single: next
        }
    end
  end

  defp translate_class(chars, start) do
    size = tuple_size(chars)
    cursor = start + 1
    negated = at(chars, cursor) == ?^
    cursor = if negated, do: cursor + 1, else: cursor

    parts = if negated, do: ["^", "["], else: ["["]

    class_loop(
      chars,
      size,
      cursor,
      negated,
      parts,
      false,
      CharSet.empty(),
      nil
    )
  end

  defp class_loop(_chars, _size, cursor, _negated, _parts, _content, _accumulated, _previous)
       when cursor < 0 do
    raise ArgumentError, "unterminated character class"
  end

  defp class_loop(chars, size, cursor, negated, parts, content, accumulated, previous) do
    if cursor >= size do
      raise ArgumentError, "unterminated character class"
    end

    ch = at(chars, cursor)

    cond do
      ch == ?] ->
        if not content, do: raise(ArgumentError, "empty character class")
        accumulated = if negated, do: CharSet.negate(accumulated), else: accumulated
        text = ["]" | parts] |> Enum.reverse() |> IO.iodata_to_binary()

        %Translation{
          text: text,
          next: cursor + 1,
          charset: accumulated
        }

      ch == ?- and previous != nil and cursor + 1 < size and at(chars, cursor + 1) != ?] ->
        next_ch = at(chars, cursor + 1)

        {high, high_text, cursor} =
          if next_ch == ?\\ do
            escaped = translate_escape(chars, cursor + 1, true)
            if escaped.single == nil, do: raise(ArgumentError, "unsupported character class range")
            {escaped.single, escaped.text, escaped.next}
          else
            {next_ch, <<next_ch::utf8>>, cursor + 2}
          end

        if previous.single == nil do
          raise ArgumentError, "unsupported character class range"
        end

        low = previous.single
        if high < low, do: raise(ArgumentError, "invalid character class range")

        accumulated = CharSet.add_range(accumulated, low, high)
        parts = [high_text, "-" | parts]

        class_loop(chars, size, cursor, negated, parts, true, accumulated, nil)

      true ->
        {atom, cursor} =
          cond do
            ch == ?\\ ->
              escaped = translate_escape(chars, cursor, true)
              {escaped, escaped.next}

            ch == ?[ ->
              atom = %Translation{
                text: "\\[",
                next: cursor + 1,
                charset: CharSet.single(?[),
                single: ?[
              }

              {atom, cursor + 1}

            true ->
              atom = %Translation{
                text: <<ch::utf8>>,
                next: cursor + 1,
                charset: CharSet.single(ch),
                single: ch
              }

              {atom, cursor + 1}
          end

        class_loop(
          chars,
          size,
          cursor,
          negated,
          [atom.text | parts],
          true,
          CharSet.union(accumulated, atom.charset),
          atom
        )
    end
  end
end
