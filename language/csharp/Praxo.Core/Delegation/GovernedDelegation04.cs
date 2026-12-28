using System.Collections.Concurrent;
using System.Text;

namespace Praxo.Core.Delegation;

public sealed class GovernedDelegation04
{
    private readonly DelegationNode04 _rootNode;
    private readonly DelegationHandle04 _root;
    private readonly ConcurrentDictionary<string, DelegationHandle04> _handles = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, QueuedItem04> _tasks = new(StringComparer.Ordinal);
    private readonly Queue<QueuedItem04> _queue = new();
    private readonly SemaphoreSlim _available = new(0);
    private readonly CancellationTokenSource _shutdownCts = new();
    private readonly List<Task> _workers = new();
    private readonly object _gate = new();
    private readonly int _capacity;
    private readonly IDelegationRunner04? _runner;
    private readonly System.Action? _beforeClaim;
    private int _sequence;
    private int _queuedCount;
    private volatile bool _closed;

    public GovernedDelegation04(
        DelegationNode04 root,
        int workers = 4,
        int capacity = 64,
        IDelegationRunner04? runner = null,
        System.Action? beforeClaim = null)
    {
        if (root == null || root.Depth != 0 || root.Parent != null)
        {
            throw new DelegationException04("input-denied", "manager root must be a root node");
        }
        if (workers < 1 || workers > 1024 || capacity < 1 || capacity > 65536)
        {
            throw new DelegationException04("input-denied", "invalid worker or queue capacity");
        }
        if (root.IsCancelled)
        {
            throw new DelegationException04("cancelled", "manager root is canceled");
        }
        _rootNode = root;
        _capacity = capacity;
        _runner = runner;
        _beforeClaim = beforeClaim;
        _root = new DelegationHandle04(this, root, "root");
        _handles[_root.Id] = _root;
        for (var index = 0; index < workers; index++)
        {
            _workers.Add(Task.Run(WorkLoopAsync));
        }
    }

    public DelegationHandle04 Root => _root;

    public static DelegationLimits04 ParseLimits(string json) => DelegationLimits04.ParseLimits(json);

    public static (string Prompt, string[] Tools) ParseLaunch(string json)
        => DelegationInput04.ParseLaunch(Encoding.UTF8.GetBytes(json ?? ""));

    public DelegationHandle04 LaunchJson(DelegationHandle04 parent, string json)
    {
        var (prompt, scope) = ParseLaunch(json);
        return Launch(parent, prompt, scope, null);
    }

    public DelegationHandle04 Launch(
        DelegationHandle04 parent,
        string prompt,
        IEnumerable<string> scope,
        IPolicyHook? additionalPolicy = null)
    {
        lock (_gate)
        {
            if (!Owns(parent))
            {
                throw new DelegationException04("parent-denied", "unknown or foreign parent handle");
            }
            if (_closed || _shutdownCts.IsCancellationRequested)
            {
                throw new DelegationException04("cancelled", "manager is closed");
            }
            if (_queuedCount >= _capacity)
            {
                throw new DelegationException04("queue-full", "delegation queue capacity reached");
            }
            var node = parent.Node.CreateChild(scope, additionalPolicy);
            var id = $"child-{++_sequence}";
            var handle = new DelegationHandle04(this, node, id);
            var now = DateTimeOffset.UtcNow;
            var task = new SubagentTask
            {
                Id = id,
                ParentSessionId = parent.Id,
                AgentId = "governed-delegation",
                Mode = SubagentMode.Isolated,
                Status = SubagentStatus.Queued,
                CreatedAt = now,
                UpdatedAt = now,
            };
            var item = new QueuedItem04(handle, prompt ?? "", task);
            _handles[id] = handle;
            _tasks[id] = item;
            _queue.Enqueue(item);
            item.QueueSlotHeld = true;
            _queuedCount++;
            _available.Release();
            return handle;
        }
    }

