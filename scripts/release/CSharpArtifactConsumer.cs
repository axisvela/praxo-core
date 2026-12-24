using System.Reflection;
using System.Text.Json.Nodes;
using Praxo.Core;
using Praxo.Core.Config04;
using Praxo.Core.Delegation;

var expected = Environment.GetEnvironmentVariable("PRAXO_EXPECTED_VERSION") ?? "";
var assembly = typeof(Agent).Assembly;
var informational = assembly
    .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?
    .InformationalVersion ?? "";
if (!string.IsNullOrEmpty(expected) && !informational.StartsWith(expected, StringComparison.Ordinal))
{
    throw new Exception($"unexpected SDK version: {informational}");
}

var echoCalls = 0;
var tools = new ToolRegistry();
tools.Register(new FuncTool("echo", "Echo", args =>
{
    echoCalls += 1;
    return args.DeepClone();
}));
var allowed = new Agent(new AgentOptions(new ToolModel())
{
    Tools = tools,
    Scope = ToolScope.Named("echo"),
    Policy = new AllowPolicy(),
});
var result = allowed.Run(new Session("nupkg-allow"), "go");
if (result.Output != "done" || echoCalls != 1)
{
    throw new Exception("governed allow path failed");
}

ExpectInvalid(new AgentOptions(new ToolModel())
{
    Tools = tools,
    Scope = ToolScope.None(),
}, "policy is required");
ExpectInvalid(new AgentOptions(new ToolModel())
{
    Tools = tools,
    Policy = new AllowPolicy(),
}, "explicit tool scope required");

var hiddenEffects = 0;
var hiddenTools = new ToolRegistry();
hiddenTools.Register(new FuncTool("hidden", "Hidden", args =>
{
    hiddenEffects += 1;
    return args.DeepClone();
}));
var hiddenModel = new HiddenModel();
try
{
    new Agent(new AgentOptions(hiddenModel)
    {
        Tools = hiddenTools,
        Scope = ToolScope.None(),
        Policy = new AllowPolicy(),
    }).Run(new Session("nupkg-none"), "go");
    throw new Exception("None scope allowed a tool call");
}
catch (PraxoException error)
{
    if (error.Code != "AGENT_TOOL_NOT_ALLOWED")
    {
        throw;
    }
}
if (!hiddenModel.Advertised || hiddenEffects != 0)
{
    throw new Exception("None scope advertised or executed a tool");
}

var blockedEffects = 0;
var blockedTools = new ToolRegistry();
blockedTools.Register(new FuncTool("blocked", "Blocked", args =>
{
    blockedEffects += 1;
    return args.DeepClone();
}));
try
{
    new Agent(new AgentOptions(new ToolModel("blocked"))
    {
        Tools = blockedTools,
        Scope = ToolScope.Named("blocked"),
        Policy = new DenyPolicy(),
    }).Run(new Session("nupkg-deny"), "go");
    throw new Exception("deny path was not enforced");
}
catch (PraxoException error)
{
    if (error.Code != "AGENT_POLICY_DENIED")
    {
        throw;
    }
}
if (blockedEffects != 0)
{
    throw new Exception("denied tool ran");
}

Console.WriteLine("nupkg consumer governed allow/deny passed");

var configJson = """
{
  "apiVersion": "praxo.config/v1",
  "contractVersion": "0.4.0",
  "agent": {
    "model": {"adapter": "fixture", "model": "fixture"},
    "governance": {
      "policy": {"mode": "required", "binding": "policy.read.v1"},
      "toolScope": {"mode": "none"}
    },
    "requirements": ["final-tool-reauthorization"]
  },
  "mcpServers": [{
    "id": "catalog.v1",
    "transport": "host-bound",
    "binding": "mcp.catalog.v1",
    "capabilities": ["tools.list", "tools.call"]
  }]
}
""";
var config = PortableConfig04.Assemble(configJson, new ConsumerConfigBindings());
if (!config.Succeeded || config.Agent == null || config.Diagnostics.Count != 0
    || config.Report.Revision.Length != 64)
{
    throw new Exception("nupkg 0.4.0 config assembly failed");
}
if (config.Agent.Run(new Session("nupkg-config"), "go").Output != "done"
    || config.Report.Release().Count != 0)
{
    throw new Exception("nupkg 0.4.0 config agent or release failed");
}
var legacyConfig = PortableConfig04.Assemble(
    configJson.Replace("\"0.4.0\"", "\"0.3.0\"", StringComparison.Ordinal),
    new ConsumerConfigBindings());
