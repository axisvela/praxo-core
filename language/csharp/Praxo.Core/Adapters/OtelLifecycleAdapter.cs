using System.Globalization;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.Core;

public sealed class OtelLifecycle : ILifecycleObserver, IDisposable
{
    private readonly record struct SpanKey(string Kind, string RunId, string ActionId, string AttemptId);

    private sealed class ActiveSpan
    {
        public JsonObject Span { get; init; } = new();
        public JsonArray Attributes { get; init; } = new();
        public long StartNanos { get; init; }
        public LifecycleEvent Event { get; init; } = new();
        public string Flags { get; init; } = "01";
        public string TraceState { get; init; } = "";
    }

    private readonly OtelLifecycleOptions _options;
    private readonly OtelTransport _transport;
    private readonly HttpClient _client;
    private readonly OtelTraceContext? _incoming;
    private readonly object _activeGate = new();
    private readonly Dictionary<SpanKey, ActiveSpan> _active = new();
    private readonly object _queueGate = new();
    private readonly Queue<OtelHttpRequest> _queue = new();
    private readonly AutoResetEvent _signal = new(false);
    private readonly ManualResetEventSlim _idle = new(true);
    private readonly Thread _worker;
    private int _pending;
    private bool _disposed;
    private string _traceState;

    public OtelLifecycle(OtelLifecycleOptions options)
        : this(options, (OtelTransport?)null)
    {
    }

    public OtelLifecycle(OtelLifecycleOptions options, OtelTransport? transport)
    {
        _options = options ?? throw new ArgumentNullException(nameof(options));
        var mode = string.IsNullOrEmpty(options.Mode) ? LifecycleModes.LifecycleV1 : options.Mode;
        if (mode != LifecycleModes.LifecycleV1)
        {
            throw new PraxoException("OTEL_LIFECYCLE_MODE", "otel: lifecycle mode must be lifecycle-v1");
        }
        _options.Mode = mode;
        if (!string.IsNullOrEmpty(options.TraceParent))
        {
            var headers = new Dictionary<string, string> { ["traceparent"] = options.TraceParent };
            if (!string.IsNullOrEmpty(options.TraceState))
            {
                headers["tracestate"] = options.TraceState;
            }
            _incoming = new OtelW3CPropagator().Extract(headers);
            _traceState = _incoming?.TraceState ?? "";
        }
        else if (!string.IsNullOrEmpty(options.TraceState))
        {
            try
            {
                var normalized = Correlation.CorrelationProfile.FormatTraceState(
                    Correlation.CorrelationProfile.ValidateTraceState(options.TraceState));
                _traceState = normalized;
            }
            catch (Correlation.CorrelationException)
            {
                throw new PraxoException("OTEL_INVALID_TRACEPARENT", "otel: invalid tracestate");
            }
        }
        else
        {
            _traceState = "";
        }
        OtelTransport transportDelegate = Send;
        if (transport != null)
        {
            transportDelegate = transport;
        }
        _transport = transportDelegate;
        _client = new HttpClient(new SocketsHttpHandler { AllowAutoRedirect = false })
        {
            Timeout = options.Timeout,
        };
        _worker = new Thread(WorkerLoop)
        {
            IsBackground = true,
            Name = "praxo-otel-lifecycle",
        };
        _worker.Start();
    }

    public OtelLifecycle(OtelLifecycleOptions options, OtelInMemoryTransport transport)
        : this(options, MemoryTransport(transport))
    {
    }

    private static OtelTransport MemoryTransport(OtelInMemoryTransport transport)
    {
        if (transport == null)
        {
            throw new ArgumentNullException(nameof(transport));
        }
        return transport.Handle;
    }

    public int PendingCount
    {
        get
        {
            lock (_queueGate)
            {
                return _pending;
            }
        }
    }

    public bool Flush(TimeSpan? timeout = null)
        => _idle.Wait(timeout ?? TimeSpan.FromSeconds(5));

    public void ObserveLifecycle(LifecycleEvent lifecycleEvent)
    {
        if (lifecycleEvent == null)
        {
            return;
        }
        try
        {
            if (lifecycleEvent.Phase == LifecyclePhases.Start)
            {
                StartSpan(lifecycleEvent);
            }
            else if (lifecycleEvent.Phase == LifecyclePhases.End)
            {
                EndSpan(lifecycleEvent);
            }
        }
        catch (Exception)
        {
        }
    }

