using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Praxo.Core;

internal static partial class PortableConfig
{
    private enum ScanStatus
    {
        Ok,
        Duplicate,
        Trailing,
    }

    private sealed class ScanContext
    {
        public bool Object { get; init; }

        public HashSet<string> Keys { get; } = new(StringComparer.Ordinal);

        public bool ExpectKey { get; set; }
    }

    private static bool HasNull(JsonNode? node)
    {
        if (node is null)
        {
            return true;
        }
        if (node is JsonObject obj)
        {
            return obj.Any(pair => HasNull(pair.Value));
        }
        if (node is JsonArray array)
        {
            return array.Any(HasNull);
        }
        return false;
    }

    private static bool TryString(JsonNode? node, out string value)
    {
        if (node is JsonValue jsonValue
            && jsonValue.GetValueKind() == JsonValueKind.String
            && jsonValue.TryGetValue<string>(out var text))
        {
            value = text;
            return true;
        }
        value = "";
        return false;
    }

    private static bool TryInt(JsonNode? node, out long value)
    {
        if (node is JsonValue jsonValue
            && jsonValue.GetValueKind() == JsonValueKind.Number
            && jsonValue.TryGetValue<long>(out var number))
        {
            value = number;
            return true;
        }
        value = 0;
        return false;
    }

    private static (JsonObject? Document, PortableDiagnostic? Error) Parse(byte[] data)
    {
        if (data.Length > MaxInputBytes)
        {
            return (null, ParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit"));
        }
        string text;
        try
        {
            text = StrictUtf8.GetString(data);
        }
        catch (DecoderFallbackException)
        {
            return (null, ParseError("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8"));
        }
        switch (Scan(text))
        {
            case ScanStatus.Duplicate:
                return (null, ParseError("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key"));
            case ScanStatus.Trailing:
                return (null, ParseError("CONFIG_JSON_TRAILING", "trailing data after the JSON object"));
        }
        JsonNode? node;
        try
        {
            node = JsonNode.Parse(text);
        }
        catch (JsonException)
        {
            return (null, ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON"));
        }
        if (node is not JsonObject document)
        {
            return (null, ParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object"));
        }
        return (document, null);
    }

    private static PortableDiagnostic ParseError(string code, string message) => new()
    {
        Stage = "parse",
        Code = code,
        Path = Array.Empty<string>(),
        Message = message,
    };

    private static ScanStatus Scan(string text)
    {
        var stack = new List<ScanContext>();
        var index = 0;
        var finished = false;
        while (index < text.Length)
        {
            var character = text[index];
            if (finished)
            {
                if (!char.IsWhiteSpace(character))
                {
                    return ScanStatus.Trailing;
                }
                index++;
                continue;
            }
            if (character == '"')
            {
                var start = index;
                var end = index + 1;
                while (end < text.Length)
                {
                    if (text[end] == '\\')
                    {
                        end += 2;
                        continue;
                    }
                    if (text[end] == '"')
                    {
                        break;
                    }
                    end++;
                }
                if (end >= text.Length)
                {
                    return ScanStatus.Ok;
                }
                string decoded;
                try
                {
                    decoded = JsonSerializer.Deserialize<string>(text.Substring(start, end - start + 1)) ?? "";
                }
                catch (JsonException)
                {
                    return ScanStatus.Ok;
                }
                index = end + 1;
                if (stack.Count > 0)
                {
                    var top = stack[^1];
                    if (top.Object && top.ExpectKey)
                    {
                        var next = index;
                        while (next < text.Length && char.IsWhiteSpace(text[next]))
                        {
                            next++;
                        }
                        if (next < text.Length && text[next] == ':')
                        {
                            if (!top.Keys.Add(decoded))
                            {
                                return ScanStatus.Duplicate;
                            }
                            top.ExpectKey = false;
                        }
                    }
                }
                continue;
            }
            if (character == '{')
            {
                stack.Add(new ScanContext { Object = true, ExpectKey = true });
            }
            else if (character == '[')
            {
                stack.Add(new ScanContext { Object = false });
            }
            else if (character == '}' || character == ']')
            {
                if (stack.Count > 0)
                {
                    stack.RemoveAt(stack.Count - 1);
                }
                if (stack.Count == 0)
                {
                    finished = true;
                }
            }
            else if (character == ',' && stack.Count > 0 && stack[^1].Object)
            {
                stack[^1].ExpectKey = true;
            }
            index++;
        }
        return ScanStatus.Ok;
    }
}
