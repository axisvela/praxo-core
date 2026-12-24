using System.Text;
using System.Text.Json.Nodes;
using Praxo.Core;
using Praxo.Core.Config04;
using Praxo.Core.Delegation;

namespace Praxo.Tests;

public static class Spec04Paths
{
    public static string FindRepoRoot()
    {
        foreach (var start in new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory })
        {
            var directory = new DirectoryInfo(start);
            while (directory != null)
            {
                if (File.Exists(Path.Combine(directory.FullName, "spec", "proposals", "0.4.0", "config-manifest.json")))
                {
                    return directory.FullName;
                }
                directory = directory.Parent;
            }
        }
        throw new InvalidOperationException("repository root with spec/proposals/0.4.0 not found");
    }

    public static byte[] ToSpec04Bytes(byte[] raw)
    {
        var from = Encoding.UTF8.GetBytes("\"contractVersion\": \"0.3.0\"");
        var to = Encoding.UTF8.GetBytes("\"contractVersion\": \"0.4.0\"");
        var output = new MemoryStream();
        var index = 0;
        while (index < raw.Length)
        {
            if (index + from.Length <= raw.Length && raw.AsSpan(index, from.Length).SequenceEqual(from))
            {
                output.Write(to, 0, to.Length);
                index += from.Length;
            }
            else
            {
                output.WriteByte(raw[index]);
                index++;
            }
        }
        return output.ToArray();
    }

    public static void Require(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }

    public static void ThrowsReason(string reason, System.Action action, string context)
    {
        try
        {
            action();
        }
        catch (DelegationException04 error) when (error.Reason == reason)
        {
            return;
        }
        throw new InvalidOperationException($"{context}: expected {reason}");
    }

    public static byte[] Utf8(string text) => Encoding.UTF8.GetBytes(text);
}

public sealed class AllowPolicy04 : IPolicyHook
{
    public Decision Authorize(Praxo.Core.Action action) => Decision.Allow("ok");
}

public class Spec04Bindings : IConfigBindings04, IConfigExtensionInstaller04
{
    public IModel? DefaultModel { get; set; }

    public Func<string, string, IModel>? ModelFactory { get; set; }

    public Func<JsonObject, JsonNode?>? ToolBehavior { get; set; }

    public IPolicyHook? PolicyHook { get; set; } = new AllowPolicy04();

    public HashSet<string> Capabilities { get; } = new(StringComparer.Ordinal) { "final-tool-reauthorization" };

    public HashSet<string> Extensions { get; } = new(StringComparer.Ordinal);

    public Dictionary<string, ITool> Tools { get; } = new(StringComparer.Ordinal);

    public Dictionary<string, McpServerBinding04> McpServers { get; } = new(StringComparer.Ordinal);

    public Dictionary<string, Func<IMcpTransport04>?> McpOpeners { get; } = new(StringComparer.Ordinal);

    public bool PermissiveTools { get; set; } = true;

    public bool PermissiveCapabilities { get; set; } = true;

    public bool PermissiveExtensions { get; set; } = true;

    public bool McpPlannerStyle { get; set; }

    public int ModelFactoryCalls { get; private set; }

    public List<string> Events { get; } = new();

    public Func<string, ExtensionPlan04>? PlanOverride { get; set; }

    public Action<ExtensionPlan04>? VerifyAction { get; set; }

    public Func<ExtensionPlan04, object?>? InstallAction { get; set; }

    public Action<object>? ActivateAction { get; set; }

    public Action<object>? CleanupAction { get; set; }

    public IModel Model(string adapter, string name)
    {
        ModelFactoryCalls++;
        return ModelFactory != null ? ModelFactory(adapter, name) : DefaultModel ?? new StaticModel("done");
    }

    public virtual ITool Tool(string name, string binding)
    {
        if (Tools.TryGetValue(name, out var tool) || Tools.TryGetValue(binding, out tool))
        {
            return tool;
        }
        if (!PermissiveTools)
        {
            throw new InvalidOperationException($"tool binding missing: {name}");
        }
        return new FuncTool(name, name, args => ToolBehavior != null ? ToolBehavior(args) : args.DeepClone());
    }

    public virtual IPolicyHook? Policy(string binding) => PolicyHook;

    public bool SupportsCapability(string id) => PermissiveCapabilities || Capabilities.Contains(id);

    public bool SupportsExtension(string id) => PermissiveExtensions || Extensions.Contains(id);

    public virtual McpServerBinding04? McpServer(string id, string binding)
    {
        if (McpPlannerStyle)
        {
            throw new InvalidOperationException("McpServer called on planner-only bindings");
        }
        return McpServers.TryGetValue(binding, out var value) ? value : null;
    }

    public ExtensionPlan04 Plan(string id, JsonObject? config)
    {
        Events.Add("plan:" + id);
        return PlanOverride != null
            ? PlanOverride(id)
            : new ExtensionPlan04 { Id = id, Version = "1.0.0", Digest = "sha256:fixture" };
    }

    public void Verify(ExtensionPlan04 plan)
    {
        Events.Add("verify:" + plan.Id);
        VerifyAction?.Invoke(plan);
    }

    public object? Install(ExtensionPlan04 plan)
    {
        Events.Add("install:" + plan.Id);
        return InstallAction != null ? InstallAction(plan) : plan.Id;
    }

    public void Activate(object installed)
    {
        Events.Add("activate:" + installed);
        ActivateAction?.Invoke(installed);
    }

    public void Cleanup(object installed, CancellationToken cancellationToken)
    {
        Events.Add("cleanup:" + installed);
        CleanupAction?.Invoke(installed);
    }
}

public sealed class PlannerSpec04Bindings : Spec04Bindings, IMcpServerPlanner04
{
    public Func<string, string, McpServerPlan04>? Planner { get; set; }

    public McpServerPlan04 PlanMcpServer(string id, string binding)
    {
        if (Planner != null)
        {
            return Planner(id, binding);
        }
        if (McpServers.TryGetValue(binding, out var value))
        {
            var open = McpOpeners.TryGetValue(binding, out var opener) ? opener : null;
            return new McpServerPlan04(value, open == null ? null : _ => open());
        }
        throw new McpBindingAbsent04Exception();
    }
}

public sealed class Spec04Transport : IMcpTransport04
{
    private readonly System.Action? _onClose;

    public Spec04Transport(System.Action? onClose = null)
    {
        _onClose = onClose;
    }

    public void Close(CancellationToken cancellationToken) => _onClose?.Invoke();
}
