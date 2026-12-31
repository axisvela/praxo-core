using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.Core;

public sealed class Agent
{
    private static long _runSequence;

    private readonly AgentOptions _options;
    private readonly string _systemPrompt;
    private readonly List<IMiddleware> _middleware;
    private readonly List<ModelMiddleware> _modelMiddleware;
    private readonly HashSet<string>? _governedTools;
    private readonly Dictionary<string, ITool>? _governedToolBinding;

    public Agent(AgentOptions options)
    {
        options = options.Snapshot();
        if (!options.LegacyMode)
        {
            if (options.RequirePolicy && options.AllowNoPolicy)
            {
                throw new InvalidOperationException(
                    "agent: RequirePolicy conflicts with AllowNoPolicy");
            }
            if (!options.AllowNoPolicy && options.Policy == null)
            {
                throw new InvalidOperationException(
                    "agent: policy is required unless AllowNoPolicy is set");
            }
            if (options.Scope != null && options.AllowedTools.Count > 0)
            {
                throw new InvalidOperationException(
                    "agent: legacy AllowedTools and Scope must not be combined");
            }
            if (options.Scope == null && options.AllowedTools.Count > 0)
            {
                options.Scope = ToolScope.Named(options.AllowedTools.ToArray());
            }
            if (options.Scope == null)
            {
                throw new InvalidOperationException(
                    "agent: explicit tool scope required");
            }
            _governedTools = ResolveScope(options.Scope, options.Tools);
            _governedToolBinding = BindTools(_governedTools, options.Tools);
        }
        else
        {
            if (options.RequirePolicy && options.Policy == null)
            {
                throw new InvalidOperationException(
                    "agent: require policy: Policy is required");
            }
            if (options.RequireToolScope && options.AllowedTools.Count == 0)
            {
                throw new InvalidOperationException(
                    "agent: require tool scope: AllowedTools must not be empty");
            }
        }
        _options = options;
        var memory = LoadAgentsMd(options.MemoryFiles);
        _systemPrompt = string.IsNullOrEmpty(memory)
            ? options.SystemPrompt
            : $"{options.SystemPrompt}\n\n{memory}".Trim();
        var middleware = options.Middleware.ToList();
        if (options.StructuredOutput != null)
        {
            middleware.Add(options.StructuredOutput);
        }
        if (options.ToolSelector != null)
        {
            middleware.Add(new ToolSelectionMiddleware(options.ToolSelector));
        }
        if (options.PiiRedactor != null)
        {
            middleware.Add(new PiiMiddleware(options.PiiRedactor));
        }
        if (options.ModelCallLimit > 0 || options.ToolCallLimit > 0)
        {
            middleware.Add(new CallLimitMiddleware(options.ModelCallLimit, options.ToolCallLimit));
        }
        _middleware = MiddlewareChain.Merge(middleware);
        _modelMiddleware = options.ModelMiddleware.ToList();
        if (options.FallbackModel != null)
        {
            _modelMiddleware.Add(ModelFallback.Fallback(options.FallbackModel));
        }
    }

    public RunResult Run(Session session, string prompt)
        => RunInternal(session, prompt, null);

    public RunResult RunStream(
        Session session,
        string prompt,
        Action<string> onDelta)
        => RunInternal(session, prompt, onDelta);

