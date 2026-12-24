using System.Text.Json.Nodes;
using Praxo.Core;
using Praxo.Core.Delegation;
using static Praxo.Tests.Spec04Paths;

namespace Praxo.Tests;

public static class Spec04DelegationVectorChecks
{
    public static int Run(string repoRoot)
    {
        var path = Path.Combine(repoRoot, "spec", "proposals", "0.4.0", "delegation.json");
        var fixture = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
        Require(fixture["targetSpecVersion"]?.GetValue<string>() == "0.4.0", "delegation targetSpecVersion");
        var rootFields = fixture["root"]!.AsObject();
        var cases = fixture["cases"]!.AsArray();
        Require(cases.Count == 17, $"expected 17 delegation cases, got {cases.Count}");

        var passed = 0;
        foreach (var node in cases)
        {
            var item = node!.AsObject();
            var id = item["id"]!.GetValue<string>();
            ReplayCase(rootFields, item);
            passed++;
        }
        Console.WriteLine($"spec04 delegation traces passed ({passed})");
        return passed;
    }

    private static void ReplayCase(JsonObject rootFields, JsonObject vector)
    {
        var merged = (JsonObject)rootFields.DeepClone();
        if (vector["root"] is JsonObject overrides)
        {
            foreach (var pair in overrides)
            {
                merged[pair.Key] = pair.Value?.DeepClone();
            }
        }

        var limits = DelegationLimits04.ParseRootLimits(merged.ToJsonString());
        var tools = ReadStrings(merged["tools"]);
        var delegable = ReadStrings(merged["delegable"]);
        var ceiling = ReadStrings(merged["ceiling"]);
        var deniedTools = ReadStrings(merged["deniedTools"]);
        var policyError = merged["policyError"]?.GetValue<bool>() ?? false;

        var effects = 0;
        var traceTools = tools
            .Select(name => (ITool)new FuncTool(name, name, _ =>
            {
                Interlocked.Increment(ref effects);
                return JsonValue.Create("done");
            }))
            .ToList();
        var rootPolicy = new TracePolicy(deniedTools, policyError);
        var rootNode = DelegationNode04.CreateRoot(
            new StaticModel("done"), traceTools, delegable, ceiling, rootPolicy, limits);

        using var gate = new ManualResetEventSlim(false);
        var manager = new GovernedDelegation04(rootNode, workers: 1, capacity: 32, beforeClaim: () =>
            gate.Wait(TimeSpan.FromSeconds(10)));
        try
        {
            var handles = new Dictionary<string, DelegationHandle04>(StringComparer.Ordinal)
            {
                ["root"] = manager.Root,
            };
            var prepared = new Dictionary<string, PreparedDelegationCall04>(StringComparer.Ordinal);
            var steps = vector["steps"]!.AsArray();
            for (var index = 0; index < steps.Count; index++)
            {
                var step = steps[index]!.AsObject();
                var outcome = ApplyStep(manager, rootNode, handles, prepared, step);
                var expected = step["expect"]!.GetValue<string>();
                Require(outcome == expected,
                    $"{vector["id"]}: step {index} ({step["op"]}) got {outcome}, want {expected}");
            }

            var usage = rootNode.Usage;
            var expectedConsumed = vector["expect"]!["consumed"]!.AsObject();
            Require(usage.ChildRuns == expectedConsumed["childRuns"]!.GetValue<int>()
                && usage.ModelCalls == expectedConsumed["modelCalls"]!.GetValue<int>()
                && usage.ToolCalls == expectedConsumed["toolCalls"]!.GetValue<int>(),
                $"{vector["id"]}: consumed {usage} != {expectedConsumed.ToJsonString()}");
            Require(Interlocked.CompareExchange(ref effects, 0, 0) == vector["expect"]!["effects"]!.GetValue<int>(),
                $"{vector["id"]}: effects {effects} != {vector["expect"]!["effects"]!.GetValue<int>()}");
        }
        finally
        {
            gate.Set();
            rootNode.Cancel();
            manager.Close(TimeSpan.FromSeconds(5));
        }
    }

