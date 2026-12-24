using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

public static class Spec04GovernanceChecks
{
    private static readonly HashSet<string> SupportedSeams = new(StringComparer.Ordinal);

    public static int Run(string repoRoot)
    {
        var path = Path.Combine(repoRoot, "spec", "proposals", "governance", "v1.json");
        var fixture = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
        Require(fixture["targetSpecVersion"]?.GetValue<string>() == "0.4.0", "governance targetSpecVersion");
        var vectors = fixture["vectors"]!.AsArray();
        var declaredSeams = (fixture["seams"] as JsonObject)?.Select(pair => pair.Key).ToHashSet(StringComparer.Ordinal)
            ?? new HashSet<string>(StringComparer.Ordinal);
        var common = vectors.Where(v => v?["scope"]?.GetValue<string>() == "common").ToList();
        Require(common.Count == 11, $"expected 11 common governance vectors, got {common.Count}");

        var skippedSeam = 0;
        foreach (var node in vectors)
        {
            var vector = node!.AsObject();
            if (vector["scope"]?.GetValue<string>() == "common")
            {
                continue;
            }
            var seam = vector["requiresSeam"]?.GetValue<string>();
            Require(seam != null && declaredSeams.Contains(seam), $"undeclared governance seam {seam}");
            Require(!SupportedSeams.Contains(seam!), $"unexpected supported seam {seam}");
            skippedSeam++;
        }
        Require(skippedSeam == 1, $"expected exactly 1 skipped non-common seam vector, got {skippedSeam}");

        var passed = 0;
        foreach (var node in common)
        {
            var vector = node!.AsObject();
            Require(vector["requiresSeam"] == null, "common vector must not require a seam");
            var problem = RunVector(vector);
            Require(problem == null, $"{vector["id"]}: {problem}");
            passed++;
        }

        NegativeControls(common);
        Console.WriteLine($"spec04 governance common vectors passed ({passed}, skipped {skippedSeam} unsupported seam)");
        return passed;
    }

    private static void NegativeControls(List<JsonNode?> common)
    {
        var baseline = common
            .Select(node => node!.AsObject())
            .Single(v => v["id"]!.GetValue<string>() == "governance.unmodified-approval-executes-once");
        var tampered = (JsonObject)baseline.DeepClone();
        tampered["expect"]!["toolInvocations"] = 0;
        Require(RunVector(tampered) != null, "negative control: tampered expectation must fail");

        var reauth = common
            .Select(node => node!.AsObject())
            .Single(v => v["id"]!.GetValue<string>() == "governance.final-reauthorization-denied");
        var unpatched = (JsonObject)reauth.DeepClone();
        unpatched.Remove("beforeToolPatch");
        Require(RunVector(unpatched) != null, "negative control: unpatched original should pass original policy");
        unpatched["expect"] = new JsonObject
        {
            ["error"] = false,
            ["output"] = "final",
            ["toolInvocations"] = 1,
        };
        Require(RunVector(unpatched) == null, "negative control: original arguments must execute once");
    }

