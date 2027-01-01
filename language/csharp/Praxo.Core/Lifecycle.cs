namespace Praxo.Core;

public static class LifecycleKinds
{
    public const string Run = "run";
    public const string Policy = "policy";
    public const string ModelAction = "modelAction";
    public const string ModelAttempt = "modelAttempt";
    public const string ToolAction = "toolAction";
    public const string ToolAttempt = "toolAttempt";
}

public static class LifecyclePhases
{
    public const string Start = "start";
    public const string End = "end";
}

public static class LifecycleOutcomes
{
    public const string Completed = "completed";
    public const string PolicyDenied = "policy-denied";
    public const string Failed = "failed";
    public const string Cancelled = "cancelled";
    public const string Timeout = "timeout";
    public const string Unknown = "unknown";
}

public static class LifecycleModes
{
    public const string LegacyEventProjection = "legacy-event-projection";
    public const string LifecycleV1 = "lifecycle-v1";
}

public sealed class LifecycleError
{
    public string Code { get; init; } = "";

    public string Category { get; init; } = "";

    public string Operation { get; init; } = "";
}

public sealed class LifecycleEvent
{
    public string Kind { get; init; } = "";

    public string Phase { get; init; } = "";

    public string RunId { get; init; } = "";

    public string RootRunId { get; init; } = "";

    public string ParentRunId { get; init; } = "";

    public string ActionId { get; init; } = "";

    public string AttemptId { get; init; } = "";

    public string SessionId { get; init; } = "";

    public DateTimeOffset At { get; init; } = DateTimeOffset.UtcNow;

    public string Outcome { get; init; } = "";

    public LifecycleError? Error { get; init; }
}

public interface ILifecycleObserver
{
    void ObserveLifecycle(LifecycleEvent lifecycleEvent);
}

public sealed class LifecycleObserverFunc : ILifecycleObserver
{
    private readonly Action<LifecycleEvent> _observe;

    public LifecycleObserverFunc(Action<LifecycleEvent> observe)
    {
        _observe = observe;
    }

    public void ObserveLifecycle(LifecycleEvent lifecycleEvent)
    {
        _observe(lifecycleEvent);
    }
}

internal sealed class LifecycleScope
{
    private int _sequence;

    public LifecycleScope(string runId, string rootRunId, string parentRunId, string sessionId)
    {
        RunId = runId;
        RootRunId = rootRunId;
        ParentRunId = parentRunId;
        SessionId = sessionId;
    }

    public string RunId { get; }
    public string RootRunId { get; }
    public string ParentRunId { get; }
    public string SessionId { get; }

    public string NextAttemptId(string actionId, string attemptKind)
        => $"{actionId}:{attemptKind}:{Interlocked.Increment(ref _sequence)}";
}