    private RunResult RunInternal(
        Session session,
        string prompt,
        Action<string>? onDelta)
    {
        using var deadlineScope = ExecutionDeadline.Enter(_options.Deadline);
        ThrowIfCancelled();
        var maxSteps = _options.MaxSteps > 0 ? _options.MaxSteps : 8;
        var runId = $"run-{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}-"
            + $"{Environment.ProcessId}-{Interlocked.Increment(ref _runSequence)}";
        using var correlationScope = ExecutionCorrelation.Enter(runId, session.Id);
        var correlation = ExecutionCorrelation.Current!;
        var lifecycleScope = new LifecycleScope(
            runId, correlation.RootRunId, correlation.ParentRunId, session.Id);
        var lifecycleRunStarted = false;
        void EndLifecycleRun(Exception? runError)
        {
            if (!lifecycleRunStarted)
            {
                return;
            }
            lifecycleRunStarted = false;
            ObserveLifecycle(
                LifecycleKinds.Run, LifecyclePhases.End, lifecycleScope, "", "", runError);
        }
        var messages = session.Messages.Select(Clone).ToList();
        if (!string.IsNullOrEmpty(_systemPrompt))
        {
            messages.Insert(0, Message.Text(Roles.System, _systemPrompt));
        }
        messages.Add(Message.Text(Roles.User, prompt));
        var usage = new Usage();

        var entered = new List<IMiddleware>();
        try
        {
            BeforeRun(runId, prompt, entered);
        }
        catch (Exception startupError)
        {
            AfterRun(entered, null, AsPraxoException(startupError));
            throw;
        }
        lifecycleRunStarted = true;
        ObserveLifecycle(
            LifecycleKinds.Run, LifecyclePhases.Start, lifecycleScope, "", "", null);
            var afterRunInvoked = false;
            var completionStarted = false;
            var outcomeRecorded = false;
        try
        {
            EmitStream(runId, session.Id, StreamKinds.Values, 0, new JsonObject
            {
                ["prompt"] = prompt,
                ["messages"] = messages.Count,
            });
            Emit("run.started", session.Id, runId, null);
            for (var step = 1; step <= maxSteps; step++)
            {
                var modelActionId = $"{runId}:model:{step}";
                ObserveLifecycle(
                    LifecycleKinds.ModelAction, LifecyclePhases.Start,
                    lifecycleScope, modelActionId, "", null);
                var modelActionEnded = false;
                void EndModelAction(Exception? actionError)
                {
                    if (modelActionEnded)
                    {
                        return;
                    }
                    modelActionEnded = true;
                    ObserveLifecycle(
                        LifecycleKinds.ModelAction, LifecyclePhases.End,
                        lifecycleScope, modelActionId, "", actionError);
                }
                Response response;
                try
                {
                    ThrowIfCancelled();
                    Authorize(new Action
                    {
                        Kind = "model.generate",
                        SessionId = session.Id,
                    }, lifecycleScope, modelActionId);
                    messages = Compact(messages);
                    var request = new Request
                    {
                        Messages = messages,
                        Tools = ToolSpecs(),
                        ToolChoice = _options.ToolChoice,
                        ResponseFormat = _options.ResponseFormat,
                    };
                    var call = new ModelCall
                    {
                        RunId = runId,
                        SessionId = session.Id,
                        Request = request,
                    };
                    BeforeModel(call);
                    if (call.Skip)
                    {
                        response = call.Response ?? throw new PraxoException(
                            "AGENT_MIDDLEWARE", "agent: model middleware skipped without a response");
                    }
                    else
                    {
                        var attemptId = lifecycleScope.NextAttemptId(modelActionId, "model");
                        ObserveLifecycle(
                            LifecycleKinds.ModelAttempt, LifecyclePhases.Start,
                            lifecycleScope, modelActionId, attemptId, null);
                        try
                        {
                            response = Generate(call.Request, onDelta);
                            ObserveLifecycle(
                                LifecycleKinds.ModelAttempt, LifecyclePhases.End,
                                lifecycleScope, modelActionId, attemptId, null);
                        }
                        catch (Exception attemptError)
                        {
                            ObserveLifecycle(
                                LifecycleKinds.ModelAttempt, LifecyclePhases.End,
                                lifecycleScope, modelActionId, attemptId, attemptError);
                            throw;
                        }
                    }
                    ThrowIfCancelled();
                    AfterModel(call, response);
                    EmitStream(runId, session.Id, StreamKinds.Messages, step, Json.From(response.Message));
                    usage = usage.Plus(response.Usage);
                    if (_options.MaxTokens > 0
                        && usage.InputTokens + usage.OutputTokens > _options.MaxTokens)
                    {
                        throw PraxoException.MaxTokens();
                    }
                    if (response.Message.ToolCalls.Count == 0)
                    {
                        messages.Add(response.Message);
                        var result = new RunResult
                        {
                            RunId = runId,
                            Output = response.Message.Content ?? "",
                            Steps = step,
                            Usage = usage,
                        };
                        EndModelAction(null);
                        afterRunInvoked = true;
                        var cleanupError = AfterRun(entered, result, null);
                        if (cleanupError != null)
                        {
                            throw cleanupError;
                        }
                        ThrowIfCancelled();
                        EmitStream(
                            runId, session.Id, StreamKinds.Checkpoint, result.Steps, new JsonObject
                            {
                                ["runId"] = result.RunId,
                                ["output"] = result.Output,
                                ["steps"] = result.Steps,
                                ["usage"] = Json.From(result.Usage),
                            });
                        completionStarted = true;
                        Emit("run.completed", session.Id, runId, null);
                        outcomeRecorded = true;
                        RecordOutcome(runId, session.Id, "succeeded", "OK");
                        EndLifecycleRun(null);
                        return result;
                    }
                    EndModelAction(null);
                }
                catch (Exception modelError)
                {
                    EndModelAction(modelError);
                    throw;
                }
                var batch = InvokeTools(
                    response.Message.ToolCalls, runId, session.Id, step, messages.Count,
                    lifecycleScope);
                response.Message.ToolCalls = batch.Calls;
                messages.Add(response.Message);
                messages.AddRange(batch.Messages);
            }
            throw PraxoException.MaxSteps();
        }
        catch (Exception error)
        {
            var finalError = error;
            if (ExecutionDeadline.Expired && error is OperationCanceledException)
            {
                finalError = new PraxoException(
                    "AGENT_DEADLINE_EXCEEDED", "agent: execution deadline exceeded");
                finalError.Data["praxo.cause"] = error;
            }
            if (!afterRunInvoked)
            {
                var cleanupError = AfterRun(entered, null, AsPraxoException(finalError));
                if (cleanupError != null)
                {
                    MemoryOutcomeLedger.AttachSecondary(finalError, cleanupError);
                }
            }
            if (!completionStarted)
            {
                if (finalError is OperationCanceledException)
                {
                    try
                    {
                        EmitStream(runId, session.Id, StreamKinds.Values, 0, new JsonObject
                        {
                            ["status"] = "cancelled",
                            ["reason"] = "AGENT_CANCELLED",
                        });
                    }
                    catch (Exception)
                    {
                        // preserve the cancellation
                    }
                }
                Emit("run.failed", session.Id, runId, new JsonObject
                {
                    ["error"] = finalError.Message,
                });
            }
            if (!outcomeRecorded)
            {
                outcomeRecorded = true;
                try
                {
                    var cancelled = finalError is OperationCanceledException;
                    var state = cancelled ? "cancelled" : "failed";
                    var reason = ErrorClassifier.Classify(finalError, "run.execute").Code;
                    RecordOutcome(runId, session.Id, state, reason);
                }
                catch (Exception ledgerError)
                {
                    MemoryOutcomeLedger.AttachSecondary(finalError, ledgerError);
                }
            }
            EndLifecycleRun(finalError);
            throw finalError;
        }
    }