    private static string? RunVector(JsonObject vector)
    {
        var id = vector["id"]!.GetValue<string>();
        var invocations = new List<(string Name, JsonObject Args)>();
        var registry = new ToolRegistry();
        foreach (var node in vector["tools"]!.AsArray())
        {
            var name = node!.GetValue<string>();
            registry.Register(new FuncTool(name, name, args =>
            {
                invocations.Add((name, (JsonObject)args.DeepClone()));
                return args.DeepClone();
            }));
        }

        var sink = new RecordingSink();
        var policy = new VectorPolicy(
            vector["policy"] as JsonObject ?? new JsonObject(),
            vector["policyErrorOnTool"]?.GetValue<string>());
        var options = new AgentOptions.Legacy(new ScriptModel(vector["script"]!.AsArray()))
        {
            Tools = registry,
            Events = sink,
            Policy = policy,
            MaxSteps = vector["maxSteps"]?.GetValue<int>() ?? 8,
        };

        var patch = vector["beforeToolPatch"] as JsonObject;
        var deepPatch = vector["beforeToolDeepPatch"] as JsonObject;
        var rename = vector["beforeToolRename"]?.GetValue<string>();
        if (patch != null || deepPatch != null || rename != null)
        {
            options.Middleware.Add(new VectorPatchMiddleware(patch, deepPatch, rename));
        }

        var interrupt = vector["interrupt"]?.GetValue<string>();
        if (interrupt != null)
        {
            var toolName = vector["interruptTool"]?.GetValue<string>()
                ?? vector["tools"]!.AsArray()[0]!.GetValue<string>();
            options.InterruptOn.Add(toolName);
            options.OnInterruptDecision = new VectorInterruptHandler(
                interrupt,
                vector["interruptArguments"] as JsonObject,
                vector["approvalCallbackPatch"] as JsonObject);
        }

        RunResult? result = null;
        Exception? error = null;
        try
        {
            result = new Agent(options).Run(new Session("s1"), "go");
        }
        catch (Exception caught)
        {
            error = caught;
        }

        var expect = vector["expect"]!.AsObject();
        if (expect["acceptedOutcomes"] is JsonArray accepted)
        {
            var problems = new List<string>();
            foreach (var node in accepted)
            {
                var outcome = node!.AsObject();
                var problem = OutcomeProblem(outcome, error, result, invocations, sink);
                if (problem == null)
                {
                    return null;
                }
                problems.Add($"{outcome["name"]?.GetValue<string>()}: {problem}");
            }
            return $"{id}: no accepted outcome matched: {string.Join("; ", problems)}";
        }
        return OutcomeProblem(expect, error, result, invocations, sink, policy);
    }

    private static string? OutcomeProblem(
        JsonObject expect,
        Exception? error,
        RunResult? result,
        List<(string Name, JsonObject Args)> invocations,
        RecordingSink sink,
        VectorPolicy? policy = null)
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
        var wantedCount = expect["toolInvocations"]?.GetValue<int>() ?? 0;
        if (invocations.Count != wantedCount)
        {
            return $"invocations {invocations.Count} != {wantedCount}";
        }
        if (expect["invokedArguments"] is JsonArray expectedArgs)
        {
            var actual = new JsonArray(invocations.Select(i => (JsonNode)i.Args.DeepClone()).ToArray());
            if (!JsonNode.DeepEquals(actual, expectedArgs))
            {
                return $"invokedArguments {actual.ToJsonString()} != {expectedArgs.ToJsonString()}";
            }
        }
        if (expect["events"] is JsonArray expectedEvents)
        {
            var actual = string.Join(",", sink.Events.Select(e => e.Type));
            var wanted = string.Join(",", expectedEvents.Select(e => e!.GetValue<string>()));
            if (actual != wanted)
            {
                return $"events [{actual}] != [{wanted}]";
            }
        }
        if (expect["invokedToolNames"] is JsonArray expectedNames)
        {
            var actual = invocations.Select(i => i.Name).ToArray();
            var wanted = expectedNames.Select(n => n!.GetValue<string>()).ToArray();
            if (!actual.SequenceEqual(wanted, StringComparer.Ordinal))
            {
                return $"invokedToolNames [{string.Join(",", actual)}] != [{string.Join(",", wanted)}]";
            }
        }
        if (policy != null && expect.ContainsKey("lastAuthorizedToolName"))
        {
            var last = policy.Actions
                .Where(action => action.Kind == "tool.invoke")
                .Select(action => action.ToolName)
                .LastOrDefault();
            var wanted = expect["lastAuthorizedToolName"]?.GetValue<string>();
            if (!string.Equals(last, wanted, StringComparison.Ordinal))
            {
                return $"lastAuthorizedToolName {last} != {wanted}";
            }
        }
        return null;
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

    private static void Require(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }

    private sealed class ScriptModel : IModel
    {
        private readonly Queue<JsonObject> _steps;

        public ScriptModel(JsonArray steps)
            => _steps = new Queue<JsonObject>(steps.Select(step => (JsonObject)step!.DeepClone()));

        public Response Generate(Request request)
        {
            if (_steps.Count == 0)
            {
                throw new InvalidOperationException("governance candidate: script exhausted");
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

    private sealed class VectorPolicy : IPolicyHook
    {
        private readonly string? _allowArgument;
        private readonly string? _allowNestedPath;
        private readonly HashSet<string> _allowValues;
        private readonly HashSet<string> _denyTools;
        private readonly string? _errorTool;

        public VectorPolicy(JsonObject spec, string? errorTool)
        {
            _allowArgument = spec["allowArgument"]?.GetValue<string>();
            _allowNestedPath = spec["allowNestedPath"]?.GetValue<string>();
            _allowValues = (spec["allowValues"] as JsonArray)?
                .Select(value => value!.GetValue<string>()).ToHashSet(StringComparer.Ordinal)
                ?? new HashSet<string>(StringComparer.Ordinal);
            _denyTools = (spec["denyTools"] as JsonArray)?
                .Select(value => value!.GetValue<string>()).ToHashSet(StringComparer.Ordinal)
                ?? new HashSet<string>(StringComparer.Ordinal);
            _errorTool = errorTool;
        }

        public List<Praxo.Core.Action> Actions { get; } = new();

        public Decision Authorize(Praxo.Core.Action action)
        {
            Actions.Add(new Praxo.Core.Action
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
                var value = NestedValue(action.Arguments, _allowNestedPath);
                return ValueAllowed(value)
                    ? Decision.Allow("ok")
                    : Decision.Deny("candidate nested value denied");
            }
            if (_allowArgument != null)
            {
                var value = action.Arguments?[_allowArgument];
                return ValueAllowed(value)
                    ? Decision.Allow("ok")
                    : Decision.Deny("candidate value denied");
            }
            return Decision.Allow("ok");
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

    private sealed class VectorInterruptHandler : IInterruptHandler
    {
        private readonly string _action;
        private readonly JsonObject? _arguments;
        private readonly JsonObject? _callbackPatch;

        public VectorInterruptHandler(string action, JsonObject? arguments, JsonObject? callbackPatch)
        {
            _action = action;
            _arguments = arguments;
            _callbackPatch = callbackPatch;
        }

        public InterruptDecision Decide(Interrupt interrupt)
        {
            if (_callbackPatch != null)
            {
                foreach (var pair in _callbackPatch)
                {
                    interrupt.Call.Arguments[pair.Key] = pair.Value?.DeepClone();
                }
            }
            return _action switch
            {
                "approve" => new InterruptDecision { Action = InterruptAction.Approve },
                "edit" => new InterruptDecision
                {
                    Action = InterruptAction.Edit,
                    Arguments = _arguments != null ? (JsonObject)_arguments.DeepClone() : new JsonObject(),
                },
                "reject" => new InterruptDecision { Action = InterruptAction.Reject, Reason = "candidate reject" },
                "respond" => new InterruptDecision { Action = InterruptAction.Respond, Response = "human answer" },
                _ => throw new InvalidOperationException($"unknown interrupt {_action}"),
            };
        }
    }

    private sealed class VectorPatchMiddleware : IMiddleware
    {
        private readonly JsonObject? _patch;
        private readonly JsonObject? _deepPatch;
        private readonly string? _rename;

        public VectorPatchMiddleware(JsonObject? patch, JsonObject? deepPatch, string? rename)
        {
            _patch = patch;
            _deepPatch = deepPatch;
            _rename = rename;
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
    }

    private sealed class RecordingSink : IEventSink
    {
        public List<Event> Events { get; } = new();

        public void Emit(Event @event) => Events.Add(@event);
    }
}