    public void Cancel(DelegationHandle04 handle)
    {
        lock (_gate)
        {
            if (!Owns(handle))
            {
                throw new DelegationException04("parent-denied", "unknown or foreign handle");
            }
            handle.Node.Cancel();
            foreach (var item in _tasks.Values)
            {
                if (!item.Handle.Node.IsCancelled)
                {
                    continue;
                }
                if (item.Task.Status == SubagentStatus.Queued)
                {
                    FinishLocked(item, SubagentStatus.Canceled, "", "");
                    ReleaseQueueSlotLocked(item);
                }
                else if (!item.Task.Status.Terminal())
                {
                    item.RunCts?.Cancel();
                }
            }
        }
    }

    public SubagentTask? Check(DelegationHandle04 handle)
    {
        lock (_gate)
        {
            return Owns(handle) && _tasks.TryGetValue(handle.Id, out var item)
                ? Clone(item.Task)
                : null;
        }
    }

    public SubagentTask Wait(DelegationHandle04 handle, TimeSpan? timeout = null, CancellationToken cancellationToken = default)
        => WaitAsync(handle, timeout, cancellationToken).ConfigureAwait(false).GetAwaiter().GetResult();

    public async Task<SubagentTask> WaitAsync(
        DelegationHandle04 handle,
        TimeSpan? timeout = null,
        CancellationToken cancellationToken = default)
    {
        QueuedItem04 item;
        lock (_gate)
        {
            if (!Owns(handle) || ReferenceEquals(handle, _root))
            {
                throw new DelegationException04("parent-denied", "unknown or non-task handle");
            }
            item = _tasks[handle.Id];
        }
        if (!item.Task.Status.Terminal())
        {
            await item.Done.Task.WaitAsync(timeout ?? TimeSpan.FromSeconds(30), cancellationToken)
                .ConfigureAwait(false);
        }
        lock (_gate)
        {
            return Clone(item.Task);
        }
    }

    public bool Close(TimeSpan? timeout = null, CancellationToken cancellationToken = default)
        => CloseAsync(timeout, cancellationToken).ConfigureAwait(false).GetAwaiter().GetResult();

    public async Task<bool> CloseAsync(
        TimeSpan? timeout = null,
        CancellationToken cancellationToken = default)
    {
        lock (_gate)
        {
            _closed = true;
        }
        _rootNode.Cancel();
        lock (_gate)
        {
            foreach (var item in _tasks.Values)
            {
                if (item.Task.Status == SubagentStatus.Queued)
                {
                    FinishLocked(item, SubagentStatus.Canceled, "", "");
                    ReleaseQueueSlotLocked(item);
                }
                else if (!item.Task.Status.Terminal())
                {
                    item.RunCts?.Cancel();
                }
            }
        }
        try
        {
            _shutdownCts.Cancel();
        }
        catch (ObjectDisposedException)
        {
        }
        if (_workers.Count == 0)
        {
            return true;
        }
        try
        {
            await Task.WhenAll(_workers)
                .WaitAsync(timeout ?? TimeSpan.FromSeconds(5), cancellationToken)
                .ConfigureAwait(false);
            return true;
        }
        catch (Exception error) when (error is TimeoutException or OperationCanceledException)
        {
            return false;
        }
    }

    private bool Owns(DelegationHandle04? handle)
        => handle != null
            && ReferenceEquals(handle.Manager, this)
            && _handles.TryGetValue(handle.Id, out var known)
            && ReferenceEquals(known, handle);