    private void RecordOutcome(string runId, string sessionId, string state, string reason)
    {
        var ledger = _options.OutcomeLedger;
        if (ledger == null)
        {
            return;
        }
        ledger.RecordOutcome(new OutcomeRecord(
            runId, sessionId, state, reason, EffectCertainty.Unknown, false));
    }

    private List<Message> Compact(IReadOnlyList<Message> messages)
    {
        if (_options.Context == null || _options.Context.MaxTokens == 0)
        {
            return messages.Select(Clone).ToList();
        }
        var current = messages.Select(Clone).ToList();
        if (_options.Compactor != null
            && ContextEstimator.EstimateTokens(current) > _options.Context.MaxTokens)
        {
            current = _options.Compactor.Compact(current, _options.Context);
        }
        var (output, ok) = _options.Context.Compact(current);
        if (!ok)
        {
            throw PraxoException.ContextBudget();
        }
        return output;
    }

    private List<ToolSpec> ToolSpecs()
    {
        if (_governedToolBinding != null)
        {
            return _governedToolBinding.Values
                .Select(BoundSpec)
                .OrderBy(spec => spec.Name, StringComparer.Ordinal)
                .ToList();
        }
        if (_options.Tools == null)
        {
            return new List<ToolSpec>();
        }
        var specs = _options.Tools.Specs();
        if (_options.AllowedTools.Count == 0)
        {
            return specs.ToList();
        }
        return specs.Where(spec => _options.AllowedTools.Contains(spec.Name)).ToList();
    }

    private static ToolSpec BoundSpec(ITool tool)
        => tool is IToolSpecProvider provider
            ? provider.Spec()
            : new ToolSpec { Name = tool.Name, Description = tool.Description };

    private ITool ResolveTool(string name)
    {
        if (_governedToolBinding != null)
        {
            if (_governedToolBinding.TryGetValue(name, out var bound))
            {
                return bound;
            }
            throw PraxoException.ToolNotFound($"tool not found: {name}");
        }
        var tools = _options.Tools
            ?? throw PraxoException.ToolNotFound($"tool {name} is not registered");
        return tools.Get(name);
    }

    private static Dictionary<string, ITool> BindTools(
        HashSet<string> allowed,
        ToolRegistry? tools)
    {
        var bindings = new Dictionary<string, ITool>(StringComparer.Ordinal);
        if (tools == null)
        {
            return bindings;
        }
        foreach (var name in allowed)
        {
            bindings[name] = tools.Get(name);
        }
        return bindings;
    }

    private bool ToolAllowed(string name)
    {
        if (_governedTools != null)
        {
            return _governedTools.Contains(name);
        }
        return _options.AllowedTools.Count == 0 || _options.AllowedTools.Contains(name);
    }

