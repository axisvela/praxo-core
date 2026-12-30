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
        EmptyScopes();
        PolicyConflicts();
        LegacyAllowedToolsNormalize();
        PolicyMutationBeforeRun();
        PolicyMutationDuringRun();
        PolicyDecisionValidation();
        LegacyAllowedToolsOwned();
        LateToolCannotExecute();
        ToolInstancesBoundAtAssembly();
        ResponseFormatOwned();
        return 19;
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

    private static void EmptyScopes()
    {
        Check(Capture(() => ToolScope.Named()) is ArgumentException,
            "empty named scope rejected");
        Check(Capture(() => new Agent(new AgentOptions(new StaticModel("done"))
        {
            AllowNoPolicy = true,
            Scope = ToolScope.Named("echo"),
        })) is InvalidOperationException, "named scope needs registry");
        foreach (var tools in new ToolRegistry?[] { null, new ToolRegistry() })
        {
            var model = new CaptureToolsModel();
            var agent = new Agent(new AgentOptions(model)
            {
                AllowNoPolicy = true,
                Scope = ToolScope.AllRegistered(),
                Tools = tools,
            });
            agent.Run(new Session("empty"), "go");
            Check(model.Tools.Count == 0, "all registered empty snapshot");
        }
    }

    private static void PolicyConflicts()
    {
        foreach (var policy in new IPolicyHook?[] { null, new TestPolicy(_ => Decision.Allow("")) })
        {
            var error = Capture(() => new Agent(new AgentOptions(new StaticModel("done"))
            {
                RequirePolicy = true,
                AllowNoPolicy = true,
                Policy = policy,
                Scope = ToolScope.None(),
            }));
            Check(error is InvalidOperationException && error.Message.Contains("conflicts"),
                "policy flags conflict regardless of policy presence");
        }
    }

    private static void LegacyAllowedToolsNormalize()
    {
        var model = new CaptureToolsModel();
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("echo", "echo", _ => new JsonObject()));
        var options = new AgentOptions(model)
        {
            AllowNoPolicy = true,
            Tools = tools,
            AllowedTools = new List<string> { "missing" },
        };
        Check(Capture(() => new Agent(options)) is InvalidOperationException,
            "legacy names validated as named scope");
        options.AllowedTools.Clear();
        options.AllowedTools.Add("echo");
        var agent = new Agent(options);
        tools.Register(new FuncTool("late", "late", _ => new JsonObject()));
        options.AllowedTools.Add("late");
        options.Scope = ToolScope.AllRegistered();
        agent.Run(new Session("normalized"), "go");
        Check(string.Join(",", model.Tools) == "echo", "legacy names normalize and stay fixed");
    }

    private static void PolicyMutationBeforeRun()
    {
        foreach (var legacy in new[] { false, true })
        {
            var modelCalls = 0;
            var model = new TestModel(_ =>
            {
                modelCalls++;
                return new Response { Message = Message.Assistant("bypassed") };
            });
            AgentOptions options = legacy ? new AgentOptions.Legacy(model) : new AgentOptions(model);
            options.Scope = ToolScope.None();
            options.Policy = new TestPolicy(_ => Decision.Deny("blocked"));
            var agent = new Agent(options);
            options.Policy = null;
            options.AllowNoPolicy = true;
            Check(Capture(() => agent.Run(new Session("removed"), "go"))
                is PraxoException { Code: "AGENT_POLICY_DENIED" }, "policy removal before run denied");
            options.Policy = new TestPolicy(_ => Decision.Allow(""));
            Check(Capture(() => agent.Run(new Session("replaced"), "go"))
                is PraxoException { Code: "AGENT_POLICY_DENIED" }, "policy replacement before run denied");
            Check(modelCalls == 0, "owned policy blocks model calls");
        }
    }

    private static void PolicyMutationDuringRun()
    {
        foreach (var legacy in new[] { false, true })
        {
            AgentOptions options = legacy
                ? new AgentOptions.Legacy(new StaticModel("unused"))
                : new AgentOptions(new StaticModel("unused"));
            var model = new TestModel(_ =>
            {
                options.Policy = null;
                options.Tools = new ToolRegistry();
                return ToolResponse("echo");
            });
            options = legacy ? new AgentOptions.Legacy(model) : new AgentOptions(model);
            options.Scope = ToolScope.Named("echo");
            var calls = 0;
            options.Tools = new ToolRegistry();
            options.Tools.Register(new FuncTool("echo", "echo", _ =>
            {
                calls++;
                return new JsonObject();
            }));
            var authorizations = 0;
            options.Policy = new TestPolicy(action =>
            {
                authorizations++;
                return action.Kind == "tool.invoke" ? Decision.Deny("blocked") : Decision.Allow("");
            });
            var agent = new Agent(options);
            Check(Capture(() => agent.Run(new Session("during"), "go"))
                is PraxoException { Code: "AGENT_POLICY_DENIED" }, "policy removal during run denied");
            Check(authorizations == 2 && calls == 0, "original policy authorizes model and tool");
        }
    }

    private static void PolicyDecisionValidation()
    {
        foreach (var legacy in new[] { false, true })
        {
            var modelCalls = 0;
            var toolCalls = 0;
            var tools = new ToolRegistry();
            tools.Register(new FuncTool("echo", "echo", _ =>
            {
                toolCalls++;
                return new JsonObject();
            }));
            AgentOptions ToolOptions(Func<Decision?> policy)
            {
                var options = legacy
                    ? new AgentOptions.Legacy(new TestModel(_ =>
                    {
                        modelCalls++;
                        return ToolResponse("echo");
                    }))
                    : new AgentOptions(new TestModel(_ =>
                    {
                        modelCalls++;
                        return ToolResponse("echo");
                    }));
                options.Scope = legacy ? null : ToolScope.Named("echo");
                options.Tools = tools;
                options.Policy = new TestPolicy(action =>
                    action.Kind == "tool.invoke" ? policy()! : Decision.Allow(""));
                return options;
            }
            var error = Capture(() => new Agent(ToolOptions(() => null)).Run(new Session("null-tool"), "go"));
            Check(error is PraxoException { Code: "POLICY_ERROR" },
                $"{legacy}: null tool decision rejected");
            Check(toolCalls == 0 && modelCalls == 1,
                $"{legacy}: null tool decision zero effects");

            modelCalls = 0;
            var modelOptions = legacy
                ? new AgentOptions.Legacy(new TestModel(_ =>
                {
                    modelCalls++;
                    return new Response { Message = Message.Assistant("done") };
                }))
                : new AgentOptions(new TestModel(_ =>
                {
                    modelCalls++;
                    return new Response { Message = Message.Assistant("done") };
                }));
            modelOptions.Scope = legacy ? null : ToolScope.None();
            modelOptions.Policy = new TestPolicy(_ => null!);
            error = Capture(() => new Agent(modelOptions).Run(new Session("null-model"), "go"));
            Check(error is PraxoException { Code: "POLICY_ERROR" },
                $"{legacy}: null model decision rejected");
            Check(modelCalls == 0, $"{legacy}: null model decision zero model calls");

            modelCalls = 0;
            var throwingOptions = legacy
                ? new AgentOptions.Legacy(new TestModel(_ =>
                {
                    modelCalls++;
                    return new Response { Message = Message.Assistant("done") };
                }))
                : new AgentOptions(new TestModel(_ =>
                {
                    modelCalls++;
                    return new Response { Message = Message.Assistant("done") };
                }));
            throwingOptions.Scope = legacy ? null : ToolScope.None();
            throwingOptions.Policy = new TestPolicy(_ => throw new InvalidOperationException("backend"));
            error = Capture(() => new Agent(throwingOptions).Run(new Session("throw"), "go"));
            Check(error is PraxoException { Code: "POLICY_ERROR" },
                $"{legacy}: policy exception classified");
            Check(modelCalls == 0, $"{legacy}: policy exception zero model calls");

            modelCalls = 0;
            toolCalls = 0;
            var editedOptions = legacy
                ? new AgentOptions.Legacy(new TestModel(_ =>
                {
                    modelCalls++;
                    return ToolResponse("echo");
                }))
                : new AgentOptions(new TestModel(_ =>
                {
                    modelCalls++;
                    return ToolResponse("echo");
                }));
            editedOptions.Scope = legacy ? null : ToolScope.Named("echo");
            editedOptions.Tools = tools;
            editedOptions.Middleware.Add(new EditedToolMiddleware());
            editedOptions.Policy = new TestPolicy(action =>
                action.Kind == "tool.invoke"
                && action.Arguments?["value"]?.GetValue<string>() == "edited"
                    ? null!
                    : Decision.Allow(""));
            error = Capture(() => new Agent(editedOptions).Run(new Session("final-null"), "go"));
            Check(error is PraxoException { Code: "POLICY_ERROR" },
                $"{legacy}: malformed final decision rejected");
            Check(toolCalls == 0, $"{legacy}: malformed final decision zero effects");
        }
    }

    private static void LegacyAllowedToolsOwned()
    {
        var calls = 0;
        var options = new AgentOptions.Legacy(new TestModel(_ => ToolResponse("other")))
        {
            AllowedTools = new List<string> { "echo" },
            Tools = new ToolRegistry(),
        };
        options.Tools.Register(new FuncTool("other", "other", _ =>
        {
            calls++;
            return new JsonObject();
        }));
        var agent = new Agent(options);
        options.AllowedTools.Clear();
        Check(Capture(() => agent.Run(new Session("legacy"), "go"))
            is PraxoException { Code: "AGENT_TOOL_NOT_ALLOWED" }, "legacy allowlist copied");
        Check(calls == 0, "clearing legacy allowlist cannot widen authority");
    }

    private static void LateToolCannotExecute()
    {
        var calls = 0;
        var tools = new ToolRegistry();
        var agent = new Agent(new AgentOptions(new TestModel(_ => ToolResponse("late")))
        {
            AllowNoPolicy = true,
            Scope = ToolScope.AllRegistered(),
            Tools = tools,
        });
        tools.Register(new FuncTool("late", "late", _ =>
        {
            calls++;
            return new JsonObject();
        }));
        Check(Capture(() => agent.Run(new Session("late"), "go"))
            is PraxoException { Code: "AGENT_TOOL_NOT_ALLOWED" }, "late tool execution rejected");
        Check(calls == 0, "late tool has no effect");
    }

    private static void ToolInstancesBoundAtAssembly()
    {
        foreach (var scope in new[] { ToolScope.Named("echo"), ToolScope.AllRegistered() })
        {
            var original = new VersionedTool("echo", "original");
            var replacement = new VersionedTool("echo", "replacement");
            var tools = new ToolRegistry();
            tools.Register(original);
            var step = 0;
            var advertised = new List<string>();
            var model = new TestModel(request =>
            {
                step++;
                if (step > 1)
                {
                    return new Response { Message = Message.Assistant("done") };
                }
                advertised.AddRange(request.Tools
                    .Select(tool => $"{tool.Name}:{tool.Description}"));
                return ToolResponse("echo");
            });
            var agent = new Agent(new AgentOptions(model)
            {
                AllowNoPolicy = true,
                Scope = scope,
                Tools = tools,
            });
            tools.Register(replacement);
            var result = agent.Run(new Session("binding"), "go");
            Check(result.Output == "done", "bound tool run output");
            Check(string.Join(",", advertised) == "echo:original",
                "bound tool specs stay original");
            Check(original.Calls == 1 && replacement.Calls == 0,
                "bound tool invocation hits original");
        }
    }

    private sealed class VersionedTool(string name, string description) : ITool
    {
        public string Name { get; } = name;

        public string Description { get; } = description;

        public int Calls { get; private set; }

        public JsonNode? Invoke(JsonObject arguments)
        {
            Calls++;
            return JsonValue.Create(Description);
        }
    }

    private static Response ToolResponse(string name) => new()
    {
        Message = new Message
        {
            Role = Roles.Assistant,
            ToolCalls = new List<ToolCall> { new() { Id = "c1", Name = name, Arguments = new JsonObject() } },
        },
    };

    private static void ResponseFormatOwned()
    {
        foreach (var legacy in new[] { false, true })
        {
            var schema = JsonNode.Parse("""
                {"title":"original","anyOf":[{"properties":{"value":{
                "enum":["original",{"enabled":true}]}}}],"required":["value"]}
                """)!.AsObject();
            var expected = schema.DeepClone();
            var modelCalls = 0;
            var model = new TestModel(request =>
            {
                modelCalls++;
                Check(request.ResponseFormat?.Name == "original", "owned format name");
                Check(JsonNode.DeepEquals(request.ResponseFormat?.Schema, expected),
                    "owned nested schema objects and arrays");
                return new Response { Message = Message.Assistant("ok") };
            });
            AgentOptions options = legacy ? new AgentOptions.Legacy(model) : new AgentOptions(model);
            var format = new ResponseFormat { Name = "original", Schema = schema };
            options.AllowNoPolicy = true;
            options.Scope = ToolScope.None();
            options.Context = new ContextBudget(1000, 2);
            options.ResponseFormat = format;
            var agent = new Agent(options);
            format.Name = "changed";
            schema["title"] = "changed";
            var values = schema["anyOf"]![0]!["properties"]!["value"]!["enum"]!.AsArray();
            values[0] = "changed";
            values[1]!["enabled"] = false;
            schema["required"]!.AsArray().Add("changed");
            format.Schema = new JsonObject();
            options.ResponseFormat = new ResponseFormat { Name = "replacement" };
            options.Context = new ContextBudget(1, 1);
            Check(agent.Run(new Session("config"), "go").Output == "ok",
                "original context budget retained");
            Check(modelCalls == 1, "original model service retained");
        }
        var nameOnly = new AgentOptions(new TestModel(request =>
        {
            Check(request.ResponseFormat?.Name == "name-only", "format without schema name");
            Check(request.ResponseFormat?.Schema == null, "null schema preserved");
            return new Response { Message = Message.Assistant("ok") };
        }))
        {
            AllowNoPolicy = true,
            Scope = ToolScope.None(),
            ResponseFormat = new ResponseFormat { Name = "name-only" },
        };
        new Agent(nameOnly).Run(new Session("null-schema"), "go");
    }

    private sealed class TestModel(Func<Request, Response> handler) : IModel
    {
        public Response Generate(Request request) => handler(request);
    }

    private sealed class TestPolicy(Func<Praxo.Core.Action, Decision> handler) : IPolicyHook
    {
        public Decision Authorize(Praxo.Core.Action action) => handler(action);
    }

    private sealed class EditedToolMiddleware : IMiddleware
    {
        public void BeforeTool(MiddlewareToolCall call)
            => call.Call.Arguments = new JsonObject { ["value"] = "edited" };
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
