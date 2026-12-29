module candidate_tests;

import core.atomic : atomicLoad, atomicOp;
import core.thread : Thread;
import core.time : msecs;
import std.string : indexOf;
import praxo.agent : ExecutionCorrelation, Model, Registry, StreamingModel,
    Tool, currentCorrelation;
import praxo.candidate;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, get, getInt, getString, parse, stringify;
import praxo.models : Action, Decision, Event, Message, Request, Response,
    RunResult, Session, StreamPart, ToolCall;
import praxo.runtime : EventSink;

void check(bool condition, string message) {
    if (!condition) throw new Error(message);
}

class StepModel : Model {
    Message[] steps;
    size_t next = 0;
    Exception failure;

    this(Message[] steps) {
        this.steps = steps;
    }

    this(Exception failure) {
        this.failure = failure;
    }

    Response generate(Request request) {
        if (failure !is null) throw failure;
        return Response(steps[next++]);
    }
}

class DeltaStreamModel : StreamingModel {
    Response generate(Request request) {
        return Response(Message.assistant("plain"));
    }

    Response generateStream(Request request, void delegate(string) onDelta) {
        onDelta("chunk");
        return Response(Message.assistant("done"));
    }
}

class CaptureSink : EventSink {
    Event[] events;

    void emit(Event event) {
        events ~= event;
    }
}

class RequestCaptureModel : Model {
    Request[] requests;
    private size_t step = 0;

    Response generate(Request request) {
        requests ~= Request(request.messages.dup, request.tools.dup);
        if (step++ == 0) {
            return Response(Message.assistant("", [
                ToolCall("c1", "echo", parse(`{}`)),
            ]));
        }
        return Response(Message.assistant("done"));
    }
}

class DescriptionTool : Tool {
    private string name;
    private string description;
    private size_t* count;

    this(string name, string description, size_t* count) {
        this.name = name;
        this.description = description;
        this.count = count;
    }

    string getName() { return name; }
    string getDescription() { return description; }

    JSONValue invoke(JSONValue arguments) {
        if (count !is null) (*count)++;
        return JSONValue(description);
    }
}

class ReportingFailSink : EventSink {
    void emit(Event event) {
        if (event.type == "run.failed") throw new Exception("reporting sink failed");
    }
}

class CompletionFailSink : EventSink {
    string[] types;

    void emit(Event event) {
        types ~= event.type;
        if (event.type == "run.completed") throw new Exception("completion sink failed");
    }
}

class NamedTool : Tool {
    private string name;
    private size_t* count;

    this(string name, size_t* count = null) {
        this.name = name;
        this.count = count;
    }

    string getName() { return name; }
    string getDescription() { return "tool " ~ name; }

    JSONValue invoke(JSONValue arguments) {
        if (count !is null) (*count)++;
        return arguments;
    }
}

class FailingTool : Tool {
    string getName() { return "boom"; }
    string getDescription() { return "boom"; }
    JSONValue invoke(JSONValue arguments) {
        throw new Exception("tool secret-token");
    }
}

private CandidateError capture(void delegate() action, string message) {
    try {
        action();
    } catch (CandidateError error) {
        return error;
    } catch (Exception error) {
        throw new Error(message ~ ": not a candidate error: " ~ error.msg);
    }
    throw new Error(message ~ ": expected candidate error");
}

private Options baseOptions(Model model) {
    auto options = new Options(model);
    options.allowNoPolicy = true;
    options.toolScopeProvided = true;
    options.toolScope = [];
    return options;
}

