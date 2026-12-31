using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Praxo.Core.Correlation;

internal static class CorrelationJson
{
    private static readonly JsonSerializerOptions StringOptions = new()
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    internal static bool HasControl(string text)
    {
        foreach (var ch in text)
        {
            if (ch < 32 || ch == 127)
            {
                return true;
            }
        }
        return false;
    }

    internal static int TextLength(string text)
    {
        var count = 0;
        foreach (var _ in text.EnumerateRunes())
        {
            count++;
        }
        return count;
    }

    internal static int ByteLength(string text) => Encoding.UTF8.GetByteCount(text);

    internal static int ByteLength(JsonNode? node) => Encoding.UTF8.GetByteCount(Canonical(node));

    internal static string Canonical(JsonNode? node, bool forceObject = false)
    {
        if (node == null)
        {
            return "null";
        }
        if (node is JsonObject obj)
        {
            return CanonicalObject(obj);
        }
        if (node is JsonArray array)
        {
            var builder = new StringBuilder();
            builder.Append('[');
            for (var index = 0; index < array.Count; index++)
            {
                if (index > 0)
                {
                    builder.Append(',');
                }
                builder.Append(Canonical(array[index]));
            }
            builder.Append(']');
            return builder.ToString();
        }
        if (node is JsonValue value && value.TryGetValue<string>(out var text))
        {
            return JsonSerializer.Serialize(text, StringOptions);
        }
        if (forceObject && node is JsonValue)
        {
            return "{}";
        }
        return node.ToJsonString(StringOptions);
    }

    internal static string CanonicalObject(JsonObject obj)
    {
        var builder = new StringBuilder();
        builder.Append('{');
        var first = true;
        foreach (var property in obj.OrderBy(item => item.Key, StringComparer.Ordinal))
        {
            if (!first)
            {
                builder.Append(',');
            }
            first = false;
            builder.Append(JsonSerializer.Serialize(property.Key, StringOptions));
            builder.Append(':');
            builder.Append(Canonical(property.Value));
        }
        builder.Append('}');
        return builder.ToString();
    }

    internal static void AddString(JsonObject obj, string key, string? value)
    {
        if (!string.IsNullOrEmpty(value))
        {
            obj[key] = value;
        }
    }

    internal static void AddRef(JsonObject obj, string key, CorrelationRef? value, bool includeVerified = true)
    {
        if (value != null)
        {
            obj[key] = value.ToJson(includeVerified);
        }
    }

    internal static JsonObject ParseStrictObject(string raw)
    {
        if (string.IsNullOrEmpty(raw))
        {
            throw CorrelationProfile.Invalid("expected a json object");
        }
        try
        {
            using (var document = JsonDocument.Parse(raw))
            {
                CheckNoDuplicates(document.RootElement);
                if (document.RootElement.ValueKind != JsonValueKind.Object)
                {
                    throw CorrelationProfile.Invalid("expected a json object");
                }
            }
            var node = JsonNode.Parse(raw);
            if (node is JsonObject result)
            {
                return result;
            }
        }
        catch (JsonException)
        {
            throw CorrelationProfile.Invalid("worker payload is not valid JSON");
        }
        throw CorrelationProfile.Invalid("expected a json object");
    }

    private static void CheckNoDuplicates(JsonElement element)
    {
        if (element.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var property in element.EnumerateObject())
            {
                if (!names.Add(property.Name))
                {
                    throw CorrelationProfile.Invalid("duplicate or invalid json object key");
                }
                CheckNoDuplicates(property.Value);
            }
        }
        else if (element.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in element.EnumerateArray())
            {
                CheckNoDuplicates(item);
            }
        }
    }

    internal static bool IsString(JsonNode? node, out string value)
    {
        if (node is JsonValue scalar && scalar.TryGetValue<string>(out var text))
        {
            value = text;
            return true;
        }
        value = "";
        return false;
    }

    internal static bool IsBool(JsonNode? node, out bool value)
    {
        if (node is JsonValue scalar && scalar.TryGetValue<bool>(out var flag))
        {
            value = flag;
            return true;
        }
        value = false;
        return false;
    }

    internal static bool TryGet(JsonObject obj, string key, out JsonNode? value)
        => obj.TryGetPropertyValue(key, out value);
}