    private static HashSet<string> ResolveScope(ToolScope scope, ToolRegistry? tools)
    {
        if (scope.Mode == ToolScopeMode.None)
        {
            return new HashSet<string>(StringComparer.Ordinal);
        }
        if (scope.Mode == ToolScopeMode.AllRegistered)
        {
            return new HashSet<string>(
                tools?.Specs().Select(spec => spec.Name) ?? Enumerable.Empty<string>(),
                StringComparer.Ordinal);
        }
        if (tools == null)
        {
            throw new InvalidOperationException(
                "agent: tool scope requires a tool registry");
        }
        foreach (var name in scope.Names)
        {
            if (!tools.Contains(name))
            {
                throw new InvalidOperationException(
                    $"agent: tool scope names unregistered tool: {name}");
            }
        }
        return new HashSet<string>(scope.Names, StringComparer.Ordinal);
    }

    private Response Generate(Request request, Action<string>? onDelta = null)
    {
        ModelHandler handler;
        if (onDelta == null)
        {
            handler = _options.Model.Generate;
        }
        else
        {
            var streaming = _options.Model as IStreamingModel
                ?? throw new PraxoException(
                    "AGENT_STREAM", "agent: model does not support streaming");
            handler = req => streaming.GenerateStream(req, onDelta);
        }
        foreach (var middleware in _modelMiddleware.AsEnumerable().Reverse())
        {
            handler = middleware(handler);
        }
        return handler(request);
    }

    private (List<Message> Messages, List<ToolCall> Calls) InvokeTools(
        IReadOnlyList<ToolCall> calls,
        string runId,
        string sessionId,
        int step,
        int baseMessageCount,
        LifecycleScope lifecycle)
    {
        if (_options.MaxParallelTools <= 1 || calls.Count <= 1)
        {
            return InvokeToolsSequential(calls, runId, sessionId, step, baseMessageCount, lifecycle);
        }
        return InvokeToolsParallel(calls, runId, sessionId, step, baseMessageCount, lifecycle);
    }

    private (List<Message> Messages, List<ToolCall> Calls) InvokeToolsSequential(
        IReadOnlyList<ToolCall> calls,
        string runId,
        string sessionId,
        int step,
        int baseMessageCount,
        LifecycleScope lifecycle)
    {
        var sequentialMessages = new List<Message>();
        var effective = new List<ToolCall>();
        for (var callIndex = 0; callIndex < calls.Count; callIndex++)
        {
            var call = calls[callIndex];
            var actionId = $"{runId}:tool:{step}:{callIndex}";
            var prepared = PrepareTool(call, runId, sessionId, step, lifecycle, actionId);
            ToolResult result;
            if (prepared.Skip)
            {
                result = ExecutePrepared(prepared, lifecycle);
            }
            else
            {
                ObserveLifecycle(
                    LifecycleKinds.ToolAction, LifecyclePhases.Start,
                    lifecycle, actionId, "", null);
                Exception? actionError = null;
                try
                {
                    result = ExecutePrepared(prepared, lifecycle);
                    actionError = result.Error;
                }
                catch (Exception error)
                {
                    actionError = error;
                    throw;
                }
                finally
                {
                    ObserveLifecycle(
                        LifecycleKinds.ToolAction, LifecyclePhases.End,
                        lifecycle, actionId, "", actionError);
                }
            }
            AfterTool(prepared.MiddlewareCall, result);
            EmitTaskEnd(prepared, result, runId, sessionId, step);
            if (result.Error != null)
            {
                throw result.Error;
            }
            var message = Message.Tool(Json.Stringify(result.Value), prepared.Execution.Id);
            sequentialMessages.Add(message);
            effective.Add(prepared.Active);
            EmitStream(runId, sessionId, StreamKinds.Updates, step, new JsonObject
            {
                ["messages"] = baseMessageCount + 1 + sequentialMessages.Count,
                ["tool"] = prepared.Active.Name,
            });
        }
        return (sequentialMessages, effective);
    }

