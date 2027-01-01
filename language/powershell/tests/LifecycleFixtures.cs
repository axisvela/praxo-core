using System;
using System.Collections.Generic;
using System.Threading;
using System.Text.Json.Nodes;
using Praxo.Core;

public sealed class PsLifecycleModel : IModel, IStreamingModel
{
    public int Calls { get; private set; }
    public string Mode { get; set; } = "tool";
    public Response Generate(Request request)
    {
        Calls++;
        if (Mode == "timeout") Thread.Sleep(30);
        if (Mode == "failure") throw new PraxoException("MODEL_FAILED", "private-provider-body");
        if ((Mode == "tool" || Mode == "batch") && Calls == 1)
        {
            var calls = new List<ToolCall>
            {
                new ToolCall { Id = "one", Name = "echo", Arguments = new JsonObject() },
            };
            if (Mode == "batch")
                calls.Add(new ToolCall { Id = "two", Name = "second", Arguments = new JsonObject() });
            return new Response { Message = Message.Assistant("", calls) };
        }
        return new Response { Message = Message.Assistant("private-output") };
    }
    public Response GenerateStream(Request request, Action<string> delta)
    {
        delta("private-delta");
        return Generate(request);
    }
}

public sealed class PsLifecyclePolicy : IPolicyHook
{
    public string DenyKind { get; set; } = "";
    public Decision Authorize(Praxo.Core.Action action) =>
        action.Kind == DenyKind ? Decision.Deny("private-denial") : Decision.Allow("allowed");
}

public sealed class PsLifecycleTool : ITool
{
    public string Name { get; set; } = "echo";
    public string Description => "fixture";
    public int Calls { get; private set; }
    public bool Fail { get; set; }
    public CancellationTokenSource Cancel { get; set; }
    public JsonNode Invoke(JsonObject arguments)
    {
        Calls++;
        if (Cancel != null) Cancel.Cancel();
        if (Fail) throw new InvalidOperationException("private-tool-error");
        return JsonValue.Create("private-result");
    }
}

public sealed class PsLifecycleCapture : ILifecycleObserver
{
    public List<LifecycleEvent> Events { get; } = new List<LifecycleEvent>();
    public ILifecycleObserver Adapter { get; set; }
    public void ObserveLifecycle(LifecycleEvent e)
    {
        Events.Add(e);
        if (Adapter != null) Adapter.ObserveLifecycle(e);
    }
}

public static class PsLifecycleRetry
{
    public static ModelMiddleware Twice => next => request =>
    {
        next(request);
        return next(request);
    };
}
