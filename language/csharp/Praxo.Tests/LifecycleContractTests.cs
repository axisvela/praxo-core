using Praxo.Core;

namespace Praxo.Tests;

internal static class LifecycleContractTests
{
    public static int Run()
    {
        CompletionDeliveryFailureHasSingleTerminalEvent();
        PrimaryErrorSurvivesCleanupFailure();
        return 2;
    }

    private static void CompletionDeliveryFailureHasSingleTerminalEvent()
    {
        var sink = new FailingSink { FailTerminal = true };
        var middleware = new CountingMiddleware();
        var options = new AgentOptions(new ContentModel()) { Events = sink };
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
        var options = new AgentOptions(new FailingModel()) { Events = sink };
        options.Middleware.Add(middleware);
        var error = Capture(() => new Agent(options).Run(new Session("s1"), "go"));
        Check(error is PraxoException praxo && praxo.Code == "PRIMARY", "primary error preserved");
        Check(string.Join(",", sink.Types) == "run.started,run.failed", "failure terminal event");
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
