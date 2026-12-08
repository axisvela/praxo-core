using System.Reflection;
using System.Text.Json.Nodes;
using Praxo.Core;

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
