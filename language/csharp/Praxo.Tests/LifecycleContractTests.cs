using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class LifecycleContractTests
{
    public static int Run()
    {
        CompletionDeliveryFailureHasSingleTerminalEvent();
        PrimaryErrorSurvivesCleanupFailure();
        LaterBatchOutcomesAreObserved();
        HistoryRecordsFinalEffectiveArguments();
        CancellationDuringAfterRunStopsCompletion();
        CancellationDuringToolExecutionHasSingleTerminalEvent();
        StreamingUsesModelMiddlewareOrder();
        return 7;
    }

    private static void CompletionDeliveryFailureHasSingleTerminalEvent()
    {
        var sink = new FailingSink { FailTerminal = true };
        var middleware = new CountingMiddleware();
        var options = new AgentOptions.Legacy(new ContentModel()) { Events = sink };
        options.Middleware.Add(middleware);
        var error = Capture(() => new Agent(options).Run(new Session("s1"), "go"));
        Check(error is InvalidOperationException, "completion sink error");
        Check(string.Join(",", sink.Types) == "run.started,run.completed", "single terminal event");
        Check(middleware.Calls == 1, "after-run called once");
    }

    private static void PrimaryErrorSurvivesCleanupFailure()
    {
        var sink = new RecordingSink();
        var middleware = new CountingMiddleware { Throw = true };
        var options = new AgentOptions.Legacy(new FailingModel()) { Events = sink };
        options.Middleware.Add(middleware);
        var error = Capture(() => new Agent(options).Run(new Session("s1"), "go"));
        Check(error is PraxoException praxo && praxo.Code == "PRIMARY", "primary error preserved");
        Check(string.Join(",", sink.Types) == "run.started,run.failed", "failure terminal event");
    }

    private static void LaterBatchOutcomesAreObserved()
    {
        var boomCalls = 0;
        var okCalls = 0;
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("boom", "boom", _ =>
        {
            boomCalls += 1;
            throw new InvalidOperationException("tool failed");
        }));
        tools.Register(new FuncTool("ok", "ok", args =>
        {
            okCalls += 1;
            return args.DeepClone();
        }));
        var middleware = new RecordingAfterTool();
        var options = new AgentOptions.Legacy(new TwoCallModel())
        {
            Tools = tools,
            MaxParallelTools = 2,
        };
        options.Middleware.Add(middleware);
        Capture(() => new Agent(options).Run(new Session("s1"), "go"));
        Check(boomCalls == 1 && okCalls == 1, "both tools invoked");
        Check(string.Join(",", middleware.Names) == "boom,ok", "later outcome observed");
    }

    private static void HistoryRecordsFinalEffectiveArguments()
    {
        var invoked = new List<JsonObject>();
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("echo", "echo", args =>
        {
            invoked.Add((JsonObject)args.DeepClone());
            return args.DeepClone();
        }));
        var model = new HistoryModel();
        var options = new AgentOptions.Legacy(model) { Tools = tools };
        options.Middleware.Add(new PatchMiddleware());
        var result = new Agent(options).Run(new Session("s1"), "go");
        Check(result.Output == "final", "history output");
        Check(invoked.Count == 1, "echo invoked");
        Check(invoked[0]["value"]?.GetValue<string>() == "edited", "invoked effective args");
        Check(model.Observed?["value"]?.GetValue<string>() == "edited", "history effective args");
    }

    private static void CancellationDuringAfterRunStopsCompletion()
    {
        using var source = new CancellationTokenSource();
        var sink = new RecordingSink();
        var middleware = new CancelingAfterRun(source);
        var options = new AgentOptions.Legacy(new ContentModel())
        {
            Events = sink,
            CancellationToken = source.Token,
        };
        options.Middleware.Add(middleware);
        var error = Capture(() => new Agent(options).Run(new Session("s1"), "go"));
        Check(error is OperationCanceledException, "cancellation error");
        Check(string.Join(",", sink.Types) == "run.started,run.failed", "single failed terminal");
    }

    private static void CancellationDuringToolExecutionHasSingleTerminalEvent()
    {
        using var source = new CancellationTokenSource();
        var sink = new RecordingSink();
        var tools = new ToolRegistry();
        var invoked = 0;
        tools.Register(new FuncTool("cancel", "cancel", _ =>
        {
            invoked += 1;
            source.Cancel();
            return new JsonObject();
        }));
        var options = new AgentOptions.Legacy(new CancelToolModel())
        {
            Tools = tools,
            Events = sink,
            CancellationToken = source.Token,
        };
        var error = Capture(() => new Agent(options).Run(new Session("s1"), "go"));
        Check(error is OperationCanceledException, "tool cancellation error");
        Check(invoked == 1, "cancel tool invoked once");
        Check(
            string.Join(",", sink.Types) == "run.started,tool.call,run.failed",
            "single failed terminal after tool cancellation");
    }

    private static void StreamingUsesModelMiddlewareOrder()
    {
        var order = new List<string>();
        var deltas = new List<string>();
        var options = new AgentOptions.Legacy(new StreamingModel(order));
        options.ModelMiddleware.Add(next => request =>
        {
            order.Add("outer-before");
            var response = next(request);
            order.Add("outer-after");
            return response;
        });
        options.ModelMiddleware.Add(next => request =>
        {
            order.Add("inner-before");
            var response = next(request);
            order.Add("inner-after");
            return response;
        });
        var result = new Agent(options).RunStream(
            new Session("s1"), "go", delta => deltas.Add(delta));
        Check(result.Output == "streamed", "stream output");
        Check(
            string.Join(",", order) ==
                "outer-before,inner-before,model,inner-after,outer-after",
            "streaming middleware order");
        Check(string.Join(",", deltas) == "he,llo", "stream deltas");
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

    private static void Check(bool condition, string detail)
    {
        if (!condition)
        {
            throw new InvalidOperationException(detail);
        }
    }

    private sealed class ContentModel : IModel
    {
        public Response Generate(Request request)
            => new() { Message = Message.Assistant("done") };
    }

    private sealed class StreamingModel : IStreamingModel
    {
        private readonly List<string> _order;

        public StreamingModel(List<string> order)
        {
            _order = order;
        }

        public Response Generate(Request request)
            => new() { Message = Message.Assistant("nonstream") };

        public Response GenerateStream(Request request, Action<string> onDelta)
        {
            _order.Add("model");
            onDelta("he");
            onDelta("llo");
            return new Response { Message = Message.Assistant("streamed") };
        }
    }

    private sealed class CancelToolModel : IModel
    {
        private int _step;

        public Response Generate(Request request)
        {
            _step += 1;
            if (_step == 1)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall { Id = "c1", Name = "cancel", Arguments = new JsonObject() },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("done") };
        }
    }

    private sealed class FailingModel : IModel
    {
        public Response Generate(Request request)
            => throw new PraxoException("PRIMARY", "primary failed");
    }

    private class RecordingSink : IEventSink
    {
        public List<string> Types { get; } = new();

        public virtual bool FailTerminal { get; set; }

        public virtual void Emit(Event @event)
        {
            Types.Add(@event.Type);
            if (FailTerminal && @event.Type == "run.completed")
            {
                throw new InvalidOperationException("sink unavailable");
            }
        }
    }

    private sealed class FailingSink : RecordingSink
    {
    }

    private sealed class TwoCallModel : IModel
    {
        private int _step;

        public Response Generate(Request request)
        {
            _step += 1;
            if (_step == 1)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall { Id = "c1", Name = "boom", Arguments = new JsonObject() },
                        new ToolCall { Id = "c2", Name = "ok", Arguments = new JsonObject() },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("final") };
        }
    }

    private sealed class RecordingAfterTool : IMiddleware
    {
        public List<string> Names { get; } = new();

        public void AfterTool(MiddlewareToolCall call, ToolResult result)
        {
            Names.Add(call.Call.Name);
        }
    }

    private sealed class HistoryModel : IModel
    {
        private int _step;

        public JsonObject? Observed { get; private set; }

        public Response Generate(Request request)
        {
            _step += 1;
            if (_step == 1)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall
                        {
                            Id = "c1",
                            Name = "echo",
                            Arguments = new JsonObject { ["value"] = "original" },
                        },
                    }),
                };
            }
            foreach (var message in request.Messages)
            {
                if (message.ToolCalls.Count > 0)
                {
                    Observed = (JsonObject)message.ToolCalls[0].Arguments.DeepClone();
                }
            }
            return new Response { Message = Message.Assistant("final") };
        }
    }

    private sealed class PatchMiddleware : IMiddleware
    {
        public void BeforeTool(MiddlewareToolCall call)
        {
            call.Call.Arguments = new JsonObject { ["value"] = "edited" };
        }
    }

    private sealed class CancelingAfterRun : IMiddleware
    {
        private readonly CancellationTokenSource _source;

        public CancelingAfterRun(CancellationTokenSource source)
        {
            _source = source;
        }

        public void AfterRun(RunResult? result, PraxoException? error)
        {
            _source.Cancel();
        }
    }

    private sealed class CountingMiddleware : IMiddleware
    {
        public int Calls { get; private set; }

        public bool Throw { get; set; }

        public void AfterRun(RunResult? result, PraxoException? error)
        {
            Calls += 1;
            if (Throw)
            {
                throw new InvalidOperationException("cleanup failed");
            }
        }
    }
}
