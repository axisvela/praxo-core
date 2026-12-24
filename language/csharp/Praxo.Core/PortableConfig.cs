using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.Core;

internal sealed class PortableDiagnostic
{
    public string Stage { get; init; } = "";

    public string Code { get; init; } = "";

    public IReadOnlyList<string> Path { get; init; } = Array.Empty<string>();

    public string Message { get; init; } = "";
}

internal sealed class PortableConfigException : Exception
{
    public IReadOnlyList<PortableDiagnostic> Diagnostics { get; }

    public PortableConfigException(IReadOnlyList<PortableDiagnostic> diagnostics)
        : base(string.Join("; ", diagnostics.Select(item => item.Code)))
    {
        Diagnostics = diagnostics;
    }
}

internal sealed class PortableMcpServerBinding
{
    public string Id { get; init; } = "";

    public string Binding { get; init; } = "";

    public IReadOnlyList<string> Capabilities { get; init; } = Array.Empty<string>();
}

internal sealed class PortableAssemblyReport
{
    public List<string> Extensions { get; } = new();

    public List<string> SkippedExtensions { get; } = new();

    public List<string> McpServers { get; } = new();

    public List<string> SkippedMcpServers { get; } = new();
}

internal sealed class PortableModelHints
{
    public string? BaseUrl { get; init; }

    public string? CredentialEnv { get; init; }

    public long? TimeoutMs { get; init; }
}

internal sealed class PortableExtensionPlan
{
    public string Id { get; init; } = "";

    public string Version { get; init; } = "";

    public string Digest { get; init; } = "";

    public IReadOnlyList<string> Permissions { get; init; } = Array.Empty<string>();
}

internal interface IPortableExtensionInstaller
{
    PortableExtensionPlan Plan(string id, JsonObject? config);

    void Install(PortableExtensionPlan plan);

    void Activate(PortableExtensionPlan plan);

    void Cleanup(PortableExtensionPlan plan)
    {
    }
}

internal interface IPortableBindings
{
    IModel Model(string adapter, string name);

    IModel ModelWithHints(string adapter, string name, PortableModelHints hints)
        => Model(adapter, name);

    ITool Tool(string name, string binding);

    IPolicyHook? Policy(string binding);

    bool SupportsCapability(string id);

    bool SupportsExtension(string id);

    void Extension(string id, JsonObject? config);

    PortableMcpServerBinding? McpServer(string id, string binding)
        => null;
}

internal static partial class PortableConfig
{
    private const string ApiVersion = "praxo.config/v1";
    private const string LegacyContractVersion = "0.3.0";
    private const long MaxPortableInt = 2147483647;
    private const int MaxInputBytes = 1 << 20;
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private static readonly System.Text.RegularExpressions.Regex Semver =
        new("^[0-9]+\\.[0-9]+\\.[0-9]+$");
    private static readonly System.Text.RegularExpressions.Regex EnvName =
        new("^[A-Za-z_][A-Za-z0-9_]*$");
    private static readonly System.Text.RegularExpressions.Regex Requirement =
        new("^[a-z0-9][a-z0-9.-]*$");
    private static readonly System.Text.RegularExpressions.Regex ExtensionId =
        new("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$");

    public static IReadOnlyList<PortableDiagnostic> Validate(byte[] data, bool allowNoPolicy)
    {
        var (document, error) = Parse(data);
        if (error != null)
        {
            return new[] { error };
        }
        return ValidateDocument(document!, allowNoPolicy);
    }

    public static IReadOnlyList<PortableDiagnostic> ValidateFile(string path, bool allowNoPolicy)
        => Validate(File.ReadAllBytes(path), allowNoPolicy);

    public static (Agent Agent, PortableAssemblyReport Report) Load(
        byte[] data,
        IPortableBindings bindings,
        bool allowNoPolicy,
        int? maxStepsCeiling)
    {
        var (document, error) = Parse(data);
        if (error != null)
        {
            throw new PortableConfigException(new[] { error });
        }
        var diagnostics = ValidateDocument(document!, allowNoPolicy);
        if (diagnostics.Count > 0)
        {
            throw new PortableConfigException(diagnostics);
        }
        return Assemble(document!, bindings, maxStepsCeiling);
    }

    private static List<PortableDiagnostic> ValidateDocument(JsonObject document, bool allowNoPolicy)
    {
        var diagnostics = new List<PortableDiagnostic>();
        AddSchema(diagnostics, document);
        AddSemantics(diagnostics, document, allowNoPolicy);
        return diagnostics
            .OrderBy(item => StageOrder(item.Stage))
            .ThenBy(item => string.Join(".", item.Path), StringComparer.Ordinal)
            .ThenBy(item => item.Code, StringComparer.Ordinal)
            .ToList();
    }

    private static int StageOrder(string stage) => stage switch
    {
        "parse" => 0,
        "schema" => 1,
        "semantics" => 2,
        "binding" => 3,
        _ => 4,
    };
}
