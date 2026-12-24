using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using Praxo.Core;
using Praxo.Core.Config04;
using static Praxo.Tests.Spec04Paths;

namespace Praxo.Tests;

public static class Spec04ConfigLifecycleChecks
{
    private static void Require(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }

    private static JsonObject LifecycleDocument(string repoRoot, bool extensions)
    {
        var path = Path.Combine(repoRoot, "spec", "proposals", "portable-config", "valid", "with-mcp-servers.json");
        var document = JsonNode.Parse(Encoding.UTF8.GetString(ToSpec04Bytes(File.ReadAllBytes(path))))!.AsObject();
        document["mcpServers"]!.AsArray().Add(new JsonObject
        {
            ["id"] = "calendar.secondary.v1",
            ["transport"] = "host-bound",
            ["binding"] = "calendar.other.v1",
            ["capabilities"] = new JsonArray("tools.list"),
            ["required"] = true,
        });
        if (extensions)
        {
            var extensionPath = Path.Combine(repoRoot, "spec", "proposals", "portable-config", "valid", "with-extensions.json");
            var extensionDoc = JsonNode.Parse(Encoding.UTF8.GetString(ToSpec04Bytes(File.ReadAllBytes(extensionPath))))!.AsObject();
            foreach (var node in extensionDoc["extensions"]!.AsArray())
            {
                node!.AsObject()["required"] = true;
            }
            document["extensions"] = extensionDoc["extensions"]!.DeepClone();
        }
        return document;
    }

    private static PlannerSpec04Bindings Bindings(bool openOwned = true)
    {
        var bindings = new PlannerSpec04Bindings();
        bindings.DefaultModel = new StaticModel("done");
        bindings.McpServers["calendar.remote.v1"] = new McpServerBinding04
        {
            Id = "calendar.calendar-read.v1",
            Binding = "calendar.remote.v1",
            Capabilities = new[] { "tools.list", "tools.call" },
        };
        bindings.McpServers["calendar.other.v1"] = new McpServerBinding04
        {
            Id = "calendar.secondary.v1",
            Binding = "calendar.other.v1",
            Capabilities = new[] { "tools.list" },
        };
        if (openOwned)
        {
            foreach (var binding in new[] { "calendar.remote.v1", "calendar.other.v1" })
            {
                var name = binding;
                bindings.McpOpeners[name] = () => new Spec04Transport(() => bindings.Events.Add("close:" + name));
            }
        }
        return bindings;
    }

