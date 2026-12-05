using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class GovernanceCandidateTests
{
    private static readonly HashSet<string> SupportedSeams = new();

    private static readonly Dictionary<string, string> SeamReason = new()
    {
        ["on-tool-call"] =
            "csharp has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization",
    };

    public static int Run()
    {
        var root = FindRoot();
        var fixture = JsonNode.Parse(File.ReadAllText(Path.Combine(
            root, "internal", "spec", "testdata", "governance-candidate.json")))!.AsObject();
        var vectors = fixture["vectors"]!.AsArray();
        var declared = (fixture["seams"] as JsonObject)?.Select(pair => pair.Key).ToHashSet()
            ?? new HashSet<string>();
        var required = vectors
            .Select(vector => vector?["requiresSeam"]?.GetValue<string>())
            .Where(seam => seam != null)
            .Select(seam => seam!)
            .ToHashSet();
        foreach (var seam in required)
        {
            Check(declared.Contains(seam), $"undeclared seam {seam}");
            if (!SupportedSeams.Contains(seam))
            {
                Check(SeamReason.ContainsKey(seam), $"no reason for seam {seam}");
            }
        }

        var passed = 0;
        foreach (var node in vectors)
        {
            var vector = node!.AsObject();
            var seam = vector["requiresSeam"]?.GetValue<string>();
            if (seam != null && !SupportedSeams.Contains(seam))
            {
                continue;
            }
            RunVector(vector);
            passed++;
        }
        Console.WriteLine($"C# governance candidate tests passed ({passed}, skipped {vectors.Count - passed})");
        return passed;
    }

    private static void RunVector(JsonObject vector)
    {
        var id = vector["id"]!.GetValue<string>();
        var invocations = new List<JsonObject>();
        var registry = new ToolRegistry();
        foreach (var node in vector["tools"]!.AsArray())
        {
            var name = node!.GetValue<string>();
            registry.Register(new FuncTool(name, name, args =>
            {
                invocations.Add((JsonObject)args.DeepClone());
                return args.DeepClone();
            }));
        }

        var sink = new RecordingSink();
        var options = new AgentOptions.Legacy(new ScriptModel(vector["script"]!.AsArray()))
        {
            Tools = registry,
            Events = sink,
            Policy = new CandidatePolicy(vector["policy"] as JsonObject ?? new JsonObject()),
            MaxSteps = vector["maxSteps"]?.GetValue<int>() ?? 8,
        };
        if (vector["beforeToolPatch"] is JsonObject patch)
        {
            options.Middleware.Add(new PatchMiddleware(patch));
        }
        var interrupt = vector["interrupt"]?.GetValue<string>();
        if (interrupt != null)
        {
            var toolName = vector["interruptTool"]?.GetValue<string>()
                ?? vector["tools"]!.AsArray()[0]!.GetValue<string>();
            options.InterruptOn.Add(toolName);
            options.OnInterruptDecision = new CandidateInterruptHandler(
                interrupt, vector["interruptArguments"] as JsonObject);
        }

        RunResult? result = null;
        Exception? error = null;
        try
        {
            result = new Agent(options).Run(new Session("s1"), "go");
        }
        catch (Exception ex)
        {
            error = ex;
        }

        var expect = vector["expect"]!.AsObject();
        if (expect["error"]?.GetValue<bool>() ?? false)
        {
            Check(error != null, $"{id}: expected an error");
            var contains = expect["errorContains"]?.GetValue<string>();
            if (contains != null)
            {
                Check(error!.Message.Contains(contains), $"{id}: error lacks {contains}");
            }
        }
        else
        {
            Check(error == null, $"{id}: unexpected error {error?.Message}");
        }

        var output = expect["output"]?.GetValue<string>();
        if (output != null)
        {
            Check(result != null && result.Output == output, $"{id}: output mismatch");
        }

        var invocationsExpected = expect["toolInvocations"]?.GetValue<int>() ?? 0;
        Check(invocations.Count == invocationsExpected,
            $"{id}: invocations {invocations.Count} != {invocationsExpected}");

        if (expect["events"] is JsonArray events)
        {
            var actual = sink.Events.Select(@event => @event.Type).ToList();
            var wanted = events.Select(@event => @event!.GetValue<string>()).ToList();
            Check(actual.SequenceEqual(wanted),
                $"{id}: events [{string.Join(",", actual)}] != [{string.Join(",", wanted)}]");
        }
    }

    private static string FindRoot()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory != null)
        {
            if (File.Exists(Path.Combine(directory.FullName, "spec", "SPEC_VERSION")))
            {
                return directory.FullName;
            }
            directory = directory.Parent;
        }
        throw new InvalidOperationException("repository root not found");
    }

    private static void Check(bool condition, string message)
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
        {
            _steps = new Queue<JsonObject>(steps.Select(step => step!.AsObject()));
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

    private sealed class CandidatePolicy : IPolicyHook
    {
        private readonly string? _allowArgument;
        private readonly HashSet<string> _allowValues;
        private readonly HashSet<string> _denyTools;

        public CandidatePolicy(JsonObject spec)
        {
            _allowArgument = spec["allowArgument"]?.GetValue<string>();
            _allowValues = (spec["allowValues"] as JsonArray)?
                .Select(value => value!.GetValue<string>()).ToHashSet() ?? new HashSet<string>();
            _denyTools = (spec["denyTools"] as JsonArray)?
                .Select(value => value!.GetValue<string>()).ToHashSet() ?? new HashSet<string>();
        }

        public Decision Authorize(Praxo.Core.Action action)
        {
            if (action.Kind == "model.generate")
            {
                return Decision.Allow("ok");
            }
            if (action.Kind != "tool.invoke")
            {
                return Decision.Deny("unsupported action");
            }
            if (_denyTools.Contains(action.ToolName ?? ""))
            {
                return Decision.Deny("candidate deny");
            }
            if (_allowArgument != null)
            {
                var value = action.Arguments?[_allowArgument]?.GetValue<string>();
                return value != null && _allowValues.Contains(value)
                    ? Decision.Allow("ok")
                    : Decision.Deny("candidate value denied");
            }
            return Decision.Allow("ok");
        }
    }

    private sealed class CandidateInterruptHandler : IInterruptHandler
    {
        private readonly string _action;
        private readonly JsonObject? _arguments;

        public CandidateInterruptHandler(string action, JsonObject? arguments)
        {
            _action = action;
            _arguments = arguments;
        }

        public InterruptDecision Decide(Interrupt interrupt) => _action switch
        {
            "approve" => new InterruptDecision { Action = InterruptAction.Approve },
            "edit" => new InterruptDecision
            {
                Action = InterruptAction.Edit,
                Arguments = _arguments != null ? (JsonObject)_arguments.DeepClone() : new JsonObject(),
            },
            "reject" => new InterruptDecision
            {
                Action = InterruptAction.Reject,
                Reason = "candidate reject",
            },
            "respond" => new InterruptDecision
            {
                Action = InterruptAction.Respond,
                Response = "human answer",
            },
            _ => throw new InvalidOperationException($"unknown interrupt {_action}"),
        };
    }

    private sealed class PatchMiddleware : IMiddleware
    {
        private readonly JsonObject _patch;

        public PatchMiddleware(JsonObject patch)
        {
            _patch = patch;
        }

        public void BeforeTool(MiddlewareToolCall call)
        {
            foreach (var pair in _patch)
            {
                call.Call.Arguments[pair.Key] = pair.Value?.DeepClone();
            }
        }
    }

    private sealed class RecordingSink : IEventSink
    {
        public List<Event> Events { get; } = new();

        public void Emit(Event @event) => Events.Add(@event);
    }
}