    private static string ApplyStep(
        GovernedDelegation04 manager,
        DelegationNode04 rootNode,
        Dictionary<string, DelegationHandle04> handles,
        Dictionary<string, PreparedDelegationCall04> prepared,
        JsonObject step)
    {
        var op = step["op"]!.GetValue<string>();
        try
        {
            switch (op)
            {
                case "launch":
                {
                    var envelope = new JsonObject
                    {
                        ["prompt"] = "fixture",
                        ["tools"] = step["tools"]?.DeepClone() ?? new JsonArray(),
                    };
                    foreach (var key in new[] { "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy" })
                    {
                        if (step[key] != null)
                        {
                            envelope[key] = step[key]!.DeepClone();
                        }
                    }
                    var parent = handles.TryGetValue(step["parent"]?.GetValue<string>() ?? "", out var ph)
                        ? ph
                        : null!;
                    var childDenied = ReadStrings(step["deniedTools"]);
                    DelegationHandle04 handle;
                    if (childDenied.Length > 0)
                    {
                        var (prompt, scope) = GovernedDelegation04.ParseLaunch(envelope.ToJsonString());
                        handle = manager.Launch(parent, prompt, scope, new TracePolicy(childDenied, false));
                    }
                    else
                    {
                        handle = manager.LaunchJson(parent, envelope.ToJsonString());
                    }
                    handles[step["id"]!.GetValue<string>()] = handle;
                    return "admitted";
                }
                case "cancel":
                {
                    var handle = handles.TryGetValue(step["id"]!.GetValue<string>(), out var ch) ? ch : null!;
                    manager.Cancel(handle);
                    return "cancelled";
                }
                case "reserve":
                case "call":
                {
                    var id = step["id"]!.GetValue<string>();
                    var node = id == "root"
                        ? rootNode
                        : handles.TryGetValue(id, out var nh) ? nh.Node : null;
                    if (node == null)
                    {
                        throw new DelegationException04("parent-denied", "unknown node");
                    }
                    var unit = step["unit"]!.GetValue<string>();
                    var call = unit switch
                    {
                        "modelCalls" => node.PrepareModel(new Request()),
                        "toolCalls" => node.PrepareTool(step["tool"]?.GetValue<string>() ?? "", null, id),
                        _ => throw new DelegationException04("unit-denied", "unhandled unit " + unit),
                    };
                    if (op == "reserve")
                    {
                        prepared[step["reservation"]!.GetValue<string>()] = call;
                        return "reserved";
                    }
                    call.Dispatch();
                    return "dispatched";
                }
                case "dispatch":
                {
                    var key = step["reservation"]!.GetValue<string>();
                    if (!prepared.TryGetValue(key, out var call))
                    {
                        throw new DelegationException04("reservation-denied", "unknown reservation");
                    }
                    call.Dispatch();
                    return "dispatched";
                }
                case "release":
                {
                    var key = step["reservation"]!.GetValue<string>();
                    if (!prepared.TryGetValue(key, out var call))
                    {
                        throw new DelegationException04("reservation-denied", "unknown reservation");
                    }
                    call.Release();
                    return "released";
                }
                default:
                    throw new InvalidOperationException("unhandled operation " + op);
            }
        }
        catch (DelegationException04 error)
        {
            return error.Reason;
        }
        catch (OperationCanceledException)
        {
            return "cancelled";
        }
    }

    private static string[] ReadStrings(JsonNode? node)
        => node is JsonArray array ? array.Select(item => item!.GetValue<string>()).ToArray() : Array.Empty<string>();

    private sealed class TracePolicy : IPolicyHook
    {
        private readonly HashSet<string> _denied;
        private readonly bool _fail;

        public TracePolicy(IEnumerable<string> denied, bool fail)
        {
            _denied = new HashSet<string>(denied, StringComparer.Ordinal);
            _fail = fail;
        }

        public Decision Authorize(Praxo.Core.Action action)
        {
            if (_fail)
            {
                throw new InvalidOperationException("fixture policy error");
            }
            if (action.ToolName != null && _denied.Contains(action.ToolName))
            {
                return Decision.Deny("fixture deny");
            }
            return Decision.Allow("ok");
        }
    }
}
