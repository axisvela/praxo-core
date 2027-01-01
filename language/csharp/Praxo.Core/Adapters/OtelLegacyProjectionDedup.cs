namespace Praxo.Core;

public sealed class OtelLegacyProjectionDedup : IEventSink
{
    private static readonly HashSet<string> LifecycleCoveredEvents = new(StringComparer.Ordinal)
    {
        "run.started", "run.completed", "run.failed", "tool.call",
    };

    private readonly IEventSink _inner;
    private readonly bool _skipLifecycleCoveredEvents;
    private readonly int _maxSeen;
    private readonly object _gate = new();
    private readonly HashSet<string> _seen = new(StringComparer.Ordinal);
    private readonly Queue<string> _order = new();

    public OtelLegacyProjectionDedup(
        IEventSink inner,
        bool skipLifecycleCoveredEvents = false,
        int maxSeen = 1024)
    {
        _inner = inner ?? throw new ArgumentNullException(nameof(inner));
        _skipLifecycleCoveredEvents = skipLifecycleCoveredEvents;
        _maxSeen = Math.Max(1, maxSeen);
    }

    public void Emit(Event @event)
    {
        if (@event == null)
        {
            return;
        }
        if (_skipLifecycleCoveredEvents && LifecycleCoveredEvents.Contains(@event.Type))
        {
            return;
        }
        var key = string.Join("|", @event.SessionId, @event.RunId ?? "",
            @event.Type, @event.At ?? "", @event.Data?.ToJsonString() ?? "{}");
        lock (_gate)
        {
            if (_seen.Contains(key))
            {
                return;
            }
            _seen.Add(key);
            _order.Enqueue(key);
            while (_order.Count > _maxSeen)
            {
                var oldest = _order.Dequeue();
                _seen.Remove(oldest);
            }
        }
        _inner.Emit(@event);
    }
}
