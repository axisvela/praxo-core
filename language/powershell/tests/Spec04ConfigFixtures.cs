public sealed class Spec04AllowPolicy : IPolicyHook
{
    public Decision Authorize(CoreAction action) => Decision.Allow("ok");
}

public sealed class Spec04CountingModel : IModel
{
    private int _calls;

    public Spec04CountingModel(string content)
    {
        Content = content;
    }

    public string Content { get; }

    public int Calls => Volatile.Read(ref _calls);

    public Response Generate(Request request)
    {
        Interlocked.Increment(ref _calls);
        return new Response { Message = Message.Assistant(Content) };
    }
}

internal static class Spec04Events
{
    public static void Add(List<string> events, string entry)
    {
        lock (events)
        {
            events.Add(entry);
        }
    }
}

public sealed class Spec04McpServerEntry
{
    public string? Id { get; set; }

    public string? Binding { get; set; }

    public string[]? Capabilities { get; set; }

    public bool Absent { get; set; }

    public bool Fail { get; set; }

    public object? Value { get; set; }

    public bool OmitOpen { get; set; }

    public bool FailOpen { get; set; }

    public bool PartialOpen { get; set; }

    public bool FailClose { get; set; }

    public int CloseDelayMs { get; set; }
}

public sealed class Spec04CountingTransport : IMcpTransport04
{
    private readonly List<string> _events;
    private readonly string _binding;
    private readonly bool _failClose;
    private readonly int _closeDelayMs;
    private int _closes;

    public Spec04CountingTransport(
        List<string> events,
        string binding,
        bool failClose,
        int closeDelayMs)
    {
        _events = events;
        _binding = binding;
        _failClose = failClose;
        _closeDelayMs = closeDelayMs;
    }

    public int Closes => Volatile.Read(ref _closes);

    public void Close(CancellationToken cancellationToken)
    {
        if (_closeDelayMs > 0)
        {
            Thread.Sleep(_closeDelayMs);
        }
        Interlocked.Increment(ref _closes);
        Spec04Events.Add(_events, "close:" + _binding);
        if (_failClose)
        {
            throw new InvalidOperationException("close failed");
        }
    }
}

public sealed class Spec04McpHarness
{
    private int _opens;

    public Spec04McpHarness(List<string> events)
    {
        Events = events;
    }

    public List<string> Events { get; }

    public Dictionary<string, Spec04McpServerEntry> Servers { get; } = new(StringComparer.Ordinal);

    public List<Spec04CountingTransport> Transports { get; } = new();

    public int Opens => Volatile.Read(ref _opens);

    public int Closes
    {
        get
        {
            lock (Transports)
            {
                return Transports.Sum(transport => transport.Closes);
            }
        }
    }

    public Spec04McpServerEntry Configure(string binding)
    {
        var entry = new Spec04McpServerEntry();
        Servers[binding] = entry;
        return entry;
    }

    public void Remove(string binding)
    {
        Servers.Remove(binding);
    }

    public McpServerPlan04 Plan(string id, string binding)
    {
        Spec04Events.Add(Events, "mcp-plan:" + binding);
        if (!Servers.TryGetValue(binding, out var entry) || entry.Absent)
        {
            return null!;
        }
        if (entry.Fail)
        {
            throw new InvalidOperationException("mcp planner failed");
        }
        var instance = new McpServerBinding04
        {
            Id = entry.Id ?? id,
            Binding = entry.Binding ?? binding,
            Capabilities = entry.Capabilities ?? new[] { "tools.list", "tools.call" },
            Value = entry.Value,
        };
        if (entry.OmitOpen)
        {
            return new McpServerPlan04(instance, null);
        }
        Func<CancellationToken, IMcpTransport04> open = token =>
        {
            Interlocked.Increment(ref _opens);
            Spec04Events.Add(Events, "open:" + binding);
            if (entry.FailOpen)
            {
                throw new InvalidOperationException("open failed");
            }
            var transport = new Spec04CountingTransport(
                Events, binding, entry.FailClose, entry.CloseDelayMs);
            lock (Transports)
            {
                Transports.Add(transport);
            }
            if (entry.PartialOpen)
            {
                throw new PartialResourceException(transport, "partial open");
            }
            return transport;
        };
        return new McpServerPlan04(instance, open);
    }
}

public sealed class Spec04ExtensionInstallerFixture : IConfigExtensionInstaller04
{
    public Spec04ExtensionInstallerFixture(List<string> events)
    {
        Events = events;
    }

    public List<string> Events { get; }

    public bool FailPlan { get; set; }

    public bool FailVerify { get; set; }

    public bool FailInstall { get; set; }

    public bool FailActivate { get; set; }

    public bool WrongPlanId { get; set; }

    public int CleanupDelayMs { get; set; }

    public ExtensionPlan04 Plan(string id, JsonObject? config)
    {
        Spec04Events.Add(Events, "plan:" + id);
        if (FailPlan)
        {
            throw new InvalidOperationException("plan failed");
        }
        return new ExtensionPlan04
        {
            Id = WrongPlanId ? "wrong" : id,
            Version = "1.0.0",
            Digest = "sha256:fixture",
        };
    }

    public void Verify(ExtensionPlan04 plan)
    {
        Spec04Events.Add(Events, "verify:" + plan.Id);
        if (FailVerify)
        {
            throw new InvalidOperationException("verify failed");
        }
    }

    public object? Install(ExtensionPlan04 plan)
    {
        Spec04Events.Add(Events, "install:" + plan.Id);
        if (FailInstall)
        {
            throw new InvalidOperationException("install failed");
        }
        return plan.Id;
    }

    public void Activate(object installed)
    {
        Spec04Events.Add(Events, "activate:" + installed);
        if (FailActivate)
        {
            throw new InvalidOperationException("activate failed");
        }
    }

    public void Cleanup(object installed, CancellationToken cancellationToken)
    {
        if (CleanupDelayMs > 0)
        {
            Thread.Sleep(CleanupDelayMs);
        }
        Spec04Events.Add(Events, "cleanup:" + installed);
    }
}

public sealed class Spec04BorrowedResource
{
    public bool Closed { get; private set; }

    public void Close() => Closed = true;
}
