using System.Text.Json.Nodes;

namespace Praxo.Core.Config04;

public sealed class ConfigDiagnostic04
{
    private readonly string[] _path;

    public ConfigDiagnostic04(string stage, string code, IEnumerable<string>? path, string message)
    {
        Stage = stage;
        Code = code;
        _path = path?.ToArray() ?? Array.Empty<string>();
        Path = Array.AsReadOnly(_path);
        Message = message;
    }

    public string Stage { get; }

    public string Code { get; }

    public IReadOnlyList<string> Path { get; }

    public string Message { get; }

    public ConfigDiagnostic04 Copy() => new(Stage, Code, _path.ToArray(), Message);
}

public sealed class PortableConfig04Exception : Exception
{
    public PortableConfig04Exception(IReadOnlyList<ConfigDiagnostic04> diagnostics, ConfigAssemblyReport04? report = null)
        : base(string.Join("; ", diagnostics.Select(item => item.Code)))
    {
        Diagnostics = diagnostics;
        Report = report;
    }

    public IReadOnlyList<ConfigDiagnostic04> Diagnostics { get; }

    public ConfigAssemblyReport04? Report { get; }
}

public sealed class ConfigModelHints04
{
    public string? BaseUrl { get; init; }

    public string? CredentialEnv { get; init; }

    public long? TimeoutMs { get; init; }
}

public sealed class McpServerBinding04
{
    public string Id { get; init; } = "";

    public string Binding { get; init; } = "";

    public IReadOnlyList<string> Capabilities { get; init; } = Array.Empty<string>();

    public object? Value { get; init; }
}

public sealed class McpBindingAbsent04Exception : Exception
{
    public McpBindingAbsent04Exception(string message = "MCP binding is absent")
        : base(message)
    {
    }
}

public interface IMcpTransport04
{
    void Close(CancellationToken cancellationToken);
}

public sealed class McpServerPlan04
{
    public McpServerPlan04(McpServerBinding04 binding, Func<CancellationToken, IMcpTransport04>? open = null)
    {
        Binding = binding;
        Open = open;
    }

    public McpServerBinding04 Binding { get; }

    public Func<CancellationToken, IMcpTransport04>? Open { get; }
}

public interface IMcpServerPlanner04
{
    McpServerPlan04 PlanMcpServer(string id, string binding);
}

public sealed class ExtensionPlan04
{
    public string Id { get; init; } = "";

    public string Version { get; init; } = "";

    public string Digest { get; init; } = "";

    public IReadOnlyList<string> Permissions { get; init; } = Array.Empty<string>();
}

public interface IConfigExtensionInstaller04
{
    ExtensionPlan04 Plan(string id, JsonObject? config);

    void Verify(ExtensionPlan04 plan);

    object? Install(ExtensionPlan04 plan);

    void Activate(object installed);

    void Cleanup(object installed, CancellationToken cancellationToken);
}

public interface IConfigBindings04
{
    IModel Model(string adapter, string name);

    IModel ModelWithHints(string adapter, string name, ConfigModelHints04 hints)
        => Model(adapter, name);

    ITool Tool(string name, string binding);

    IPolicyHook? Policy(string binding);

    bool SupportsCapability(string id);

    bool SupportsExtension(string id) => false;

    McpServerBinding04? McpServer(string id, string binding) => null;
}

public sealed class PartialResourceException : Exception
{
    public PartialResourceException(object? resource, string message)
        : base(message)
    {
        Resource = resource;
    }

    public PartialResourceException(object? resource, string message, Exception innerException)
        : base(message, innerException)
    {
        Resource = resource;
    }

    public object? Resource { get; }
}

public sealed class ConfigAssemblyReport04
{
    private readonly List<string> _extensions = new();
    private readonly List<string> _skippedExtensions = new();
    private readonly List<string> _mcpServers = new();
    private readonly List<string> _skippedMcpServers = new();

    public IReadOnlyList<string> Extensions => _extensions.ToArray();

    public IReadOnlyList<string> SkippedExtensions => _skippedExtensions.ToArray();

    public IReadOnlyList<string> McpServers => _mcpServers.ToArray();

    public IReadOnlyList<string> SkippedMcpServers => _skippedMcpServers.ToArray();

    public string Revision { get; internal set; } = "";

    internal List<string> MutableExtensions => _extensions;

    internal List<string> MutableSkippedExtensions => _skippedExtensions;

    internal List<string> MutableMcpServers => _mcpServers;

    internal List<string> MutableSkippedMcpServers => _skippedMcpServers;

    internal ConfigLifetime04? Lifetime { get; set; }

    public IReadOnlyList<ConfigDiagnostic04> Release(TimeSpan? timeout = null)
        => Lifetime?.Release(timeout) ?? Array.Empty<ConfigDiagnostic04>();

    public Task<IReadOnlyList<ConfigDiagnostic04>> ReleaseAsync(
        TimeSpan? timeout = null,
        CancellationToken cancellationToken = default)
        => Lifetime?.ReleaseAsync(timeout, cancellationToken)
            ?? Task.FromResult<IReadOnlyList<ConfigDiagnostic04>>(Array.Empty<ConfigDiagnostic04>());
}

public sealed class ConfigAssembly04Result
{
    internal ConfigAssembly04Result(
        Agent? agent,
        ConfigAssemblyReport04 report,
        IReadOnlyList<ConfigDiagnostic04> diagnostics)
    {
        Agent = agent;
        Report = report;
        Diagnostics = diagnostics.Select(item => item.Copy()).ToArray();
    }

    public Agent? Agent { get; }

    public ConfigAssemblyReport04 Report { get; }

    public IReadOnlyList<ConfigDiagnostic04> Diagnostics { get; }

    public bool Succeeded => Agent != null && Diagnostics.Count == 0;
}
