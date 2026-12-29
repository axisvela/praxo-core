using System.Collections.Concurrent;
using System.Text.Json.Nodes;
using Praxo.Core;
using Praxo.Core.Delegation;

namespace Praxo.Tests;

public static class Spec04DelegationAgentChecks
{
    private static void Require(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }

    private sealed class HostModel : IModel
    {
        private readonly Func<Request, Response> _handler;
        public int Calls;

        public HostModel(Func<Request, Response> handler)
        {
            _handler = handler;
        }

        public Response Generate(Request request)
        {
            Interlocked.Increment(ref Calls);
            return _handler(request);
        }
    }

    private sealed class CountingTool : ITool
    {
        private readonly System.Action _onCall;
        private readonly bool _fail;

        public string Name => "read";
        public string Description => "read";
        public int Calls;

        public CountingTool(System.Action? onCall = null, bool fail = false)
        {
            _onCall = onCall ?? (() => { });
            _fail = fail;
        }

        public JsonNode? Invoke(JsonObject arguments)
        {
            Interlocked.Increment(ref Calls);
            _onCall();
            if (_fail)
            {
                throw new InvalidOperationException("effect unknown");
            }
            return arguments.DeepClone();
        }
    }

    private sealed class DelegatePolicy : IPolicyHook
    {
        private readonly Func<Praxo.Core.Action, Decision> _handler;

        public DelegatePolicy(Func<Praxo.Core.Action, Decision> handler)
        {
            _handler = handler;
        }

        public Decision Authorize(Praxo.Core.Action action) => _handler(action);
    }

    private sealed class RecordingRunner : IDelegationRunner04
    {
        public ConcurrentQueue<string> Entered { get; } = new();

        public Task<SubagentResult> RunAsync(DelegationRunContext04 context, CancellationToken cancellationToken)
        {
            Entered.Enqueue(context.Request.ParentSessionId);
            return Task.FromResult(new SubagentResult { TaskId = context.TaskId, AgentId = "fixture", Output = "ok" });
        }
    }

    private static Response Text(string content) => new() { Message = Message.Assistant(content) };

    private static HostModel ToolModel()
        => new(request =>
        {
            if (request.Messages.Any(message => message.Role == "tool"))
            {
                return Text("done");
            }
            return new Response
            {
                Message = Message.Assistant("", new[]
                {
                    new ToolCall { Id = "c1", Name = "read", Arguments = new JsonObject() },
                }),
            };
        });

    private static DelegationNode04 Root(
        IModel model, IEnumerable<ITool> tools, int childRuns, int modelCalls, int toolCalls, int depth)
    {
        var list = tools.ToList();
        var names = list.Select(tool => tool.Name).ToArray();
        return DelegationNode04.CreateRoot(
            model, list, names, names, new AllowPolicy04(),
            new DelegationLimits04(childRuns, modelCalls, toolCalls, depth));
    }

