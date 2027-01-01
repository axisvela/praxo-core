using Praxo.Core;
using Praxo.Core.Delegation;

namespace Praxo.Tests;

internal static class DelegationTests
{
    public static int Run()
    {
        Check(
            typeof(SubagentRequest).Assembly.GetType(
                "Praxo.Core.Delegation.SubagentManager") == null,
            "legacy subagent manager removed");
        Check(SubagentMode.Fork.Wire() == "fork", "subagent mode fork wire");
        Check(SubagentMode.Isolated.Wire() == "isolated", "subagent mode isolated wire");
        Check(SubagentStatus.Queued.Wire() == "queued", "subagent queued wire");
        Check(SubagentStatus.Running.Wire() == "running", "subagent running wire");
        Check(SubagentStatus.Completed.Wire() == "completed", "subagent completed wire");
        Check(SubagentStatus.Failed.Wire() == "failed", "subagent failed wire");
        Check(SubagentStatus.Canceled.Wire() == "canceled", "subagent canceled wire");
        Check(!SubagentStatus.Running.Terminal(), "subagent running not terminal");
        Check(SubagentStatus.Completed.Terminal(), "subagent completed terminal");
        Check(SubagentStatus.Failed.Terminal(), "subagent failed terminal");
        Check(SubagentStatus.Canceled.Terminal(), "subagent canceled terminal");

        var request = Request();
        Check(request.ParentSessionId == "parent", "subagent parent");
        Check(request.AgentId == "child", "subagent agent");
        Check(request.Prompt == "do work", "subagent prompt");
        Check(request.Mode == SubagentMode.Fork, "subagent mode");
        Check(request.Context.Count == 0 && request.History.Count == 0, "subagent defaults");

        var result = new SubagentResult
        {
            TaskId = "task-1",
            AgentId = "child",
            Output = "done",
        };
        Check(
            result.TaskId == "task-1"
                && result.AgentId == "child"
                && result.Output == "done",
            "subagent result");

        var now = DateTimeOffset.UtcNow;
        var task = new SubagentTask
        {
            Id = "task-1",
            ParentSessionId = "parent",
            AgentId = "child",
            Mode = SubagentMode.Isolated,
            Status = SubagentStatus.Queued,
            Output = "",
            Error = "",
            CreatedAt = now,
            UpdatedAt = now,
        };
        task.Status = SubagentStatus.Completed;
        task.Output = "done";
        Check(
            task.Id == "task-1"
                && task.Status == SubagentStatus.Completed
                && task.Output == "done",
            "subagent task");

        var runner = new ImmediateRunner();
        var runnerResult = runner.RunAsync(request).GetAwaiter().GetResult();
        Check(runnerResult.Output == "done", "subagent runner");
        var updates = new List<string>();
        var controllable = new ControllableTestRunner(updates);
        controllable.UpdateAsync("task-1", "steer").GetAwaiter().GetResult();
        Check(
            updates.SequenceEqual(new[] { "task-1:steer" }),
            "controllable runner update");
        return 1;
    }

    private static SubagentRequest Request()
        => new()
        {
            ParentSessionId = "parent",
            AgentId = "child",
            Prompt = "do work",
            Mode = SubagentMode.Fork,
        };

    private static void Check(bool condition, string detail)
    {
        if (!condition)
        {
            throw new InvalidOperationException(detail);
        }
    }

    private sealed class ImmediateRunner : SubagentRunner
    {
        public Task<SubagentResult> RunAsync(SubagentRequest request)
            => Task.FromResult(new SubagentResult { Output = "done" });
    }

    private sealed class ControllableTestRunner : ControllableRunner
    {
        private readonly List<string> _updates;

        public ControllableTestRunner(List<string> updates)
        {
            _updates = updates;
        }

        public Task<SubagentResult> RunAsync(SubagentRequest request)
            => Task.FromResult(new SubagentResult { Output = "released" });

        public Task UpdateAsync(string taskId, string prompt)
        {
            _updates.Add(taskId + ":" + prompt);
            return Task.CompletedTask;
        }
    }
}
