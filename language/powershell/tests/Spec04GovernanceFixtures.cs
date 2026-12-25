#nullable enable
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using Praxo.Core;
using Praxo.Core.Config04;
using Praxo.Core.Delegation;
using Praxo.PowerShell;
using CoreAction = Praxo.Core.Action;

public sealed class Spec04Invocation
{
    public Spec04Invocation(string name, JsonObject arguments)
    {
        Name = name;
        Arguments = arguments;
    }

    public string Name { get; }

    public JsonObject Arguments { get; }
}

public sealed class Spec04InvocationLog
{
    public List<Spec04Invocation> Invocations { get; } = new();

    public void Add(string name, JsonObject arguments)
    {
        lock (Invocations)
        {
            Invocations.Add(new Spec04Invocation(name, (JsonObject)arguments.DeepClone()));
        }
    }
}

public sealed class Spec04RecordingTool : ITool
{
    private readonly Spec04InvocationLog _log;

    public Spec04RecordingTool(string name, Spec04InvocationLog log)
    {
        Name = name;
        Description = name;
        _log = log;
    }

    public string Name { get; }

    public string Description { get; }

    public JsonNode? Invoke(JsonObject arguments)
    {
        _log.Add(Name, arguments);
        return arguments.DeepClone();
    }
}

public sealed class Spec04ScriptModel : IModel
{
    private readonly Queue<JsonObject> _steps;

    public Spec04ScriptModel(string scriptJson)
    {
        var array = JsonNode.Parse(scriptJson) as JsonArray
            ?? throw new InvalidOperationException("script must be an array");
        _steps = new Queue<JsonObject>(array.Select(item => (JsonObject)item!.DeepClone()));
    }

    public Response Generate(Request request)
    {
        if (_steps.Count == 0)
        {
            throw new InvalidOperationException("script exhausted");
        }
        var step = _steps.Dequeue();
        var calls = new List<ToolCall>();
        if (step["toolCalls"] is JsonArray toolCalls)
        {
            foreach (var node in toolCalls)
            {
                var call = node!.AsObject();
                calls.Add(new ToolCall
                {
                    Id = call["id"]!.GetValue<string>(),
                    Name = call["name"]!.GetValue<string>(),
                    Arguments = call["arguments"] is JsonObject arguments
                        ? (JsonObject)arguments.DeepClone()
                        : new JsonObject(),
                });
            }
        }
        return new Response
        {
            Message = Message.Assistant(step["content"]?.GetValue<string>() ?? "", calls),
        };
    }
}

public sealed class Spec04VectorPolicy : IPolicyHook
{
    private readonly string? _allowArgument;
    private readonly string? _allowNestedPath;
    private readonly HashSet<string> _allowValues;
    private readonly HashSet<string> _denyTools;
    private readonly string? _errorTool;

    public Spec04VectorPolicy(string specJson, string? errorTool)
    {
        var spec = JsonNode.Parse(specJson) as JsonObject ?? new JsonObject();
        _allowArgument = spec["allowArgument"]?.GetValue<string>();
        _allowNestedPath = spec["allowNestedPath"]?.GetValue<string>();
        _allowValues = (spec["allowValues"] as JsonArray)?
            .Select(value => value!.GetValue<string>()).ToHashSet(StringComparer.Ordinal)
            ?? new HashSet<string>(StringComparer.Ordinal);
        _denyTools = (spec["denyTools"] as JsonArray)?
            .Select(value => value!.GetValue<string>()).ToHashSet(StringComparer.Ordinal)
            ?? new HashSet<string>(StringComparer.Ordinal);
        _errorTool = string.IsNullOrEmpty(errorTool) ? null : errorTool;
    }

    public List<CoreAction> Actions { get; } = new();

    public string? LastAuthorizedToolName
        => Actions.Where(action => action.Kind == "tool.invoke")
            .Select(action => action.ToolName)
            .LastOrDefault();