    private void StartSpan(LifecycleEvent lifecycleEvent)
    {
        if (lifecycleEvent.At == default)
        {
            lifecycleEvent = CopyWith(lifecycleEvent, DateTimeOffset.UtcNow);
        }
        var key = SpanKeyOf(lifecycleEvent);
        var parent = ParentFor(key, lifecycleEvent);
        var traceId = parent?.TraceId ?? NewHex(16);
        var parentSpanId = parent?.SpanId;
        var flags = parent?.Flags ?? "01";
        var traceState = parent?.TraceState ?? _traceState;
        var spanId = NewHex(8);
        var startNanos = ToUnixNanos(lifecycleEvent.At);
        var attributes = new JsonArray();
        AddAttribute(attributes, "praxo.lifecycle.kind", lifecycleEvent.Kind);
        AddAttribute(attributes, "praxo.lifecycle.mode", LifecycleModes.LifecycleV1);
        if (_options.IncludeCorrelationIds)
        {
            AddOptional(attributes, "praxo.session.id", lifecycleEvent.SessionId);
            AddOptional(attributes, "praxo.run.id", lifecycleEvent.RunId);
            AddOptional(attributes, "praxo.root_run.id", lifecycleEvent.RootRunId);
            AddOptional(attributes, "praxo.parent_run.id", lifecycleEvent.ParentRunId);
            AddOptional(attributes, "praxo.action.id", lifecycleEvent.ActionId);
            AddOptional(attributes, "praxo.attempt.id", lifecycleEvent.AttemptId);
        }
        var span = new JsonObject
        {
            ["traceId"] = traceId,
            ["spanId"] = spanId,
            ["name"] = SpanName(lifecycleEvent.Kind),
            ["kind"] = 1,
            ["flags"] = (Convert.ToInt32(flags, 16) & 1) != 0 ? 1 : 0,
            ["startTimeUnixNano"] = startNanos.ToString(CultureInfo.InvariantCulture),
            ["attributes"] = attributes,
        };
        if (!string.IsNullOrEmpty(parentSpanId))
        {
            span["parentSpanId"] = parentSpanId;
        }
        if (!string.IsNullOrEmpty(traceState))
        {
            span["traceState"] = traceState;
        }
        var links = LinksFor(lifecycleEvent);
        if (links.Count > 0)
        {
            span["links"] = links;
        }
        lock (_activeGate)
        {
            _active[key] = new ActiveSpan
            {
                Span = span,
                Attributes = attributes,
                StartNanos = startNanos,
                Event = lifecycleEvent,
                Flags = flags,
                TraceState = traceState,
            };
        }
    }

    private void EndSpan(LifecycleEvent lifecycleEvent)
    {
        if (lifecycleEvent.At == default)
        {
            lifecycleEvent = CopyWith(lifecycleEvent, DateTimeOffset.UtcNow);
        }
        var key = SpanKeyOf(lifecycleEvent);
        ActiveSpan? active;
        lock (_activeGate)
        {
            if (!_active.Remove(key, out active))
            {
                return;
            }
        }
        var endNanos = Math.Max(ToUnixNanos(lifecycleEvent.At), active.StartNanos);
        AddAttribute(active.Attributes, "praxo.outcome", lifecycleEvent.Outcome);
        if (lifecycleEvent.Error != null)
        {
            AddOptional(active.Attributes, "praxo.error.code", lifecycleEvent.Error.Code);
            AddOptional(active.Attributes, "praxo.error.category", lifecycleEvent.Error.Category);
            AddOptional(active.Attributes, "praxo.error.operation", lifecycleEvent.Error.Operation);
        }
        var status = new JsonObject
        {
            ["code"] = StatusCode(lifecycleEvent.Outcome),
        };
        var message = StatusMessage(lifecycleEvent);
        if (!string.IsNullOrEmpty(message))
        {
            status["message"] = message;
        }
        active.Span["endTimeUnixNano"] = endNanos.ToString(CultureInfo.InvariantCulture);
        active.Span["status"] = status;
        Enqueue(SpansRequest(active.Span));
        if (_options.EnableMetrics)
        {
            RecordMetrics(active, lifecycleEvent, endNanos);
        }
    }