    private (List<Message> Messages, List<ToolCall> Calls) InvokeToolsParallel(
        IReadOnlyList<ToolCall> calls,
        string runId,
        string sessionId,
        int step,
        int baseMessageCount,
        LifecycleScope lifecycle)
    {
        var prepared = calls
            .Select((call, index) =>
            {
                var actionId = $"{runId}:tool:{step}:{index}";
                return PrepareTool(call, runId, sessionId, step, lifecycle, actionId);
            })
            .ToList();
        var results = new ToolResult[prepared.Count];
        foreach (var item in prepared.Where(item => !item.Skip))
        {
            ObserveLifecycle(
                LifecycleKinds.ToolAction, LifecyclePhases.Start,
                lifecycle, item.LifecycleActionId, "", null);
        }
        using var permits = new SemaphoreSlim(
            Math.Min(_options.MaxParallelTools, prepared.Count));
        var tasks = prepared
            .Select((item, index) => Task.Run(() =>
            {
                permits.Wait();
                Exception? actionError = null;
                try
                {
                    results[index] = ExecutePrepared(item, lifecycle);
                    actionError = results[index].Error;
                }
                catch (Exception error)
                {
                    actionError = error;
                    throw;
                }
                finally
                {
                    permits.Release();
                    if (!item.Skip)
                    {
                        ObserveLifecycle(
                            LifecycleKinds.ToolAction, LifecyclePhases.End,
                            lifecycle, item.LifecycleActionId, "", actionError);
                    }
                }
            }))
            .ToArray();
        Task.WaitAll(tasks);
        var messages = new List<Message>();
        Exception? firstError = null;
        for (var index = 0; index < prepared.Count; index++)
        {
            var item = prepared[index];
            var result = results[index];
            Exception? stageError = null;
            try
            {
                AfterTool(item.MiddlewareCall, result);
            }
            catch (Exception error)
            {
                stageError = error;
            }
            if (stageError == null)
            {
                try
                {
                    EmitTaskEnd(item, result, runId, sessionId, step);
                }
                catch (Exception error)
                {
                    stageError = error;
                }
            }
            if (stageError != null)
            {
                if (firstError != null)
                {
                    MemoryOutcomeLedger.AttachSecondary(firstError, stageError);
                    break;
                }
                firstError = stageError;
                break;
            }
            if (result.Error != null)
            {
                if (firstError == null)
                {
                    firstError = result.Error;
                }
                else
                {
                    MemoryOutcomeLedger.AttachSecondary(firstError, result.Error);
                }
                continue;
            }
            if (firstError != null)
            {
                continue;
            }
            var message = Message.Tool(Json.Stringify(result.Value), item.Execution.Id);
            messages.Add(message);
            try
            {
                EmitStream(runId, sessionId, StreamKinds.Updates, step, new JsonObject
                {
                    ["messages"] = baseMessageCount + 1 + messages.Count,
                    ["tool"] = item.Active.Name,
                });
            }
            catch (Exception error)
            {
                if (firstError != null)
                {
                    MemoryOutcomeLedger.AttachSecondary(firstError, error);
                    break;
                }
                firstError = error;
                break;
            }
        }
        if (firstError != null)
        {
            throw firstError;
        }
        return (messages, prepared.Select(item => item.Active).ToList());
    }

    private PreparedTool PrepareTool(
        ToolCall call, string runId, string sessionId, int step,
        LifecycleScope lifecycle, string actionId)
    {
        ThrowIfCancelled();
        if (!ToolAllowed(call.Name))
        {
            throw new PraxoException(
                "AGENT_TOOL_NOT_ALLOWED", $"agent: tool {call.Name} is not allowed");
        }
        var originalName = call.Name;
        var originalArguments = call.Arguments.DeepClone();
        Authorize(new Action
        {
            Kind = "tool.invoke",
            SessionId = sessionId,
            ToolName = originalName,
            Arguments = (JsonObject)originalArguments.DeepClone(),
        }, lifecycle, actionId);
        var middlewareCall = new MiddlewareToolCall
        {
            RunId = runId,
            SessionId = sessionId,
            Call = call,
        };
        BeforeTool(middlewareCall);
        var finalCall = middlewareCall.Call;
        if (!ToolAllowed(finalCall.Name))
        {
            throw new PraxoException(
                "AGENT_TOOL_NOT_ALLOWED", $"agent: tool {finalCall.Name} is not allowed");
        }
        if (middlewareCall.Skip)
        {
            return new PreparedTool
            {
                MiddlewareCall = middlewareCall,
                Active = finalCall,
                Execution = finalCall,
                Skip = true,
                Value = middlewareCall.Result,
                Error = middlewareCall.Error,
                LifecycleActionId = actionId,
            };
        }
        var interrupt = ApplyInterrupt(middlewareCall, runId, sessionId);
        finalCall = middlewareCall.Call;
        if (interrupt.Skip)
        {
            return new PreparedTool
            {
                MiddlewareCall = middlewareCall,
                Active = finalCall,
                Execution = finalCall,
                Skip = true,
                Value = interrupt.Value,
                LifecycleActionId = actionId,
            };
        }
        if (!ToolAllowed(finalCall.Name))
        {
            throw new PraxoException(
                "AGENT_TOOL_NOT_ALLOWED", $"agent: tool {finalCall.Name} is not allowed");
        }
        var changed = finalCall.Name != originalName
            || Json.Stringify(finalCall.Arguments) != Json.Stringify(originalArguments);
        if (changed)
        {
            Authorize(new Action
            {
                Kind = "tool.invoke",
                SessionId = sessionId,
                ToolName = finalCall.Name,
                Arguments = (JsonObject)finalCall.Arguments.DeepClone(),
            }, lifecycle, actionId);
        }
        var execution = new ToolCall
        {
            Id = finalCall.Id,
            Name = finalCall.Name,
            Arguments = (JsonObject)finalCall.Arguments.DeepClone(),
        };
        var tool = ResolveTool(execution.Name);
        Emit("tool.call", sessionId, runId, new JsonObject
        {
            ["name"] = execution.Name,
            ["arguments"] = execution.Arguments.DeepClone(),
        });
        EmitStream(runId, sessionId, StreamKinds.Tasks, step, new JsonObject
        {
            ["status"] = "start",
            ["name"] = execution.Name,
            ["arguments"] = execution.Arguments.DeepClone(),
        });
        return new PreparedTool
        {
            MiddlewareCall = middlewareCall,
            Active = finalCall,
            Execution = execution,
            Tool = tool,
            LifecycleActionId = actionId,
        };
    }

