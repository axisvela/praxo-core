namespace Praxo.Core.Delegation;

public sealed class DelegationException04 : Exception
{
    public DelegationException04(string reason, string? message = null, string? code = null)
        : base(message ?? reason)
    {
        Reason = reason;
        Code = code ?? DefaultCode(reason);
    }

    public string Reason { get; }

    public string Code { get; }

    private static string DefaultCode(string reason) => reason switch
    {
        "scope-denied" => "AGENT_TOOL_NOT_ALLOWED",
        "policy-denied" => "AGENT_POLICY_DENIED",
        "policy-error" => "POLICY_ERROR",
        "cancelled" => "AGENT_CANCELLED",
        "budget-denied" => "AGENT_INVALID_OPTIONS",
        "input-denied" or "depth-denied" or "reset-denied" or "parent-denied"
            or "identity-denied" or "queue-full" or "unit-denied" => "AGENT_INVALID_OPTIONS",
        _ => "AGENT_INVALID_OPTIONS",
    };
}

public sealed class DelegationLimits04
{
    public const int MaxPortableInt = 2147483647;

    public DelegationLimits04(int childRuns, int modelCalls, int toolCalls, int maxDepth)
    {
        if (childRuns < 0 || childRuns > MaxPortableInt
            || modelCalls < 0 || modelCalls > MaxPortableInt
            || toolCalls < 0 || toolCalls > MaxPortableInt
            || maxDepth < 0 || maxDepth > MaxPortableInt)
        {
            throw new DelegationException04("input-denied", "limits require explicit portable integers");
        }
        ChildRuns = childRuns;
        ModelCalls = modelCalls;
        ToolCalls = toolCalls;
        MaxDepth = maxDepth;
    }

    public int ChildRuns { get; }

    public int ModelCalls { get; }

    public int ToolCalls { get; }

    public int MaxDepth { get; }

    public static DelegationLimits04 ParseLimits(string json)
        => DelegationInput04.ParseLimits(System.Text.Encoding.UTF8.GetBytes(json ?? ""));

    public static DelegationLimits04 ParseLimits(byte[] data) => DelegationInput04.ParseLimits(data);

    public static DelegationLimits04 ParseRootLimits(string json)
        => DelegationInput04.ParseRootLimits(System.Text.Encoding.UTF8.GetBytes(json ?? ""));

    public static DelegationLimits04 ParseRootLimits(byte[] data) => DelegationInput04.ParseRootLimits(data);
}

public sealed record DelegationUsage04(int ChildRuns, int ModelCalls, int ToolCalls);

public sealed class DelegationHandle04
{
    internal DelegationHandle04(GovernedDelegation04 manager, DelegationNode04 node, string id)
    {
        Manager = manager;
        Node = node;
        Id = id;
    }

    public string Id { get; }

    internal GovernedDelegation04 Manager { get; }

    internal DelegationNode04 Node { get; }
}

public sealed class DelegationRunContext04
{
    internal DelegationRunContext04(string taskId, DelegationNode04 node, SubagentRequest request)
    {
        TaskId = taskId;
        Node = node;
        Request = request;
    }

    public string TaskId { get; }

    public DelegationNode04 Node { get; }

    public SubagentRequest Request { get; }
}

public interface IDelegationRunner04
{
    Task<SubagentResult> RunAsync(DelegationRunContext04 context, CancellationToken cancellationToken);
}