    private OtelTraceContext? ParentFor(SpanKey key, LifecycleEvent lifecycleEvent)
    {
        if (lifecycleEvent.Kind == LifecycleKinds.Run)
        {
            return _incoming;
        }
        var candidates = new List<SpanKey>();
        if (lifecycleEvent.Kind == LifecycleKinds.ModelAttempt)
        {
            candidates.Add(new SpanKey(LifecycleKinds.ModelAction, key.RunId, key.ActionId, ""));
        }
        else if (lifecycleEvent.Kind == LifecycleKinds.ToolAttempt)
        {
            candidates.Add(new SpanKey(LifecycleKinds.ToolAction, key.RunId, key.ActionId, ""));
        }
        else if (lifecycleEvent.Kind == LifecycleKinds.Policy)
        {
            candidates.Add(new SpanKey(LifecycleKinds.ModelAction, key.RunId, key.ActionId, ""));
            candidates.Add(new SpanKey(LifecycleKinds.ToolAction, key.RunId, key.ActionId, ""));
            candidates.Add(new SpanKey(LifecycleKinds.Run, key.RunId, "", ""));
        }
        else if (lifecycleEvent.Kind is LifecycleKinds.ModelAction or LifecycleKinds.ToolAction)
        {
            candidates.Add(new SpanKey(LifecycleKinds.Run, key.RunId, "", ""));
        }
        lock (_activeGate)
        {
            foreach (var candidate in candidates)
            {
                if (!_active.TryGetValue(candidate, out var parent))
                {
                    continue;
                }
                var span = parent.Span;
                var traceId = span["traceId"]!.GetValue<string>();
                var spanId = span["spanId"]!.GetValue<string>();
                return new OtelTraceContext
                {
                    TraceId = traceId,
                    SpanId = spanId,
                    Flags = parent.Flags,
                    TraceState = string.IsNullOrEmpty(parent.TraceState) ? null : parent.TraceState,
                };
            }
        }
        return null;
    }

    private JsonArray LinksFor(LifecycleEvent lifecycleEvent)
    {
        var result = new JsonArray();
        if (_options.Links == null)
        {
            return result;
        }
        IEnumerable<OtelSpanLink> links;
        try
        {
            links = _options.Links(lifecycleEvent) ?? Array.Empty<OtelSpanLink>();
        }
        catch (Exception)
        {
            return result;
        }
        foreach (var link in links)
        {
            if (link == null || !IsHex(link.TraceId, 32) || !IsHex(link.SpanId, 16))
            {
                continue;
            }
            result.Add(link.ToJson());
        }
        return result;
    }

    private void RecordMetrics(ActiveSpan active, LifecycleEvent lifecycleEvent, long endNanos)
    {
        if (lifecycleEvent.Kind == LifecycleKinds.Run)
        {
            var attributes = MetricAttributes(lifecycleEvent, includeError: true);
            Enqueue(MetricRequest(
                "praxo.execution.runs",
                "Execution runs with bounded outcome labels",
                "{run}",
                "sum",
                attributes,
                endNanos,
                1));
            var elapsed = Math.Max(0.0, (endNanos - active.StartNanos) / 1_000_000_000.0);
            Enqueue(MetricRequest(
                "praxo.execution.run.duration",
                "Execution run duration in seconds",
                "s",
                "histogram",
                attributes,
                endNanos,
                elapsed));
            return;
        }
        if (lifecycleEvent.Kind is LifecycleKinds.ModelAttempt or LifecycleKinds.ToolAttempt)
        {
            var attributes = MetricAttributes(lifecycleEvent, includeError: false, onlyKindOutcome: true);
            Enqueue(MetricRequest(
                "praxo.execution.attempts",
                "Execution attempts with bounded kind and outcome labels",
                "{attempt}",
                "sum",
                attributes,
                endNanos,
                1));
        }
    }

    private JsonArray MetricAttributes(
        LifecycleEvent lifecycleEvent,
        bool includeError,
        bool onlyKindOutcome = false)
    {
        var attributes = new JsonArray();
        if (onlyKindOutcome)
        {
            AddAttribute(attributes, "kind", lifecycleEvent.Kind);
            AddAttribute(attributes, "outcome", lifecycleEvent.Outcome);
            return attributes;
        }
        AddAttribute(attributes, "outcome", lifecycleEvent.Outcome);
        if (includeError && lifecycleEvent.Error != null)
        {
            AddOptional(attributes, "code", lifecycleEvent.Error.Code);
            AddOptional(attributes, "category", lifecycleEvent.Error.Category);
            AddOptional(attributes, "operation", lifecycleEvent.Error.Operation);
        }
        return attributes;
    }

