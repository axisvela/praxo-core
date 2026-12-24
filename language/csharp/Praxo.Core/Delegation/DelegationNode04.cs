using System.Text.Json.Nodes;

namespace Praxo.Core.Delegation;

public sealed class DelegationNode04
{
    private readonly DelegationLedger04 _ledger;
    private readonly Dictionary<string, ITool> _scope;
    private readonly HashSet<string> _delegable;
    private readonly HashSet<string> _ceiling;
    private readonly List<IPolicyHook> _policies;
    private readonly IModel _model;
    private readonly CancellationTokenSource _cts;
    private int _cancelled;

    private DelegationNode04(
        IModel model,
        Dictionary<string, ITool> scope,
        IEnumerable<string> delegable,
        IEnumerable<string> ceiling,
        List<IPolicyHook> policies,
        DelegationLedger04 ledger,
        DelegationNode04? parent,
        int depth,
        CancellationToken cancellationToken)
    {
        _model = model;
        _scope = scope;
        _delegable = new HashSet<string>(delegable, StringComparer.Ordinal);
        _ceiling = new HashSet<string>(ceiling, StringComparer.Ordinal);
        _policies = policies;
        _ledger = ledger;
        Parent = parent;
        Depth = depth;
        _cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
    }

    public int Depth { get; }

    public DelegationNode04? Parent { get; }

    public CancellationToken CancellationToken => _cts.Token;

    public bool IsCancelled
        => Volatile.Read(ref _cancelled) != 0 || _cts.IsCancellationRequested
            || (Parent != null && Parent.IsCancelled);

    public IReadOnlyList<string> ScopeNames
        => _scope.Keys.OrderBy(name => name, StringComparer.Ordinal).ToArray();

    public IReadOnlyList<string> DelegableNames
        => _delegable.OrderBy(name => name, StringComparer.Ordinal).ToArray();

    public DelegationUsage04 Usage => _ledger.Usage();

    public static DelegationNode04 CreateRoot(
        IModel model,
        IEnumerable<ITool> tools,
        IEnumerable<string> delegable,
        IEnumerable<string> ceiling,
        IPolicyHook policy,
        DelegationLimits04 limits,
        CancellationToken cancellationToken = default)
    {
        if (model == null || policy == null || limits == null)
        {
            throw new DelegationException04("input-denied", "model, policy and limits are required");
        }
        var scope = new Dictionary<string, ITool>(StringComparer.Ordinal);
        if (tools != null)
        {
            foreach (var tool in tools)
            {
                if (tool == null || string.IsNullOrEmpty(tool.Name) || scope.ContainsKey(tool.Name))
                {
                    throw new DelegationException04("scope-denied", "invalid or duplicate tool");
                }
                scope[tool.Name] = tool;
            }
        }
        var delegableSet = new HashSet<string>(delegable ?? Array.Empty<string>(), StringComparer.Ordinal);
        foreach (var name in delegableSet)
        {
            if (!scope.ContainsKey(name))
            {
                throw new DelegationException04("scope-denied", "delegable tool missing from frozen scope");
            }
        }
        return new DelegationNode04(
            model,
            scope,
            delegableSet,
            ceiling ?? Array.Empty<string>(),
            new List<IPolicyHook> { policy },
            new DelegationLedger04(limits),
            null,
            0,
            cancellationToken);
    }

    public DelegationNode04 CreateChild(IEnumerable<string>? scope, IPolicyHook? additionalPolicy = null)
    {
        if (IsCancelled)
        {
            throw new DelegationException04("cancelled", "delegation node is canceled");
        }
        if (Depth >= _ledger.Limits.MaxDepth)
        {
            throw new DelegationException04("depth-denied", "delegation depth limit reached");
        }
        var names = scope?.ToArray() ?? Array.Empty<string>();
        var childScope = new Dictionary<string, ITool>(StringComparer.Ordinal);
        foreach (var name in names)
        {
            if (string.IsNullOrEmpty(name)
                || !_delegable.Contains(name)
                || !_ceiling.Contains(name)
                || !_scope.TryGetValue(name, out var tool))
            {
                throw new DelegationException04("scope-denied", "child tool exceeds delegable scope");
            }
            childScope[name] = tool;
        }
        var reservation = _ledger.Reserve(this, 0);
        reservation.Dispatch(_cts.Token);
        var policies = new List<IPolicyHook>(_policies);
        if (additionalPolicy != null)
        {
            policies.Add(additionalPolicy);
        }
        return new DelegationNode04(
            _model,
            childScope,
            names,
            _ceiling,
            policies,
            _ledger,
            this,
            Depth + 1,
            _cts.Token);
    }

    public void Cancel()
    {
        if (Interlocked.Exchange(ref _cancelled, 1) == 0)
        {
            try
            {
                _cts.Cancel();
            }
            catch (ObjectDisposedException)
            {
            }
        }
        _ledger.ReleaseCanceled();
    }

