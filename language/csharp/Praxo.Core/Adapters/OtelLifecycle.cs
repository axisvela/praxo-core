using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.Core;

public sealed class OtelSpanLink
{
    public string TraceId { get; init; } = "";

    public string SpanId { get; init; } = "";

    public bool Sampled { get; init; }

    public OtelSpanLink()
    {
    }

    public OtelSpanLink(string traceId, string spanId, bool sampled = false)
    {
        TraceId = traceId;
        SpanId = spanId;
        Sampled = sampled;
    }

    public static OtelSpanLink FromTraceParent(string traceParent, string? traceState = null)
    {
        var headers = new Dictionary<string, string> { ["traceparent"] = traceParent };
        if (!string.IsNullOrEmpty(traceState))
        {
            headers["tracestate"] = traceState;
        }
        var context = new OtelW3CPropagator().Extract(headers);
        if (context == null)
        {
            throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: invalid traceparent");
        }
        return new OtelSpanLink(context.TraceId, context.SpanId, context.Sampled);
    }

    public JsonObject ToJson()
        => new()
        {
            ["traceId"] = TraceId,
            ["spanId"] = SpanId,
            ["flags"] = Sampled ? 1 : 0,
        };
}

public sealed class OtelTraceContext
{
    public string TraceId { get; init; } = "";

    public string SpanId { get; init; } = "";

    public string Flags { get; init; } = "01";

    public string? TraceState { get; init; }

    public bool Sampled => (Convert.ToInt32(Flags, 16) & 1) != 0;
}

public sealed class OtelW3CPropagator
{
    public Dictionary<string, string> Inject(OtelTraceContext context)
    {
        if (context == null)
        {
            throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: trace context is required");
        }
        string traceParent;
        try
        {
            traceParent = Correlation.CorrelationProfile.FormatTraceParent(
                context.TraceId, context.SpanId, context.Flags);
        }
        catch (Correlation.CorrelationException)
        {
            throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: invalid trace context");
        }
        var headers = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["traceparent"] = traceParent,
        };
        if (!string.IsNullOrEmpty(context.TraceState))
        {
            try
            {
                var normalized = Correlation.CorrelationProfile.FormatTraceState(
                    Correlation.CorrelationProfile.ValidateTraceState(context.TraceState));
                if (normalized.Length > 0)
                {
                    headers["tracestate"] = normalized;
                }
            }
            catch (Correlation.CorrelationException)
            {
                throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: invalid tracestate");
            }
        }
        return headers;
    }

    public OtelTraceContext? Extract(IReadOnlyDictionary<string, string>? headers)
    {
        if (headers == null)
        {
            return null;
        }
        string? traceParent = null;
        string? traceState = null;
        var hasTraceParent = false;
        var hasTraceState = false;
        foreach (var pair in headers)
        {
            if (pair.Key == null || pair.Value == null)
            {
                throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: invalid headers");
            }
            if (HasControl(pair.Value))
            {
                throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: invalid headers");
            }
            var key = pair.Key.ToLowerInvariant();
            if (key == "traceparent")
            {
                traceParent = pair.Value;
                hasTraceParent = true;
            }
            else if (key == "tracestate")
            {
                traceState = pair.Value;
                hasTraceState = true;
            }
        }
        try
        {
            if (hasTraceState)
            {
                Correlation.CorrelationProfile.ValidateTraceState(traceState);
            }
            if (!hasTraceParent)
            {
                return null;
            }
            var parsed = Correlation.CorrelationProfile.ValidateTraceParent(traceParent);
            var state = hasTraceState
                ? Correlation.CorrelationProfile.ValidateTraceState(traceState)
                : new List<Correlation.TraceStateMember>();
            var normalized = state.Count == 0 ? null : Correlation.CorrelationProfile.FormatTraceState(state);
            return new OtelTraceContext
            {
                TraceId = parsed.TraceId,
                SpanId = parsed.SpanId,
                Flags = parsed.Flags,
                TraceState = normalized,
            };
        }
        catch (Correlation.CorrelationException)
        {
            throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: invalid traceparent");
        }
    }

    private static bool HasControl(string value)
    {
        foreach (var ch in value)
        {
            if (ch < 32 || ch == 127)
            {
                return true;
            }
        }
        return false;
    }
}

public sealed class OtelLifecycleOptions
{
    public string Mode { get; set; } = LifecycleModes.LifecycleV1;

    public string Endpoint { get; set; } = "http://127.0.0.1:4318/v1/traces";

    public string MetricsEndpoint { get; set; } = "http://127.0.0.1:4318/v1/metrics";

    public string ServiceName { get; set; } = "praxo-core";

    public bool IncludeCorrelationIds { get; set; }

    public TimeSpan Timeout { get; set; } = TimeSpan.FromSeconds(30);

    public string? TraceParent { get; set; }

    public string? TraceState { get; set; }

    public Func<LifecycleEvent, IEnumerable<OtelSpanLink>>? Links { get; set; }

    public bool EnableMetrics { get; set; } = true;
}

public sealed class OtelInMemoryTransport
{
    private readonly object _gate = new();
    private readonly List<OtelHttpRequest> _requests = new();

    public IReadOnlyList<OtelHttpRequest> Requests
    {
        get
        {
            lock (_gate)
            {
                return _requests.Select(Clone).ToList();
            }
        }
    }

    public int Count
    {
        get
        {
            lock (_gate)
            {
                return _requests.Count;
            }
        }
    }

    public OtelHttpResponse Handle(OtelHttpRequest request)
    {
        lock (_gate)
        {
            _requests.Add(Clone(request));
        }
        return new OtelHttpResponse { StatusCode = 200 };
    }

    public void Clear()
    {
        lock (_gate)
        {
            _requests.Clear();
        }
    }

    private static OtelHttpRequest Clone(OtelHttpRequest request)
        => new()
        {
            Method = request.Method,
            Url = request.Url,
            Headers = new Dictionary<string, string>(request.Headers, StringComparer.Ordinal),
            Body = request.Body,
        };
}