    private readonly record struct InterruptOutcome(bool Skip, JsonNode? Value);

    private InterruptOutcome ApplyInterrupt(
        MiddlewareToolCall middlewareCall, string runId, string sessionId)
    {
        var call = middlewareCall.Call;
        if (!_options.InterruptOn.Contains(call.Name))
        {
            return default;
        }
        if (_options.OnInterruptDecision == null && _options.OnInterrupt == null)
        {
            throw PraxoException.InterruptUnhandled();
        }
        Emit("tool.interrupt", sessionId, runId, new JsonObject
        {
            ["name"] = call.Name,
            ["arguments"] = call.Arguments.DeepClone(),
        });
        var snapshot = CopyCall(call);
        var interruptCall = CopyCall(call);
        var interrupt = new Interrupt
        {
            RunId = runId,
            SessionId = sessionId,
            Call = interruptCall,
        };
        if (_options.OnInterruptDecision != null)
        {
            var decision = _options.OnInterruptDecision.Decide(interrupt)
                ?? throw PraxoException.InterruptDecisionInvalid(
                    "agent: invalid interrupt decision");
            EnsureApprovalCallUnchanged(call, snapshot, interrupt, snapshot);
            switch (decision.Action)
            {
                case InterruptAction.Approve:
                    return default;
                case InterruptAction.Edit:
                    if (decision.Arguments == null)
                    {
                        throw PraxoException.InterruptDecisionInvalid(
                            "agent: edit requires arguments");
                    }
                    middlewareCall.Call = new ToolCall
                    {
                        Id = snapshot.Id,
                        Name = snapshot.Name,
                        Arguments = (JsonObject)decision.Arguments.DeepClone(),
                    };
                    return default;
                case InterruptAction.Reject:
                    throw PraxoException.ApprovalDenied(
                        $"agent: tool call denied by approval: {snapshot.Name}: {decision.Reason}");
                case InterruptAction.Respond:
                    return new InterruptOutcome(
                        true, JsonValue.Create(decision.Response));
                default:
                    throw PraxoException.InterruptDecisionInvalid(
                        $"agent: invalid interrupt decision: {decision.Action}");
            }
        }
        if (!_options.OnInterrupt!.Approve(interrupt))
        {
            throw PraxoException.ApprovalDenied(
                $"agent: tool call denied by approval: {snapshot.Name}");
        }
        EnsureApprovalCallUnchanged(call, snapshot, interrupt, snapshot);
        return default;
    }

    private static ToolCall CopyCall(ToolCall call)
        => new()
        {
            Id = call.Id,
            Name = call.Name,
            Arguments = (JsonObject)call.Arguments.DeepClone(),
        };

    private static void EnsureApprovalCallUnchanged(
        ToolCall call,
        ToolCall snapshot,
        Interrupt interrupt,
        ToolCall interruptSnapshot)
    {
        if (!SameCall(call, snapshot) || !SameCall(interrupt.Call, interruptSnapshot))
        {
            throw PraxoException.ApprovalDenied(
                $"agent: tool call denied by approval: {snapshot.Name}: arguments changed after approval");
        }
    }

    private static bool SameCall(ToolCall left, ToolCall right)
        => left.Id == right.Id
            && left.Name == right.Name
            && Json.Stringify(left.Arguments) == Json.Stringify(right.Arguments);

    private ToolResult ExecutePrepared(PreparedTool prepared, LifecycleScope lifecycle)
    {
        if (prepared.Skip)
        {
            return new ToolResult
            {
                Value = prepared.Value,
                Error = prepared.Error,
            };
        }
        ThrowIfCancelled();
        var attemptId = lifecycle.NextAttemptId(prepared.LifecycleActionId, "tool");
        ObserveLifecycle(
            LifecycleKinds.ToolAttempt, LifecyclePhases.Start,
            lifecycle, prepared.LifecycleActionId, attemptId, null);
        Exception? attemptError = null;
        try
        {
            var value = prepared.Tool!.Invoke(
                (JsonObject)prepared.Execution.Arguments.DeepClone());
            ThrowIfCancelled();
            return new ToolResult { Value = value };
        }
        catch (OperationCanceledException error)
        {
            attemptError = error;
            throw;
        }
        catch (Exception caught)
        {
            var failure = AsPraxoException(caught);
            attemptError = failure;
            return new ToolResult { Error = failure };
        }
        finally
        {
            ObserveLifecycle(
                LifecycleKinds.ToolAttempt, LifecyclePhases.End,
                lifecycle, prepared.LifecycleActionId, attemptId, attemptError);
        }
    }

