namespace Praxo.Core;

public static class ExecutionDeadline
{
    private sealed record Context(DateTimeOffset DeadlineAt, bool Owned);

    private static readonly AsyncLocal<Context?> Current = new();

    public static IDisposable Enter(TimeSpan timeout)
    {
        var previous = Current.Value;
        Current.Value = timeout > TimeSpan.Zero
            ? new Context(DateTimeOffset.UtcNow + timeout, true)
            : null;
        return new Scope(previous);
    }

    public static bool Active => Current.Value != null;

    public static bool Expired =>
        Current.Value is { } context && DateTimeOffset.UtcNow >= context.DeadlineAt;

    public static bool Owned => Current.Value?.Owned == true;

    public static TimeSpan? Remaining
    {
        get
        {
            if (Current.Value is not { } context)
            {
                return null;
            }
            var remaining = context.DeadlineAt - DateTimeOffset.UtcNow;
            return remaining < TimeSpan.Zero ? TimeSpan.Zero : remaining;
        }
    }

    private sealed class Scope : IDisposable
    {
        private readonly Context? _previous;

        public Scope(Context? previous)
        {
            _previous = previous;
        }

        public void Dispose()
        {
            Current.Value = _previous;
        }
    }
}