    private OtelHttpRequest MetricRequest(
        string name,
        string description,
        string unit,
        string kind,
        JsonArray attributes,
        long timeNanos,
        double value)
    {
        var point = new JsonObject
        {
            ["attributes"] = attributes.DeepClone(),
            ["startTimeUnixNano"] = timeNanos.ToString(CultureInfo.InvariantCulture),
            ["timeUnixNano"] = timeNanos.ToString(CultureInfo.InvariantCulture),
        };
        if (kind == "sum")
        {
            point["asInt"] = "1";
        }
        else
        {
            point["count"] = "1";
            point["sum"] = value;
        }
        var metric = new JsonObject
        {
            ["name"] = name,
            ["description"] = description,
            ["unit"] = unit,
        };
        if (kind == "sum")
        {
            metric["sum"] = new JsonObject
            {
                ["dataPoints"] = new JsonArray { point },
                ["aggregationTemporality"] = 2,
                ["isMonotonic"] = true,
            };
        }
        else
        {
            metric["histogram"] = new JsonObject
            {
                ["dataPoints"] = new JsonArray { point },
                ["aggregationTemporality"] = 2,
            };
        }
        var payload = new JsonObject
        {
            ["resourceMetrics"] = new JsonArray
            {
                new JsonObject
                {
                    ["resource"] = new JsonObject
                    {
                        ["attributes"] = ServiceAttributes(),
                    },
                    ["scopeMetrics"] = new JsonArray
                    {
                        new JsonObject
                        {
                            ["scope"] = new JsonObject { ["name"] = "praxo-core" },
                            ["metrics"] = new JsonArray { metric },
                        },
                    },
                },
            },
        };
        return Request(
            string.IsNullOrEmpty(_options.MetricsEndpoint)
                ? "http://127.0.0.1:4318/v1/metrics"
                : _options.MetricsEndpoint,
            payload);
    }

    private OtelHttpRequest SpansRequest(JsonObject span)
    {
        var payload = new JsonObject
        {
            ["resourceSpans"] = new JsonArray
            {
                new JsonObject
                {
                    ["resource"] = new JsonObject
                    {
                        ["attributes"] = ServiceAttributes(),
                    },
                    ["scopeSpans"] = new JsonArray
                    {
                        new JsonObject
                        {
                            ["scope"] = new JsonObject { ["name"] = "praxo-core" },
                            ["spans"] = new JsonArray { span.DeepClone() },
                        },
                    },
                },
            },
        };
        return Request(
            string.IsNullOrEmpty(_options.Endpoint)
                ? "http://127.0.0.1:4318/v1/traces"
                : _options.Endpoint,
            payload);
    }

    private JsonArray ServiceAttributes()
    {
        var attributes = new JsonArray();
        AddAttribute(
            attributes,
            "service.name",
            string.IsNullOrEmpty(_options.ServiceName) ? "praxo-core" : _options.ServiceName);
        return attributes;
    }

    private static OtelHttpRequest Request(string url, JsonObject payload)
        => new()
        {
            Method = "POST",
            Url = url,
            Headers = new Dictionary<string, string> { ["content-type"] = "application/json" },
            Body = payload.ToJsonString(),
        };

    private static SpanKey SpanKeyOf(LifecycleEvent lifecycleEvent)
    {
        var actionId = lifecycleEvent.ActionId;
        var attemptId = lifecycleEvent.AttemptId;
        if (lifecycleEvent.Kind == LifecycleKinds.Run)
        {
            actionId = "";
            attemptId = "";
        }
        else if (lifecycleEvent.Kind is LifecycleKinds.ModelAction or LifecycleKinds.ToolAction)
        {
            attemptId = "";
        }
        return new SpanKey(lifecycleEvent.Kind, lifecycleEvent.RunId, actionId, attemptId);
    }

    private static LifecycleEvent CopyWith(LifecycleEvent source, DateTimeOffset at)
        => new()
        {
            Kind = source.Kind,
            Phase = source.Phase,
            RunId = source.RunId,
            RootRunId = source.RootRunId,
            ParentRunId = source.ParentRunId,
            ActionId = source.ActionId,
            AttemptId = source.AttemptId,
            SessionId = source.SessionId,
            At = at,
            Outcome = source.Outcome,
            Error = source.Error,
        };

    private static string SpanName(string kind)
        => kind switch
        {
            LifecycleKinds.Run => "agent.run",
            LifecycleKinds.Policy => "policy.evaluate",
            LifecycleKinds.ModelAction => "model.generate",
            LifecycleKinds.ModelAttempt => "model.attempt",
            LifecycleKinds.ToolAction => "tool.invoke",
            LifecycleKinds.ToolAttempt => "tool.attempt",
            _ => "execution.unknown",
        };

