using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class AgentGovernanceContractTests
{
    public static int Run()
    {
        GovernedRequiresPolicy();
        AllowNoPolicyPermitsAbsence();
        GovernedRequiresScope();
        NoneScopeExposesNoTools();
        NamedScopeFiltersTools();
        AllRegisteredSnapshots();
        NamedScopeRejectsUnregistered();
        ConflictRejectsAllowedTools();
        LegacyPreservesPermissive();
        return 9;
    }

    private static void GovernedRequiresPolicy()
    {
        var error = Capture(() => new Agent(new AgentOptions(new StaticModel("done"))
        {
            Scope = ToolScope.None(),
        }));
        Check(error is InvalidOperationException, "governed policy error");
        Check(error!.Message.Contains("policy"), "governed policy message");
    }

    private static void AllowNoPolicyPermitsAbsence()
    {
        var options = new AgentOptions(new StaticModel("done"))
        {
            AllowNoPolicy = true,
            Scope = ToolScope.None(),
        };
        Check(new Agent(options).Run(new Session("s1"), "go").Output == "done",
            "allow no policy");
    }

    private static void GovernedRequiresScope()
    {
        var error = Capture(() => new Agent(new AgentOptions(new StaticModel("done"))
        {
            AllowNoPolicy = true,
        }));
        Check(error is InvalidOperationException, "governed scope error");
        Check(error!.Message.Contains("tool scope"), "governed scope message");
    }

    private static void NoneScopeExposesNoTools()
    {
        var model = new CaptureToolsModel();
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("echo", "echo", _ => new JsonObject()));
        var options = new AgentOptions(model)
        {
            AllowNoPolicy = true,
            Scope = ToolScope.None(),
            Tools = tools,
        };
        new Agent(options).Run(new Session("s1"), "go");
        Check(model.Tools.Count == 0, "none scope empty");
    }

    private static void NamedScopeFiltersTools()
    {
        var model = new CaptureToolsModel();
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("echo", "echo", _ => new JsonObject()));
        tools.Register(new FuncTool("other", "other", _ => new JsonObject()));
        var options = new AgentOptions(model)
        {
            AllowNoPolicy = true,
            Scope = ToolScope.Named("echo"),
            Tools = tools,
        };
        new Agent(options).Run(new Session("s1"), "go");
        Check(string.Join(",", model.Tools) == "echo", "named scope filter");
    }

    private static void AllRegisteredSnapshots()
    {
        var model = new CaptureToolsModel();
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("echo", "echo", _ => new JsonObject()));
        var options = new AgentOptions(model)
        {
            AllowNoPolicy = true,
            Scope = ToolScope.AllRegistered(),
            Tools = tools,
        };
        var agent = new Agent(options);
        tools.Register(new FuncTool("later", "later", _ => new JsonObject()));
        agent.Run(new Session("s1"), "go");
        Check(string.Join(",", model.Tools) == "echo", "all-registered snapshot");
    }

    private static void NamedScopeRejectsUnregistered()
    {
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("echo", "echo", _ => new JsonObject()));
        var error = Capture(() => new Agent(new AgentOptions(new StaticModel("done"))
        {
            AllowNoPolicy = true,
            Scope = ToolScope.Named("missing"),
            Tools = tools,
        }));
        Check(error is InvalidOperationException, "unregistered scope error");
        Check(error!.Message.Contains("unregistered"), "unregistered scope message");
    }

    private static void ConflictRejectsAllowedTools()
    {
        var options = new AgentOptions(new StaticModel("done"))
        {
            AllowNoPolicy = true,
            Scope = ToolScope.None(),
        };
        options.AllowedTools.Add("echo");
        var error = Capture(() => new Agent(options));
        Check(error is InvalidOperationException, "scope conflict error");
        Check(error!.Message.Contains("must not be combined"), "scope conflict message");
    }

    private static void LegacyPreservesPermissive()
    {
        var result = new Agent(new AgentOptions.Legacy(new StaticModel("done")))
            .Run(new Session("s1"), "go");
        Check(result.Output == "done", "legacy permissive run");
    }

    private static Exception? Capture(System.Action action)
    {
        try
        {
            action();
            return null;
        }
        catch (Exception error)
        {
            return error;
        }
    }

    private static void Check(bool condition, string detail)
    {
        if (!condition)
        {
            throw new InvalidOperationException(detail);
        }
    }

    private sealed class CaptureToolsModel : IModel
    {
        public List<string> Tools { get; } = new();

        public Response Generate(Request request)
        {
            Tools.Clear();
            Tools.AddRange(request.Tools.Select(tool => tool.Name));
            return new Response { Message = Message.Assistant("done") };
        }
    }
}