    public static int Run(string repoRoot)
    {
        var passed = 0;
        var document = LifecycleDocument(repoRoot, extensions: true);
        var bindings = Bindings();
        var opens = 0;
        foreach (var binding in new[] { "calendar.remote.v1", "calendar.other.v1" })
        {
            var name = binding;
            var original = bindings.McpOpeners[name]!;
            bindings.McpOpeners[name] = () =>
            {
                Interlocked.Increment(ref opens);
                bindings.Events.Add("open:" + name);
                return original();
            };
        }
        var result = PortableConfig04.Assemble(document.ToJsonString(), bindings);
        Require(result.Succeeded, "lifecycle assembly failed: " + string.Join(",", result.Diagnostics.Select(d => d.Code)));
        Require(opens == 2 && bindings.Events.Count(e => e.StartsWith("close:", StringComparison.Ordinal)) == 0,
            "owned transports not retained");
        var before = bindings.Events.Count;
        for (var index = 0; index < 8; index++)
        {
            Require(result.Report.Release().Count == 0, "release diagnostics should be empty");
        }
        var tail = bindings.Events.Skip(before).ToArray();
        Require(tail.SequenceEqual(new[]
        {
            "cleanup:memory.vector.v1",
            "cleanup:middleware.pii-redaction.v1",
            "close:calendar.other.v1",
            "close:calendar.remote.v1",
        }), "reverse cleanup order mismatch: " + string.Join(",", tail));
        passed++;

        var borrowedResource = new BorrowedResource();
        var borrowedBindings = Bindings(openOwned: false);
        borrowedBindings.McpServers["calendar.remote.v1"] = new McpServerBinding04
        {
            Id = "calendar.calendar-read.v1",
            Binding = "calendar.remote.v1",
            Capabilities = new[] { "tools.list", "tools.call" },
            Value = borrowedResource,
        };
        var ownedCloses = 0;
        borrowedBindings.McpOpeners["calendar.other.v1"] = () =>
            new Spec04Transport(() => Interlocked.Increment(ref ownedCloses));
        var borrowedDocument = LifecycleDocument(repoRoot, extensions: false);
        var borrowed = PortableConfig04.Assemble(borrowedDocument.ToJsonString(), borrowedBindings);
        Require(borrowed.Succeeded, "borrowed assembly failed");
        Require(borrowed.Report.Release().Count == 0 && ownedCloses == 1 && !borrowedResource.Closed,
            "borrowed resource closed or owned resource leaked");
        passed++;

        foreach (var failure in new[]
        {
            "server", "identity", "capability", "model", "tool", "policy",
            "extension-plan", "extension-verify", "extension-lifecycle", "ceiling",
        })
        {
            var failDocument = LifecycleDocument(repoRoot, extensions: true);
            var failBindings = Bindings();
            IConfigBindings04 provided = failBindings;
            var failOpens = 0;
            foreach (var binding in new[] { "calendar.remote.v1", "calendar.other.v1" })
            {
                var name = binding;
                var original = failBindings.McpOpeners[name]!;
                failBindings.McpOpeners[name] = () =>
                {
                    failOpens++;
                    return original();
                };
            }
            if (failure == "server")
            {
                failBindings.McpServers.Remove("calendar.other.v1");
            }
            else if (failure == "identity")
            {
                failBindings.McpServers["calendar.other.v1"] = new McpServerBinding04
                {
                    Id = "wrong.v1",
                    Binding = "calendar.other.v1",
                    Capabilities = new[] { "tools.list" },
                };
            }
            else if (failure == "capability")
            {
                failBindings.McpServers["calendar.other.v1"] = new McpServerBinding04
                {
                    Id = "calendar.secondary.v1",
                    Binding = "calendar.other.v1",
                    Capabilities = Array.Empty<string>(),
                };
            }
            else if (failure == "model")
            {
                failBindings.ModelFactory = (_, _) => throw new InvalidOperationException("no model");
            }
            else if (failure == "tool")
            {
                failBindings.PermissiveTools = false;
            }
            else if (failure == "policy")
            {
                failBindings.PolicyHook = null;
            }
            else if (failure == "extension-plan")
            {
                failBindings.PlanOverride = _ => throw new InvalidOperationException("plan failed");
            }
            else if (failure == "extension-verify")
            {
                failBindings.VerifyAction = _ => throw new InvalidOperationException("verify failed");
            }
            else if (failure == "extension-lifecycle")
            {
                provided = new NoInstallerBindings(failBindings);
            }
            else if (failure == "ceiling")
            {
                failDocument["agent"]!["limits"] = new JsonObject { ["maxSteps"] = 20 };
            }
            var failResult = PortableConfig04.Assemble(
                failDocument.ToJsonString(), provided,
                maxStepsCeiling: failure == "ceiling" ? 4 : null);
            Require(!failResult.Succeeded && failResult.Diagnostics.Count > 0, "preflight failure accepted: " + failure);
            Require(failOpens == 0, "transport opened before preflight: " + failure);
            Require(failBindings.Events.All(e => !e.StartsWith("install:", StringComparison.Ordinal)
                && !e.StartsWith("activate:", StringComparison.Ordinal)
                && !e.StartsWith("cleanup:", StringComparison.Ordinal)),
                "extension side effect before preflight: " + failure);
            passed++;
        }

        var partialBindings = Bindings();
        var partialCloses = 0;
        var partialOpens = 0;
        partialBindings.McpOpeners["calendar.remote.v1"] = () =>
        {
            Interlocked.Increment(ref partialOpens);
            return new Spec04Transport(() => Interlocked.Increment(ref partialCloses));
        };
        partialBindings.McpOpeners["calendar.other.v1"] = () =>
        {
            Interlocked.Increment(ref partialOpens);
            throw new PartialResourceException(
                new Spec04Transport(() => Interlocked.Increment(ref partialCloses)), "partial open");
        };
        var partialDocument = LifecycleDocument(repoRoot, extensions: false);
        var partial = PortableConfig04.Assemble(partialDocument.ToJsonString(), partialBindings);
        Require(!partial.Succeeded && partial.Diagnostics[0].Code == "CONFIG_BINDING_UNRESOLVED",
            "primary preparation diagnostic was overwritten");
        Require(partialOpens == 2 && partialCloses == 2, "partial owned open cleanup count");
        passed++;

        var cleanupBindings = Bindings();
        var cleanupCloses = 0;
        cleanupBindings.McpOpeners["calendar.remote.v1"] = () =>
            new Spec04Transport(() =>
            {
                Interlocked.Increment(ref cleanupCloses);
                throw new InvalidOperationException("close failed");
            });
        var cleanupDocument = LifecycleDocument(repoRoot, extensions: false);
        var cleanupResult = PortableConfig04.Assemble(cleanupDocument.ToJsonString(), cleanupBindings);
        Require(cleanupResult.Succeeded, "cleanup failure should surface on release");
        var first = cleanupResult.Report.Release();
        Require(first.Any(d => d.Code == "CONFIG_CLEANUP_FAILED"), "cleanup failure diagnostic missing");
        var second = cleanupResult.Report.Release();
        Require(second.Any(d => d.Code == "CONFIG_CLEANUP_FAILED") && cleanupCloses == 1,
            "repeated release retried an uncertain close");
        passed++;

        var timeoutBindings = Bindings();
        var timeoutStarted = 0;
        timeoutBindings.McpOpeners["calendar.remote.v1"] = () =>
            new Spec04Transport(() =>
            {
                Interlocked.Increment(ref timeoutStarted);
                Thread.Sleep(120);
            });
        var timeoutDocument = LifecycleDocument(repoRoot, extensions: false);
        var timeoutResult = PortableConfig04.Assemble(timeoutDocument.ToJsonString(), timeoutBindings);
        Require(timeoutResult.Succeeded, "timeout assembly failed");
        var timeoutDiagnostics = timeoutResult.Report.Release(TimeSpan.FromMilliseconds(20));
        Require(timeoutDiagnostics.Any(d => d.Code == "CONFIG_CLEANUP_INCOMPLETE") && timeoutStarted == 1,
            "bounded cleanup timeout was not reported");
        passed++;

        var frozenBindings = Bindings();
        var toolCalls = 0;
        frozenBindings.Tools["catalog.lookup"] = new FuncTool("catalog.lookup", "lookup", args =>
        {
            Interlocked.Increment(ref toolCalls);
            return args.DeepClone();
        });
        var modelCalls = 0;
        frozenBindings.ModelFactory = (_, _) => new ScriptedModel(() =>
        {
            if (Interlocked.Increment(ref modelCalls) == 1)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall { Id = "c1", Name = "catalog.lookup", Arguments = new JsonObject() },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("done") };
        });
        var frozenDocument = LifecycleDocument(repoRoot, extensions: false);
        var frozenRaw = frozenDocument.ToJsonString();
        var frozen = PortableConfig04.Assemble(frozenRaw, frozenBindings);
        Require(frozen.Succeeded && frozen.Agent != null, "frozen assembly failed");
        Require(frozen.Report.Revision == Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(frozenRaw))).ToLowerInvariant(),
            "revision digest mismatch");
        var run = frozen.Agent!.Run(new Session("frozen"), "go");
        Require(run.Output == "done" && toolCalls == 1, "frozen tool identity run failed");
        frozen.Report.Release();
        var secondFrozen = PortableConfig04.Assemble(frozenRaw, Bindings());
        Require(secondFrozen.Succeeded && secondFrozen.Report.Revision == frozen.Report.Revision,
            "revision digest not stable");
        secondFrozen.Report.Release();
        passed++;

        Console.WriteLine($"spec04 config lifecycle checks passed ({passed})");
        return passed;
    }

    private sealed class NoInstallerBindings : IConfigBindings04
    {
        private readonly IConfigBindings04 _inner;

        public NoInstallerBindings(IConfigBindings04 inner)
        {
            _inner = inner;
        }

        public IModel Model(string adapter, string name) => _inner.Model(adapter, name);

        public ITool Tool(string name, string binding) => _inner.Tool(name, binding);

        public IPolicyHook? Policy(string binding) => _inner.Policy(binding);

        public bool SupportsCapability(string id) => _inner.SupportsCapability(id);

        public bool SupportsExtension(string id) => _inner.SupportsExtension(id);

        public McpServerBinding04? McpServer(string id, string binding) => _inner.McpServer(id, binding);
    }

    private sealed class BorrowedResource
    {
        public bool Closed { get; private set; }

        public void Close() => Closed = true;
    }

    private sealed class ScriptedModel : IModel
    {
        private readonly Func<Response> _generate;

        public ScriptedModel(Func<Response> generate)
        {
            _generate = generate;
        }

        public Response Generate(Request request) => _generate();
    }
}