    public Decision Authorize(CoreAction action)
    {
        Actions.Add(new CoreAction
        {
            Kind = action.Kind,
            SessionId = action.SessionId,
            ToolName = action.ToolName,
            Arguments = action.Arguments != null ? (JsonObject)action.Arguments.DeepClone() : null,
        });
        if (action.Kind == "model.generate")
        {
            return Decision.Allow("ok");
        }
        if (action.Kind != "tool.invoke")
        {
            return Decision.Deny("unsupported action");
        }
        if (_errorTool != null && action.ToolName == _errorTool)
        {
            throw PraxoException.Policy("policy backend unavailable");
        }
        if (_denyTools.Contains(action.ToolName ?? ""))
        {
            return Decision.Deny("candidate deny");
        }
        if (_allowNestedPath != null)
        {
            return ValueAllowed(NestedValue(action.Arguments, _allowNestedPath))
                ? Decision.Allow("ok")
                : Decision.Deny("candidate nested value denied");
        }
        if (_allowArgument != null)
        {
            return ValueAllowed(action.Arguments?[_allowArgument])
                ? Decision.Allow("ok")
                : Decision.Deny("candidate value denied");
        }
        return Decision.Allow("ok");
    }

    private static JsonNode? NestedValue(JsonObject? arguments, string path)
    {
        JsonNode? current = arguments;
        foreach (var part in path.Split('.'))
        {
            if (current is not JsonObject obj || !obj.TryGetPropertyValue(part, out current))
            {
                return null;
            }
        }
        return current;
    }

    private bool ValueAllowed(JsonNode? value)
    {
        if (value is JsonValue jsonValue && jsonValue.TryGetValue<string>(out var text))
        {
            return _allowValues.Contains(text);
        }
        return value != null && _allowValues.Contains(value.ToJsonString());
    }
}

public sealed class Spec04PatchMiddleware : IMiddleware
{
    private readonly JsonObject? _patch;
    private readonly JsonObject? _deepPatch;
    private readonly string? _rename;

    public Spec04PatchMiddleware(string? patchJson, string? deepPatchJson, string? rename)
    {
        _patch = string.IsNullOrWhiteSpace(patchJson) ? null : JsonNode.Parse(patchJson) as JsonObject;
        _deepPatch = string.IsNullOrWhiteSpace(deepPatchJson) ? null : JsonNode.Parse(deepPatchJson) as JsonObject;
        _rename = string.IsNullOrEmpty(rename) ? null : rename;
    }

    public void BeforeTool(MiddlewareToolCall call)
    {
        if (_patch != null)
        {
            foreach (var pair in _patch)
            {
                call.Call.Arguments[pair.Key] = pair.Value?.DeepClone();
            }
        }
        if (_deepPatch != null)
        {
            DeepUpdate(call.Call.Arguments, _deepPatch);
        }
        if (_rename != null)
        {
            call.Call.Name = _rename;
        }
    }

    private static void DeepUpdate(JsonObject target, JsonObject patch)
    {
        foreach (var pair in patch)
        {
            if (pair.Value is JsonObject nested && target[pair.Key] is JsonObject existing)
            {
                DeepUpdate(existing, nested);
            }
            else
            {
                target[pair.Key] = pair.Value?.DeepClone();
            }
        }
    }
}

public sealed class Spec04RecordingSink : IEventSink
{
    public List<string> Events { get; } = new();

    public void Emit(Event @event)
    {
        lock (Events)
        {
            Events.Add(@event.Type);
        }
    }
}

public static class Spec04TestSupport
{
    public static byte[] To04Bytes(byte[] raw)
    {
        var from = Encoding.UTF8.GetBytes("\"contractVersion\": \"0.3.0\"");
        var to = Encoding.UTF8.GetBytes("\"contractVersion\": \"0.4.0\"");
        var output = new List<byte>(raw.Length);
        var index = 0;
        while (index < raw.Length)
        {
            if (index + from.Length <= raw.Length
                && raw.AsSpan(index, from.Length).SequenceEqual(from))
            {
                output.AddRange(to);
                index += from.Length;
            }
            else
            {
                output.Add(raw[index]);
                index++;
            }
        }
        return output.ToArray();
    }