if (legacyConfig.Succeeded
    || !legacyConfig.Diagnostics.Any(item => item.Code == "CONFIG_CONTRACT_UNSUPPORTED"))
{
    throw new Exception("nupkg 0.4.0 config loader accepted a 0.3.0 document");
}
Console.WriteLine("nupkg consumer config assembly passed");

var readCalls = 0;
var delegationTool = new FuncTool("read", "Read", args =>
{
    readCalls += 1;
    return args.DeepClone();
});
var delegationRoot = DelegationNode04.CreateRoot(
    new ToolModel("read"),
    new ITool[] { delegationTool },
    new[] { "read" },
    new[] { "read" },
    new AllowPolicy(),
    new DelegationLimits04(1, 4, 1, 1));
var delegation = new GovernedDelegation04(delegationRoot, workers: 1, capacity: 4);
try
{
    delegation.Launch(delegation.Root, "deny", new[] { "other" });
    throw new Exception("nupkg delegation accepted an unlisted tool");
}
catch (DelegationException04 error) when (error.Reason == "scope-denied")
{
}
var handle = delegation.Launch(delegation.Root, "read", new[] { "read" });
var task = delegation.Wait(handle, TimeSpan.FromSeconds(10));
if (task.Status != SubagentStatus.Completed || task.Output != "done" || readCalls != 1)
{
    throw new Exception("nupkg delegation child run failed");
}
if (delegationRoot.Usage != new DelegationUsage04(1, 2, 1)
    || !delegation.Close(TimeSpan.FromSeconds(3)))
{
    throw new Exception("nupkg delegation usage or close failed");
}
Console.WriteLine("nupkg consumer delegation passed");

static void ExpectInvalid(AgentOptions options, string marker)
{
    try
    {
        new Agent(options);
    }
    catch (InvalidOperationException error)
    {
        if (!error.Message.Contains(marker, StringComparison.Ordinal))
        {
            throw;
        }
        return;
    }
    throw new Exception($"expected invalid options: {marker}");
}

sealed class ToolModel : IModel
{
    private readonly string _name;
    private int _step;

    public ToolModel(string name = "echo")
    {
        _name = name;
    }

    public Response Generate(Request request)
    {
        if (_step++ == 0)
        {
            return new Response
            {
                Message = Message.Assistant("", new[]
                {
                    new ToolCall
                    {
                        Id = "c1",
                        Name = _name,
                        Arguments = new JsonObject(),
                    },
                }),
            };
        }
        return new Response { Message = Message.Assistant("done") };
    }
}

sealed class HiddenModel : IModel
{
    public bool Advertised { get; private set; }

    public Response Generate(Request request)
    {
        Advertised = request.Tools.Count == 0;
        return new Response
        {
            Message = Message.Assistant("", new[]
            {
                new ToolCall
                {
                    Id = "c1",
                    Name = "hidden",
                    Arguments = new JsonObject(),
                },
            }),
        };
    }
}

sealed class AllowPolicy : IPolicyHook
{
    public Decision Authorize(Praxo.Core.Action action) => Decision.Allow("ok");
}

sealed class DenyPolicy : IPolicyHook
{
    public Decision Authorize(Praxo.Core.Action action) =>
        action.Kind == "tool.invoke" ? Decision.Deny("denied") : Decision.Allow("ok");
}

sealed class DoneModel : IModel
{
    public Response Generate(Request request) =>
        new() { Message = Message.Assistant("done") };
}

sealed class ConsumerConfigBindings : IConfigBindings04
{
    public IModel Model(string adapter, string name) => new DoneModel();

    public ITool Tool(string name, string binding) =>
        throw new InvalidOperationException("tool is not bound");

    public IPolicyHook? Policy(string binding) =>
        binding == "policy.read.v1" ? new AllowPolicy() : null;

    public bool SupportsCapability(string id) => id == "final-tool-reauthorization";

    public McpServerBinding04? McpServer(string id, string binding) =>
        id == "catalog.v1" && binding == "mcp.catalog.v1"
            ? new McpServerBinding04
            {
                Id = id,
                Binding = binding,
                Capabilities = new[] { "tools.list", "tools.call" },
            }
            : null;
}