    private void EmitTaskEnd(
        PreparedTool prepared,
        ToolResult result,
        string runId,
        string sessionId,
        int step)
    {
        var data = new JsonObject
        {
            ["status"] = "end",
            ["name"] = prepared.Active.Name,
            ["result"] = result.Value?.DeepClone(),
        };
        if (result.Error != null)
        {
            data["error"] = result.Error.Message;
        }
        EmitStream(runId, sessionId, StreamKinds.Tasks, step, data);
    }

    private void ThrowIfCancelled()
    {
        if (ExecutionDeadline.Expired)
        {
            throw new PraxoException(
                "AGENT_DEADLINE_EXCEEDED", "agent: execution deadline exceeded");
        }
        if (_options.CancellationToken.IsCancellationRequested)
        {
            throw new OperationCanceledException(_options.CancellationToken);
        }
    }

    private void Authorize(
        Action action,
        LifecycleScope? lifecycle = null,
        string actionId = "")
    {
        if (_options.Policy == null)
        {
            return;
        }
        var policyAttemptId = lifecycle == null
            ? ""
            : lifecycle.NextAttemptId(actionId, "policy");
        if (lifecycle != null)
        {
            ObserveLifecycle(
                LifecycleKinds.Policy, LifecyclePhases.Start,
                lifecycle, actionId, policyAttemptId, null);
        }
        Exception? policyError = null;
        try
        {
            Decision? decision;
            try
            {
                decision = _options.Policy.Authorize(action);
            }
            catch (PraxoException)
            {
                throw;
            }
            catch (Exception error)
            {
                var failure = new PraxoException("POLICY_ERROR", "policy backend failed");
                failure.Data["praxo.cause"] = error;
                throw failure;
            }
            if (decision == null)
            {
                throw new PraxoException("POLICY_ERROR", "policy: invalid authorization decision");
            }
            if (!decision.Allowed)
            {
                throw new PraxoException(
                    "AGENT_POLICY_DENIED",
                    $"agent: {action.Kind} denied: {decision.Reason}");
            }
        }
        catch (Exception error)
        {
            policyError = error;
            throw;
        }
        finally
        {
            if (lifecycle != null)
            {
                ObserveLifecycle(
                    LifecycleKinds.Policy, LifecyclePhases.End,
                    lifecycle, actionId, policyAttemptId, policyError);
            }
        }
    }

    private void BeforeRun(string runId, string prompt, List<IMiddleware> entered)
    {
        var state = new RunState { RunId = runId, Prompt = prompt };
        foreach (var middleware in _middleware)
        {
            entered.Add(middleware);
            middleware.BeforeRun(state);
        }
    }

    private static PraxoException AsPraxoException(Exception error)
        => error as PraxoException
            ?? new PraxoException("AGENT_MIDDLEWARE", error.Message);

    private void BeforeModel(ModelCall call)
    {
        foreach (var middleware in _middleware)
        {
            middleware.BeforeModel(call);
            if (call.Skip)
            {
                break;
            }
        }
    }

    private void AfterModel(ModelCall call, Response response)
    {
        foreach (var middleware in _middleware)
        {
            middleware.AfterModel(call, response);
        }
    }

    private void BeforeTool(MiddlewareToolCall call)
    {
        foreach (var middleware in _middleware)
        {
            middleware.BeforeTool(call);
            if (call.Skip)
            {
                break;
            }
        }
    }

    private void AfterTool(MiddlewareToolCall call, ToolResult result)
    {
        foreach (var middleware in _middleware)
        {
            middleware.AfterTool(call, result);
        }
    }

    private Exception? AfterRun(
        List<IMiddleware> entered,
        RunResult? result,
        PraxoException? error)
    {
        Exception? firstError = null;
        foreach (var middleware in entered)
        {
            try
            {
                middleware.AfterRun(result, error);
            }
            catch (Exception caught)
            {
                if (firstError == null)
                {
                    firstError = caught;
                }
                else
                {
                    MemoryOutcomeLedger.AttachSecondary(firstError, caught);
                }
                if (error == null)
                {
                    error = AsPraxoException(caught);
                }
            }
        }
        return firstError;
    }

    private static string LifecycleOperation(string kind)
        => kind switch
        {
            LifecycleKinds.Policy => "policy.authorize",
            LifecycleKinds.ModelAction or LifecycleKinds.ModelAttempt => "model.generate",
            LifecycleKinds.ToolAction or LifecycleKinds.ToolAttempt => "tool.invoke",
            _ => "run.execute",
        };

