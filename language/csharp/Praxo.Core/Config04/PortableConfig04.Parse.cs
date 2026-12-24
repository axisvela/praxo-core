using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Praxo.Core.Config04;

public static partial class PortableConfig04
{
    private const long MaxPortableInt = 2147483647;
    private const int MaxInputBytes = 1 << 20;
    private const int MaxJsonDepth = 64;

    private static readonly UTF8Encoding StrictUtf8 = new(false, true);

    private static (JsonObject? Document, ConfigDiagnostic04? Error) Parse(byte[]? data)
    {
        if (data == null)
        {
            return (null, ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON"));
        }
        if (data.Length > MaxInputBytes)
        {
            return (null, ParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit"));
        }
        try
        {
            StrictUtf8.GetString(data);
        }
        catch (DecoderFallbackException)
        {
            return (null, ParseError("CONFIG_JSON_INVALID_UTF8", "configuration is not valid UTF-8"));
        }

        var scanError = ScanJson(data, out var rootObject);
        if (scanError != null)
        {
            return (null, scanError);
        }
        if (!rootObject)
        {
            return (null, ParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object"));
        }

        JsonNode? node;
        try
        {
            node = JsonNode.Parse(data, documentOptions: new JsonDocumentOptions
            {
                AllowTrailingCommas = false,
                CommentHandling = JsonCommentHandling.Disallow,
                MaxDepth = MaxJsonDepth,
            });
        }
        catch (JsonException)
        {
            return (null, ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON"));
        }
        if (node is not JsonObject document)
        {
            return (null, ParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object"));
        }
        if (HasNonFinite(document))
        {
            return (null, ParseError("CONFIG_JSON_INVALID", "non-finite numbers are not allowed"));
        }
        return (document, null);
    }

    private static ConfigDiagnostic04? ScanJson(byte[] data, out bool rootObject)
    {
        rootObject = false;
        var stack = new Stack<HashSet<string>?>();
        var rootStarted = false;
        var rootComplete = false;
        var reader = new Utf8JsonReader(data, new JsonReaderOptions
        {
            AllowTrailingCommas = false,
            CommentHandling = JsonCommentHandling.Disallow,
            MaxDepth = MaxJsonDepth,
        });
        try
        {
            while (true)
            {
                bool read;
                try
                {
                    read = reader.Read();
                }
                catch (JsonException)
                {
                    return ParseError(
                        rootComplete ? "CONFIG_JSON_TRAILING" : "CONFIG_JSON_INVALID",
                        rootComplete ? "trailing data after the JSON object" : "configuration is not valid JSON");
                }
                if (!read)
                {
                    break;
                }
                if (rootComplete)
                {
                    return ParseError("CONFIG_JSON_TRAILING", "trailing data after the JSON object");
                }
                var type = reader.TokenType;
                if (!rootStarted)
                {
                    rootStarted = true;
                    if (type != JsonTokenType.StartObject)
                    {
                        return ParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object");
                    }
                    rootObject = true;
                    stack.Push(new HashSet<string>(StringComparer.Ordinal));
                    continue;
                }
                switch (type)
                {
                    case JsonTokenType.StartObject:
                        if (stack.Count >= MaxJsonDepth)
                        {
                            return ParseError("CONFIG_JSON_INVALID", "configuration exceeds the nesting limit");
                        }
                        stack.Push(new HashSet<string>(StringComparer.Ordinal));
                        break;
                    case JsonTokenType.StartArray:
                        if (stack.Count >= MaxJsonDepth)
                        {
                            return ParseError("CONFIG_JSON_INVALID", "configuration exceeds the nesting limit");
                        }
                        stack.Push(null);
                        break;
                    case JsonTokenType.EndObject:
                    case JsonTokenType.EndArray:
                        if (stack.Count == 0)
                        {
                            return ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON");
                        }
                        stack.Pop();
                        if (stack.Count == 0)
                        {
                            rootComplete = true;
                        }
                        break;
                    case JsonTokenType.PropertyName:
                    {
                        var keys = stack.Count > 0 ? stack.Peek() : null;
                        if (keys == null)
                        {
                            return ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON");
                        }
                        string key;
                        try
                        {
                            key = reader.GetString() ?? "";
                        }
                        catch (Exception ex) when (ex is JsonException or InvalidOperationException)
                        {
                            return ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON");
                        }
                        if (!keys.Add(key))
                        {
                            return ParseError("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key");
                        }
                        break;
                    }
                    case JsonTokenType.Number:
                    {
                        var raw = Encoding.ASCII.GetString(reader.ValueSpan);
                        if (!double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out var number)
                            || !double.IsFinite(number))
                        {
                            return ParseError("CONFIG_JSON_INVALID", "non-finite numbers are not allowed");
                        }
                        break;
                    }
                }
            }
        }
        catch (JsonException)
        {
            return ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON");
        }
        if (!rootComplete)
        {
            return ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON");
        }
        return null;
    }

    private static bool HasNonFinite(JsonNode? node)
    {
        if (node is JsonObject obj)
        {
            foreach (var pair in obj)
            {
                if (HasNonFinite(pair.Value))
                {
                    return true;
                }
            }
            return false;
        }
        if (node is JsonArray array)
        {
            return array.Any(HasNonFinite);
        }
        if (node is JsonValue value && value.GetValueKind() == JsonValueKind.Number)
        {
            if (double.TryParse(value.ToJsonString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var number))
            {
                return !double.IsFinite(number);
            }
            return true;
        }
        return false;
    }

    private static ConfigDiagnostic04 ParseError(string code, string message)
        => new("parse", code, Array.Empty<string>(), message);
}