    public static int Run()
    {
        var passed = 0;

        var source = new HostModel(_ => Text("done"));
        var tool = new CountingTool();
        var root = Root(source, new ITool[] { tool }, 32, 1, 1, 2);
        var manager = new GovernedDelegation04(root, workers: 8, capacity: 32);
        var handles = Enumerable.Range(0, 32)
            .Select(_ => manager.Launch(manager.Root, "read", new[] { "read" })).ToArray();
        var tasks = handles.Select(handle => manager.Wait(handle, TimeSpan.FromSeconds(10))).ToArray();
        Require(tasks.Count(t => t.Status == SubagentStatus.Completed) == 1
            && tasks.Count(t => t.Status == SubagentStatus.Failed) == 31, "shared model budget split");
        Require(source.Calls == 1 && tool.Calls == 0, "shared model effects");
        Require(root.Usage == new DelegationUsage04(32, 1, 0), "shared model usage");
        Require(manager.Close(TimeSpan.FromSeconds(3)), "model budget close");
        passed++;

        var source2 = ToolModel();
        var tool2 = new CountingTool();
        var root2 = Root(source2, new ITool[] { tool2 }, 64, 128, 1, 1);
        var manager2 = new GovernedDelegation04(root2, workers: 16, capacity: 64);
        var handles2 = Enumerable.Range(0, 16)
            .Select(_ => manager2.Launch(manager2.Root, "read", new[] { "read" })).ToArray();
        var completed2 = handles2.Count(handle => manager2.Wait(handle, TimeSpan.FromSeconds(15)).Status == SubagentStatus.Completed);
        Require(completed2 == 1 && tool2.Calls == 1, "concurrent tool budget effects");
        Require(root2.Usage == new DelegationUsage04(16, 17, 1), "concurrent tool usage");
        Require(manager2.Close(TimeSpan.FromSeconds(3)), "tool budget close");
        passed++;

        var admissionRoot = Root(new StaticModel("done"), Array.Empty<ITool>(), 32, 0, 0, 1);
        var admission = new GovernedDelegation04(admissionRoot, workers: 8, capacity: 64);
        var admitted = new ConcurrentBag<DelegationHandle04>();
        var denied = 0;
        Parallel.For(0, 64, _ =>
        {
            try
            {
                admitted.Add(admission.Launch(admission.Root, "run", Array.Empty<string>()));
            }
            catch (DelegationException04 error) when (error.Reason == "budget-denied")
            {
                Interlocked.Increment(ref denied);
            }
        });
        Require(admitted.Count == 32 && denied == 32, $"concurrent admissions {admitted.Count}/{denied}");
        foreach (var handle in admitted)
        {
            try
            {
                admission.Launch(handle, "nested", Array.Empty<string>());
                Require(false, "depth-denied expected");
            }
            catch (DelegationException04 error)
            {
                Require(error.Reason == "depth-denied", "depth-denied reason");
            }
        }
        admission.Cancel(admitted.First());
        try
        {
            admission.Launch(admission.Root, "after", Array.Empty<string>());
            Require(false, "budget-denied expected");
        }
        catch (DelegationException04 error)
        {
            Require(error.Reason == "budget-denied", "admission refunded on cancel");
        }
        Require(admissionRoot.Usage == new DelegationUsage04(32, 0, 0), "admission usage");
        Require(admission.Close(TimeSpan.FromSeconds(3)), "admission close");
        passed++;

        foreach (var deniedAt in new[] { "none", "root", "child", "grandchild" })
        {
            var model = ToolModel();
            var counter = new CountingTool();
            var deny = new DelegatePolicy(_ => Decision.Deny("fixture deny"));
            var rootNode = DelegationNode04.CreateRoot(
                model, new ITool[] { counter }, new[] { "read" }, new[] { "read" },
                deniedAt == "root" ? deny : new AllowPolicy04(),
                new DelegationLimits04(2, 8, 1, 2));
            var child = rootNode.CreateChild(new[] { "read" }, deniedAt == "child" ? deny : null);
            var grandchild = child.CreateChild(new[] { "read" }, deniedAt == "grandchild" ? deny : null);
            var succeeded = true;
            try
            {
                grandchild.Run(new Session("gc"), "read");
            }
            catch (Exception)
            {
                succeeded = false;
            }
            var expected = deniedAt == "none" ? 1 : 0;
            Require(counter.Calls == expected && rootNode.Usage.ToolCalls == expected
                && succeeded == (deniedAt == "none"), "policy inheritance " + deniedAt);
            rootNode.Cancel();
            passed++;
        }

        const long exact = 9007199254740993L;
        var parent = new DelegatePolicy(action =>
        {
            action.Arguments!["nested"]!["value"] = "mutated";
            action.Arguments["number"] = 0;
            return Decision.Allow("mutated");
        });
        var inspecting = new DelegatePolicy(action =>
            action.Arguments?["nested"]?["value"]?.GetValue<string>() == "original"
            && action.Arguments?["number"]?.GetValue<long>() == exact
                ? Decision.Allow("ok") : Decision.Deny("mutated"));
        var scopeTool = new FuncTool("read", "read", args => args.DeepClone());
        var scopeRoot = DelegationNode04.CreateRoot(
            new StaticModel("done"), new ITool[] { scopeTool }, new[] { "read" }, new[] { "read" },
            parent, new DelegationLimits04(64, 128, 64, 2));
        var scoped = scopeRoot.CreateChild(new[] { "read" }, inspecting);
        var custom = new Praxo.Core.Action
        {
            Kind = "tool.invoke",
            SessionId = "s",
            ToolName = "read",
            Arguments = new JsonObject
            {
                ["nested"] = new JsonObject { ["value"] = "original" },
                ["number"] = exact,
            },
        };
        Require(scoped.Authorize(custom).Allowed, "policy mutation leaked into sibling policy");
        Require(custom.Arguments?["nested"]?["value"]?.GetValue<string>() == "original"
            && custom.Arguments?["number"]?.GetValue<long>() == exact, "caller action arguments mutated");
        passed++;

        var frozenTool = new CountingTool();
        var frozenRoot = Root(ToolModel(), new ITool[] { frozenTool }, 4, 8, 4, 2);
        var frozenManager = new GovernedDelegation04(frozenRoot, workers: 2, capacity: 8);
        try
        {
            frozenManager.Launch(frozenManager.Root, "write", new[] { "write" });
            Require(false, "scope-denied expected");
        }
        catch (DelegationException04 error)
        {
            Require(error.Reason == "scope-denied", "scope-denied reason");
        }
        var names = new[] { "read" };
        var frozenHandle = frozenManager.Launch(frozenManager.Root, "read", names);
        names[0] = "write";
        Require(frozenHandle.Node.ScopeNames.SequenceEqual(new[] { "read" }), "scope names not frozen");
        var frozenTask = frozenManager.Wait(frozenHandle, TimeSpan.FromSeconds(5));
        Require(frozenTask.Status == SubagentStatus.Completed && frozenTool.Calls == 1, "frozen scope run failed");
        Require(frozenManager.Close(TimeSpan.FromSeconds(2)), "frozen close");
        passed++;

        var emptyTool = new CountingTool();
        var emptyRoot = Root(new StaticModel("done"), new ITool[] { emptyTool }, 2, 2, 2, 2);
        var emptyChild = emptyRoot.CreateChild(Array.Empty<string>());
        Require(emptyChild.Run(new Session("empty"), "read").Output == "done", "empty scope model run");
        Require(emptyRoot.Usage.ToolCalls == 0, "empty scope tool budget used");
        var beforeCalls = emptyTool.Calls;
        var lockedRoot = Root(ToolModel(), new ITool[] { emptyTool }, 2, 2, 2, 2);
        var emptyLocked = lockedRoot.CreateChild(Array.Empty<string>());
        var emptyFailed = false;
        try
        {
            emptyLocked.Run(new Session("empty2"), "read");
        }
        catch (Exception)
        {
            emptyFailed = true;
        }
        Require(emptyFailed && emptyTool.Calls == beforeCalls, "empty scope executed tool call");
        passed++;

        var runner = new RecordingRunner();
        var queuedRoot = Root(new StaticModel("done"), Array.Empty<ITool>(), 1, 1, 1, 1);
        using var claimed = new ManualResetEventSlim(false);
        using var gate = new ManualResetEventSlim(false);
        var queuedManager = new GovernedDelegation04(
            queuedRoot, workers: 1, capacity: 4, runner: runner,
            beforeClaim: () =>
            {
                claimed.Set();
                gate.Wait(TimeSpan.FromSeconds(5));
            });
        var queuedHandle = queuedManager.Launch(queuedManager.Root, "run", Array.Empty<string>());
        Require(claimed.Wait(TimeSpan.FromSeconds(2)), "worker did not claim task");
        queuedManager.Cancel(queuedHandle);
        Require(queuedManager.Wait(queuedHandle, TimeSpan.FromSeconds(2)).Status == SubagentStatus.Canceled,
            "queued task status not canceled");
        try
        {
            queuedManager.Launch(queuedManager.Root, "again", Array.Empty<string>());
            Require(false, "budget-denied expected");
        }
        catch (DelegationException04 error)
        {
            Require(error.Reason == "budget-denied", "queued cancel refunded");
        }
        gate.Set();
        Require(queuedManager.Close(TimeSpan.FromSeconds(2)), "queued cancel close");
        Require(runner.Entered.IsEmpty, "queued cancel entered runner");
        Require(queuedRoot.Usage == new DelegationUsage04(1, 0, 0), "queued cancel usage changed");
        passed++;

        using var cancelCapacityStarted = new ManualResetEventSlim(false);
        using var cancelCapacityRelease = new ManualResetEventSlim(false);
        var cancelCapacityModel = new HostModel(_ =>
        {
            cancelCapacityStarted.Set();
            cancelCapacityRelease.Wait(TimeSpan.FromSeconds(5));
            return Text("done");
        });
        var cancelCapacityRoot = Root(
            cancelCapacityModel, Array.Empty<ITool>(), 4, 4, 0, 2);
        var cancelCapacityManager = new GovernedDelegation04(
            cancelCapacityRoot, workers: 1, capacity: 1);
        var cancelCapacityFirst = cancelCapacityManager.Launch(
            cancelCapacityManager.Root, "first", Array.Empty<string>());
        Require(cancelCapacityStarted.Wait(TimeSpan.FromSeconds(2)),
            "capacity first task did not start");
        var cancelCapacitySecond = cancelCapacityManager.Launch(
            cancelCapacityManager.Root, "second", Array.Empty<string>());
        cancelCapacityManager.Cancel(cancelCapacitySecond);
        Require(
            cancelCapacityManager.Wait(
                cancelCapacitySecond, TimeSpan.FromSeconds(2)).Status
                == SubagentStatus.Canceled,
            "capacity queued cancel status");
        var cancelCapacityThird = cancelCapacityManager.Launch(
            cancelCapacityManager.Root, "third", Array.Empty<string>());
        cancelCapacityRelease.Set();
        Require(
            cancelCapacityManager.Wait(
                cancelCapacityFirst, TimeSpan.FromSeconds(5)).Status
                == SubagentStatus.Completed,
            "capacity first task completion");
        Require(
            cancelCapacityManager.Wait(
                cancelCapacityThird, TimeSpan.FromSeconds(5)).Status
                == SubagentStatus.Completed,
            "capacity third task completion");
        Require(cancelCapacityRoot.Usage == new DelegationUsage04(3, 2, 0),
            "capacity queued cancel usage changed");
        Require(cancelCapacityManager.Close(TimeSpan.FromSeconds(2)),
            "capacity close");
        passed++;

        var inFlightManagerRef = new GovernedDelegation04[1];
        DelegationHandle04? inFlightHandle = null;
        using var inFlightReady = new ManualResetEventSlim(false);
        var inFlightModel = new HostModel(_ =>
        {
            inFlightReady.Wait(TimeSpan.FromSeconds(2));
            inFlightManagerRef[0].Cancel(inFlightHandle!);
            return Text("done");
        });
        var inFlightRoot = Root(inFlightModel, Array.Empty<ITool>(), 3, 3, 1, 2);
        var inFlightManager = new GovernedDelegation04(inFlightRoot, workers: 2, capacity: 8);
        inFlightManagerRef[0] = inFlightManager;
        inFlightHandle = inFlightManager.Launch(inFlightManager.Root, "hold", Array.Empty<string>());
        inFlightReady.Set();
        var inFlightTask = inFlightManager.Wait(inFlightHandle, TimeSpan.FromSeconds(5));
        Require(inFlightTask.Status == SubagentStatus.Canceled, "inflight cancellation not observed");
        Require(inFlightRoot.Usage == new DelegationUsage04(1, 1, 0), "inflight usage");
        Require(inFlightManager.Close(TimeSpan.FromSeconds(3)), "inflight close");
        passed++;

        var descendantManagerRef = new GovernedDelegation04[1];
        DelegationHandle04? parentHandle = null;
        var descendantCalls = 0;
        var descendantModel = new HostModel(_ =>
        {
            if (Interlocked.Increment(ref descendantCalls) == 2)
            {
                descendantManagerRef[0].Cancel(parentHandle!);
            }
            return Text("done");
        });
        var descendantRoot = Root(descendantModel, Array.Empty<ITool>(), 3, 3, 1, 2);
        var descendantManager = new GovernedDelegation04(descendantRoot, workers: 2, capacity: 8);
        descendantManagerRef[0] = descendantManager;
        parentHandle = descendantManager.Launch(descendantManager.Root, "parent", Array.Empty<string>());
        Require(descendantManager.Wait(parentHandle, TimeSpan.FromSeconds(5)).Status == SubagentStatus.Completed,
            "parent task completed");
        var childHandle = descendantManager.Launch(parentHandle, "child", Array.Empty<string>());
        Require(descendantManager.Wait(childHandle, TimeSpan.FromSeconds(5)).Status == SubagentStatus.Canceled,
            "descendant cancellation did not propagate");
        Require(descendantRoot.Usage == new DelegationUsage04(2, 2, 0), "descendant cancel usage");
        Require(descendantManager.Close(TimeSpan.FromSeconds(3)), "descendant close");
        passed++;

        var badModel = new HostModel(_ => throw new InvalidOperationException("model unavailable"));
        var badRoot = Root(badModel, Array.Empty<ITool>(), 4, 1, 1, 1);
        var badManager = new GovernedDelegation04(badRoot, workers: 1, capacity: 4);
        var badTask = badManager.Wait(
            badManager.Launch(badManager.Root, "fail", Array.Empty<string>()), TimeSpan.FromSeconds(5));
        Require(badTask.Status == SubagentStatus.Failed, "bad model task not failed");
        Require(badRoot.Usage == new DelegationUsage04(1, 1, 0), "failed model refunded");
        Require(badManager.Close(TimeSpan.FromSeconds(2)), "bad model close");
        passed++;

        var badTool = new CountingTool(fail: true);
        var badToolRoot = Root(ToolModel(), new ITool[] { badTool }, 4, 4, 1, 1);
        var badToolManager = new GovernedDelegation04(badToolRoot, workers: 1, capacity: 4);
        var badToolTask = badToolManager.Wait(
            badToolManager.Launch(badToolManager.Root, "fail", new[] { "read" }), TimeSpan.FromSeconds(5));
        Require(badToolTask.Status == SubagentStatus.Failed, "bad tool task not failed");
        Require(badTool.Calls == 1 && badToolRoot.Usage.ToolCalls == 1, "failed tool refunded or missing effect");
        Require(badToolManager.Close(TimeSpan.FromSeconds(2)), "bad tool close");
        passed++;

        var capacityRoot = Root(new StaticModel("done"), Array.Empty<ITool>(), 3, 3, 3, 1);
        using var capacityClaimed = new ManualResetEventSlim(false);
        using var capacityGate = new ManualResetEventSlim(false);
        var capacityManager = new GovernedDelegation04(
            capacityRoot, workers: 1, capacity: 1,
            beforeClaim: () =>
            {
                capacityClaimed.Set();
                capacityGate.Wait(TimeSpan.FromSeconds(5));
            });
        capacityManager.Launch(capacityManager.Root, "first", Array.Empty<string>());
        Require(capacityClaimed.Wait(TimeSpan.FromSeconds(2)), "capacity worker did not claim");
        capacityManager.Launch(capacityManager.Root, "second", Array.Empty<string>());
        try
        {
            capacityManager.Launch(capacityManager.Root, "third", Array.Empty<string>());
            Require(false, "queue-full expected");
        }
        catch (DelegationException04 error)
        {
            Require(error.Reason == "queue-full", "queue-full reason");
        }
        Require(capacityRoot.Usage == new DelegationUsage04(2, 0, 0), "queue rejection charged admission");
        capacityGate.Set();
        Require(capacityManager.Close(TimeSpan.FromSeconds(3)), "queue capacity close");
        passed++;

        var malformedTool = new CountingTool();
        Decision? mutableDecision = Decision.Allow("ok");
        var mutablePolicy = new DelegatePolicy(_ => mutableDecision!);
        var malformedRoot = DelegationNode04.CreateRoot(
            ToolModel(), new ITool[] { malformedTool }, new[] { "read" }, new[] { "read" },
            mutablePolicy, new DelegationLimits04(4, 8, 2, 2));
        var prepared = malformedRoot.PrepareTool("read", new JsonObject(), "final");
        mutableDecision = null;
        try
        {
            prepared.Dispatch();
            Require(false, "malformed final decision accepted");
        }
        catch (DelegationException04 error)
        {
            Require(error.Reason == "policy-error", "malformed final decision reason");
        }
        Require(malformedTool.Calls == 0 && malformedRoot.Usage.ToolCalls == 0,
            "malformed final decision zero effects");
        var throwingTool = new CountingTool();
        var throwBackend = false;
        var throwingRoot = DelegationNode04.CreateRoot(
            ToolModel(), new ITool[] { throwingTool }, new[] { "read" }, new[] { "read" },
            new DelegatePolicy(_ => throwBackend
                ? throw new InvalidOperationException("backend")
                : Decision.Allow("ok")),
            new DelegationLimits04(4, 8, 2, 2));
        var throwingPrepared = throwingRoot.PrepareTool("read", new JsonObject(), "final");
        throwBackend = true;
        try
        {
            throwingPrepared.Dispatch();
            Require(false, "throwing final policy accepted");
        }
        catch (DelegationException04 error)
        {
            Require(error.Reason == "policy-error", "throwing final policy reason");
        }
        Require(throwingTool.Calls == 0 && throwingRoot.Usage.ToolCalls == 0,
            "throwing final policy zero effects");
        malformedRoot.Cancel();
        throwingRoot.Cancel();
        passed++;

        Console.WriteLine($"spec04 delegation agent checks passed ({passed})");
        return passed;
    }
}
