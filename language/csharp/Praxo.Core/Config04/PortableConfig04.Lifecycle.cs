using System.Runtime.ExceptionServices;

namespace Praxo.Core.Config04;

internal sealed record LeaseOutcome04(object? Resource, Exception? Error);

internal sealed class Lease04
{
    private readonly object _gate = new();
    private readonly Func<object, CancellationToken, Task> _close;
    private readonly TimeSpan _closeBudget;
    private readonly TaskCompletionSource _opened = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource<Exception?> _closed = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private LeaseOutcome04 _outcome = new(null, null);
    private bool _releaseRequested;
    private bool _closeStarted;

    public Lease04(
        Func<Task<LeaseOutcome04>> open,
        Func<object, CancellationToken, Task> close,
        TimeSpan closeBudget)
    {
        _close = close;
        _closeBudget = closeBudget;
        _ = RunOpenAsync(open);
    }

    public Task OpenedTask => _opened.Task;

    public LeaseOutcome04 Outcome
    {
        get
        {
            lock (_gate)
            {
                return _outcome;
            }
        }
    }

    public async Task ReleaseAsync()
    {
        lock (_gate)
        {
            _releaseRequested = true;
        }
        StartCloseIfRequested();
        var error = await _closed.Task.ConfigureAwait(false);
        if (error != null)
        {
            ExceptionDispatchInfo.Capture(error).Throw();
        }
    }

    private async Task RunOpenAsync(Func<Task<LeaseOutcome04>> open)
    {
        LeaseOutcome04 outcome;
        try
        {
            outcome = await Task.Run(open, CancellationToken.None).ConfigureAwait(false)
                ?? new LeaseOutcome04(null, null);
        }
        catch (Exception error)
        {
            outcome = new LeaseOutcome04(error is PartialResourceException partial ? partial.Resource : null, error);
        }
        lock (_gate)
        {
            _outcome = outcome;
        }
        _opened.TrySetResult();
        StartCloseIfRequested();
    }

    private void StartCloseIfRequested()
    {
        lock (_gate)
        {
            if (!_releaseRequested || !_opened.Task.IsCompleted || _closeStarted)
            {
                return;
            }
            _closeStarted = true;
        }
        _ = RunCloseAsync();
    }

    private async Task RunCloseAsync()
    {
        Exception? error = null;
        var resource = Outcome.Resource;
        if (resource != null)
        {
            using var cts = new CancellationTokenSource(_closeBudget);
            try
            {
                await Task.Run(() => _close(resource, cts.Token))
                    .WaitAsync(_closeBudget)
                    .ConfigureAwait(false);
            }
            catch (Exception caught)
            {
                error = caught;
            }
        }
        _closed.TrySetResult(error);
    }
}

internal sealed class ConfigLifetime04
{
    private readonly object _gate = new();
    private readonly TimeSpan _cleanupTimeout;
    private readonly List<(string[] Path, Func<Task> Close)> _entries = new();
    private Task<IReadOnlyList<ConfigDiagnostic04>>? _cleanupTask;

    public ConfigLifetime04(TimeSpan cleanupTimeout)
    {
        _cleanupTimeout = cleanupTimeout;
    }

    public void Own(string[] path, Func<Task> close)
    {
        lock (_gate)
        {
            if (_cleanupTask != null)
            {
                throw new InvalidOperationException("candidate cleanup has already started");
            }
            _entries.Add((path.ToArray(), close));
        }
    }

    public IReadOnlyList<ConfigDiagnostic04> Release(TimeSpan? timeout = null)
        => ReleaseAsync(timeout).ConfigureAwait(false).GetAwaiter().GetResult();

    public async Task<IReadOnlyList<ConfigDiagnostic04>> ReleaseAsync(
        TimeSpan? timeout = null,
        CancellationToken cancellationToken = default)
    {
        Task<IReadOnlyList<ConfigDiagnostic04>> task;
        int count;
        lock (_gate)
        {
            _cleanupTask ??= Task.Run(RunCleanupAsync);
            task = _cleanupTask;
            count = _entries.Count;
        }
        var defaultWait = TimeSpan.FromMilliseconds(Math.Max(
            TimeSpan.FromSeconds(15).TotalMilliseconds,
            (_cleanupTimeout.TotalMilliseconds + 50) * (count + 2)));
        var wait = timeout ?? defaultWait;
        try
        {
            var result = await task.WaitAsync(wait, cancellationToken).ConfigureAwait(false);
            return result.Select(item => item.Copy()).ToArray();
        }
        catch (OperationCanceledException)
        {
            return new[] { CleanupDiagnostic("CONFIG_CLEANUP_INCOMPLETE", Array.Empty<string>()) };
        }
        catch (TimeoutException)
        {
            return new[] { CleanupDiagnostic("CONFIG_CLEANUP_INCOMPLETE", Array.Empty<string>()) };
        }
        catch (Exception)
        {
            return new[] { CleanupDiagnostic("CONFIG_CLEANUP_FAILED", Array.Empty<string>()) };
        }
    }

    private async Task<IReadOnlyList<ConfigDiagnostic04>> RunCleanupAsync()
    {
        (string[] Path, Func<Task> Close)[] entries;
        lock (_gate)
        {
            entries = _entries.ToArray();
        }
        var diagnostics = new List<ConfigDiagnostic04>();
        for (var index = entries.Length - 1; index >= 0; index--)
        {
            var entry = entries[index];
            try
            {
                await entry.Close().WaitAsync(_cleanupTimeout, CancellationToken.None).ConfigureAwait(false);
            }
            catch (Exception error) when (error is TimeoutException or OperationCanceledException)
            {
                diagnostics.Add(CleanupDiagnostic("CONFIG_CLEANUP_INCOMPLETE", entry.Path));
            }
            catch (Exception)
            {
                diagnostics.Add(CleanupDiagnostic("CONFIG_CLEANUP_FAILED", entry.Path));
            }
        }
        return diagnostics;
    }

    private static ConfigDiagnostic04 CleanupDiagnostic(string code, IEnumerable<string> path)
        => new("binding", code, path, "candidate resource cleanup did not complete successfully");
}
