#nullable enable
using System.Text.Json.Nodes;
using Praxo.Core;
using Praxo.Core.Delegation;

namespace Praxo.PowerShell;

public sealed class DelegationHost04
{
    public DelegationNode04 RootNode { get; }
    public DelegationLimits04 Limits { get; }
    public GovernedDelegation04 Manager { get; }

    public DelegationHost04(
        DelegationNode04 root,
        DelegationLimits04 limits,
        int workers = 4,
        int capacity = 64,
        IDelegationRunner04? runner = null,
        System.Action? beforeClaim = null)
    {
        RootNode = root;
        Limits = limits;
        Manager = new GovernedDelegation04(root, workers, capacity, runner, beforeClaim);
    }

    public DelegationHandle04 RootHandle => Manager.Root;

    public DelegationUsage04 Usage => RootNode.Usage;

    public DelegationNode04? NodeOf(DelegationHandle04? handle)
        => handle?.Node;

    public DelegationHandle04 Launch(
        DelegationHandle04? parent,
        string prompt,
        string[]? tools,
        IPolicyHook? additionalPolicy = null)
        => Manager.Launch(parent!, prompt ?? "", tools ?? Array.Empty<string>(), additionalPolicy);

    public DelegationHandle04 LaunchJson(
        DelegationHandle04? parent,
        string json,
        IPolicyHook? additionalPolicy = null)
    {
        var (prompt, scope) = GovernedDelegation04.ParseLaunch(json);
        return Manager.Launch(parent!, prompt, scope, additionalPolicy);
    }

    public void Cancel(DelegationHandle04? handle)
        => Manager.Cancel(handle!);

    public SubagentTask? Check(DelegationHandle04 handle)
        => Manager.Check(handle);

    public SubagentTask Wait(
        DelegationHandle04 handle,
        TimeSpan? timeout = null,
        CancellationToken cancellationToken = default)
        => Manager.Wait(handle, timeout, cancellationToken);

    public bool Close(TimeSpan? timeout = null, CancellationToken cancellationToken = default)
        => Manager.Close(timeout, cancellationToken);

    public PreparedDelegationCall04 PrepareCall(
        DelegationNode04? node,
        string unit,
        string? tool,
        string sessionId)
    {
        if (node == null)
        {
            throw new DelegationException04("parent-denied", "unknown node");
        }
        if (unit == "modelCalls")
        {
            return node.PrepareModel(new Request());
        }
        if (unit == "toolCalls")
        {
            return node.PrepareTool(tool ?? "", null, sessionId);
        }
        throw new DelegationException04("unit-denied", "unhandled unit " + unit);
    }

    public static DelegationLimits04 CreateLimits(
        long childRuns,
        long modelCalls,
        long toolCalls,
        long maxDepth)
    {
        if (childRuns < 0 || childRuns > DelegationLimits04.MaxPortableInt
            || modelCalls < 0 || modelCalls > DelegationLimits04.MaxPortableInt
            || toolCalls < 0 || toolCalls > DelegationLimits04.MaxPortableInt
            || maxDepth < 0 || maxDepth > DelegationLimits04.MaxPortableInt)
        {
            throw new DelegationException04("input-denied", "limits require explicit portable integers");
        }
        return new DelegationLimits04(
            (int)childRuns,
            (int)modelCalls,
            (int)toolCalls,
            (int)maxDepth);
    }
}