    public Decision Authorize(Praxo.Core.Action action)
    {
        if (IsCancelled)
        {
            throw new DelegationException04("cancelled", "delegation node is canceled");
        }
        if (action.Kind == "tool.invoke" && !_scope.ContainsKey(action.ToolName ?? ""))
        {
            throw new DelegationException04("scope-denied", "tool is outside frozen delegation scope");
        }
        foreach (var hook in _policies)
        {
            var owned = new Praxo.Core.Action
            {
                Kind = action.Kind,
                SessionId = action.SessionId,
                ToolName = action.ToolName,
                Arguments = action.Arguments != null ? (JsonObject)action.Arguments.DeepClone() : null,
            };
            Decision decision;
            try
            {
                decision = hook.Authorize(owned);
            }
            catch (DelegationException04)
            {
                throw;
            }
            catch (Exception)
            {
                throw new DelegationException04("policy-error", "delegation policy backend failed");
            }
            if (decision == null)
            {
                throw new DelegationException04("policy-error", "delegation policy returned no decision");
            }
            if (!decision.Allowed)
            {
                return Decision.Deny(decision.Reason);
            }
        }
        return Decision.Allow("ok");
    }

    public PreparedDelegationCall04 PrepareModel(Request request)
    {
        if (IsCancelled)
        {
            throw new DelegationException04("cancelled", "delegation node is canceled");
        }
        var reservation = _ledger.Reserve(this, 1);
        return new PreparedDelegationCall04(reservation, null, () => _model.Generate(request));
    }

    public PreparedDelegationCall04 PrepareTool(
        string name,
        JsonObject? arguments = null,
        string sessionId = "")
    {
        if (IsCancelled)
        {
            throw new DelegationException04("cancelled", "delegation node is canceled");
        }
        var owned = arguments != null ? (JsonObject)arguments.DeepClone() : new JsonObject();
        void AuthorizeNow() => RequireAuthorized(new Praxo.Core.Action
        {
            Kind = "tool.invoke",
            SessionId = sessionId,
            ToolName = name,
            Arguments = (JsonObject)owned.DeepClone(),
        });
        AuthorizeNow();
        var reservation = _ledger.Reserve(this, 2);
        return new PreparedDelegationCall04(
            reservation,
            AuthorizeNow,
            () => _scope[name].Invoke((JsonObject)owned.DeepClone()));
    }

    public RunResult Run(Session session, string prompt, CancellationToken cancellationToken = default)
    {
        using var runCts = CancellationTokenSource.CreateLinkedTokenSource(_cts.Token, cancellationToken);
        runCts.Token.ThrowIfCancellationRequested();
        var sessionId = session.Id;
        var registry = new ToolRegistry();
        var names = _scope.Keys.OrderBy(name => name, StringComparer.Ordinal).ToArray();
        foreach (var name in names)
        {
            registry.Register(new BudgetTool04(this, _scope[name], sessionId, runCts.Token));
        }
        var agent = new Agent(new AgentOptions(new BudgetModel04(this, runCts.Token))
        {
            Tools = registry,
            Policy = new NodePolicyHook04(this),
            Scope = names.Length > 0 ? ToolScope.Named(names) : ToolScope.None(),
            MaxSteps = 8,
            CancellationToken = runCts.Token,
        });
        return agent.Run(session, prompt);
    }

    private void RequireAuthorized(Praxo.Core.Action action)
    {
        var decision = Authorize(action);
        if (!decision.Allowed)
        {
            throw new DelegationException04("policy-denied", decision.Reason);
        }
    }

    private sealed class BudgetModel04 : IModel
    {
        private readonly DelegationNode04 _node;
        private readonly CancellationToken _token;

        public BudgetModel04(DelegationNode04 node, CancellationToken token)
        {
            _node = node;
            _token = token;
        }

        public Response Generate(Request request)
        {
            _token.ThrowIfCancellationRequested();
            var call = _node.PrepareModel(request);
            return (Response)call.Dispatch(_token)!;
        }
    }

    private sealed class BudgetTool04 : ITool
    {
        private readonly DelegationNode04 _node;
        private readonly ITool _inner;
        private readonly string _sessionId;
        private readonly CancellationToken _token;

        public BudgetTool04(DelegationNode04 node, ITool inner, string sessionId, CancellationToken token)
        {
            _node = node;
            _inner = inner;
            _sessionId = sessionId;
            _token = token;
            Name = inner.Name;
            Description = inner.Description;
        }

        public string Name { get; }

        public string Description { get; }

        public JsonNode? Invoke(JsonObject arguments)
        {
            _token.ThrowIfCancellationRequested();
            var call = _node.PrepareTool(Name, arguments, _sessionId);
            return (JsonNode?)call.Dispatch(_token);
        }
    }

    private sealed class NodePolicyHook04 : IPolicyHook
    {
        private readonly DelegationNode04 _node;

        public NodePolicyHook04(DelegationNode04 node)
        {
            _node = node;
        }

        public Decision Authorize(Praxo.Core.Action action) => _node.Authorize(action);
    }
}