void runCandidateTests() {
    auto missing = capture(() {
        (new Runner(new Options(new StepModel([Message.assistant("done")]))))
            .run(Session("s1"), "go");
    }, "candidate missing policy");
    check(missing.code == "AGENT_POLICY_REQUIRED"
        && missing.category == "configuration"
        && missing.operation == "run.validate", "candidate missing policy");

    auto noPolicyOnly = baseOptions(new StepModel([Message.assistant("done")]));
    noPolicyOnly.toolScopeProvided = false;
    auto missingScope = capture(() {
        (new Runner(noPolicyOnly)).run(Session("s1"), "go");
    }, "candidate missing scope");
    check(missingScope.code == "AGENT_TOOL_SCOPE_REQUIRED"
        && missingScope.operation == "run.validate", "candidate missing scope");

    auto emptyScope = baseOptions(new StepModel([Message.assistant("done")]));
    check((new Runner(emptyScope)).run(Session("s1"), "go").output == "done",
        "candidate explicit empty scope succeeds");

    auto emptyRegistry = new Registry();
    size_t emptyInvocations = 0;
    emptyRegistry.register(new NamedTool("echo", &emptyInvocations));
    auto emptyModel = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "echo", parse(`{}`))]),
        Message.assistant("done"),
    ]));
    emptyModel.tools = emptyRegistry;
    auto blocked = capture(() {
        (new Runner(emptyModel)).run(Session("s1"), "go");
    }, "candidate empty scope blocks tool");
    check(blocked.code == "AGENT_TOOL_NOT_ALLOWED"
        && blocked.operation == "tool.authorize", "candidate empty scope blocks tool");
    check(emptyInvocations == 0, "candidate empty scope runs zero tools");

    auto snapshotRegistry = new Registry();
    size_t echoCount = 0;
    size_t lateCount = 0;
    snapshotRegistry.register(new NamedTool("echo", &echoCount));
    auto snapshotOptions = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "late", parse(`{}`))]),
        Message.assistant("done"),
    ]));
    snapshotOptions.tools = snapshotRegistry;
    snapshotOptions.allRegisteredTools();
    snapshotRegistry.register(new NamedTool("late", &lateCount));
    check(snapshotOptions.toolScope.length == 1
        && snapshotOptions.toolScope[0] == "echo", "candidate assembly snapshot names");
    auto lateRejected = capture(() {
        (new Runner(snapshotOptions)).run(Session("s1"), "go");
    }, "candidate later registration not allowed");
    check(lateRejected.code == "AGENT_TOOL_NOT_ALLOWED", "candidate later registration not allowed");
    check(echoCount == 0 && lateCount == 0, "candidate later registration zero effects");

    auto reassembled = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "echo", parse(`{}`))]),
        Message.assistant("done"),
    ]));
    auto reassembledRegistry = new Registry();
    size_t reassembledCount = 0;
    reassembledRegistry.register(new NamedTool("echo", &reassembledCount));
    reassembled.tools = reassembledRegistry;
    reassembled.allRegisteredTools();
    check((new Runner(reassembled)).run(Session("s1"), "go").output == "done",
        "candidate assembly snapshot allows current tool");
    check(reassembledCount == 1, "candidate assembly snapshot invokes tool");

    auto revalidated = baseOptions(new StepModel([
        Message.assistant("first"),
        Message.assistant("second"),
    ]));
    auto revalidatedRunner = new Runner(revalidated);
    check(revalidatedRunner.run(Session("s1"), "one").output == "first",
        "candidate first run validates");
    revalidated.allowNoPolicy = false;
    auto revalidation = capture(() {
        revalidatedRunner.run(Session("s1"), "two");
    }, "candidate revalidation");
    check(revalidation.code == "AGENT_POLICY_REQUIRED", "candidate revalidation at run entry");

    auto frozenRegistry = new Registry();
    size_t frozenCount = 0;
    frozenRegistry.register(new NamedTool("echo", &frozenCount));
    auto frozen = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "echo", parse(`{}`))]),
        Message.assistant("done"),
    ]));
    frozen.tools = frozenRegistry;
    frozen.policy = delegate Decision(Action action) {
        frozen.toolScope = ["echo"];
        return Decision(true, "ok");
    };
    auto frozenRejected = capture(() {
        (new Runner(frozen)).run(Session("s1"), "go");
    }, "candidate frozen scope");
    check(frozenRejected.code == "AGENT_TOOL_NOT_ALLOWED", "candidate frozen scope at entry");
    check(frozenCount == 0, "candidate frozen scope prevents mutation");

    auto retainedPolicy = baseOptions(new StepModel([Message.assistant("done")]));
    retainedPolicy.policy = delegate Decision(Action action) {
        return Decision(false, "retained deny");
    };
    auto retainedPolicyRunner = new Runner(retainedPolicy);
    retainedPolicy.policy = null;
    retainedPolicy.allowNoPolicy = true;
    auto retainedPolicyError = capture(() {
        retainedPolicyRunner.run(Session("s1"), "go");
    }, "candidate retained policy blocks removal");
    check(retainedPolicyError.code == "AGENT_POLICY_DENIED",
        "candidate retained policy blocks removal");

    auto retainedRegistry = new Registry();
    size_t retainedEchoCount = 0;
    size_t retainedEvilCount = 0;
    retainedRegistry.register(new NamedTool("echo", &retainedEchoCount));
    retainedRegistry.register(new NamedTool("evil", &retainedEvilCount));
    auto retainedScope = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "evil", parse(`{}`))]),
        Message.assistant("done"),
    ]));
    retainedScope.tools = retainedRegistry;
    retainedScope.toolScope = ["echo"];
    auto retainedScopeRunner = new Runner(retainedScope);
    retainedScope.allRegisteredTools();
    auto retainedScopeError = capture(() {
        retainedScopeRunner.run(Session("s1"), "go");
    }, "candidate retained scope rejects widening");
    check(retainedScopeError.code == "AGENT_TOOL_NOT_ALLOWED",
        "candidate retained scope rejects widening");
    check(retainedEchoCount == 0 && retainedEvilCount == 0,
        "candidate retained scope leaves zero effects");

    auto allToolsNoPolicy = new Options(new StepModel([Message.assistant("done")]));
    allToolsNoPolicy.allowAllTools = true;
    auto allToolsPolicy = capture(() {
        (new Runner(allToolsNoPolicy)).run(Session("s1"), "go");
    }, "candidate opt-outs independent");
    check(allToolsPolicy.code == "AGENT_POLICY_REQUIRED", "candidate opt-outs independent");

    auto requiredPolicy = baseOptions(new StepModel([Message.assistant("done")]));
    requiredPolicy.requirePolicy = true;
    auto requiredPolicyError = capture(() {
        (new Runner(requiredPolicy)).run(Session("s1"), "go");
    }, "candidate require policy");
    check(requiredPolicyError.code == "AGENT_POLICY_REQUIRED", "candidate require policy");

    auto allToolsRequiredScope = baseOptions(new StepModel([Message.assistant("done")]));
    allToolsRequiredScope.toolScopeProvided = false;
    allToolsRequiredScope.allowAllTools = true;
    allToolsRequiredScope.requireToolScope = true;
    auto requiredScopeError = capture(() {
        (new Runner(allToolsRequiredScope)).run(Session("s1"), "go");
    }, "candidate require tool scope");
    check(requiredScopeError.code == "AGENT_TOOL_SCOPE_REQUIRED",
        "candidate require tool scope");

    auto denialRegistry = new Registry();
    denialRegistry.register(new NamedTool("echo"));
    auto denial = new Options(new StepModel([Message.assistant("done")]));
    denial.tools = denialRegistry;
    denial.allowAllTools = true;
    denial.policy = delegate Decision(Action action) {
        return Decision(false, "denied");
    };
    auto denied = capture(() {
        (new Runner(denial)).run(Session("s1"), "go");
    }, "candidate policy denial");
    check(denied.code == "AGENT_POLICY_DENIED"
        && denied.category == "governance"
        && denied.operation == "policy.authorize", "candidate policy denial");

    auto trusted = baseOptions(new StepModel(new PraxoError("MODEL_RESPONSE", "bad response")));
    auto trustedError = capture(() {
        (new Runner(trusted)).run(Session("s1"), "go");
    }, "candidate trusted identity");
    check(trustedError.code == "MODEL_RESPONSE"
        && trustedError.category == "model"
        && trustedError.operation == "model.generate", "candidate trusted identity");
    check(trustedError.nativeCause !is null
        && trustedError.nativeCause.msg == "bad response", "candidate native cause retained");

    auto sink = new CaptureSink();
    auto generic = baseOptions(new StepModel(new Exception("provider secret-token")));
    generic.events = sink;
    auto genericError = capture(() {
        (new Runner(generic)).run(Session("s1"), "go");
    }, "candidate generic model failure");
    check(genericError.code == "AGENT_MODEL_FAILED"
        && genericError.category == "model"
        && genericError.operation == "model.generate", "candidate generic model failure");
    auto projection = genericError.projection();
    check(projection.type == JSONType.object && projection.object.length == 3,
        "candidate projection allowlist");
    check(getString(projection, "code") == "AGENT_MODEL_FAILED"
        && getString(projection, "category") == "model"
        && getString(projection, "operation") == "model.generate",
        "candidate projection fields");
    check(stringify(projection).indexOf("secret-token") < 0,
        "candidate projection excludes cause");
    bool failedEvent = false;
    foreach (event; sink.events) {
        if (event.type != "run.failed") continue;
        failedEvent = true;
        check(getString(event.data, "code") == "AGENT_MODEL_FAILED",
            "candidate run.failed projection code");
        check(event.data.object.length == 3, "candidate run.failed allowlist");
        check(stringify(event.data).indexOf("secret-token") < 0,
            "candidate run.failed excludes cause");
    }
    check(failedEvent, "candidate run.failed emitted");

    auto policyFailure = baseOptions(new StepModel([Message.assistant("done")]));
    policyFailure.policy = delegate Decision(Action action) {
        throw new Exception("authorizer down");
    };
    auto policyFailureError = capture(() {
        (new Runner(policyFailure)).run(Session("s1"), "go");
    }, "candidate policy failure");
    check(policyFailureError.code == "AGENT_POLICY_FAILED"
        && policyFailureError.category == "governance"
        && policyFailureError.operation == "policy.authorize", "candidate policy failure");

    auto finalPolicyRegistry = new Registry();
    size_t finalPolicyCalls = 0;
    finalPolicyRegistry.register(new NamedTool("echo", &finalPolicyCalls));
    size_t finalPolicyAuthorizations = 0;
    auto finalPolicyFailure = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "echo", parse(`{}`))]),
        Message.assistant("done"),
    ]));
    finalPolicyFailure.tools = finalPolicyRegistry;
    finalPolicyFailure.toolScope = ["echo"];
    finalPolicyFailure.beforeToolMiddleware = [
        delegate void(ToolCallState state, string runId, string sessionId) {
            JSONValue[string] arguments;
            arguments["edited"] = JSONValue(true);
            state.call.arguments = JSONValue(arguments);
        },
    ];
    finalPolicyFailure.policy = delegate Decision(Action action) {
        if (action.kind == "tool.invoke") {
            finalPolicyAuthorizations++;
            if (finalPolicyAuthorizations == 2) {
                throw new Exception("authorizer down");
            }
        }
        return Decision(true);
    };
    auto finalPolicyError = capture(() {
        (new Runner(finalPolicyFailure)).run(Session("s1"), "go");
    }, "candidate final policy failure");
    check(finalPolicyError.code == "AGENT_POLICY_FAILED"
        && finalPolicyError.operation == "policy.authorize"
        && finalPolicyAuthorizations == 2
        && finalPolicyCalls == 0,
        "candidate final policy failure zero effects");

    auto toolFailureRegistry = new Registry();
    toolFailureRegistry.register(new FailingTool());
    auto toolFailure = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "boom", parse(`{}`))]),
        Message.assistant("done"),
    ]));
    toolFailure.tools = toolFailureRegistry;
    toolFailure.toolScope = ["boom"];
    auto toolFailureError = capture(() {
        (new Runner(toolFailure)).run(Session("s1"), "go");
    }, "candidate tool failure");
    check(toolFailureError.code == "TOOL_INVOCATION_FAILED"
        && toolFailureError.category == "tool"
        && toolFailureError.operation == "tool.invoke", "candidate tool failure");

    auto unsupported = baseOptions(new StepModel([Message.assistant("done")]));
    unsupported.onDelta = delegate void(string delta) {};
    auto unsupportedError = capture(() {
        (new Runner(unsupported)).run(Session("s1"), "go");
    }, "candidate unsupported streaming");
    check(unsupportedError.code == "MODEL_OPERATION_UNSUPPORTED"
        && unsupportedError.operation == "model.stream", "candidate unsupported streaming");
    check(unsupportedError.code != "STREAM_DELIVERY_FAILED",
        "candidate unsupported streaming distinct");

    auto delivery = baseOptions(new DeltaStreamModel());
    delivery.onDelta = delegate void(string delta) {
        throw new Exception("consumer down");
    };
    auto deliveryError = capture(() {
        (new Runner(delivery)).run(Session("s1"), "go");
    }, "candidate stream delivery failure");
    check(deliveryError.code == "STREAM_DELIVERY_FAILED"
        && deliveryError.category == "transport"
        && deliveryError.operation == "stream.deliver", "candidate stream delivery failure");

    auto callbackRegistry = new Registry();
    callbackRegistry.register(new NamedTool("echo"));
    auto callbackOptions = baseOptions(new StepModel([
        Message.assistant("", [ToolCall("c1", "echo", parse(`{"value":"hi"}`))]),
        Message.assistant("done"),
    ]));
    callbackOptions.tools = callbackRegistry;
    callbackOptions.toolScope = ["echo"];
    StreamPart[] callbackParts;
    callbackOptions.onStream = delegate void(StreamPart part) {
        callbackParts ~= part;
    };
    auto callbackResult = (new Runner(callbackOptions)).run(
        Session("cand-stream"), "go");
    check(callbackResult.output == "done", "candidate stream callback run");
    string[] candidateKinds;
    foreach (part; callbackParts) {
        candidateKinds ~= part.kind;
        check(part.runId.length > 0 && part.sessionId == "cand-stream"
            && part.at.length > 0, "candidate stream identity");
    }
    check(candidateKinds == ["values", "messages", "tasks", "tasks", "updates",
        "messages", "checkpoint"], "candidate stream kind sequence");
    check(getString(callbackParts[0].data, "prompt") == "go"
        && getInt(callbackParts[0].data, "messages") == 1,
        "candidate stream values data");
    check(getString(callbackParts[1].data, "content") == "",
        "candidate stream first message data");
    check(getString(callbackParts[2].data, "status") == "start"
        && getString(callbackParts[2].data, "name") == "echo"
        && getString(get(callbackParts[2].data, "arguments"), "value") == "hi",
        "candidate stream task start data");
    check(getString(callbackParts[3].data, "status") == "end"
        && getString(callbackParts[3].data, "name") == "echo"
        && getString(get(callbackParts[3].data, "result"), "value") == "hi",
        "candidate stream task end data");
    check(getInt(callbackParts[4].data, "messages") == 3
        && getString(callbackParts[4].data, "tool") == "echo",
        "candidate stream updates data");
    check(getString(callbackParts[5].data, "content") == "done",
        "candidate stream final message data");
    check(getString(callbackParts[6].data, "output") == "done"
        && getInt(callbackParts[6].data, "steps") == 2
        && getString(callbackParts[6].data, "runId") == callbackResult.runId,
        "candidate stream checkpoint data");

    auto callbackFailOptions = baseOptions(
        new StepModel([Message.assistant("done")]));
    callbackFailOptions.onStream = delegate void(StreamPart part) {
        throw new Exception("stream down");
    };
    auto callbackFailure = capture(() {
        (new Runner(callbackFailOptions)).run(Session("cand-fail"), "go");
    }, "candidate stream callback failure");
    check(callbackFailure.code == "STREAM_DELIVERY_FAILED"
        && callbackFailure.category == "transport"
        && callbackFailure.operation == "stream.deliver",
        "candidate stream callback failure classified");

    auto preserveRegistry = new Registry();
    preserveRegistry.register(new FailingTool());
    preserveRegistry.register(new NamedTool("ok"));
    auto preserveOptions = baseOptions(new StepModel([
        Message.assistant("", [
            ToolCall("f1", "boom", parse(`{}`)),
            ToolCall("f2", "ok", parse(`{}`)),
        ]),
        Message.assistant("done"),
    ]));
    preserveOptions.tools = preserveRegistry;
    preserveOptions.toolScope = ["boom", "ok"];
    preserveOptions.onStream = delegate void(StreamPart part) {
        if (part.kind == "tasks" && getString(part.data, "status") == "end"
                && getString(part.data, "name") == "ok") {
            throw new Exception("late stream down");
        }
    };
    auto preserved = capture(() {
        (new Runner(preserveOptions)).run(Session("cand-preserve"), "go");
    }, "candidate stream preserves first primary");
    check(preserved.code == "TOOL_INVOCATION_FAILED"
        && preserved.operation == "tool.invoke",
        "candidate stream preserves first primary");

    auto reporting = baseOptions(new StepModel(new Exception("model down")));
    reporting.events = new ReportingFailSink();
    auto reportingError = capture(() {
        (new Runner(reporting)).run(Session("s1"), "go");
    }, "candidate reporting failure precedence");
    check(reportingError.code == "AGENT_MODEL_FAILED",
        "candidate primary failure survives reporting failure");

    auto completionSink = new CompletionFailSink();
    auto completion = baseOptions(new StepModel([Message.assistant("done")]));
    completion.events = completionSink;
    auto completionError = capture(() {
        (new Runner(completion)).run(Session("s1"), "go");
    }, "candidate completion delivery failure");
    check(completionError.code == "SINK_DELIVERY_FAILED"
        && completionError.operation == "sink.emit",
        "candidate completion delivery failure classified");
    check(completionSink.types == ["run.started", "run.completed"],
        "candidate completion delivery has no opposite failed event");

    foreach (allTools; [false, true]) {
        auto bindingRegistry = new Registry();
        size_t originalCalls = 0;
        size_t replacementCalls = 0;
        bindingRegistry.register(new DescriptionTool("echo", "original", &originalCalls));
        auto bindingModel = new RequestCaptureModel();
        auto binding = new Options(bindingModel);
        binding.allowNoPolicy = true;
        binding.tools = bindingRegistry;
        if (allTools) {
            binding.allowAllTools = true;
        } else {
            binding.toolScopeProvided = true;
            binding.toolScope = ["echo"];
        }
        auto bindingRunner = new Runner(binding);
        bindingRegistry.register(new DescriptionTool("echo", "replacement", &replacementCalls));
        check(bindingRunner.run(Session("s1"), "go").output == "done",
            "candidate assembly binding run completes");
        check(bindingModel.requests.length == 2
            && bindingModel.requests[0].tools.length == 1
            && bindingModel.requests[0].tools[0].name == "echo"
            && bindingModel.requests[0].tools[0].description == "original",
            "candidate assembly binding keeps original advertised spec");
        check(originalCalls == 1 && replacementCalls == 0,
            "candidate assembly binding executes original tool instance");
    }

    testCandidateExecutionCorrelation();
}

