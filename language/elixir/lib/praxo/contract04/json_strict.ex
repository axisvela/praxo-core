defmodule Praxo.Contract04.JsonParseError do
  defexception [:code, :message]

  @impl true
  def message(%__MODULE__{message: message, code: code}) do
    message || code || "invalid JSON"
  end
end

defmodule Praxo.Contract04.JsonStrict do
  @moduledoc "Strict bounded UTF-8 JSON parser rejecting duplicate keys and non-finite numbers."

  alias Praxo.Contract04.JsonParseError

  @max_bytes 1_048_576
  @max_depth 64
  @number_re ~r/\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/

  defp parse_bytes(raw) when is_binary(raw) do
    cond do
      byte_size(raw) > @max_bytes ->
        {:error, "CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit"}

      not String.valid?(raw) ->
        {:error, "CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8"}

      true ->
        parse_valid(raw)
    end
  end

  defp parse_bytes(_),
    do: {:error, "CONFIG_JSON_INVALID", "configuration input must be bytes or string"}

  def parse_document(raw) do
    case parse_bytes(raw) do
      {:ok, value} when is_map(value) -> {:ok, value}
      {:ok, _} -> {:error, "CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object"}
      {:error, code, message} -> {:error, code, message}
    end
  end

  defp parse_valid(raw) do
    try do
      {value, rest} = parse_value(raw, 0)
      rest = skip_ws(rest)

      if rest != "" do
        fail("CONFIG_JSON_TRAILING", "trailing data after JSON value")
      end

      {:ok, value}
    rescue
      error in JsonParseError ->
        {:error, error.code, error.message}

      _ in [ArgumentError, ArithmeticError] ->
        {:error, "CONFIG_JSON_INVALID", "invalid JSON value"}
    end
  end

  defp fail(code, message), do: raise(JsonParseError, code: code, message: message)

  defp invalid(message \\ "configuration is not valid JSON"),
    do: fail("CONFIG_JSON_INVALID", message)

  defp skip_ws(<<ch, rest::binary>>) when ch in [0x20, 0x09, 0x0A, 0x0D], do: skip_ws(rest)
  defp skip_ws(bin), do: bin

  defp parse_value(bin, depth) do
    if depth > @max_depth, do: fail("CONFIG_JSON_TOO_DEEP", "maximum nesting exceeded")
    bin = skip_ws(bin)

    case bin do
      <<"{", rest::binary>> -> parse_object(rest, depth + 1, %{}, MapSet.new())
      <<"[", rest::binary>> -> parse_array(rest, depth + 1, [])
      <<?\", _::binary>> -> parse_string(bin)
      <<"true", rest::binary>> -> {true, rest}
      <<"false", rest::binary>> -> {false, rest}
      <<"null", rest::binary>> -> {nil, rest}
      _ -> parse_number(bin)
    end
  end

  defp parse_object(bin, depth, acc, seen) do
    case skip_ws(bin) do
      <<"}", rest::binary>> -> {acc, rest}
      rest -> parse_object_members(rest, depth, acc, seen)
    end
  end

  defp parse_object_members(bin, depth, acc, seen) do
    bin = skip_ws(bin)

    unless match?(<<?\", _::binary>>, bin) do
      invalid("object key must be a string")
    end

    {key, after_key} = parse_string(bin)

    if MapSet.member?(seen, key) do
      fail("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON key")
    end

    case skip_ws(after_key) do
      <<":", after_colon::binary>> ->
        {value, after_value} = parse_value(after_colon, depth)
        next = skip_ws(after_value)
        acc = Map.put(acc, key, value)
        seen = MapSet.put(seen, key)

        case next do
          <<"}", rest::binary>> -> {acc, rest}
          <<",", rest::binary>> -> parse_object_members(rest, depth, acc, seen)
          _ -> invalid("expected ',' or '}' in object")
        end

      _ ->
        invalid("expected ':' after object key")
    end
  end

  defp parse_array(bin, depth, acc) do
    case skip_ws(bin) do
      <<"]", rest::binary>> -> {Enum.reverse(acc), rest}
      rest -> parse_array_items(rest, depth, acc)
    end
  end

  defp parse_array_items(bin, depth, acc) do
    {value, after_value} = parse_value(bin, depth)

    case skip_ws(after_value) do
      <<"]", rest::binary>> -> {Enum.reverse([value | acc]), rest}
      <<",", rest::binary>> -> parse_array_items(rest, depth, [value | acc])
      _ -> invalid("expected ',' or ']' in array")
    end
  end

  defp parse_number(bin) do
    case Regex.run(@number_re, bin) do
      [raw] ->
        rest = binary_part(bin, byte_size(raw), byte_size(bin) - byte_size(raw))
        {number_value(raw), rest}

      _ ->
        invalid()
    end
  end

  defp number_value(raw) do
    if String.contains?(raw, ".") or String.contains?(raw, "e") or String.contains?(raw, "E") do
      case Float.parse(raw) do
        {value, ""} when is_float(value) -> value
        _ -> invalid("non-finite or out-of-range numbers are not allowed")
      end
    else
      case Integer.parse(raw) do
        {value, ""} -> value
        _ -> invalid("invalid integer")
      end
    end
  end

  defp parse_string(<<?\", rest::binary>>), do: string_chars(rest, [])

  defp string_chars(<<?\", rest::binary>>, acc) do
    {IO.iodata_to_binary(Enum.reverse(acc)), rest}
  end

  defp string_chars(<<?\\, rest::binary>>, acc), do: escape_char(rest, acc)

  defp string_chars(<<ch, _::binary>>, _acc) when ch < 0x20 do
    invalid("unescaped control character in string")
  end

  defp string_chars(<<cp::utf8, rest::binary>>, acc), do: string_chars(rest, [<<cp::utf8>> | acc])
  defp string_chars(_, _acc), do: invalid("unterminated or invalid UTF-8 string")

  defp escape_char(<<?\", rest::binary>>, acc), do: string_chars(rest, ["\"" | acc])
  defp escape_char(<<?\\, rest::binary>>, acc), do: string_chars(rest, ["\\" | acc])
  defp escape_char(<<?/, rest::binary>>, acc), do: string_chars(rest, ["/" | acc])
  defp escape_char(<<?b, rest::binary>>, acc), do: string_chars(rest, ["\b" | acc])
  defp escape_char(<<?f, rest::binary>>, acc), do: string_chars(rest, ["\f" | acc])
  defp escape_char(<<?n, rest::binary>>, acc), do: string_chars(rest, ["\n" | acc])
  defp escape_char(<<?r, rest::binary>>, acc), do: string_chars(rest, ["\r" | acc])
  defp escape_char(<<?t, rest::binary>>, acc), do: string_chars(rest, ["\t" | acc])
  defp escape_char(<<?u, rest::binary>>, acc), do: unicode_escape(rest, acc)
  defp escape_char(_, _acc), do: invalid("invalid escape sequence")

  defp unicode_escape(<<hex::binary-size(4), rest::binary>>, acc) do
    unless Regex.match?(~r/\A[0-9a-fA-F]{4}\z/, hex), do: invalid("invalid unicode escape")

    case Integer.parse(hex, 16) do
      {code, ""} ->
        cond do
          code in 0xD800..0xDBFF ->
            surrogate_pair(rest, code, acc)

          code in 0xDC00..0xDFFF ->
            invalid("unpaired surrogate")

          true ->
            string_chars(rest, [<<code::utf8>> | acc])
        end

      _ ->
        invalid("invalid unicode escape")
    end
  end

  defp unicode_escape(_, _acc), do: invalid("invalid unicode escape")

  defp surrogate_pair(<<?\\, ?u, hex::binary-size(4), rest::binary>>, high, acc) do
    unless Regex.match?(~r/\A[0-9a-fA-F]{4}\z/, hex), do: invalid("invalid unicode escape")

    case Integer.parse(hex, 16) do
      {low, ""} when low in 0xDC00..0xDFFF ->
        code = 0x10000 + (high - 0xD800) * 0x400 + (low - 0xDC00)
        string_chars(rest, [<<code::utf8>> | acc])

      _ ->
        invalid("unpaired surrogate")
    end
  end

  defp surrogate_pair(_, _high, _acc), do: invalid("unpaired surrogate")
end
