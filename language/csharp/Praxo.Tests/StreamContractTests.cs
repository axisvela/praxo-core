using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class StreamContractTests
{
    public static int Run()
    {
        var checks = 0;
        void Check(bool condition, string message)
        {
            if (!condition)
            {
                throw new InvalidOperationException(message);
            }
            checks++;
        }

        EmitsTypedParts(Check);
        LegacyCallbackFailurePropagates(Check);
        GovernedCallbackFailureClassifies(Check);
        FirstPrimaryErrorWins(Check, legacy: false);
        FirstPrimaryErrorWins(Check, legacy: true);
        DeltaCallbacksStillWork(Check);
        ExecutionOutcomeAndMetrics(Check);
        ExecutionRuntimeChecks(Check);
        return checks;
    }

    private static void EmitsTypedParts(System.Action<bool, string> check)
    {
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "echo", arguments => new JsonObject
        {
            ["value"] = arguments["text"]?.DeepClone(),
        }));
        var parts = new List<StreamPart>();
        var options = new AgentOptions(new ScriptedModel())
        {
            AllowNoPolicy = true,
            Scope = ToolScope.Named("echo"),
            Tools = registry,
            OnStream = part =>
            {
                lock (parts)
                {
                    parts.Add(part);
                }
            },
        };
        var result = new Agent(options).Run(new Session("s"), "go");
        check(result.Output == "final" && result.Steps == 2, "stream run result");
        var kinds = parts.Select(part => part.Kind).ToList();
        check(kinds.SequenceEqual(new[]
        {
            StreamKinds.Values,
            StreamKinds.Messages,
            StreamKinds.Tasks,
            StreamKinds.Tasks,
            StreamKinds.Updates,
            StreamKinds.Messages,
            StreamKinds.Checkpoint,
        }), "stream part kinds");
        foreach (var part in parts)
        {
            check(!string.IsNullOrEmpty(part.RunId), "stream part run id");
            check(part.SessionId == "s", "stream part session id");
            check(!string.IsNullOrEmpty(part.At), "stream part timestamp");
        }
        var values = parts[0].Data as JsonObject;
        check(parts[0].Step == 0, "values step");
        check(values?["prompt"]?.GetValue<string>() == "go", "values prompt");
        check(values?["messages"]?.GetValue<int>() == 1, "values message count");
        var modelMessage = parts[1].Data as JsonObject;
        check(parts[1].Step == 1, "model message step");
        check(modelMessage?["role"]?.GetValue<string>() == "assistant", "model message role");
        var taskStart = parts[2].Data as JsonObject;
        check(parts[2].Step == 1, "task start step");
        check(taskStart?["status"]?.GetValue<string>() == "start", "task start status");
        check(taskStart?["name"]?.GetValue<string>() == "echo", "task start name");
        check(taskStart?["arguments"]?["text"]?.GetValue<string>() == "hi", "task start arguments");
        var taskEnd = parts[3].Data as JsonObject;
        check(taskEnd?["status"]?.GetValue<string>() == "end", "task end status");
        check(taskEnd?["name"]?.GetValue<string>() == "echo", "task end name");
        check(taskEnd?["result"]?["value"]?.GetValue<string>() == "hi", "task end result");
        check(taskEnd?["error"] == null, "task end success lacks error");
        var updates = parts[4].Data as JsonObject;
        check(parts[4].Step == 1, "update step");
        check(updates?["messages"]?.GetValue<int>() == 3, "update message count");
        check(updates?["tool"]?.GetValue<string>() == "echo", "update tool");
        var finalMessage = parts[5].Data as JsonObject;
        check(parts[5].Step == 2, "final message step");
        check(finalMessage?["content"]?.GetValue<string>() == "final", "final message content");
        var checkpoint = parts[6].Data as JsonObject;
        check(parts[6].Step == 2, "checkpoint step");
        check(checkpoint?["output"]?.GetValue<string>() == "final", "checkpoint output");
        check(checkpoint?["steps"]?.GetValue<int>() == 2, "checkpoint steps");
    }

    private static void ExecutionOutcomeAndMetrics(System.Action<bool, string> check)
    {
        var unknown = ExecutionEffects.Assess();
        check(unknown.EffectCertainty == EffectCertainty.Unknown, "unknown effect certainty");
        check(!ExecutionEffects.Assess(retrySafe: true).RetryAuthorized, "retry requires known effects");
        check(ExecutionEffects.Assess(effectVerified: true, retrySafe: true).RetryAuthorized,
            "verified effect authorizes explicit retry");
        check(ExecutionEffects.Assess(preEffectVerified: true).EffectCertainty
            == EffectCertainty.NoEffect, "no-effect certainty");
        var outcome = ExecutionOutcome.FromEvidence(
            "failed", "AGENT_DEADLINE_EXCEEDED", effectVerified: true, retrySafe: true);
        check(outcome.State == "failed"
            && outcome.Reason == "AGENT_DEADLINE_EXCEEDED"
            && outcome.EffectCertainty == EffectCertainty.Committed
            && outcome.RetryAuthorized, "outcome fields independent");
        var labels = new Dictionary<string, string>
        {
            ["code"] = "AGENT_MAX_STEPS",
            ["category"] = "resource",
            ["operation"] = "run.execute",
        };
        check(ExecutionMetricLabels.Project(labels)["code"] == "AGENT_MAX_STEPS",
            "bounded metric labels");
        var rejected = false;
        try
        {
            ExecutionMetricLabels.Project(new Dictionary<string, string>(labels)
            {
                ["run_id"] = "run-1",
            });
        }
        catch (PraxoException)
        {
            rejected = true;
        }
        check(rejected, "unbounded metric label rejected");
    }

    private static void ExecutionRuntimeChecks(System.Action<bool, string> check)
    {
        TimeSpan? remaining = null;
        var owned = false;
        var ledger = new MemoryOutcomeLedger();
        var options = new AgentOptions.Legacy(new FuncModel(request =>
        {
            remaining = ExecutionDeadline.Remaining;
            owned = ExecutionDeadline.Owned;
            return new Response { Message = Message.Assistant("done") };
        }))
        {
            Deadline = TimeSpan.FromSeconds(5),
            OutcomeLedger = ledger,
        };
        var result = new Agent(options).Run(new Session("s"), "go");
        check(result.Output == "done", "deadline success output");
        check(remaining is { } value && value > TimeSpan.Zero, "deadline propagated");
        check(owned, "deadline ownership propagated");
        var successRecords = ledger.AllRecords();
        check(successRecords.Count == 1
            && successRecords[0].State == "succeeded"
            && successRecords[0].Reason == "OK"
            && successRecords[0].EffectCertainty == EffectCertainty.Unknown,
            "success ledger record");

        var deadlineLedger = new MemoryOutcomeLedger();
        var expiredOptions = new AgentOptions.Legacy(new FuncModel(request =>
        {
            Thread.Sleep(80);
            return new Response { Message = Message.Assistant("late") };
        }))
        {
            Deadline = TimeSpan.FromMilliseconds(15),
            OutcomeLedger = deadlineLedger,
        };
        var expiredError = Capture(() =>
            new Agent(expiredOptions).Run(new Session("s"), "go"));
        check(expiredError is PraxoException { Code: "AGENT_DEADLINE_EXCEEDED" },
            "deadline exception mapped");
        var classified = ErrorClassifier.Classify(expiredError, "run.execute");
        check(classified.Code == "AGENT_DEADLINE_EXCEEDED"
            && classified.Category == "lifecycle"
            && classified.Operation == "run.execute",
            "deadline classification");
        check(deadlineLedger.AllRecords().Single().State == "failed"
            && deadlineLedger.AllRecords().Single().Reason == "AGENT_DEADLINE_EXCEEDED",
            "deadline ledger record");

        var cts = new CancellationTokenSource();
        var parts = new List<StreamPart>();
        var cancelLedger = new MemoryOutcomeLedger();
        var cancelOptions = new AgentOptions.Legacy(new FuncModel(request =>
        {
            cts.Cancel();
            return new Response { Message = Message.Assistant("cancelled") };
        }))
        {
            CancellationToken = cts.Token,
            OnStream = part => parts.Add(part),
            OutcomeLedger = cancelLedger,
        };
        var cancelError = Capture(() =>
            new Agent(cancelOptions).Run(new Session("s"), "go"));
        check(cancelError is OperationCanceledException, "cancellation propagated");
        check(parts.Any(part =>
            part.Kind == StreamKinds.Values
            && part.Data?["status"]?.GetValue<string>() == "cancelled"
            && part.Data?["reason"]?.GetValue<string>() == "AGENT_CANCELLED"),
            "typed cancellation status projection");
        check(cancelLedger.AllRecords().Single().State == "cancelled"
            && cancelLedger.AllRecords().Single().Reason == "AGENT_CANCELLED",
            "cancellation ledger record");

        var primary = new InvalidOperationException("model failed");
        var secondary = new InvalidOperationException("cleanup failed");
        var secondaryOptions = new AgentOptions.Legacy(new FuncModel(request => throw primary));
        secondaryOptions.Middleware.Add(new ThrowingAfterRunMiddleware(secondary));
        var secondaryError = Capture(() =>
            new Agent(secondaryOptions).Run(new Session("s"), "go"));
        check(ReferenceEquals(secondaryError, primary), "primary error preserved");
        check(MemoryOutcomeLedger.SecondaryErrors(secondaryError).Contains(secondary),
            "secondary cleanup retained");
    }

    private static void LegacyCallbackFailurePropagates(System.Action<bool, string> check)
    {
        var sentinel = new InvalidOperationException("stream down");
        var options = new AgentOptions.Legacy(new StaticModel("done"))
        {
            OnStream = _ => throw sentinel,
        };
        var error = Capture(() => new Agent(options).Run(new Session("s"), "go"));
        check(ReferenceEquals(error, sentinel), "legacy stream callback propagated");
    }

    private static void GovernedCallbackFailureClassifies(System.Action<bool, string> check)
    {
        var options = new AgentOptions(new StaticModel("done"))
        {
            AllowNoPolicy = true,
            Scope = ToolScope.None(),
            OnStream = _ => throw new InvalidOperationException("stream down"),
        };
        var error = Capture(() => new Agent(options).Run(new Session("s"), "go"));
        check(error is PraxoException { Code: "STREAM_DELIVERY_FAILED" },
            "governed stream callback classified");
    }

    private static void FirstPrimaryErrorWins(System.Action<bool, string> check, bool legacy)
    {
        var primary = new PraxoException("TOOL_PRIMARY", "primary tool");
        var boomCalls = 0;
        var okCalls = 0;
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("boom", "boom", _ =>
        {
            boomCalls++;
            throw primary;
        }));
        registry.Register(new FuncTool("ok", "ok", arguments =>
        {
            okCalls++;
            return arguments.DeepClone();
        }));
        AgentOptions options = legacy
            ? new AgentOptions.Legacy(new TwoToolModel())
            : new AgentOptions(new TwoToolModel())
            {
                AllowNoPolicy = true,
                Scope = ToolScope.Named("boom", "ok"),
            };
        options.Tools = registry;
        options.MaxParallelTools = 2;
        options.OnStream = part =>
        {
            if (part.Kind == StreamKinds.Tasks
                && part.Data is JsonObject data
                && data["status"]?.GetValue<string>() == "end"
                && data["name"]?.GetValue<string>() == "ok")
            {
                throw new InvalidOperationException("stream down");
            }
        };
        var error = Capture(() => new Agent(options).Run(new Session("s"), "go"));
        check(ReferenceEquals(error, primary), "earlier primary error preserved");
        check(boomCalls == 1 && okCalls == 1, "parallel tools executed once");
    }

    private static void DeltaCallbacksStillWork(System.Action<bool, string> check)
    {
        var deltas = new List<string>();
        var parts = new List<StreamPart>();
        var options = new AgentOptions.Legacy(new DeltaModel())
        {
            OnStream = part => parts.Add(part),
        };
        var result = new Agent(options).RunStream(
            new Session("s"), "go", delta => deltas.Add(delta));
        check(result.Output == "streamed", "delta output");
        check(deltas.SequenceEqual(new[] { "he", "llo" }), "delta fragments");
        check(parts.Any(part => part.Kind == StreamKinds.Checkpoint), "delta run stream");
    }

    private static Exception Capture(System.Action action)
    {
        try
        {
            action();
        }
        catch (Exception error)
        {
            return error;
        }
        throw new InvalidOperationException("expected an exception");
    }

    private sealed class FuncModel(Func<Request, Response> generate) : IModel
    {
        public Response Generate(Request request) => generate(request);
    }

    private sealed class ThrowingAfterRunMiddleware(Exception error) : IMiddleware
    {
        public void AfterRun(RunResult? result, PraxoException? failure)
        {
            throw error;
        }
    }

    private sealed class StaticModel(string content) : IModel
    {
        public Response Generate(Request request)
            => new() { Message = Message.Assistant(content) };
    }

    private sealed class ScriptedModel : IModel
    {
        private int _step;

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
                            Name = "echo",
                            Arguments = new JsonObject { ["text"] = "hi" },
                        },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("final") };
        }
    }

    private sealed class TwoToolModel : IModel
    {
        private int _step;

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
                            Name = "boom",
                            Arguments = new JsonObject(),
                        },
                        new ToolCall
                        {
                            Id = "c2",
                            Name = "ok",
                            Arguments = new JsonObject(),
                        },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("done") };
        }
    }

    private sealed class DeltaModel : IModel, IStreamingModel
    {
        public Response Generate(Request request)
            => new() { Message = Message.Assistant("plain") };

        public Response GenerateStream(Request request, System.Action<string> onDelta)
        {
            onDelta("he");
            onDelta("llo");
            return new Response { Message = Message.Assistant("streamed") };
        }
    }
}
