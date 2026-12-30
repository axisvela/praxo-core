public sealed class Spec04AdmissionResult
{
    public List<DelegationHandle04> Admitted { get; } = new();

    public int Denied { get; set; }
}

public sealed class Spec04Counter
{
    private int _value;

    public int Value => Volatile.Read(ref _value);

    public int Increment() => Interlocked.Increment(ref _value);
}

public sealed class Spec04CountingTool : ITool
{
    private readonly Spec04Counter _counter;
    private readonly bool _fail;

    public Spec04CountingTool(string name, Spec04Counter counter, bool fail = false)
    {
        Name = name;
        Description = name;
        _counter = counter;
        _fail = fail;
    }

    public string Name { get; }

    public string Description { get; }

    public int Calls => _counter.Value;

    public JsonNode? Invoke(JsonObject arguments)
    {
        _counter.Increment();
        if (_fail)
        {
            throw new InvalidOperationException("effect unknown");
        }
        return arguments.DeepClone();
    }
}

public sealed class Spec04DelegationModel : IModel
{
    private int _calls;

    public string Mode { get; set; } = "text";

    public string Content { get; set; } = "done";

    public string ToolName { get; set; } = "read";

    public DelegationHost04? Host { get; set; }

    public DelegationHandle04? CancelHandle { get; set; }

    public int Calls => Volatile.Read(ref _calls);

    public Response Generate(Request request)
    {
        var call = Interlocked.Increment(ref _calls);
        if (Mode == "fail")
        {
            throw new InvalidOperationException("model unavailable");
        }
        if (Mode == "cancel-on-second" && call == 2 && Host != null && CancelHandle != null)
        {
            Host.Cancel(CancelHandle);
        }
        if (Mode == "tool" && !request.Messages.Any(message => message.Role == "tool"))
        {
            return new Response
            {
                Message = Message.Assistant("", new[]
                {
                    new ToolCall
                    {
                        Id = "c1",
                        Name = ToolName,
                        Arguments = new JsonObject(),
                    },
                }),
            };
        }
        return new Response { Message = Message.Assistant(Content) };
    }
}

public sealed class Spec04DelegationTracePolicy : IPolicyHook
{
    private readonly HashSet<string> _denied;
    private readonly bool _fail;

    public Spec04DelegationTracePolicy(string[]? denied, bool fail)
    {
        _denied = new HashSet<string>(denied ?? Array.Empty<string>(), StringComparer.Ordinal);
        _fail = fail;
    }

    public Decision Authorize(CoreAction action)
    {
        if (_fail)
        {
            throw new InvalidOperationException("fixture policy error");
        }
        if (action.ToolName != null && _denied.Contains(action.ToolName))
        {
            return Decision.Deny("fixture deny");
        }
        return Decision.Allow("ok");
    }
}

public sealed class Spec04RecordingDelegationRunner : IDelegationRunner04
{
    public List<string> Entered { get; } = new();

    public int EnteredCount
    {
        get
        {
            lock (Entered)
            {
                return Entered.Count;
            }
        }
    }

    public Task<SubagentResult> RunAsync(
        DelegationRunContext04 context,
        CancellationToken cancellationToken)
    {
        lock (Entered)
        {
            Entered.Add(context.Request.ParentSessionId);
        }
        return Task.FromResult(new SubagentResult
        {
            TaskId = context.TaskId,
            AgentId = "fixture",
            Output = "ok",
        });
    }
}

public sealed class Spec04BlockingDelegationRunner : IDelegationRunner04, IDisposable
{
    private readonly ManualResetEventSlim _entered = new(false);
    private readonly ManualResetEventSlim _release = new(false);
    private int _entries;

    public int Entries => Volatile.Read(ref _entries);

    public bool WaitEntered(int milliseconds = 2000) => _entered.Wait(milliseconds);

    public void Release() => _release.Set();

    public Task<SubagentResult> RunAsync(
        DelegationRunContext04 context,
        CancellationToken cancellationToken)
    {
        Interlocked.Increment(ref _entries);
        _entered.Set();
        _release.Wait(TimeSpan.FromSeconds(10));
        return Task.FromResult(new SubagentResult
        {
            TaskId = context.TaskId,
            AgentId = "fixture",
            Output = "late",
        });
    }

    public void Dispose()
    {
        _entered.Dispose();
        _release.Dispose();
    }
}

public sealed class Spec04DelegationGate : IDisposable
{
    private readonly ManualResetEventSlim _claimed = new(false);
    private readonly ManualResetEventSlim _release = new(false);

    public System.Action WaitAction => () =>
    {
        _claimed.Set();
        _release.Wait(TimeSpan.FromSeconds(10));
    };

    public bool WaitClaimed(int milliseconds = 2000) => _claimed.Wait(milliseconds);

    public void Release() => _release.Set();

    public void Dispose()
    {
        _claimed.Dispose();
        _release.Dispose();
    }
}