    public static string? OutcomeProblem(
        string expectJson,
        Exception? error,
        RunResult? result,
        Spec04InvocationLog log,
        Spec04RecordingSink sink,
        string? lastAuthorizedToolName)
    {
        var expect = JsonNode.Parse(expectJson) as JsonObject ?? new JsonObject();
        if (expect["acceptedOutcomes"] is JsonArray accepted)
        {
            var problems = new List<string>();
            foreach (var node in accepted)
            {
                var outcome = (JsonObject)node!.DeepClone();
                var problem = OutcomeProblem(outcome, error, result, log, sink, lastAuthorizedToolName);
                if (problem == null)
                {
                    return null;
                }
                problems.Add($"{outcome["name"]?.GetValue<string>()}: {problem}");
            }
            return "no accepted outcome matched: " + string.Join("; ", problems);
        }
        return OutcomeProblem(expect, error, result, log, sink, lastAuthorizedToolName);
    }

    private static string? OutcomeProblem(
        JsonObject expect,
        Exception? error,
        RunResult? result,
        Spec04InvocationLog log,
        Spec04RecordingSink sink,
        string? lastAuthorizedToolName)
    {
        if (expect["error"]?.GetValue<bool>() == true)
        {
            if (error == null)
            {
                return "expected an error";
            }
            var contains = expect["errorContains"]?.GetValue<string>();
            if (contains != null && !error.Message.Contains(contains, StringComparison.Ordinal))
            {
                return $"error '{error.Message}' lacks '{contains}'";
            }
            var code = expect["errorCode"]?.GetValue<string>();
            if (code != null && (error as PraxoException)?.Code != code)
            {
                return $"error code {(error as PraxoException)?.Code} != {code} ({error.Message})";
            }
        }
        else if (error != null)
        {
            return $"unexpected error {error.GetType().Name}: {error.Message}";
        }
        if (expect["output"] != null)
        {
            var expectedOutput = expect["output"]!.GetValue<string>();
            if (result == null || result.Output != expectedOutput)
            {
                return $"output mismatch: {result?.Output} != {expectedOutput}";
            }
        }
        var invocations = log.Invocations.ToArray();
        var wantedCount = expect["toolInvocations"]?.GetValue<int>() ?? 0;
        if (invocations.Length != wantedCount)
        {
            return $"invocations {invocations.Length} != {wantedCount}";
        }
        if (expect["invokedArguments"] is JsonArray expectedArgs)
        {
            var actual = new JsonArray(invocations
                .Select(item => (JsonNode)item.Arguments.DeepClone()).ToArray());
            if (!JsonNode.DeepEquals(actual, expectedArgs))
            {
                return $"invokedArguments {actual.ToJsonString()} != {expectedArgs.ToJsonString()}";
            }
        }
        if (expect["events"] is JsonArray expectedEvents)
        {
            var actual = string.Join(",", sink.Events);
            var wanted = string.Join(",", expectedEvents.Select(item => item!.GetValue<string>()));
            if (actual != wanted)
            {
                return $"events [{actual}] != [{wanted}]";
            }
        }
        if (expect["invokedToolNames"] is JsonArray expectedNames)
        {
            var actual = invocations.Select(item => item.Name).ToArray();
            var wanted = expectedNames.Select(item => item!.GetValue<string>()).ToArray();
            if (!actual.SequenceEqual(wanted, StringComparer.Ordinal))
            {
                return $"invokedToolNames [{string.Join(",", actual)}] != [{string.Join(",", wanted)}]";
            }
        }
        if (expect.ContainsKey("lastAuthorizedToolName"))
        {
            var wanted = expect["lastAuthorizedToolName"]?.GetValue<string>();
            if (!string.Equals(lastAuthorizedToolName, wanted, StringComparison.Ordinal))
            {
                return $"lastAuthorizedToolName {lastAuthorizedToolName} != {wanted}";
            }
        }
        return null;
    }

    public static Spec04AdmissionResult ParallelDelegationLaunch(DelegationHost04 host, int requests)
    {
        var admitted = new ConcurrentBag<DelegationHandle04>();
        var denied = 0;
        Parallel.For(0, requests, _ =>
        {
            try
            {
                admitted.Add(host.Launch(host.RootHandle, "run", Array.Empty<string>()));
            }
            catch (DelegationException04 error) when (error.Reason == "budget-denied")
            {
                Interlocked.Increment(ref denied);
            }
        });
        var result = new Spec04AdmissionResult { Denied = denied };
        result.Admitted.AddRange(admitted);
        return result;
    }
}