    private async Task WorkLoopAsync()
    {
        while (true)
        {
            try
            {
                await _available.WaitAsync(_shutdownCts.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                break;
            }
            QueuedItem04? item;
            lock (_gate)
            {
                if (_queue.Count == 0)
                {
                    if (_closed)
                    {
                        break;
                    }
                    continue;
                }
                item = _queue.Dequeue();
                ReleaseQueueSlotLocked(item);
            }
            try
            {
                _beforeClaim?.Invoke();
            }
            catch (Exception)
            {
            }
            CancellationTokenSource? runCts = null;
            lock (_gate)
            {
                if (item.Task.Status != SubagentStatus.Queued)
                {
                    continue;
                }
                if (_closed || item.Handle.Node.IsCancelled)
                {
                    FinishLocked(item, SubagentStatus.Canceled, "", "");
                    continue;
                }
                item.Task.Status = SubagentStatus.Running;
                item.Task.UpdatedAt = DateTimeOffset.UtcNow;
                runCts = CancellationTokenSource.CreateLinkedTokenSource(
                    item.Handle.Node.CancellationToken, _shutdownCts.Token);
                item.RunCts = runCts;
            }

            SubagentResult? result = null;
            Exception? failure = null;
            try
            {
                result = await RunItemAsync(item, runCts.Token).ConfigureAwait(false);
            }
            catch (Exception error)
            {
                failure = error;
            }
            lock (_gate)
            {
                if (item.Task.Status == SubagentStatus.Canceled || _closed || item.Handle.Node.IsCancelled)
                {
                    if (item.Task.Status != SubagentStatus.Canceled)
                    {
                        FinishLocked(item, SubagentStatus.Canceled, "", "");
                    }
                }
                else if (failure != null)
                {
                    FinishLocked(item, SubagentStatus.Failed, "", failure.Message);
                }
                else
                {
                    FinishLocked(item, SubagentStatus.Completed, result?.Output ?? "", "");
                }
                item.RunCts = null;
            }
            runCts.Dispose();
        }
    }

    private async Task<SubagentResult> RunItemAsync(QueuedItem04 item, CancellationToken token)
    {
        var request = new SubagentRequest
        {
            ParentSessionId = item.Task.ParentSessionId,
            AgentId = "governed-delegation",
            Prompt = item.Prompt,
            Mode = SubagentMode.Isolated,
        };
        if (_runner != null)
        {
            return await _runner.RunAsync(
                new DelegationRunContext04(item.Handle.Id, item.Handle.Node, request), token)
                .ConfigureAwait(false);
        }
        return await Task.Run(() =>
        {
            var result = item.Handle.Node.Run(new Session(item.Handle.Id), item.Prompt, token);
            return new SubagentResult
            {
                TaskId = item.Handle.Id,
                AgentId = "governed-delegation",
                Output = result.Output,
                Usage = result.Usage,
            };
        }, CancellationToken.None).ConfigureAwait(false);
    }

    private static void FinishLocked(
        QueuedItem04 item,
        SubagentStatus status,
        string output,
        string error)
    {
        if (item.Task.Status.Terminal())
        {
            return;
        }
        item.Task.Status = status;
        item.Task.Output = output;
        item.Task.Error = error;
        item.Task.UpdatedAt = DateTimeOffset.UtcNow;
        item.Done.TrySetResult(true);
    }

    private void ReleaseQueueSlotLocked(QueuedItem04 item)
    {
        if (!item.QueueSlotHeld)
        {
            return;
        }
        item.QueueSlotHeld = false;
        if (_queuedCount > 0)
        {
            _queuedCount--;
        }
    }

    private static SubagentTask Clone(SubagentTask task) => new()
    {
        Id = task.Id,
        ParentSessionId = task.ParentSessionId,
        AgentId = task.AgentId,
        Mode = task.Mode,
        Status = task.Status,
        Output = task.Output,
        Error = task.Error,
        CreatedAt = task.CreatedAt,
        UpdatedAt = task.UpdatedAt,
    };

    private sealed class QueuedItem04
    {
        public QueuedItem04(DelegationHandle04 handle, string prompt, SubagentTask task)
        {
            Handle = handle;
            Prompt = prompt;
            Task = task;
        }

        public DelegationHandle04 Handle { get; }

        public string Prompt { get; }

        public SubagentTask Task { get; }

        public TaskCompletionSource<bool> Done { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public CancellationTokenSource? RunCts { get; set; }

        public bool QueueSlotHeld { get; set; }
    }
}
