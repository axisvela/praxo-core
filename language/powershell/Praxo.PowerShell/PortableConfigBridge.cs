using System.Text.Json.Nodes;
using Praxo.Core;
using CoreAction = Praxo.Core.Action;

namespace Praxo.PowerShell;

public sealed record DiagnosticView(string Stage, string Code, string[] Path, string Message);

public sealed class PortableBridgeException : Exception
{
    public IReadOnlyList<DiagnosticView> Diagnostics { get; }

    public PortableBridgeException(IReadOnlyList<DiagnosticView> diagnostics)
        : base(string.Join("; ", diagnostics.Select(item => item.Code)))
    {
        Diagnostics = diagnostics;
    }
}

public sealed record MCPServerBindingView(string Id, string Binding, string[] Capabilities);

public sealed class LoadResult
{
    public Agent Agent { get; }
    public string[] Extensions { get; }
    public string[] SkippedExtensions { get; }
    public string[] McpServers { get; }
    public string[] SkippedMcpServers { get; }

    internal LoadResult(
        Agent agent,
        string[] extensions,
        string[] skippedExtensions,
        string[] mcpServers,
        string[] skippedMcpServers)
    {
        Agent = agent;
        Extensions = extensions;
        SkippedExtensions = skippedExtensions;
        McpServers = mcpServers;
        SkippedMcpServers = skippedMcpServers;
    }
}

public static class PortableConfigBridge
{
    public static IReadOnlyList<DiagnosticView> Validate(byte[] data, bool allowNoPolicy)
    {
        return PortableConfig.Validate(data, allowNoPolicy)
            .Select(item => new DiagnosticView(
                item.Stage, item.Code, item.Path.ToArray(), item.Message))
            .ToArray();
    }

    public static LoadResult Load(
        byte[] data,
        Func<string, string, Func<Request, Response>> model,
        Func<string, string, Func<JsonObject, JsonNode>> tool,
        Func<string, Func<CoreAction, Decision>> policy,
        Func<string, bool> supportsCapability,
        Func<string, bool> supportsExtension,
        System.Action<string, JsonObject> extension,
        bool allowNoPolicy,
        int? maxStepsCeiling)
        => Load(data, model, tool, policy, supportsCapability, supportsExtension,
            extension, null, allowNoPolicy, maxStepsCeiling);

    public static LoadResult Load(
        byte[] data,
        Func<string, string, Func<Request, Response>> model,
        Func<string, string, Func<JsonObject, JsonNode>> tool,
        Func<string, Func<CoreAction, Decision>> policy,
        Func<string, bool> supportsCapability,
        Func<string, bool> supportsExtension,
        System.Action<string, JsonObject> extension,
        Func<string, string, MCPServerBindingView?>? mcpServer,
        bool allowNoPolicy,
        int? maxStepsCeiling)
    {
        var bindings = new DelegateBindings(
            model, tool, policy, supportsCapability, supportsExtension, extension, mcpServer);
        try
        {
            var result = PortableConfig.Load(data, bindings, allowNoPolicy, maxStepsCeiling);
            return new LoadResult(
                result.Agent,
                result.Report.Extensions.ToArray(),
                result.Report.SkippedExtensions.ToArray(),
                result.Report.McpServers.ToArray(),
                result.Report.SkippedMcpServers.ToArray());
        }
        catch (PortableConfigException error)
        {
            throw new PortableBridgeException(
                error.Diagnostics.Select(item => new DiagnosticView(
                    item.Stage, item.Code, item.Path.ToArray(), item.Message)).ToArray());
        }
    }

    private sealed class DelegateBindings : IPortableBindings
    {
        private readonly Func<string, string, Func<Request, Response>> _model;
        private readonly Func<string, string, Func<JsonObject, JsonNode>> _tool;
        private readonly Func<string, Func<CoreAction, Decision>> _policy;
        private readonly Func<string, bool> _supportsCapability;
        private readonly Func<string, bool> _supportsExtension;
        private readonly System.Action<string, JsonObject> _extension;
        private readonly Func<string, string, MCPServerBindingView?>? _mcpServer;

        internal DelegateBindings(
            Func<string, string, Func<Request, Response>> model,
            Func<string, string, Func<JsonObject, JsonNode>> tool,
            Func<string, Func<CoreAction, Decision>> policy,
            Func<string, bool> supportsCapability,
            Func<string, bool> supportsExtension,
            System.Action<string, JsonObject> extension,
            Func<string, string, MCPServerBindingView?>? mcpServer)
        {
            _model = model;
            _tool = tool;
            _policy = policy;
            _supportsCapability = supportsCapability;
            _supportsExtension = supportsExtension;
            _extension = extension;
            _mcpServer = mcpServer;
        }

        public IModel Model(string adapter, string name)
            => new DelegateModel(_model(adapter, name));

        public ITool Tool(string name, string binding)
            => new DelegateTool(name, _tool(name, binding));

        public IPolicyHook? Policy(string binding)
        {
            var hook = _policy(binding);
            return hook == null ? null : new DelegatePolicy(hook);
        }

        public bool SupportsCapability(string id) => _supportsCapability(id);

        public bool SupportsExtension(string id) => _supportsExtension(id);

        public void Extension(string id, JsonObject? config)
            => _extension(id, config ?? new JsonObject());

        public PortableMcpServerBinding? McpServer(string id, string binding)
        {
            var value = _mcpServer?.Invoke(id, binding);
            return value == null
                ? null
                : new PortableMcpServerBinding
                {
                    Id = value.Id,
                    Binding = value.Binding,
                    Capabilities = value.Capabilities,
                };
        }
    }

    private sealed class DelegateModel : IModel
    {
        private readonly Func<Request, Response> _generate;

        internal DelegateModel(Func<Request, Response> generate) => _generate = generate;

        public Response Generate(Request request) => _generate(request);
    }

    private sealed class DelegateTool : ITool
    {
        private readonly Func<JsonObject, JsonNode> _invoke;

        internal DelegateTool(string name, Func<JsonObject, JsonNode> invoke)
        {
            Name = name;
            Description = name;
            _invoke = invoke;
        }

        public string Name { get; }

        public string Description { get; }

        public JsonNode? Invoke(JsonObject arguments) => _invoke(arguments);
    }

    private sealed class DelegatePolicy : IPolicyHook
    {
        private readonly Func<CoreAction, Decision> _authorize;

        internal DelegatePolicy(Func<CoreAction, Decision> authorize) => _authorize = authorize;

        public Decision Authorize(CoreAction action) => _authorize(action);
    }
}
