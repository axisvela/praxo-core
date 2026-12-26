#nullable enable
using System.Text.Json.Nodes;
using Praxo.Core;
using Praxo.Core.Config04;

namespace Praxo.PowerShell;

public class ConfigBindings04 : IConfigBindings04, IMcpServerPlanner04
{
    public IModel? DefaultModel { get; set; }
    public Func<string, string, IModel?>? ModelFactory { get; set; }
    public Func<string, string, ConfigModelHints04, IModel?>? ModelHintsFactory { get; set; }
    public Func<string, string, ITool?>? ToolFactory { get; set; }
    public IPolicyHook? PolicyHook { get; set; }
    public Func<string, IPolicyHook?>? PolicyFactory { get; set; }
    public Func<string, bool>? SupportsCapabilityResolver { get; set; }
    public Func<string, bool>? SupportsExtensionResolver { get; set; }
    public string[]? Capabilities { get; set; }
    public string[]? Extensions { get; set; }
    public Func<string, string, McpServerPlan04?>? McpPlanner { get; set; }
    public List<string> Events { get; } = new();

    public IModel Model(string adapter, string name)
        => ModelFactory?.Invoke(adapter, name)
            ?? DefaultModel
            ?? throw new InvalidOperationException("model binding is not supplied");

    public IModel ModelWithHints(string adapter, string name, ConfigModelHints04 hints)
        => ModelHintsFactory?.Invoke(adapter, name, hints)
            ?? ModelFactory?.Invoke(adapter, name)
            ?? DefaultModel
            ?? throw new InvalidOperationException("model binding is not supplied");

    public ITool Tool(string name, string binding)
        => ToolFactory?.Invoke(name, binding)
            ?? throw new InvalidOperationException("tool binding is not supplied");

    public IPolicyHook? Policy(string binding)
        => PolicyFactory != null ? PolicyFactory(binding) : PolicyHook;

    public bool SupportsCapability(string id)
        => SupportsCapabilityResolver != null
            ? SupportsCapabilityResolver(id)
            : Capabilities != null && Array.IndexOf(Capabilities, id) >= 0;

    public virtual bool SupportsExtension(string id)
        => SupportsExtensionResolver != null
            ? SupportsExtensionResolver(id)
            : Extensions != null && Array.IndexOf(Extensions, id) >= 0;

    public McpServerBinding04? McpServer(string id, string binding) => null;

    public McpServerPlan04 PlanMcpServer(string id, string binding)
    {
        Events.Add("mcp-plan:" + binding);
        return McpPlanner?.Invoke(id, binding)!;
    }
}

public sealed class ConfigExtensionBindings04 : ConfigBindings04, IConfigExtensionInstaller04
{
    public IConfigExtensionInstaller04? Installer { get; set; }
    public Func<string, JsonObject?, ExtensionPlan04?>? ExtensionPlanner { get; set; }
    public System.Action<ExtensionPlan04>? VerifyAction { get; set; }
    public Func<ExtensionPlan04, object?>? InstallAction { get; set; }
    public System.Action<object>? ActivateAction { get; set; }
    public System.Action<object, CancellationToken>? CleanupAction { get; set; }

    public override bool SupportsExtension(string id)
        => Installer != null || base.SupportsExtension(id) || ExtensionPlanner != null;

    public ExtensionPlan04 Plan(string id, JsonObject? config)
    {
        if (Installer != null)
        {
            return Installer.Plan(id, config);
        }
        Events.Add("plan:" + id);
        if (!SupportsExtension(id))
        {
            throw new NotSupportedException("extension is not declared by the host");
        }
        if (ExtensionPlanner != null)
        {
            return ExtensionPlanner(id, config)
                ?? throw new NotSupportedException("extension plan is unavailable");
        }
        return new ExtensionPlan04
        {
            Id = id,
            Version = "1.0.0",
            Digest = "sha256:fixture",
        };
    }

    public void Verify(ExtensionPlan04 plan)
    {
        if (Installer != null)
        {
            Installer.Verify(plan);
            return;
        }
        Events.Add("verify:" + plan.Id);
        VerifyAction?.Invoke(plan);
    }

    public object? Install(ExtensionPlan04 plan)
    {
        if (Installer != null)
        {
            return Installer.Install(plan);
        }
        Events.Add("install:" + plan.Id);
        return InstallAction != null ? InstallAction(plan) : plan.Id;
    }

    public void Activate(object installed)
    {
        if (Installer != null)
        {
            Installer.Activate(installed);
            return;
        }
        Events.Add("activate:" + installed);
        ActivateAction?.Invoke(installed);
    }

    public void Cleanup(object installed, CancellationToken cancellationToken)
    {
        if (Installer != null)
        {
            Installer.Cleanup(installed, cancellationToken);
            return;
        }
        Events.Add("cleanup:" + installed);
        CleanupAction?.Invoke(installed, cancellationToken);
    }
}
