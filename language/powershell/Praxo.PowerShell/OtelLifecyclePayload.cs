using System.Globalization;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.PowerShell;

internal static class OtelLifecyclePayload
{
    private static string Hex(int size) =>
        Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(size)).ToLowerInvariant();
    private static string Nanos(DateTimeOffset at) =>
        ((at.UtcTicks - DateTimeOffset.UnixEpoch.UtcTicks) * 100).ToString(CultureInfo.InvariantCulture);
    private static void Attr(JsonArray array, string key, string value)
    {
        if (value.Length > 0)
            array.Add(new JsonObject { ["key"] = key, ["value"] = new JsonObject { ["stringValue"] = value } });
    }
    private static string Outcome(string value) => value is "completed" or "policy-denied" or
        "failed" or "cancelled" or "timeout" ? value : "unknown";
    private static LifecycleError? Error(LifecycleEvent e)
    {
        if (e.Error == null) return null;
        var operation = e.Error.Operation is "model.generate" or "model.stream" or "tool.invoke" or
            "policy.authorize" or "run.execute" ? e.Error.Operation : "run.execute";
        var classified = ErrorClassifier.Classify(new PraxoException(e.Error.Code, ""), operation);
        return new LifecycleError
        {
            Code = classified.Code, Category = classified.Category, Operation = classified.Operation,
        };
    }

    public static JsonObject Start(LifecycleEvent e, JsonObject? parent, OtelTraceContext? incoming,
        OtelLifecycleOptions options, OtelSpanLink[] links)
    {
        var attributes = new JsonArray();
        Attr(attributes, "praxo.lifecycle.kind", e.Kind);
        Attr(attributes, "praxo.lifecycle.mode", LifecycleModes.LifecycleV1);
        if (options.IncludeCorrelationIds)
            foreach (var pair in new[]
            {
                ("session", e.SessionId), ("run", e.RunId), ("root_run", e.RootRunId),
                ("parent_run", e.ParentRunId), ("action", e.ActionId), ("attempt", e.AttemptId),
            }) Attr(attributes, $"praxo.{pair.Item1}.id", pair.Item2);
        var span = new JsonObject
        {
            ["traceId"] = parent?["traceId"]?.GetValue<string>() ?? incoming?.TraceId ?? Hex(16),
            ["spanId"] = Hex(8), ["kind"] = 1,
            ["name"] = e.Kind switch
            {
                "run" => "agent.run", "policy" => "policy.evaluate",
                "modelAction" => "model.generate", "modelAttempt" => "model.attempt",
                "toolAction" => "tool.invoke", "toolAttempt" => "tool.attempt",
                _ => "execution.unknown",
            },
            ["flags"] = parent?["flags"]?.GetValue<int>() ?? (incoming?.Sampled == false ? 0 : 1),
            ["startTimeUnixNano"] = Nanos(e.At), ["attributes"] = attributes,
        };
        var parentId = parent?["spanId"]?.GetValue<string>() ?? incoming?.SpanId;
        if (parentId != null) span["parentSpanId"] = parentId;
        var state = incoming?.TraceState ?? options.TraceState;
        if (!string.IsNullOrEmpty(state)) span["traceState"] = state;
        if (e.Kind == "run" && links.Length > 0)
            span["links"] = new JsonArray(links.Select(link => (JsonNode)link.ToJson()).ToArray());
        return span;
    }

    public static void End(JsonObject span, LifecycleEvent e, double duration)
    {
        var attributes = span["attributes"]!.AsArray();
        var outcome = Outcome(e.Outcome);
        Attr(attributes, "praxo.outcome", outcome);
        var error = Error(e);
        if (error != null)
        {
            Attr(attributes, "praxo.error.code", error.Code);
            Attr(attributes, "praxo.error.category", error.Category);
            Attr(attributes, "praxo.error.operation", error.Operation);
        }
        var start = long.Parse(span["startTimeUnixNano"]!.GetValue<string>(), CultureInfo.InvariantCulture);
        span["endTimeUnixNano"] = (start + (long)(duration * 1_000_000_000)).ToString(CultureInfo.InvariantCulture);
        span["status"] = new JsonObject
        {
            ["code"] = outcome == "completed" ? 1 : outcome is "failed" or "timeout" or "cancelled" ? 2 : 0,
        };
    }

    public static IEnumerable<JsonObject> Metrics(LifecycleEvent e, double duration)
    {
        var attrs = new JsonArray();
        Attr(attrs, "outcome", Outcome(e.Outcome));
        if (e.Kind == "run")
        {
            var error = Error(e);
            if (error != null)
            {
                Attr(attrs, "code", error.Code); Attr(attrs, "category", error.Category);
                Attr(attrs, "operation", error.Operation);
            }
            yield return Metric("praxo.execution.runs", "{run}", attrs, null);
            yield return Metric("praxo.execution.run.duration", "s", attrs, duration);
        }
        else if (e.Kind is "modelAttempt" or "toolAttempt")
        {
            Attr(attrs, "kind", e.Kind);
            yield return Metric("praxo.execution.attempts", "{attempt}", attrs, null);
        }
    }

    private static JsonObject Metric(string name, string unit, JsonArray attrs, double? duration)
    {
        var point = new JsonObject
        {
            ["attributes"] = attrs.DeepClone(), ["timeUnixNano"] = Nanos(DateTimeOffset.UtcNow),
            ["startTimeUnixNano"] = Nanos(DateTimeOffset.UtcNow),
        };
        var aggregation = new JsonObject { ["aggregationTemporality"] = 1 };
        if (duration == null) { point["asInt"] = "1"; aggregation["isMonotonic"] = true; }
        else { point["count"] = "1"; point["sum"] = duration.Value; }
        aggregation["dataPoints"] = new JsonArray(point);
        return new JsonObject
        {
            ["name"] = name, ["unit"] = unit,
            [duration == null ? "sum" : "histogram"] = aggregation,
        };
    }

    public static OtelHttpRequest Request(OtelLifecycleOptions options, JsonObject item, bool metric)
    {
        var resource = new JsonArray();
        Attr(resource, "service.name", options.ServiceName);
        var scope = new JsonObject
        {
            ["scope"] = new JsonObject { ["name"] = "praxo-core" },
            [metric ? "metrics" : "spans"] = new JsonArray(item),
        };
        var payload = new JsonObject
        {
            [metric ? "resourceMetrics" : "resourceSpans"] = new JsonArray(new JsonObject
            {
                ["resource"] = new JsonObject { ["attributes"] = resource },
                [metric ? "scopeMetrics" : "scopeSpans"] = new JsonArray(scope),
            }),
        };
        return new OtelHttpRequest
        {
            Method = "POST", Url = metric ? options.MetricsEndpoint : options.Endpoint,
            Headers = new Dictionary<string, string> { ["content-type"] = "application/json" },
            Body = payload.ToJsonString(),
        };
    }
}