    private static int StatusCode(string outcome)
        => outcome switch
        {
            LifecycleOutcomes.Completed => 1,
            LifecycleOutcomes.Failed or LifecycleOutcomes.Timeout or LifecycleOutcomes.Cancelled => 2,
            _ => 0,
        };

    private static string StatusMessage(LifecycleEvent lifecycleEvent)
    {
        if (lifecycleEvent.Outcome == LifecycleOutcomes.Cancelled)
        {
            return "AGENT_CANCELLED";
        }
        if (lifecycleEvent.Outcome is LifecycleOutcomes.Failed or LifecycleOutcomes.Timeout)
        {
            if (!string.IsNullOrEmpty(lifecycleEvent.Error?.Code))
            {
                return lifecycleEvent.Error!.Code;
            }
            return lifecycleEvent.Outcome == LifecycleOutcomes.Timeout
                ? "AGENT_DEADLINE_EXCEEDED"
                : "EXECUTION_FAILED";
        }
        return "";
    }

    private static void AddAttribute(JsonArray attributes, string key, string value)
        => attributes.Add(new JsonObject
        {
            ["key"] = key,
            ["value"] = new JsonObject { ["stringValue"] = value },
        });

    private static void AddOptional(JsonArray attributes, string key, string? value)
    {
        if (!string.IsNullOrEmpty(value))
        {
            AddAttribute(attributes, key, value);
        }
    }

    private static bool IsHex(string? value, int length)
    {
        if (value == null || value.Length != length)
        {
            return false;
        }
        var allZero = true;
        foreach (var ch in value)
        {
            if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')))
            {
                return false;
            }
            if (ch != '0')
            {
                allZero = false;
            }
        }
        return !allZero;
    }

    private static string NewHex(int bytes)
    {
        var buffer = new byte[bytes];
        while (true)
        {
            RandomNumberGenerator.Fill(buffer);
            var allZero = true;
            foreach (var current in buffer)
            {
                if (current != 0)
                {
                    allZero = false;
                    break;
                }
            }
            if (!allZero)
            {
                break;
            }
        }
        return Convert.ToHexString(buffer).ToLowerInvariant();
    }

    private static long ToUnixNanos(DateTimeOffset at)
        => (at.UtcTicks - DateTimeOffset.UnixEpoch.UtcTicks) * 100L;

    private void Enqueue(OtelHttpRequest request)
    {
        lock (_queueGate)
        {
            if (_disposed)
            {
                return;
            }
            _queue.Enqueue(request);
            _pending++;
            _idle.Reset();
        }
        _signal.Set();
    }

    private void WorkerLoop()
    {
        while (true)
        {
            _signal.WaitOne();
            while (true)
            {
                OtelHttpRequest? request;
                lock (_queueGate)
                {
                    if (_queue.Count == 0)
                    {
                        request = null;
                    }
                    else
                    {
                        request = _queue.Dequeue();
                    }
                }
                if (request == null)
                {
                    break;
                }
                try
                {
                    _transport(request);
                }
                catch (Exception)
                {
                }
                finally
                {
                    lock (_queueGate)
                    {
                        _pending--;
                        if (_queue.Count == 0 && _pending == 0)
                        {
                            _idle.Set();
                        }
                    }
                }
            }
            lock (_queueGate)
            {
                if (_disposed)
                {
                    if (_pending == 0)
                    {
                        _idle.Set();
                    }
                    return;
                }
            }
        }
    }

    private OtelHttpResponse Send(OtelHttpRequest request)
    {
        using var message = new HttpRequestMessage(new HttpMethod(request.Method), request.Url);
        message.Content = new StringContent(request.Body, Encoding.UTF8);
        message.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        using var timeout = new CancellationTokenSource(_options.Timeout);
        using var response = _client.Send(message, HttpCompletionOption.ResponseHeadersRead, timeout.Token);
        var body = HttpResponseLimits.ReadBody(
            response.Content,
            response.IsSuccessStatusCode
                ? HttpResponseLimits.DefaultBytes
                : HttpResponseLimits.ErrorBytes,
            timeout.Token,
            "otel",
            "OTEL_HTTP");
        return new OtelHttpResponse { StatusCode = (int)response.StatusCode, Body = body };
    }

    public void Dispose()
    {
        lock (_queueGate)
        {
            if (_disposed)
            {
                return;
            }
            _disposed = true;
        }
        _signal.Set();
        if (Thread.CurrentThread != _worker)
        {
            _worker.Join(TimeSpan.FromSeconds(1));
        }
        _signal.Dispose();
        _idle.Dispose();
        _client.Dispose();
    }
}
