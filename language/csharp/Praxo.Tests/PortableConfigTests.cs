using System.Text;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class PortableConfigTests
{
    public static int Run()
    {
        var passed = 0;
        void Check(bool condition, string message)
        {
            if (!condition)
            {
                throw new InvalidOperationException(message);
            }
            passed++;
        }

        var root = ProposalRoot();
        foreach (var manifestName in new[] { "manifest.json", "mcp-manifest.json" })
        {
            var manifest = JsonNode.Parse(
                File.ReadAllText(Path.Combine(root, "fixtures", manifestName)))!.AsObject();
            foreach (var node in manifest["cases"]!.AsArray())
            {
                var item = node!.AsObject();
                var file = item["file"]!.GetValue<string>();
                var valid = item["valid"]!.GetValue<bool>();
                var allowNoPolicy = item["hostAllowNoPolicy"]?.GetValue<bool>() ?? false;
                var diagnostics = PortableConfig.Validate(
                    File.ReadAllBytes(Path.Combine(root, file)), allowNoPolicy);
                Check((diagnostics.Count == 0) == valid,
                    $"portable config manifest {file}: {string.Join(",", diagnostics.Select(d => d.Code))}");
                if (item["expect"] is JsonArray expects)
                {
                    foreach (var expected in expects)
                    {
                        var key = $"{expected!["stage"]!.GetValue<string>()}/{expected["code"]!.GetValue<string>()}";
                        Check(diagnostics.Any(d => $"{d.Stage}/{d.Code}" == key),
                            $"portable config manifest {file} missing {key}");
                    }
                }
            }
        }

        var oversized = PortableConfig.Validate(new byte[(1 << 20) + 1], false);
        Check(oversized.Any(d => d.Code == "CONFIG_JSON_TOO_LARGE"), "portable config input limit");

        var noLimitsDocument = JsonNode.Parse(
            File.ReadAllText(Path.Combine(root, "example.catalog-read.json")))!.AsObject();
        noLimitsDocument["agent"]!.AsObject().Remove("limits");
        var noLimits = Encoding.UTF8.GetBytes(noLimitsDocument.ToJsonString());
        var ceilingRejected = false;
        var ceilingBindings = new TestBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        ceilingBindings.Tools["catalog.lookup"] = new RecordingTool("catalog.lookup");
        ceilingBindings.Capabilities.Add("final-tool-reauthorization");
        try
        {
            PortableConfig.Load(noLimits, ceilingBindings, false, 4);
        }
        catch (PortableConfigException error)
        {
            ceilingRejected = error.Diagnostics.Any(d => d.Code == "CONFIG_LIMIT_EXCEEDS_CEILING");
        }
        Check(ceilingRejected, "portable config default maxSteps ceiling");

        var tool = new RecordingTool("catalog.lookup");
        var bindings = new TestBindings
        {
            ModelInstance = new ScriptModel(ToolCallResponse("catalog.lookup"), ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        bindings.Tools["catalog.lookup"] = tool;
        bindings.Capabilities.Add("final-tool-reauthorization");
        var hintBindings = new TestBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        hintBindings.Tools["catalog.lookup"] = new RecordingTool("catalog.lookup");
        hintBindings.Capabilities.Add("final-tool-reauthorization");
        PortableConfig.Load(
            File.ReadAllBytes(Path.Combine(root, "example.catalog-read.json")),
            hintBindings, false, null);
        Check(hintBindings.Hints?.BaseUrl == "https://models.example.com/v1",
            "portable config base url hint");
        Check(hintBindings.Hints?.CredentialEnv == "PRAXO_API_KEY",
            "portable config credential hint");
        Check(hintBindings.Hints?.TimeoutMs == 30000,
            "portable config timeout hint");

        var (agent, _) = PortableConfig.Load(
            File.ReadAllBytes(Path.Combine(root, "example.catalog-read.json")), bindings, false, null);
        var result = agent.Run(new Session("s"), "go");
        Check(result.Output == "done" && tool.Calls == 1, "portable config tool loop");

        var deniedTool = new RecordingTool("catalog.lookup");
        var denied = new TestBindings
        {
            ModelInstance = new ScriptModel(ToolCallResponse("catalog.lookup"), ContentResponse("done")),
            PolicyHook = new DenyToolPolicy(),
        };
        denied.Tools["catalog.lookup"] = deniedTool;
        denied.Capabilities.Add("final-tool-reauthorization");
        var (deniedAgent, _) = PortableConfig.Load(
            File.ReadAllBytes(Path.Combine(root, "example.catalog-read.json")), denied, false, null);
        var rejected = false;
        try
        {
            deniedAgent.Run(new Session("s"), "go");
        }
        catch (PraxoException)
        {
            rejected = true;
        }
        Check(rejected && deniedTool.Calls == 0, "portable config policy denial");

        var extensionData = File.ReadAllBytes(Path.Combine(root, "valid/with-extensions.json"));
        var missing = new TestBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        var extensionRejected = false;
        try
        {
            PortableConfig.Load(extensionData, missing, false, null);
        }
        catch (PortableConfigException error)
        {
            extensionRejected = error.Diagnostics.Any(d => d.Code == "CONFIG_EXTENSION_UNSUPPORTED");
        }
        Check(extensionRejected, "portable config required extension");

        var optional = new TestBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        optional.Extensions.Add("middleware.pii-redaction.v1");
        var (_, optionalReport) = PortableConfig.Load(extensionData, optional, false, null);
        Check(optionalReport.Extensions.SequenceEqual(new[] { "middleware.pii-redaction.v1" })
            && optionalReport.SkippedExtensions.SequenceEqual(new[] { "memory.vector.v1" }),
            "portable config optional extension");

        var resolved = new TestBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        resolved.Extensions.Add("middleware.pii-redaction.v1");
        resolved.Extensions.Add("memory.vector.v1");
        var (_, resolvedReport) = PortableConfig.Load(extensionData, resolved, false, null);
        Check(resolvedReport.SkippedExtensions.Count == 0
            && resolvedReport.Extensions.Contains("memory.vector.v1"),
            "portable config required extension resolved");

        var installer = new InstallingBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        var (_, installedReport) = PortableConfig.Load(extensionData, installer, false, null);
        Check(installedReport.Extensions.Count == 2
            && installer.Events.SequenceEqual(new[]
            {
                "plan:middleware.pii-redaction.v1",
                "plan:memory.vector.v1",
                "install:middleware.pii-redaction.v1",
                "activate:middleware.pii-redaction.v1",
                "install:memory.vector.v1",
                "activate:memory.vector.v1",
            }),
            "portable config extension installer order");

        var mcpData = File.ReadAllBytes(Path.Combine(root, "valid/with-mcp-servers.json"));
        var mcpMissing = new TestBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        mcpMissing.Tools["catalog.lookup"] = new RecordingTool("catalog.lookup");
        mcpMissing.Capabilities.Add("final-tool-reauthorization");
        var mcpRejected = false;
        try
        {
            PortableConfig.Load(mcpData, mcpMissing, false, null);
        }
        catch (PortableConfigException error)
        {
            mcpRejected = error.Diagnostics.Any(d => d.Code == "CONFIG_BINDING_UNRESOLVED");
        }
        Check(mcpRejected, "portable config required MCP binding");
        mcpMissing.McpServers["calendar.remote.v1"] = new PortableMcpServerBinding
        {
            Id = "calendar.calendar-read.v1",
            Binding = "calendar.remote.v1",
            Capabilities = new[] { "tools.list", "tools.call" },
        };
        var (_, mcpReport) = PortableConfig.Load(mcpData, mcpMissing, false, null);
        Check(mcpReport.McpServers.SequenceEqual(new[] { "calendar.calendar-read.v1" })
            && mcpReport.SkippedMcpServers.Count == 0,
            "portable config MCP binding resolved");
        var optionalMcpDocument = JsonNode.Parse(File.ReadAllText(
            Path.Combine(root, "valid/with-mcp-servers.json")))!.AsObject();
        optionalMcpDocument["mcpServers"]![0]!["required"] = false;
        var optionalMcp = new TestBindings
        {
            ModelInstance = new ScriptModel(ContentResponse("done")),
            PolicyHook = new AllowPolicy(),
        };
        optionalMcp.Tools["catalog.lookup"] = new RecordingTool("catalog.lookup");
        optionalMcp.Capabilities.Add("final-tool-reauthorization");
        var (_, optionalMcpReport) = PortableConfig.Load(
            Encoding.UTF8.GetBytes(optionalMcpDocument.ToJsonString()), optionalMcp, false, null);
        Check(optionalMcpReport.McpServers.Count == 0
            && optionalMcpReport.SkippedMcpServers.SequenceEqual(new[] { "calendar.calendar-read.v1" }),
            "portable config optional MCP skipped");

        foreach (var mode in new[] { "install", "activate" })
        {
            var failing = new InstallingBindings
            {
                ModelInstance = new ScriptModel(ContentResponse("done")),
                PolicyHook = new AllowPolicy(),
                FailInstall = mode == "install" ? "memory.vector.v1" : null,
                FailActivate = mode == "activate" ? "memory.vector.v1" : null,
            };
            var failed = false;
            try
            {
                PortableConfig.Load(extensionData, failing, false, null);
            }
            catch (PortableConfigException)
            {
                failed = true;
            }
            Check(failed, $"portable config extension failure {mode}");
            Check(failing.Events.Contains("cleanup:middleware.pii-redaction.v1"),
                $"portable config extension cleanup {mode}");
            if (mode == "activate")
            {
                Check(failing.Events.Contains("cleanup:memory.vector.v1"),
                    "portable config failed activation cleanup");
            }
        }

        return passed;
    }

    private static string ProposalRoot()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory != null
            && !Directory.Exists(Path.Combine(directory.FullName, "spec", "proposals", "portable-config")))
        {
            directory = directory.Parent;
        }
        if (directory == null)
        {
            throw new InvalidOperationException("portable config fixtures not found");
        }
        return Path.Combine(directory.FullName, "spec", "proposals", "portable-config");
    }

    private static Response ContentResponse(string text)
        => new() { Message = Message.Assistant(text) };

    private static Response ToolCallResponse(string name)
        => new()
        {
            Message = Message.Assistant("", new[]
            {
                new ToolCall { Id = "c1", Name = name, Arguments = new JsonObject() },
            }),
        };

    private sealed class ScriptModel : IModel
    {
        private readonly Queue<Response> _responses;

        public ScriptModel(params Response[] responses)
        {
            _responses = new Queue<Response>(responses);
        }

        public Response Generate(Request request) => _responses.Dequeue();
    }

    private sealed class RecordingTool : ITool
    {
        public RecordingTool(string name)
        {
            Name = name;
            Description = name;
        }

        public string Name { get; }

        public string Description { get; }

        public int Calls { get; private set; }

        public JsonNode? Invoke(JsonObject arguments)
        {
            Calls++;
            return new JsonObject();
        }
    }

    private sealed class AllowPolicy : IPolicyHook
    {
        public Decision Authorize(Praxo.Core.Action action) => Decision.Allow("ok");
    }

    private sealed class DenyToolPolicy : IPolicyHook
    {
        public Decision Authorize(Praxo.Core.Action action)
            => action.Kind == "tool.invoke" ? Decision.Deny("denied") : Decision.Allow("ok");
    }

    private class InstallingBindings : TestBindings, IPortableExtensionInstaller
    {
        public List<string> Events { get; } = new();

        public string? FailInstall { get; set; }

        public string? FailActivate { get; set; }

        public PortableExtensionPlan Plan(string id, JsonObject? config)
        {
            Events.Add($"plan:{id}");
            return new PortableExtensionPlan
            {
                Id = id,
                Version = "1.0.0",
                Digest = "sha256:test",
            };
        }

        public void Install(PortableExtensionPlan plan)
        {
            Events.Add($"install:{plan.Id}");
            if (plan.Id == FailInstall)
            {
                throw new InvalidOperationException("install failed");
            }
        }

        public void Activate(PortableExtensionPlan plan)
        {
            Events.Add($"activate:{plan.Id}");
            if (plan.Id == FailActivate)
            {
                throw new InvalidOperationException("activate failed");
            }
        }

        public void Cleanup(PortableExtensionPlan plan) => Events.Add($"cleanup:{plan.Id}");
    }

    private class TestBindings : IPortableBindings
    {
        public IModel ModelInstance { get; set; } = new ScriptModel();

        public Dictionary<string, ITool> Tools { get; } = new(StringComparer.Ordinal);

        public IPolicyHook? PolicyHook { get; set; }

        public HashSet<string> Capabilities { get; } = new(StringComparer.Ordinal);

        public HashSet<string> Extensions { get; } = new(StringComparer.Ordinal);

        public Dictionary<string, PortableMcpServerBinding> McpServers { get; } = new(StringComparer.Ordinal);

        public PortableModelHints? Hints { get; private set; }

        public IModel Model(string adapter, string name) => ModelInstance;

        public IModel ModelWithHints(string adapter, string name, PortableModelHints hints)
        {
            Hints = hints;
            return Model(adapter, name);
        }

        public ITool Tool(string name, string binding) => Tools[name];

        public IPolicyHook? Policy(string binding) => PolicyHook;

        public bool SupportsCapability(string id) => Capabilities.Contains(id);

        public bool SupportsExtension(string id) => Extensions.Contains(id);

        public void Extension(string id, JsonObject? config)
        {
        }

        public PortableMcpServerBinding? McpServer(string id, string binding)
            => McpServers.TryGetValue(binding, out var value) ? value : null;
    }
}