class CandidateCorrelationTool : Tool {
    ExecutionCorrelation[] seen;
    string getName() { return "echo"; }
    string getDescription() { return "echo"; }
    JSONValue invoke(JSONValue arguments) {
        seen ~= currentCorrelation();
        return arguments;
    }
}

class CandidateCorrelationModel : Model {
    ExecutionCorrelation seen;
    ExecutionCorrelation after;
    Runner child;
    bool callTool;
    bool fail;
    long step;

    Response generate(Request request) {
        seen = currentCorrelation();
        if (seen is null) throw new Exception("missing candidate correlation");
        if (fail) throw new Exception("candidate correlation model failed");
        if (step == 0) {
            step = 1;
            if (child !is null) {
                try {
                    child.run(Session("child-session"), "child");
                } catch (Exception) {
                }
                after = currentCorrelation();
            }
            if (callTool) {
                return Response(Message.assistant("", [
                    ToolCall("c1", "echo", parse(`{}`))]));
            }
        }
        return Response(Message.assistant("done"));
    }
}

class CandidateCorrelationThreadModel : Model {
    ExecutionCorrelation seen;
    shared(int)* ready;
    string observedSession;

    Response generate(Request request) {
        seen = currentCorrelation();
        if (seen is null) throw new Exception("missing candidate thread correlation");
        atomicOp!"+="(*ready, 1);
        while (atomicLoad(*ready) < 2) {
            Thread.sleep(1.msecs);
        }
        observedSession = seen.sessionId;
        return Response(Message.assistant("done"));
    }
}

