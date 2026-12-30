namespace Praxo.Core;

public sealed class ExecutionCorrelation
{
    private static readonly AsyncLocal<ExecutionCorrelation?> CurrentValue = new();

    public string RunId { get; }

    public string RootRunId { get; }

    public string ParentRunId { get; }

    public string SessionId { get; }

    internal ExecutionCorrelation(
        string runId,
        string rootRunId,
        string parentRunId,
        string sessionId)
    {
        RunId = runId;
        RootRunId = rootRunId;
        ParentRunId = parentRunId;
        SessionId = sessionId;
    }

    public static ExecutionCorrelation? Current => CurrentValue.Value;

    internal static IDisposable Enter(string runId, string sessionId)
    {
        var parent = CurrentValue.Value;
        var correlation = new ExecutionCorrelation(
            runId,
            parent is not null && !string.IsNullOrEmpty(parent.RootRunId)
                ? parent.RootRunId
                : runId,
            parent is not null ? parent.RunId : "",
            sessionId);
        var previous = CurrentValue.Value;
        CurrentValue.Value = correlation;
        return new Scope(previous);
    }

    private sealed class Scope : IDisposable
    {
        private readonly ExecutionCorrelation? _previous;

        public Scope(ExecutionCorrelation? previous)
        {
            _previous = previous;
        }

        public void Dispose()
        {
            CurrentValue.Value = _previous;
        }
    }
}