    private static string LifecycleOutcomeFor(Exception error)
    {
        if (error is PraxoException praxo)
        {
            if (praxo.Code is "AGENT_POLICY_DENIED" or "AGENT_APPROVAL_DENIED")
            {
                return LifecycleOutcomes.PolicyDenied;
            }
            if (praxo.Code == "AGENT_CANCELLED")
            {
                return LifecycleOutcomes.Cancelled;
            }
            if (praxo.Code == "AGENT_DEADLINE_EXCEEDED")
            {
                return LifecycleOutcomes.Timeout;
            }
        }
        if (error is OperationCanceledException)
        {
            return LifecycleOutcomes.Cancelled;
        }
        return LifecycleOutcomes.Failed;
    }

    private void ObserveLifecycle(
        string kind,
        string phase,
        LifecycleScope scope,
        string actionId,
        string attemptId,
        Exception? error)
    {
        var observer = _options.Lifecycle;
        if (observer == null)
        {
            return;
        }
        var classified = error == null
            ? null
            : ErrorClassifier.Classify(error, LifecycleOperation(kind));
        var outcome = error != null
            ? LifecycleOutcomeFor(error)
            : phase == LifecyclePhases.End
                ? LifecycleOutcomes.Completed
                : "";
        var lifecycleEvent = new LifecycleEvent
        {
            Kind = kind,
            Phase = phase,
            RunId = scope.RunId,
            RootRunId = scope.RootRunId,
            ParentRunId = scope.ParentRunId,
            ActionId = actionId,
            AttemptId = attemptId,
            SessionId = scope.SessionId,
            At = DateTimeOffset.UtcNow,
            Outcome = outcome,
            Error = classified == null
                ? null
                : new LifecycleError
                {
                    Code = classified.Code,
                    Category = classified.Category,
                    Operation = classified.Operation,
                },
        };
        try
        {
            observer.ObserveLifecycle(lifecycleEvent);
        }
        catch (Exception)
        {
        }
    }

    private void Emit(string kind, string sessionId, string runId, JsonObject? data)
    {
        _options.Events?.Emit(new Event(kind, sessionId).WithRun(runId)
            .WithData(data ?? new JsonObject()));
    }

    private void EmitStream(
        string runId,
        string sessionId,
        string kind,
        int step,
        JsonNode? data)
    {
        var handler = _options.OnStream;
        if (handler == null)
        {
            return;
        }
        var part = new StreamPart
        {
            RunId = runId,
            SessionId = sessionId,
            Kind = kind,
            Step = step,
            Data = data,
            At = Clock.NowIso(),
        };
        if (_options.LegacyMode)
        {
            handler(part);
            return;
        }
        try
        {
            handler(part);
        }
        catch (Exception error)
        {
            var classified = ErrorClassifier.Classify(error, "stream.deliver");
            throw new PraxoException(classified.Code, error.Message);
        }
    }

    private sealed class PreparedTool
    {
        public MiddlewareToolCall MiddlewareCall { get; init; } = new();

        public ToolCall Active { get; init; } = new();

        public ToolCall Execution { get; init; } = new();

        public ITool? Tool { get; init; }

        public string LifecycleActionId { get; init; } = "";

        public bool Skip { get; init; }

        public JsonNode? Value { get; init; }

        public PraxoException? Error { get; init; }
    }

    private static Message Clone(Message message)
        => new()
        {
            Role = message.Role,
            Content = message.Content,
            ContentBlocks = message.ContentBlocks.Select(block => new ContentBlock
            {
                Type = block.Type,
                Text = block.Text,
                ImageUrl = block.ImageUrl,
                Data = block.Data,
            }).ToList(),
            ToolCalls = message.ToolCalls.Select(call => new ToolCall
            {
                Id = call.Id,
                Name = call.Name,
                Arguments = (JsonObject)call.Arguments.DeepClone(),
            }).ToList(),
            ToolId = message.ToolId,
        };

    private static string LoadAgentsMd(IEnumerable<string> paths)
    {
        const int maxBytes = 64 * 1024;
        var output = new StringBuilder();
        var used = 0;
        foreach (var path in paths)
        {
            if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            {
                continue;
            }
            var text = File.ReadAllText(path).Trim();
            if (text.Length == 0)
            {
                continue;
            }
            var chunk = $"## AGENTS.md: {path}\n{text}";
            var bytes = Encoding.UTF8.GetByteCount(chunk);
            if (used + bytes > maxBytes)
            {
                break;
            }
            if (output.Length > 0)
            {
                output.Append("\n\n");
            }
            output.Append(chunk);
            used += bytes;
        }
        return output.ToString();
    }
}