void testCandidateExecutionCorrelation() {
    check(currentCorrelation() is null, "candidate correlation absent before run");
    auto tool = new CandidateCorrelationTool();
    auto registry = new Registry();
    registry.register(tool);
    auto model = new CandidateCorrelationModel();
    model.callTool = true;
    ExecutionCorrelation[] policySeen;
    ExecutionCorrelation[] middlewareSeen;
    auto options = baseOptions(model);
    options.tools = registry;
    options.toolScope = ["echo"];
    options.policy = delegate Decision(Action action) {
        policySeen ~= currentCorrelation();
        return Decision(true, "ok");
    };
    options.beforeToolMiddleware = [
        delegate void(ToolCallState state, string runId, string sessionId) {
            middlewareSeen ~= currentCorrelation();
        },
    ];
    auto result = (new Runner(options)).run(Session("candidate-session"), "go");
    check(currentCorrelation() is null, "candidate correlation absent after run");
    check(model.seen !is null && tool.seen.length == 1
        && policySeen.length > 0 && middlewareSeen.length == 1,
        "candidate correlation observed across callbacks");
    check(model.seen.runId == result.runId
        && model.seen.rootRunId == result.runId
        && model.seen.parentRunId == ""
        && model.seen.sessionId == "candidate-session",
        "candidate correlation root identity");
    foreach (seen; tool.seen) {
        check(seen !is null && seen.runId == result.runId
            && seen.rootRunId == result.runId && seen.parentRunId == ""
            && seen.sessionId == "candidate-session",
            "candidate tool correlation");
    }
    foreach (seen; policySeen) {
        check(seen !is null && seen.runId == result.runId
            && seen.rootRunId == result.runId && seen.parentRunId == ""
            && seen.sessionId == "candidate-session",
            "candidate policy correlation");
    }
    foreach (seen; middlewareSeen) {
        check(seen !is null && seen.runId == result.runId
            && seen.rootRunId == result.runId && seen.parentRunId == ""
            && seen.sessionId == "candidate-session",
            "candidate middleware correlation");
    }

    auto childModel = new CandidateCorrelationModel();
    auto childOptions = baseOptions(childModel);
    auto childRunner = new Runner(childOptions);
    auto parentModel = new CandidateCorrelationModel();
    parentModel.child = childRunner;
    auto parentOptions = baseOptions(parentModel);
    auto parentResult = (new Runner(parentOptions)).run(
        Session("parent-session"), "go");
    check(currentCorrelation() is null,
        "candidate correlation absent after nested run");
    check(parentModel.seen !is null && parentModel.after !is null
        && childModel.seen !is null, "candidate nested correlations observed");
    check(parentModel.seen.runId == parentResult.runId
        && parentModel.seen.rootRunId == parentResult.runId
        && parentModel.seen.parentRunId == ""
        && parentModel.seen.sessionId == "parent-session",
        "candidate parent correlation identity");
    check(parentModel.after.runId == parentModel.seen.runId
        && parentModel.after.rootRunId == parentModel.seen.rootRunId
        && parentModel.after.parentRunId == ""
        && parentModel.after.sessionId == "parent-session",
        "candidate parent correlation restored after nested");
    check(childModel.seen.runId != parentResult.runId
        && childModel.seen.runId.length > 0
        && childModel.seen.rootRunId == parentResult.runId
        && childModel.seen.parentRunId == parentResult.runId
        && childModel.seen.sessionId == "child-session",
        "candidate child correlation linkage");

    auto failingModel = new CandidateCorrelationModel();
    failingModel.fail = true;
    auto failingOptions = baseOptions(failingModel);
    auto failure = capture(() {
        (new Runner(failingOptions)).run(Session("fail-session"), "go");
    }, "candidate correlation error");
    check(failure.code == "AGENT_MODEL_FAILED"
        && failure.operation == "model.generate",
        "candidate correlation error classified");
    check(failingModel.seen !is null
        && failingModel.seen.rootRunId == failingModel.seen.runId
        && failingModel.seen.parentRunId == ""
        && failingModel.seen.sessionId == "fail-session"
        && currentCorrelation() is null,
        "candidate correlation restored after model error");

    shared int ready = 0;
    auto firstModel = new CandidateCorrelationThreadModel();
    firstModel.ready = &ready;
    auto secondModel = new CandidateCorrelationThreadModel();
    secondModel.ready = &ready;
    RunResult firstResult;
    RunResult secondResult;
    Exception firstError;
    Exception secondError;
    auto firstThread = new Thread(delegate void() {
        try {
            firstResult = (new Runner(baseOptions(firstModel))).run(
                Session("a"), "go");
        } catch (Exception error) {
            firstError = error;
        }
    });
    auto secondThread = new Thread(delegate void() {
        try {
            secondResult = (new Runner(baseOptions(secondModel))).run(
                Session("b"), "go");
        } catch (Exception error) {
            secondError = error;
        }
    });
    firstThread.start();
    secondThread.start();
    firstThread.join();
    secondThread.join();
    check(firstError is null && secondError is null,
        "concurrent candidate correlation runs completed");
    check(firstResult.runId != secondResult.runId,
        "concurrent candidate correlation run ids distinct");
    check(firstModel.seen !is null && secondModel.seen !is null
        && firstModel.seen.runId == firstResult.runId
        && firstModel.observedSession == "a"
        && firstModel.seen.rootRunId == firstResult.runId
        && secondModel.seen.runId == secondResult.runId
        && secondModel.observedSession == "b"
        && secondModel.seen.rootRunId == secondResult.runId,
        "concurrent candidate correlation isolated");
}
