using System.Diagnostics;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.PowerShell;

public sealed class OtelLifecycleBridge : ILifecycleObserver, IDisposable
{
    private sealed record Active(LifecycleEvent Event, JsonObject Span, long Start);
    private readonly object _gate = new();
    private readonly Dictionary<string, Active> _active = new();
    private readonly Queue<OtelHttpRequest> _queue = new();
    private readonly OtelLifecycleOptions _options;
    private readonly OtelInMemoryTransport? _transport;
    private readonly HttpClient _client = new(new SocketsHttpHandler { AllowAutoRedirect = false });
    private readonly OtelTraceContext? _incoming;
    private readonly OtelSpanLink[] _links;
    private readonly int _capacity;
    private bool _closed;
    private bool _flushing;
    public int DroppedCount { get; private set; }
    public int FailureCount { get; private set; }
    public int PendingCount { get { lock (_gate) return _queue.Count; } }
    public int ActiveCount { get { lock (_gate) return _active.Count; } }

    public OtelLifecycleBridge(OtelLifecycleOptions options, int capacity, OtelSpanLink[] links,
        OtelInMemoryTransport? transport = null)
    {
        if (capacity < 1 || capacity > 65536 || options.Mode != LifecycleModes.LifecycleV1 ||
            options.Timeout <= TimeSpan.Zero || options.Timeout > TimeSpan.FromMinutes(5) ||
            links.Length > 16)
            throw new ArgumentException("Invalid bounded lifecycle export options");
        foreach (var endpoint in new[] { options.Endpoint, options.MetricsEndpoint })
            if (!Uri.TryCreate(endpoint, UriKind.Absolute, out var uri) ||
                (uri.Scheme != "http" && uri.Scheme != "https") ||
                !string.IsNullOrEmpty(uri.UserInfo))
                throw new ArgumentException("Invalid OTLP endpoint");
        var propagator = new OtelW3CPropagator();
        var headers = new Dictionary<string, string>
        {
            ["traceparent"] = options.TraceParent ??
                "00-11111111111111111111111111111111-1111111111111111-01",
        };
        if (options.TraceState != null) headers["tracestate"] = options.TraceState;
        _incoming = propagator.Extract(headers);
        if (options.TraceParent == null) _incoming = null;
        _links = links.Select(link =>
        {
            propagator.Inject(new OtelTraceContext
            {
                TraceId = link.TraceId, SpanId = link.SpanId, Flags = link.Sampled ? "01" : "00",
            });
            return new OtelSpanLink(link.TraceId, link.SpanId, link.Sampled);
        }).ToArray();
        _options = new OtelLifecycleOptions
        {
            Endpoint = options.Endpoint, MetricsEndpoint = options.MetricsEndpoint,
            ServiceName = options.ServiceName, IncludeCorrelationIds = options.IncludeCorrelationIds,
            EnableMetrics = options.EnableMetrics, Timeout = options.Timeout,
            TraceState = options.TraceState,
        };
        _capacity = capacity;
        _transport = transport;
        _client.Timeout = Timeout.InfiniteTimeSpan;
    }

    private static string Key(LifecycleEvent e, string? kind = null) =>
        $"{kind ?? e.Kind}|{e.RunId}|{((kind ?? e.Kind) == "run" ? "" : e.ActionId)}|" +
        $"{((kind ?? e.Kind).EndsWith("Attempt") || (kind ?? e.Kind) == "policy" ? e.AttemptId : "")}";

    public void ObserveLifecycle(LifecycleEvent e)
    {
        lock (_gate)
        {
            if (_closed) return;
            try
            {
                if (e.Phase == LifecyclePhases.Start) Start(e);
                else if (e.Phase == LifecyclePhases.End) End(e);
            }
            catch { FailureCount++; }
        }
    }

    private void Start(LifecycleEvent e)
    {
        if (_active.Count >= _capacity) { DroppedCount++; return; }
        var parentKind = e.Kind switch
        {
            "modelAttempt" => "modelAction", "toolAttempt" => "toolAction",
            "policy" => _active.ContainsKey(Key(e, "toolAction")) ? "toolAction" : "modelAction",
            _ => "run",
        };
        _active.TryGetValue(Key(e, parentKind), out var parent);
        if (e.Kind == "run")
            _active.TryGetValue($"run|{e.ParentRunId}||", out parent);
        var span = OtelLifecyclePayload.Start(e, parent?.Span, _incoming, _options, _links);
        _active[Key(e)] = new Active(e, span, Stopwatch.GetTimestamp());
    }

    private void End(LifecycleEvent e)
    {
        if (!_active.Remove(Key(e), out var active)) return;
        var duration = Math.Max(0, Stopwatch.GetElapsedTime(active.Start).TotalSeconds);
        OtelLifecyclePayload.End(active.Span, e, duration);
        Enqueue(OtelLifecyclePayload.Request(_options, active.Span, false));
        if (_options.EnableMetrics)
            foreach (var metric in OtelLifecyclePayload.Metrics(e, duration))
                Enqueue(OtelLifecyclePayload.Request(_options, metric, true));
    }

    private void Enqueue(OtelHttpRequest request)
    {
        if (_queue.Count >= _capacity) { DroppedCount++; return; }
        _queue.Enqueue(request);
    }

    public bool Flush(TimeSpan timeout)
    {
        if (timeout <= TimeSpan.Zero || timeout > TimeSpan.FromMinutes(5))
            throw new ArgumentOutOfRangeException(nameof(timeout));
        lock (_gate)
        {
            if (_closed || _flushing) return false;
            _flushing = true;
        }
        using var deadline = new CancellationTokenSource(timeout);
        try
        {
            while (!deadline.IsCancellationRequested)
            {
                OtelHttpRequest request;
                lock (_gate)
                {
                    if (_queue.Count == 0) return true;
                    request = _queue.Dequeue();
                }
                try
                {
                    if (_transport != null) _transport.Handle(request);
                    else
                    {
                        using var limit = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token);
                        limit.CancelAfter(_options.Timeout);
                        using var message = new HttpRequestMessage(HttpMethod.Post, request.Url);
                        message.Content = new StringContent(request.Body, Encoding.UTF8);
                        message.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
                        using var response = _client.Send(message, HttpCompletionOption.ResponseHeadersRead, limit.Token);
                        if (!response.IsSuccessStatusCode) { lock (_gate) FailureCount++; }
                    }
                }
                catch { lock (_gate) FailureCount++; }
            }
            return false;
        }
        finally { lock (_gate) _flushing = false; }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_closed) return;
            _closed = true;
            DroppedCount += _queue.Count;
            _queue.Clear();
            _active.Clear();
        }
        _client.Dispose();
    }
}
