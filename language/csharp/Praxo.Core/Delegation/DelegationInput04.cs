using System.Globalization;
using System.Text;
using System.Text.Json;

namespace Praxo.Core.Delegation;

internal static class DelegationInput04
{
    private const int MaxInputBytes = 1 << 20;
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private static readonly HashSet<string> LimitFields = new(StringComparer.Ordinal)
    {
        "childRuns", "modelCalls", "toolCalls", "maxDepth",
    };
    private static readonly HashSet<string> BudgetFields = new(StringComparer.Ordinal)
    {
        "childRuns", "modelCalls", "toolCalls",
    };
    private static readonly HashSet<string> ResetFields = new(StringComparer.Ordinal)
    {
        "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry",
    };

    public static DelegationLimits04 ParseLimits(byte[] data)
    {
        var fields = ReadStrictObject(data);
        if (fields.Count != 4 || fields.Keys.Any(key => !LimitFields.Contains(key)))
        {
            throw InputError("limits require exactly four fields");
        }
        return new DelegationLimits04(
            RequireInt(fields["childRuns"]),
            RequireInt(fields["modelCalls"]),
            RequireInt(fields["toolCalls"]),
            RequireInt(fields["maxDepth"]));
    }

    public static DelegationLimits04 ParseRootLimits(byte[] data)
    {
        var fields = ReadStrictObject(data);
        if (!fields.TryGetValue("limits", out var limits) || limits.ValueKind != JsonValueKind.Object
            || !fields.TryGetValue("maxDepth", out var maxDepth))
        {
            throw InputError("root limits and maxDepth are required");
        }
        var budget = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var prop in limits.EnumerateObject())
        {
            if (!budget.TryAdd(prop.Name, prop.Value.Clone()) || !BudgetFields.Contains(prop.Name))
            {
                throw InputError("limits require exactly childRuns, modelCalls and toolCalls");
            }
        }
        if (budget.Count != 3)
        {
            throw InputError("limits require exactly three fields");
        }
        return new DelegationLimits04(
            RequireInt(budget["childRuns"]),
            RequireInt(budget["modelCalls"]),
            RequireInt(budget["toolCalls"]),
            RequireInt(maxDepth));
    }

    public static (string Prompt, string[] Tools) ParseLaunch(byte[] data)
    {
        var fields = ReadStrictObject(data);
        if (fields.Keys.Any(key => ResetFields.Contains(key)))
        {
            throw new DelegationException04("reset-denied", "attempted delegation control reset");
        }
        if (fields.Count != 2
            || !fields.TryGetValue("prompt", out var prompt)
            || !fields.TryGetValue("tools", out var tools)
            || prompt.ValueKind != JsonValueKind.String
            || tools.ValueKind != JsonValueKind.Array)
        {
            throw InputError("launch requires prompt string and tools string array");
        }
        var scope = new List<string>();
        foreach (var item in tools.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String)
            {
                throw InputError("launch tools must be strings");
            }
            scope.Add(item.GetString()!);
        }
        return (prompt.GetString()!, scope.ToArray());
    }

    public static int RequireInt(JsonElement element)
    {
        if (element.ValueKind != JsonValueKind.Number
            || !long.TryParse(
                element.GetRawText(),
                NumberStyles.AllowLeadingSign,
                CultureInfo.InvariantCulture,
                out var value)
            || value < 0
            || value > DelegationLimits04.MaxPortableInt)
        {
            throw InputError("value must be an explicit portable integer");
        }
        return (int)value;
    }

    private static Dictionary<string, JsonElement> ReadStrictObject(byte[] data)
    {
        if (data == null || data.Length == 0 || data.Length > MaxInputBytes)
        {
            throw InputError("invalid delegation envelope size");
        }
        try
        {
            StrictUtf8.GetString(data);
        }
        catch (DecoderFallbackException)
        {
            throw InputError("delegation envelope is not valid UTF-8");
        }
        if (!Scan(data))
        {
            throw InputError("delegation envelope is not one strict JSON object");
        }
        try
        {
            using var doc = JsonDocument.Parse(data, new JsonDocumentOptions
            {
                AllowTrailingCommas = false,
                CommentHandling = JsonCommentHandling.Disallow,
                MaxDepth = 32,
            });
            if (doc.RootElement.ValueKind != JsonValueKind.Object)
            {
                throw InputError("delegation envelope must be an object");
            }
            var result = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
            foreach (var prop in doc.RootElement.EnumerateObject())
            {
                if (prop.Value.ValueKind == JsonValueKind.Null)
                {
                    throw InputError("null fields are not allowed in delegation envelopes");
                }
                result[prop.Name] = prop.Value.Clone();
            }
            return result;
        }
        catch (JsonException)
        {
            throw InputError("delegation envelope is not valid JSON");
        }
    }

    private static bool Scan(byte[] data)
    {
        var stack = new Stack<HashSet<string>?>();
        var rootStarted = false;
        var rootComplete = false;
        try
        {
            var reader = new Utf8JsonReader(data, new JsonReaderOptions
            {
                AllowTrailingCommas = false,
                CommentHandling = JsonCommentHandling.Disallow,
                MaxDepth = 32,
            });
            while (reader.Read())
            {
                if (rootComplete)
                {
                    return false;
                }
                var type = reader.TokenType;
                if (!rootStarted)
                {
                    rootStarted = true;
                    if (type != JsonTokenType.StartObject)
                    {
                        return false;
                    }
                    stack.Push(new HashSet<string>(StringComparer.Ordinal));
                    continue;
                }
                switch (type)
                {
                    case JsonTokenType.StartObject:
                        if (stack.Count >= 32) return false;
                        stack.Push(new HashSet<string>(StringComparer.Ordinal));
                        break;
                    case JsonTokenType.StartArray:
                        if (stack.Count >= 32) return false;
                        stack.Push(null);
                        break;
                    case JsonTokenType.EndObject:
                    case JsonTokenType.EndArray:
                        if (stack.Count == 0) return false;
                        stack.Pop();
                        if (stack.Count == 0) rootComplete = true;
                        break;
                    case JsonTokenType.PropertyName:
                    {
                        var keys = stack.Count > 0 ? stack.Peek() : null;
                        if (keys == null || !keys.Add(reader.GetString() ?? "")) return false;
                        break;
                    }
                    case JsonTokenType.Number:
                    {
                        var raw = Encoding.ASCII.GetString(reader.ValueSpan);
                        if (!double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out var number)
                            || !double.IsFinite(number))
                        {
                            return false;
                        }
                        break;
                    }
                }
            }
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException)
        {
            return false;
        }
        return rootComplete;
    }

    private static DelegationException04 InputError(string message)
        => new("input-denied", message);
}
