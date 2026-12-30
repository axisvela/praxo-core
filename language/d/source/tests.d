module tests;

import core.atomic : atomicLoad, atomicOp;
import core.thread : Thread;
import core.time : Duration, msecs;
import std.conv : to;
import std.socket : InternetAddress, TcpSocket;
import std.stdio : writeln;
import std.string : indexOf;
import praxo.agent;
import praxo.anthropic;
import praxo.candidate;
import praxo.delegation;
import praxo.hitl : INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_RESPOND,
    Interrupt, InterruptDecision;
import praxo.errors : PraxoError;
import praxo.gemini;
import praxo.harmovela;
import praxo.openai_compatible;
import praxo.provider : ProviderStreamTransport, ProviderTransport;
import praxo.jsonschema;
import praxo.json;
import praxo.mcp;
import praxo.middleware;
import praxo.models;
import praxo.otel;
import praxo.plugin;
import praxo.retriever;
import praxo.runtime;
import praxo.toolcall;

import candidate_tests : runCandidateTests;
import curl_transport_tests : runCurlTransportTests;
import hitl_tests : runHitlTests;
import kelivela_tests : runKelivelaTests;
import praxo.experimental.portable_config;
import portable_shared_config_tests : runPortableSharedConfigTests;
import policy_link_tests : runPolicyLinkTests;
import spec04.run : runSpec04All;

void check(bool condition, string message) {
    if (!condition) throw new Error(message);
}

class TestSink : EventSink {
    string[] types;
    Event[] events;
    void emit(Event event) {
        types ~= event.type;
        events ~= event;
    }
}

class SharedTraceSink : EventSink {
    string[]* trace;

    this(string[]* trace) {
        this.trace = trace;
    }

    void emit(Event event) {
        *trace ~= "event:" ~ event.type;
    }
}

class FailingSink : EventSink {
    string[] types;
    void emit(Event event) {
        types ~= event.type;
        if (event.type == "run.started") {
            throw new PraxoError("SINK_FAILED", "sink unavailable");
        }
    }
}

class TestModel : Model {
    Message[] steps;
    size_t next = 0;

    this(Message[] steps) { this.steps = steps; }
    Response generate(Request request) { return Response(steps[next++]); }
}

private Options candidateOptions(Model model) {
    auto options = new Options(model);
    options.allowNoPolicy = true;
    options.toolScopeProvided = true;
    options.toolScope = [];
    return options;
}

private size_t assistantCallIndex(Message[] messages) {
    foreach (index, message; messages) {
        if (message.toolCalls.length > 0) return index;
    }
    return size_t.max;
}

class ExecHistoryModel : Model {
    private Message[] steps;
    private size_t nextStep = 0;
    Request[] requests;

    this(Message[] steps) {
        this.steps = steps;
    }

    Response generate(Request request) {
        requests ~= Request(request.messages.dup, request.tools.dup);
        return Response(steps[nextStep++]);
    }
}

class ExecRecordingTool : Tool {
    private string name;
    JSONValue[] calls;

    this(string name) {
        this.name = name;
    }

    string getName() { return name; }
    string getDescription() { return name; }

    JSONValue invoke(JSONValue arguments) {
        calls ~= arguments;
        return arguments;
    }
}

class ExecFailingTool : Tool {
    private string name;
    int calls = 0;

    this(string name) {
        this.name = name;
    }

    string getName() { return name; }
    string getDescription() { return name; }

    JSONValue invoke(JSONValue arguments) {
        calls++;
        throw new Exception("batch tool failure");
    }
}

class ExecBatchModel : Model {
    private size_t steps = 0;

    Response generate(Request request) {
        if (steps++ == 0) {
            return Response(Message.assistant("", [
                ToolCall("one", "fail", parse(`{}`)),
                ToolCall("two", "ok", parse(`{"v":"ok"}`)),
            ]));
        }
        return Response(Message.assistant("done"));
    }
}

class ExecOrderModel : StreamingModel {
    private string[]* order;
    private bool stream;

    this(string[]* order, bool stream) {
        this.order = order;
        this.stream = stream;
    }

    Response generate(Request request) {
        *order ~= "model";
        return Response(Message.assistant("nonstream"));
    }

    Response generateStream(Request request, void delegate(string) onDelta) {
        *order ~= "stream";
        onDelta("x");
        return Response(Message.assistant("stream"));
    }
}

class ExecCancelModel : Model {
    private Cancellation cancellation;

    this(Cancellation cancellation) {
        this.cancellation = cancellation;
    }

    Response generate(Request request) {
        cancellation.cancel();
        return Response(Message.assistant("done"));
    }
}

class ExecFailingModel : Model {
    private Exception failure;

    this(Exception failure) {
        this.failure = failure;
    }

    Response generate(Request request) {
        throw failure;
    }
}

class ExecReportingFailSink : EventSink {
    void emit(Event event) {
        if (event.type == "run.failed") throw new Exception("reporting failed");
    }
}

class ExecCompletionFailSink : EventSink {
    string[] types;

    void emit(Event event) {
        types ~= event.type;
        if (event.type == "run.completed") throw new Exception("completion failed");
    }
}

class CancelOnCompleteSink : EventSink {
    private Cancellation cancellation;
    string[] types;

    this(Cancellation cancellation) {
        this.cancellation = cancellation;
    }

    void emit(Event event) {
        types ~= event.type;
        if (event.type == "run.completed") cancellation.cancel();
    }
}

ModelMiddleware orderTag(string name, string[]* order) {
    return delegate ModelHandler(ModelHandler next) {
        return delegate Response(Request request) {
            *order ~= name ~ ":before";
            auto response = next(request);
            *order ~= name ~ ":after";
            return response;
        };
    };
}

void testExec01EffectiveCallHistory() {
    auto proposal = Message.assistant("proposal", [
        ToolCall("original-id", "echo", parse(`{"text":"original"}`)),
        ToolCall("untouched-id", "untouched", parse(`{"u":"x"}`)),
    ]);
    auto model = new ExecHistoryModel([proposal, Message.assistant("final")]);
    auto registry = new Registry();
    auto echo = new ExecRecordingTool("echo");
    auto untouched = new ExecRecordingTool("untouched");
    registry.register(echo);
    registry.register(untouched);
    auto options = candidateOptions(model);
    options.tools = registry;
    options.toolScope = ["echo", "untouched"];
    options.interruptOn = ["echo"];
    options.onInterruptDecision = delegate InterruptDecision(Interrupt interrupt) {
        check(interrupt.call.id == "original-id", "exec01 interrupt original id");
        return InterruptDecision(INTERRUPT_EDIT, parse(`{"text":"edited"}`));
    };
    auto result = (new Runner(options)).run(Session("exec01"), "go");
    check(result.output == "final", "exec01 final output");
    auto history = model.requests[1].messages;
    auto index = assistantCallIndex(history);
    check(index != size_t.max, "exec01 effective proposal in history");
    auto effective = history[index].toolCalls;
    check(effective.length == 2, "exec01 effective call count");
    check(effective[0].id == "original-id" && effective[0].name == "echo",
        "exec01 effective identity");
    check(getString(effective[0].arguments, "text") == "edited",
        "exec01 effective authorized arguments");
    check(effective[1].id == "untouched-id" && effective[1].name == "untouched",
        "exec01 untouched call preserved");
    check(history[index + 1].toolId == "original-id"
        && history[index + 2].toolId == "untouched-id",
        "exec01 result ids match effective calls");
    check(echo.calls.length == 1
        && getString(echo.calls[0], "text") == "edited",
        "exec01 edited arguments executed");
    check(getString(untouched.calls[0], "u") == "x",
        "exec01 untouched arguments executed");
    check(getString(proposal.toolCalls[0].arguments, "text") == "original",
        "exec01 original proposal not mutated");

    auto replaceProposal = Message.assistant("proposal", [
        ToolCall("original-id", "echo", parse(`{"v":"original"}`)),
    ]);
    auto replaceModel = new ExecHistoryModel([
        replaceProposal, Message.assistant("final"),
    ]);
    auto replaceRegistry = new Registry();
    auto replacement = new ExecRecordingTool("replacement");
    replaceRegistry.register(new ExecRecordingTool("echo"));
    replaceRegistry.register(replacement);
    auto replaceOptions = candidateOptions(replaceModel);
    replaceOptions.tools = replaceRegistry;
    replaceOptions.toolScope = ["echo", "replacement"];
    replaceOptions.beforeToolMiddleware = [
        delegate void(ToolCallState state, string runId, string sessionId) {
            state.call = ToolCall("replacement-id", "replacement",
                parse(`{"v":"replaced"}`));
        },
    ];
    auto replaceResult = (new Runner(replaceOptions)).run(Session("exec01r"), "go");
    check(replaceResult.output == "final", "exec01 middleware replace output");
    auto replaceHistory = replaceModel.requests[1].messages;
    auto replaceIndex = assistantCallIndex(replaceHistory);
    check(replaceHistory[replaceIndex].toolCalls[0].id == "replacement-id"
        && replaceHistory[replaceIndex].toolCalls[0].name == "replacement"
        && getString(replaceHistory[replaceIndex].toolCalls[0].arguments, "v") == "replaced",
        "exec01 replaced call rewritten in history");
    check(replaceHistory[replaceIndex + 1].toolId == "replacement-id",
        "exec01 replaced result id rewritten");
    check(replacement.calls.length == 1, "exec01 replacement invoked");
    check(getString(replaceProposal.toolCalls[0].arguments, "v") == "original",
        "exec01 replacement leaves original proposal intact");

    auto skipModel = new ExecHistoryModel([
        Message.assistant("", [ToolCall("original-id", "echo", parse(`{"v":"original"}`))]),
        Message.assistant("final"),
    ]);
    auto skipRegistry = new Registry();
    auto skipEcho = new ExecRecordingTool("echo");
    skipRegistry.register(skipEcho);
    auto skipOptions = candidateOptions(skipModel);
    skipOptions.tools = skipRegistry;
    skipOptions.toolScope = ["echo"];
    skipOptions.beforeToolMiddleware = [
        delegate void(ToolCallState state, string runId, string sessionId) {
            state.call = ToolCall("skip-id", "echo", parse(`{"v":"skip"}`));
            state.skip = true;
            state.result = "synthetic";
        },
    ];
    auto skipResult = (new Runner(skipOptions)).run(Session("exec01s"), "go");
    check(skipResult.output == "final", "exec01 skip output");
    auto skipHistory = skipModel.requests[1].messages;
    auto skipIndex = assistantCallIndex(skipHistory);
    check(skipHistory[skipIndex].toolCalls[0].id == "skip-id",
        "exec01 skipped call id rewritten");
    check(skipHistory[skipIndex + 1].toolId == "skip-id"
        && skipHistory[skipIndex + 1].content == `"synthetic"`,
        "exec01 skipped result id and content rewritten");
    check(skipEcho.calls.length == 0, "exec01 skipped tool has no effects");
}

void testExec02SharedModelMiddlewareOrdering() {
    string[] order;
    auto options = candidateOptions(new ExecOrderModel(&order, false));
    options.modelMiddleware = [orderTag("a", &order), orderTag("b", &order)];
    (new Runner(options)).run(Session("exec02"), "go");
    auto nonStream = order.dup;
    order = [];
    auto streamOptions = candidateOptions(new ExecOrderModel(&order, true));
    streamOptions.modelMiddleware = [orderTag("a", &order), orderTag("b", &order)];
    streamOptions.onDelta = delegate void(string) {};
    (new Runner(streamOptions)).run(Session("exec02s"), "go");
    auto stream = order.dup;
    check(nonStream == ["a:before", "b:before", "model", "b:after", "a:after"],
        "exec02 non-stream middleware ordering");
    check(stream == ["a:before", "b:before", "stream", "b:after", "a:after"],
        "exec02 stream shares declared middleware ordering");
}

void testExec03BatchOutcomeObservation() {
    auto registry = new Registry();
    auto fail = new ExecFailingTool("fail");
    auto ok = new ExecRecordingTool("ok");
    registry.register(fail);
    registry.register(ok);
    auto options = candidateOptions(new ExecBatchModel());
    options.tools = registry;
    options.toolScope = ["fail", "ok"];
    string[] observed;
    Throwable[] observedErrors;
    JSONValue[] observedValues;
    options.onToolResult = delegate void(ToolCall call, JSONValue value,
        Throwable error, string runId, string sessionId) {
        observed ~= call.name;
        observedErrors ~= error;
        observedValues ~= value;
    };
    bool primary = false;
    try {
        (new Runner(options)).run(Session("exec03"), "go");
    } catch (CandidateError error) {
        primary = error.code == "TOOL_INVOCATION_FAILED";
    }
    check(primary, "exec03 first failure remains primary");
    check(fail.calls == 1 && ok.calls.length == 1,
        "exec03 every batch tool invoked");
    check(observed == ["fail", "ok"], "exec03 every batch outcome observed");
    check(observedErrors[0] !is null && observedErrors[1] is null,
        "exec03 observation distinguishes success and failure");
    check(getString(observedValues[1], "v") == "ok",
        "exec03 successful outcome observed");
}

void testExec04CancellationSingleTerminal() {
    auto cancellation = new Cancellation();
    auto options = candidateOptions(new ExecCancelModel(cancellation));
    options.cancellation = cancellation;
    auto sink = new TestSink();
    options.events = sink;
    bool cancelled = false;
    try {
        (new Runner(options)).run(Session("exec04"), "go");
    } catch (CandidateError error) {
        cancelled = error.code == "AGENT_CANCELLED";
    }
    check(cancelled, "exec04 accepted pre-commit cancellation");
    check(sink.types == ["run.started", "run.failed"],
        "exec04 pre-commit cancellation has one terminal event");

    auto committedCancel = new Cancellation();
    auto committedSink = new CancelOnCompleteSink(committedCancel);
    auto committedOptions = candidateOptions(
        new TestModel([Message.assistant("done")]));
    committedOptions.cancellation = committedCancel;
    committedOptions.events = committedSink;
    auto result = (new Runner(committedOptions)).run(Session("exec04c"), "go");
    check(result.output == "done", "exec04 post-commit cancellation keeps result");
    check(committedSink.types == ["run.started", "run.completed"],
        "exec04 post-commit cancellation keeps one terminal event");
}

void testExec04CancellationStreamProjection() {
    auto cancellation = new Cancellation();
    string[] trace;
    StreamPart[] parts;
    auto options = candidateOptions(new ExecCancelModel(cancellation));
    options.cancellation = cancellation;
    options.events = new SharedTraceSink(&trace);
    options.onStream = delegate void(StreamPart part) {
        parts ~= part;
        if (part.kind == "values" && part.step == 0
                && getString(part.data, "status") == "cancelled") {
            trace ~= "stream:cancelled";
        } else {
            trace ~= "stream:" ~ part.kind;
        }
    };
    bool cancelled = false;
    string category;
    string operation;
    try {
        (new Runner(options)).run(Session("p02-projection"), "go");
    } catch (CandidateError error) {
        cancelled = error.code == "AGENT_CANCELLED";
        category = error.category;
        operation = error.operation;
    }
    check(cancelled && category == "lifecycle" && operation == "run.execute",
        "p02 cancellation classification preserved");
    int terminalFailures = 0;
    int projectionIndex = -1;
    int failedIndex = -1;
    foreach (index, entry; trace) {
        if (entry == "event:run.failed") {
            terminalFailures++;
            failedIndex = cast(int) index;
        }
        if (entry == "stream:cancelled") projectionIndex = cast(int) index;
    }
    check(terminalFailures == 1, "p02 terminal run.failed still emitted once");
    check(projectionIndex >= 0 && failedIndex >= 0 && projectionIndex < failedIndex,
        "p02 cancellation projection precedes run.failed");
    int projections = 0;
    foreach (part; parts) {
        if (part.kind != "values" || part.step != 0) continue;
        if (getString(part.data, "status") != "cancelled") continue;
        projections++;
        check(getString(part.data, "status") == "cancelled"
            && getString(part.data, "reason") == "AGENT_CANCELLED"
            && part.data.object.length == 2,
            "p02 cancellation projection data");
        check(part.runId.length > 0 && part.sessionId == "p02-projection"
            && part.at.length > 0, "p02 cancellation projection identity");
    }
    check(projections == 1, "p02 cancellation projection emitted once");

    auto failingCancel = new Cancellation();
    string[] failingTrace;
    StreamPart[] failingParts;
    auto failingOptions = candidateOptions(
        new ExecCancelModel(failingCancel));
    failingOptions.cancellation = failingCancel;
    failingOptions.events = new SharedTraceSink(&failingTrace);
    failingOptions.onStream = delegate void(StreamPart part) {
        failingParts ~= part;
        if (part.kind == "values" && part.step == 0
                && getString(part.data, "status") == "cancelled") {
            throw new Exception("stream delivery failed");
        }
    };
    bool preserved = false;
    try {
        (new Runner(failingOptions)).run(Session("p02-stream-fail"), "go");
    } catch (CandidateError error) {
        preserved = error.code == "AGENT_CANCELLED"
            && error.category == "lifecycle"
            && error.operation == "run.execute";
    }
    check(preserved,
        "p02 stream failure preserves cancellation error");
    int failingProjections = 0;
    foreach (part; failingParts) {
        if (part.kind == "values" && part.step == 0
                && getString(part.data, "status") == "cancelled") {
            failingProjections++;
        }
    }
    check(failingProjections == 1,
        "p02 cancellation projection attempted once before stream failure");
    check(failingTrace == ["event:run.started", "event:run.failed"],
        "p02 run.failed emitted after stream delivery failure");
}

void testExec05PrimaryErrorPrecedence() {
    auto options = candidateOptions(
        new ExecFailingModel(new Exception("primary model down")));
    options.events = new ExecReportingFailSink();
    options.onCleanup = delegate void(string runId, Throwable error) {
        throw new Exception("cleanup failed");
    };
    options.onRunError = delegate void(string runId, Throwable error) {
        throw new Exception("report failed");
    };
    bool primary = false;
    try {
        (new Runner(options)).run(Session("exec05"), "go");
    } catch (CandidateError error) {
        primary = error.code == "AGENT_MODEL_FAILED";
    }
    check(primary, "exec05 primary error survives cleanup and reporting failures");
}

void testExec06CompletionDeliveryFailure() {
    auto sink = new ExecCompletionFailSink();
    auto options = candidateOptions(
        new TestModel([Message.assistant("done")]));
    options.events = sink;
    bool sinkFailure = false;
    try {
        (new Runner(options)).run(Session("exec06"), "go");
    } catch (CandidateError error) {
        sinkFailure = error.code == "SINK_DELIVERY_FAILED"
            && error.operation == "sink.emit";
    }
    check(sinkFailure, "exec06 completion delivery failure classified");
    check(sink.types == ["run.started", "run.completed"],
        "exec06 completion delivery failure has no opposite terminal event");
}

void testErr03EffectCertaintyDistinct() {
    auto cancelled = new CandidateError("AGENT_CANCELLED", "lifecycle",
        "run.execute", "cancelled");
    check(cancelled.effectCertainty == EFFECT_UNKNOWN,
        "err03 cancellation effect certainty unknown");
    auto deadline = new CandidateError("AGENT_DEADLINE_EXCEEDED", "lifecycle",
        "run.execute", "deadline");
    check(deadline.effectCertainty == EFFECT_UNKNOWN,
        "err03 deadline effect certainty unknown");
    auto failedTool = new CandidateError("TOOL_INVOCATION_FAILED", "tool",
        "tool.invoke", "failed");
    check(failedTool.effectCertainty == EFFECT_UNKNOWN,
        "err03 code does not infer no-effect");
    auto explicitNoEffect = (new CandidateError("TOOL_INVOCATION_FAILED", "tool",
        "tool.invoke", "failed")).withEffectCertainty(EFFECT_NO_EFFECT);
    check(explicitNoEffect.effectCertainty == EFFECT_NO_EFFECT,
        "err03 explicit no-effect evidence retained");
    check(failedTool.effectCertainty == EFFECT_UNKNOWN,
        "err03 effect certainty independent of code identity");

    auto cancellation = new Cancellation();
    auto cancelOptions = candidateOptions(new ExecCancelModel(cancellation));
    cancelOptions.cancellation = cancellation;
    auto cancelRunner = new Runner(cancelOptions);
    try {
        cancelRunner.run(Session("err03"), "go");
    } catch (Exception) {
    }
    auto failedOutcome = cancelRunner.lastOutcome();
    check(failedOutcome.state == "failed"
        && failedOutcome.reason == "AGENT_CANCELLED"
        && failedOutcome.effectCertainty == EFFECT_UNKNOWN,
        "err03 execution state, reason and effect certainty stay distinct");

    auto successRunner = new Runner(candidateOptions(
        new TestModel([Message.assistant("ok")])));
    successRunner.run(Session("err03c"), "go");
    auto successOutcome = successRunner.lastOutcome();
    check(successOutcome.state == "completed"
        && successOutcome.reason == ""
        && successOutcome.effectCertainty == EFFECT_COMMITTED,
        "err03 committed outcome recorded explicitly");
}

void testObs01BoundedMetricLabels() {
    auto metrics = new Metrics();
    foreach (index; 0 .. 2) {
        auto options = candidateOptions(
            new ExecFailingModel(new Exception("metric failure")));
        options.metrics = metrics;
        try {
            (new Runner(options)).run(Session("obs" ~ index.to!string), "go");
        } catch (Exception) {
        }
    }
    check(metrics.seriesCount() == 1,
        "obs01 unique run ids do not create metric series");
    check(metrics.countFor("AGENT_MODEL_FAILED", "model", "model.generate") == 2,
        "obs01 bounded classification counts both runs");
    check(Metrics.isBoundedField("code")
        && Metrics.isBoundedField("category")
        && Metrics.isBoundedField("operation"),
        "obs01 bounded labels accepted");
    check(!Metrics.isBoundedField("run.id")
        && !Metrics.isBoundedField("message")
        && !Metrics.isBoundedField("tool")
        && !Metrics.isBoundedField("url"),
        "obs01 unbounded labels rejected");
}

private bool acceptsDemo(string identifier) {
    return identifier == "acme.demo.v1";
}

private void expectPortable(string text, bool function(string) known,
        PortableStatus status, string code) {
    PortableReport report;
    const got = validate(text, known, report);
    assert(got == status, code);
    assert(report.code == code, report.code);
}

private void testPortableConfig() {
    const valid = `{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}`;
    const loaded = load(valid, null);
    assert(loaded.status == PortableStatus.ok);
    assert(loaded.config.modelId == "openai:gpt-5");
    assert(loaded.config.logLevel == "info");
    assert(loaded.config.profileMode == "react");
    assert(allowsTool(loaded.config, "catalog.lookup"));
    assert(!allowsTool(loaded.config, "catalog.delete"));

    const extensionConfig = `{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}`;
    PortableReport report;
    assert(validate(extensionConfig, &acceptsDemo, report) == PortableStatus.ok);
    expectPortable(extensionConfig, null, PortableStatus.invalidSemantics, "INVALID_SEMANTICS");

    expectPortable(`{"localId":"a"}x`, null, PortableStatus.invalidJson, "INVALID_JSON");
    expectPortable(`{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}`,
        null, PortableStatus.invalidJson, "INVALID_JSON");
    expectPortable(`{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}`,
        null, PortableStatus.invalidSchema, "INVALID_SCHEMA");
    expectPortable(`{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}`,
        null, PortableStatus.invalidSchema, "INVALID_SCHEMA");
    expectPortable(`{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}`,
        null, PortableStatus.invalidSchema, "INVALID_SCHEMA");
    expectPortable(`{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}`,
        null, PortableStatus.invalidSemantics, "INVALID_SEMANTICS");
    expectPortable(`{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}`,
        &acceptsDemo, PortableStatus.invalidSchema, "INVALID_SCHEMA");
}

class DeadlineProbeModel : Model {
    long remaining = -2;
    bool owned;
    bool delay;

    Response generate(Request request) {
        if (auto value = remainingMillis()) {
            remaining = value.get;
        } else {
            remaining = -1;
        }
        owned = deadlineOwned();
        if (delay) Thread.sleep(60.msecs);
        return Response(Message.assistant("done"));
    }
}

class FailingOutcomeLedger : OutcomeLedger {
    int calls = 0;

    void recordOutcome(OutcomeRecord record) {
        calls++;
        throw new Exception("ledger down");
    }
}

void testExecutionDeadlineOutcome() {
    auto ledger = new MemoryOutcomeLedger();
    auto probeModel = new DeadlineProbeModel();
    auto probeOptions = candidateOptions(probeModel);
    probeOptions.deadlineMs = 1000;
    probeOptions.outcomeLedger = ledger;
    auto probeResult = (new Runner(probeOptions)).run(
        Session("deadline-success"), "go");
    check(probeResult.output == "done", "deadline success output");
    check(probeModel.remaining > 0 && probeModel.owned,
        "deadline propagated to model");
    check(!deadlineActive() && !deadlineExpired() && !deadlineOwned(),
        "deadline context cleared after run");
    auto probeRecords = ledger.allRecords();
    check(probeRecords.length == 1
        && probeRecords[0].state == "succeeded"
        && probeRecords[0].reason == "OK"
        && probeRecords[0].effectCertainty == EFFECT_UNKNOWN
        && !probeRecords[0].retryAuthorized,
        "success outcome recorded");

    auto expiredLedger = new MemoryOutcomeLedger();
    auto expiredModel = new DeadlineProbeModel();
    expiredModel.delay = true;
    auto expiredOptions = candidateOptions(expiredModel);
    expiredOptions.deadlineMs = 15;
    expiredOptions.outcomeLedger = expiredLedger;
    CandidateError deadlineError;
    try {
        (new Runner(expiredOptions)).run(Session("deadline-expired"), "go");
    } catch (CandidateError error) {
        deadlineError = error;
    }
    check(deadlineError !is null
        && deadlineError.code == "AGENT_DEADLINE_EXCEEDED"
        && deadlineError.category == "lifecycle"
        && deadlineError.operation == "run.execute",
        "expired deadline classified");
    check(!deadlineActive() && !deadlineExpired(),
        "expired deadline context cleared");
    auto expiredRecords = expiredLedger.allRecords();
    check(expiredRecords.length == 1
        && expiredRecords[0].state == "failed"
        && expiredRecords[0].reason == "AGENT_DEADLINE_EXCEEDED",
        "expired deadline outcome recorded");

    auto rejectedOptions = candidateOptions(new DeadlineProbeModel());
    rejectedOptions.deadlineMs = 0;
    CandidateError rejected;
    try {
        (new Runner(rejectedOptions)).run(Session("deadline-rejected"), "go");
    } catch (CandidateError error) {
        rejected = error;
    }
    check(rejected !is null && rejected.code == "AGENT_DEADLINE_EXCEEDED",
        "non-positive deadline rejected");

    auto cancellation = new Cancellation();
    auto cancelLedger = new MemoryOutcomeLedger();
    auto cancelOptions = candidateOptions(new ExecCancelModel(cancellation));
    cancelOptions.cancellation = cancellation;
    cancelOptions.outcomeLedger = cancelLedger;
    CandidateError cancelled;
    try {
        (new Runner(cancelOptions)).run(Session("deadline-cancel"), "go");
    } catch (CandidateError error) {
        cancelled = error;
    }
    check(cancelled !is null && cancelled.code == "AGENT_CANCELLED",
        "cancellation code preserved");
    auto cancelRecords = cancelLedger.allRecords();
    check(cancelRecords.length == 1
        && cancelRecords[0].state == "cancelled"
        && cancelRecords[0].reason == "AGENT_CANCELLED",
        "cancellation outcome recorded");

    auto failingLedger = new FailingOutcomeLedger();
    auto ledgerFailureOptions = candidateOptions(
        new ExecFailingModel(new Exception("model down")));
    ledgerFailureOptions.outcomeLedger = failingLedger;
    CandidateError ledgerFailure;
    try {
        (new Runner(ledgerFailureOptions)).run(Session("ledger-failure"), "go");
    } catch (CandidateError error) {
        ledgerFailure = error;
    }
    check(ledgerFailure !is null && ledgerFailure.code == "AGENT_MODEL_FAILED",
        "ledger failure preserves primary error");
    check(failingLedger.calls == 1, "ledger invoked once");
    auto ledgerSecondaries = secondaryErrors(ledgerFailure);
    check(ledgerSecondaries.length == 1
        && ledgerSecondaries[0].msg == "ledger down",
        "ledger failure retained as secondary");

    auto cleanupOptions = candidateOptions(
        new ExecFailingModel(new Exception("model down")));
    cleanupOptions.onCleanup = delegate void(string runId, Throwable error) {
        throw new Exception("cleanup failed");
    };
    CandidateError cleanupFailure;
    try {
        (new Runner(cleanupOptions)).run(Session("cleanup-secondary"), "go");
    } catch (CandidateError error) {
        cleanupFailure = error;
    }
    check(cleanupFailure !is null
        && cleanupFailure.code == "AGENT_MODEL_FAILED",
        "cleanup failure preserves primary error");
    auto cleanupSecondaries = secondaryErrors(cleanupFailure);
    check(cleanupSecondaries.length == 1
        && cleanupSecondaries[0].msg == "cleanup failed",
        "after-run failure retained as secondary");

    auto validated = new MemoryOutcomeLedger();
    OutcomeRecord valid;
    valid.runId = "run-1";
    valid.sessionId = "s1";
    valid.state = "succeeded";
    valid.reason = "OK";
    valid.effectCertainty = EFFECT_UNKNOWN;
    valid.retryAuthorized = false;
    validated.recordOutcome(valid);
    check(validated.loadOutcome("run-1").state == "succeeded",
        "outcome loaded by run id");
    OutcomeRecord committed;
    committed.runId = "run-1";
    committed.sessionId = "s1";
    committed.state = "failed";
    committed.reason = "AGENT_DEADLINE_EXCEEDED";
    committed.effectCertainty = EFFECT_COMMITTED;
    committed.retryAuthorized = true;
    validated.recordOutcome(committed);
    check(validated.allRecords().length == 1
        && validated.allRecords()[0].effectCertainty == EFFECT_COMMITTED
        && validated.allRecords()[0].retryAuthorized,
        "outcome replacement retains committed evidence");
    OutcomeRecord noEffect;
    noEffect.runId = "run-2";
    noEffect.sessionId = "s1";
    noEffect.state = "cancelled";
    noEffect.reason = "AGENT_CANCELLED";
    noEffect.effectCertainty = EFFECT_NO_EFFECT;
    noEffect.retryAuthorized = true;
    validated.recordOutcome(noEffect);
    check(validated.allRecords().length == 2,
        "multiple outcomes retained in order");

    void checkInvalid(OutcomeRecord record, string message) {
        bool rejected = false;
        try {
            validated.recordOutcome(record);
        } catch (CandidateError error) {
            rejected = error.code == "AGENT_INVALID_OPTIONS";
        }
        check(rejected, message);
    }
    OutcomeRecord invalidRun = valid;
    invalidRun.runId = "";
    checkInvalid(invalidRun, "empty outcome run id rejected");
    OutcomeRecord invalidState = valid;
    invalidState.state = "completed";
    checkInvalid(invalidState, "invalid outcome state rejected");
    OutcomeRecord invalidReason = valid;
    invalidReason.reason = "";
    checkInvalid(invalidReason, "empty outcome reason rejected");
    OutcomeRecord invalidRetry = valid;
    invalidRetry.retryAuthorized = true;
    checkInvalid(invalidRetry, "unknown effect cannot authorize retry");
}

class CorrelationCaptureTool : Tool {
    ExecutionCorrelation[] seen;
    string getName() { return "echo"; }
    string getDescription() { return "echo"; }
    JSONValue invoke(JSONValue arguments) {
        seen ~= currentCorrelation();
        return arguments;
    }
}

class CorrelationAgentModel : Model {
    ExecutionCorrelation seen;
    ExecutionCorrelation after;
    Agent child;
    bool callTool;
    bool fail;
    bool runFirst;
    long step;

    Response generate(Request request) {
        seen = currentCorrelation();
        if (seen is null) throw new Exception("missing correlation");
        if (fail) throw new Exception("correlation model failed");
        if (callTool && !runFirst) {
            runFirst = true;
            return Response(Message.assistant("", [
                ToolCall("c1", "echo", parse(`{"text":"hi"}`))]));
        }
        if (child !is null) {
            try {
                child.run(Session("child-session"), "child");
            } catch (Exception) {
            }
            after = currentCorrelation();
        }
        return Response(Message.assistant("done"));
    }
}

class CorrelationThreadModel : Model {
    ExecutionCorrelation seen;
    shared(int)* ready;
    string observedSession;

    Response generate(Request request) {
        seen = currentCorrelation();
        if (seen is null) throw new Exception("missing thread correlation");
        atomicOp!"+="(*ready, 1);
        while (atomicLoad(*ready) < 2) {
            Thread.sleep(1.msecs);
        }
        observedSession = seen.sessionId;
        return Response(Message.assistant("done"));
    }
}

void testExecutionCorrelation() {
    check(currentCorrelation() is null, "correlation absent before run");
    auto tool = new CorrelationCaptureTool();
    auto registry = new Registry();
    registry.register(tool);
    auto model = new CorrelationAgentModel();
    model.callTool = true;
    ExecutionCorrelation[] policySeen;
    ExecutionCorrelation[] middlewareSeen;
    auto options = new AgentOptions(model);
    options.tools = registry;
    options.allowedTools = ["echo"];
    options.policy = delegate Decision(Action action) {
        policySeen ~= currentCorrelation();
        return Decision(true, "ok");
    };
    options.beforeToolMiddleware = [
        delegate void(ToolCall call, string runId, string sessionId) {
            middlewareSeen ~= currentCorrelation();
        },
    ];
    auto result = (new Agent(options)).run(Session("s1"), "go");
    check(currentCorrelation() is null, "correlation absent after run");
    check(model.seen !is null && tool.seen.length == 1
        && policySeen.length > 0 && middlewareSeen.length == 1,
        "correlation observed across callbacks");
    check(model.seen.runId == result.runId
        && model.seen.rootRunId == result.runId
        && model.seen.parentRunId == ""
        && model.seen.sessionId == "s1",
        "correlation root identity");
    foreach (seen; tool.seen) {
        check(seen.runId == result.runId && seen.rootRunId == result.runId
            && seen.parentRunId == "" && seen.sessionId == "s1",
            "tool correlation");
    }
    foreach (seen; policySeen) {
        check(seen !is null && seen.runId == result.runId
            && seen.rootRunId == result.runId && seen.parentRunId == ""
            && seen.sessionId == "s1", "policy correlation");
    }
    foreach (seen; middlewareSeen) {
        check(seen !is null && seen.runId == result.runId
            && seen.rootRunId == result.runId && seen.parentRunId == ""
            && seen.sessionId == "s1", "middleware correlation");
    }

    auto childModel = new CorrelationAgentModel();
    auto childOptions = new AgentOptions(childModel);
    auto child = new Agent(childOptions);
    auto parentModel = new CorrelationAgentModel();
    parentModel.child = child;
    auto parentOptions = new AgentOptions(parentModel);
    auto parentResult = (new Agent(parentOptions)).run(
        Session("parent-session"), "go");
    check(parentModel.seen !is null && parentModel.after !is null
        && childModel.seen !is null, "nested correlations observed");
    check(parentModel.seen.runId == parentResult.runId
        && parentModel.seen.rootRunId == parentResult.runId
        && parentModel.seen.parentRunId == ""
        && parentModel.seen.sessionId == "parent-session",
        "parent correlation identity");
    check(parentModel.after.runId == parentModel.seen.runId
        && parentModel.after.rootRunId == parentModel.seen.rootRunId
        && parentModel.after.parentRunId == ""
        && parentModel.after.sessionId == "parent-session",
        "parent correlation restored after nested");
    check(childModel.seen.runId != parentResult.runId
        && childModel.seen.runId.length > 0
        && childModel.seen.rootRunId == parentResult.runId
        && childModel.seen.parentRunId == parentResult.runId
        && childModel.seen.sessionId == "child-session",
        "child correlation linkage");
    check(currentCorrelation() is null,
        "correlation absent after nested run");

    auto failingModel = new CorrelationAgentModel();
    failingModel.fail = true;
    auto failingOptions = new AgentOptions(failingModel);
    bool failed = false;
    try {
        (new Agent(failingOptions)).run(Session("fail-session"), "go");
    } catch (Exception) {
        failed = true;
    }
    check(failed && currentCorrelation() is null,
        "correlation restored after model error");

    auto denyChildModel = new CorrelationAgentModel();
    auto denyChildOptions = new AgentOptions(denyChildModel);
    denyChildOptions.policy = delegate Decision(Action action) {
        return Decision(false, "denied");
    };
    auto denyChild = new Agent(denyChildOptions);
    auto denyParentModel = new CorrelationAgentModel();
    denyParentModel.child = denyChild;
    auto denyParentResult = (new Agent(new AgentOptions(denyParentModel))).run(
        Session("deny-parent"), "go");
    check(denyParentModel.after !is null
        && denyParentModel.after.runId == denyParentResult.runId
        && denyParentModel.after.parentRunId == "",
        "parent correlation restored after nested error");

    shared int ready = 0;
    auto firstModel = new CorrelationThreadModel();
    firstModel.ready = &ready;
    auto secondModel = new CorrelationThreadModel();
    secondModel.ready = &ready;
    RunResult firstResult;
    RunResult secondResult;
    Exception firstError;
    Exception secondError;
    auto firstThread = new Thread(delegate void() {
        try {
            firstResult = (new Agent(new AgentOptions(firstModel))).run(
                Session("a"), "go");
        } catch (Exception error) {
            firstError = error;
        }
    });
    auto secondThread = new Thread(delegate void() {
        try {
            secondResult = (new Agent(new AgentOptions(secondModel))).run(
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
        "concurrent correlation runs completed");
    check(firstResult.runId != secondResult.runId,
        "concurrent correlation run ids distinct");
    check(firstModel.seen !is null && secondModel.seen !is null
        && firstModel.seen.runId == firstResult.runId
        && firstModel.observedSession == "a"
        && firstModel.seen.rootRunId == firstResult.runId
        && secondModel.seen.runId == secondResult.runId
        && secondModel.observedSession == "b"
        && secondModel.seen.rootRunId == secondResult.runId,
        "concurrent correlation isolated");
}

void main() {
    auto call = parseToolCall(`{"name":"echo","input":{"text":"hi"}}`);
    check(call !is null && call.name == "echo" && call.input.object["text"].str == "hi", "toolcall");
    check(stripMarkup(`hello<tool_call name="echo">{"text":"hi"}</tool_call>world`) == "helloworld",
        "toolcall strip");

    auto schema = parse(`{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}`);
    check(validate(schema, parse("{}")).length == 1, "jsonschema");
    auto untypedEnum = parse(`{"enum":["a",null,{"x":1},[1]]}`);
    check(validate(untypedEnum, parse(`"a"`)).length == 0, "schema untyped enum string");
    check(validate(untypedEnum, parse(`null`)).length == 0, "schema untyped enum null");
    check(validate(untypedEnum, parse(`{"x":1.0}`)).length == 0, "schema untyped enum object");
    check(validate(untypedEnum, parse(`[1.0]`)).length == 0, "schema untyped enum array");
    check(validate(untypedEnum, parse(`"b"`)).length == 1, "schema untyped enum reject");
    check(validate(parse(`{"enum":[]}`), parse(`"b"`)).length == 0, "schema empty enum");
    check(validate(parse(`{"type":"number","enum":[1]}`), parse(`1.0`)).length == 0, "schema numeric enum");
    check(validate(parse(`{"type":"number","enum":[1]}`), parse(`true`)).length == 1, "schema bool enum reject");
    check(validate(parse(`{"type":"object","enum":[{"x":1}]}`), parse(`{"x":1.0}`)).length == 0, "schema object enum");
    check(validate(parse(`{"type":"number","minimum":1.5}`), parse(`1`)).length == 1, "schema fractional minimum");
    check(validate(parse(`{"type":"string","pattern":"("}`), parse(`"x"`)).length == 1, "schema invalid pattern");

    auto manifest = parseManifest(`{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0","kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},"protocol":"jsonrpc-2","capabilities":[],"permissions":{},"limits":{},"health":{},"isolation":"process"}`);
    check(manifest.id == "com.example.echo", "plugin");

    auto store = new MemoryStore();
    store.put("s1", new MemoryRecord("m1", "event", "Alpha", "2026-01-01T00:00:00Z"));
    store.put("s1", new MemoryRecord("m2", "event", "ALPHABET", "2026-01-02T00:00:00Z"));
    auto records = store.search("s1", "alpha", 10);
    check(records.length == 2 && records[0].id == "m2", "memory");

    auto allowlist = new CheckpointAllowlist();
    allowlist.register("spec.payload");
    auto data = allowlist.marshal("spec.payload", parse(`{"value":"x"}`));
    check(equals(allowlist.unmarshal(data), parse(`{"value":"x"}`)), "checkpoint");

    auto checker = new PathChecker([PathGrant("root", "readwrite")]);
    check(checker.check("root/a.txt", "read").allowed, "policy allow");
    check(!checker.check("root-evil/x.txt", "read").allowed, "policy sibling");
    bool emptyRejected = false;
    try {
        new PathChecker([PathGrant("", "read")]);
    } catch (PraxoError error) {
        emptyRejected = error.code == "POLICY_ERROR";
    }
    check(emptyRejected, "policy empty root");
    auto currentChecker = new PathChecker([PathGrant(".", "readwrite")]);
    check(currentChecker.check("inside-nonexistent", "read").allowed,
        "policy current directory descendant");
    check(!currentChecker.check("/outside", "read").allowed,
        "policy current directory absolute target");
    check(!currentChecker.check("../outside", "read").allowed,
        "policy current directory parent target");
    version (Posix) {
        auto rootChecker = new PathChecker([PathGrant("/", "read")]);
        check(rootChecker.check("/outside", "read").allowed,
            "policy root descendant");
    }
    runPolicyLinkTests();

    Message[] messages = [Message.text(SYSTEM, "sys")];
    foreach (index; 0 .. 10) messages ~= Message.text(USER, "message " ~ index.to!string);
    check(estimateTokens(messages) == 64, "context estimate");
    auto result = compact(ContextBudget(30, 2), messages);
    check(result.ok && estimateTokens(result.messages) == 25, "context compact");

    auto piiRedactor = new PiiRedactor();
    check(piiRedactor.redact("email a@b.com") == "email [REDACTED:email]", "pii");
    auto piiCapture = new TestSink();
    auto piiSink = new PiiRedactedSink(piiCapture, piiRedactor);
    auto piiEvent = Event("tool", "s1", "r1",
        parse(`{"email":"a@b.com","nested":{"note":"ssn 123-45-6789"}}`));
    piiSink.emit(piiEvent);
    check(getString(piiEvent.data, "email") == "a@b.com", "pii sink original unchanged");
    check(piiCapture.events.length == 1, "pii sink delivered");
    auto delivered = piiCapture.events[0];
    check(getString(delivered.data, "email") == "[REDACTED:email]", "pii sink email");
    check(getString(get(delivered.data, "nested"), "note") == "ssn [REDACTED:ssn]",
        "pii sink nested");
    check(delivered.type == "tool" && delivered.sessionId == "s1"
        && delivered.runId == "r1", "pii sink metadata");
    JSONValue deepData = parse(`{"value":"a@b.com"}`);
    foreach (_; 0 .. 33) {
        JSONValue[string] wrapper;
        wrapper["nested"] = deepData;
        deepData = JSONValue(wrapper);
    }
    JSONValue[] manyItems;
    foreach (_; 0 .. 4096) manyItems ~= JSONValue("x");
    JSONValue[string] manyRoot;
    manyRoot["items"] = JSONValue(manyItems);
    auto largeChars = new char[]((1 << 20) + 1);
    largeChars[] = 'x';
    JSONValue[string] largeRoot;
    largeRoot["value"] = JSONValue(largeChars.idup);
    JSONValue[] boundedCases = [
        JSONValue(largeRoot), JSONValue(manyRoot), deepData
    ];
    foreach (boundedData; boundedCases) {
        auto boundedCapture = new TestSink();
        auto boundedSink = new PiiRedactedSink(boundedCapture, piiRedactor);
        string boundedCode = "";
        try {
            boundedSink.emit(Event("tool", "s1", "r1", boundedData));
        } catch (PraxoError error) {
            boundedCode = error.code;
        }
        check(boundedCode == "POLICY_ERROR", "pii sink bounded rejection");
        check(boundedCapture.events.length == 0, "pii sink fails closed");
    }

    auto registry = new Registry();
    size_t invocations = 0;
    registry.register(new class Tool {
        string getName() { return "echo"; }
        string getDescription() { return "Echo"; }
        JSONValue invoke(JSONValue arguments) { invocations++; return arguments; }
    });
    auto sink = new TestSink();
    auto options = new AgentOptions(new TestModel([
        Message.assistant("", [ToolCall("c1", "echo", parse(`{"text":"hi"}`))]),
        Message.assistant("done"),
    ]));
    options.tools = registry;
    options.events = sink;
    auto runResult = runAgent(options, Session("s1"), "go");
    check(runResult.output == "done" && runResult.steps == 2 && invocations == 1, "agent loop");
    check(sink.types == ["run.started", "tool.call", "run.completed"], "agent events");

    auto streamRegistry = new Registry();
    size_t streamToolCalls = 0;
    streamRegistry.register(new class Tool {
        string getName() { return "echo"; }
        string getDescription() { return "Echo"; }
        JSONValue invoke(JSONValue arguments) {
            streamToolCalls++;
            return parse(`{"echoed":"hi"}`);
        }
    });
    auto streamOptions = new AgentOptions(new TestModel([
        Message.assistant("", [ToolCall("c1", "echo", parse(`{"value":"hi"}`))]),
        Message.assistant("final"),
    ]));
    streamOptions.tools = streamRegistry;
    StreamPart[] streamParts;
    streamOptions.onStream = delegate void(StreamPart part) {
        streamParts ~= part;
    };
    auto streamResult = runAgent(streamOptions, Session("stream-s1"), "go");
    check(streamResult.output == "final" && streamToolCalls == 1,
        "legacy stream run result");
    string[] legacyKinds;
    foreach (part; streamParts) {
        legacyKinds ~= part.kind;
        check(part.runId.length > 0 && part.sessionId == "stream-s1"
            && part.at.length > 0, "legacy stream identity");
    }
    check(legacyKinds == ["values", "messages", "tasks", "tasks", "updates",
        "messages", "checkpoint"], "legacy stream kind sequence");
    check(getString(streamParts[0].data, "prompt") == "go"
        && getInt(streamParts[0].data, "messages") == 1,
        "legacy stream values data");
    check(getString(streamParts[1].data, "content") == "",
        "legacy stream first message data");
    check(getString(streamParts[2].data, "status") == "start"
        && getString(streamParts[2].data, "name") == "echo"
        && getString(get(streamParts[2].data, "arguments"), "value") == "hi",
        "legacy stream task start data");
    check(getString(streamParts[3].data, "status") == "end"
        && getString(streamParts[3].data, "name") == "echo"
        && getString(get(streamParts[3].data, "result"), "echoed") == "hi",
        "legacy stream task end data");
    check(getInt(streamParts[4].data, "messages") == 3
        && getString(streamParts[4].data, "tool") == "echo",
        "legacy stream updates data");
    check(getString(streamParts[5].data, "content") == "final",
        "legacy stream final message data");
    check(getString(streamParts[6].data, "output") == "final"
        && getInt(streamParts[6].data, "steps") == 2
        && getString(streamParts[6].data, "runId") == streamResult.runId,
        "legacy stream checkpoint data");

    auto failingStreamOptions = new AgentOptions(
        new TestModel([Message.assistant("done")]));
    failingStreamOptions.onStream = delegate void(StreamPart part) {
        throw new Exception("legacy stream down");
    };
    bool legacyStreamFailed = false;
    try {
        runAgent(failingStreamOptions, Session("stream-fail"), "go");
    } catch (Exception error) {
        auto praxo = cast(PraxoError) error;
        legacyStreamFailed = error.msg == "legacy stream down" && praxo is null;
    }
    check(legacyStreamFailed, "legacy stream callback error propagates");

    auto startupSink = new FailingSink();
    auto startupOptions = new AgentOptions(new TestModel([Message.assistant("done")]));
    startupOptions.events = startupSink;
    bool startupFailed = false;
    try {
        runAgent(startupOptions, Session("s1"), "go");
    } catch (PraxoError error) {
        startupFailed = error.code == "SINK_FAILED";
    }
    check(startupFailed, "startup event failure");
    check(startupSink.types == ["run.started", "run.failed"],
        "startup event failure events");

    auto defaultGuards = new AgentOptions(new TestModel([Message.assistant("done")]));
    check(!defaultGuards.requirePolicy && !defaultGuards.requireToolScope,
        "safe-default guards off by default");
    check(runAgent(defaultGuards, Session("s1"), "go").output == "done",
        "defaults preserve behavior");

    bool policyGuard = false;
    try {
        auto required = new AgentOptions(new TestModel([Message.assistant("done")]));
        required.requirePolicy = true;
        new Agent(required);
    } catch (PraxoError error) {
        policyGuard = error.code == "AGENT_INVALID_OPTIONS";
    }
    check(policyGuard, "require policy rejects missing policy");

    auto satisfiedPolicy = new AgentOptions(new TestModel([Message.assistant("done")]));
    satisfiedPolicy.requirePolicy = true;
    satisfiedPolicy.policy = delegate Decision(Action action) {
        return Decision(true, "ok");
    };
    check(runAgent(satisfiedPolicy, Session("s1"), "go").output == "done",
        "require policy accepts configured policy");

    bool scopeGuard = false;
    try {
        auto required = new AgentOptions(new TestModel([Message.assistant("done")]));
        required.requireToolScope = true;
        new Agent(required);
    } catch (PraxoError error) {
        scopeGuard = error.code == "AGENT_INVALID_OPTIONS";
    }
    check(scopeGuard, "require tool scope rejects empty allowed tools");

    auto satisfiedScope = new AgentOptions(new TestModel([Message.assistant("done")]));
    satisfiedScope.requireToolScope = true;
    satisfiedScope.allowedTools = ["echo"];
    check(runAgent(satisfiedScope, Session("s1"), "go").output == "done",
        "require tool scope accepts allowed tools");

    auto specRegistry = new Registry();
    auto specSchema = parse(`{"type":"object","required":["value"]}`);
    specRegistry.register(new FuncTool("custom", "Custom",
        delegate JSONValue(JSONValue arguments) { return arguments; },
        specSchema, "read"));
    auto customSpecs = specRegistry.specs();
    check(customSpecs.length == 1 && customSpecs[0].name == "custom"
        && customSpecs[0].risk == "read"
        && customSpecs[0].parameters.type == JSONType.object,
        "tool spec provider metadata");
    auto plainRegistry = new Registry();
    plainRegistry.register(new ExecRecordingTool("plain"));
    auto plainSpecs = plainRegistry.specs();
    check(plainSpecs.length == 1 && plainSpecs[0].name == "plain"
        && plainSpecs[0].risk is null
        && plainSpecs[0].parameters.type != JSONType.object,
        "tool spec provider fallback");
    auto specModel = new ExecHistoryModel([Message.assistant("done")]);
    auto specOptions = new AgentOptions(specModel);
    specOptions.tools = specRegistry;
    check(runAgent(specOptions, Session("spec"), "go").output == "done"
        && specModel.requests.length == 1
        && specModel.requests[0].tools.length == 1
        && specModel.requests[0].tools[0].risk == "read"
        && specModel.requests[0].tools[0].parameters.type == JSONType.object,
        "tool spec provider advertised");

    runCandidateTests();
    runHitlTests();
    runKelivelaTests();
    runCurlTransportTests();
    testPortableConfig();
    runPortableSharedConfigTests();
    runSpec04All();

    testExec01EffectiveCallHistory();
    testExec02SharedModelMiddlewareOrdering();
    testExec03BatchOutcomeObservation();
    testExec04CancellationSingleTerminal();
    testExec04CancellationStreamProjection();
    testExec05PrimaryErrorPrecedence();
    testExec06CompletionDeliveryFailure();
    testErr03EffectCertaintyDistinct();
    testObs01BoundedMetricLabels();
    testExecutionDeadlineOutcome();
    testExecutionCorrelation();

    string providerPath = "";
    JSONValue providerPayload = JSONValue.init;
    ProviderTransport openaiTransport = delegate JSONValue(string path, JSONValue payload) {
        providerPath = path;
        providerPayload = payload;
        return parse(`{"choices":[{"message":{"content":"hello","tool_calls":[{"id":"c1","function":{"name":"echo","arguments":"{\"text\":\"hi\"}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":3,"completion_tokens":4}}`);
    };
    auto openai = new OpenAICompatibleModel(
        "http://example.test/v1", "test-model", "k", openaiTransport);
    Request providerRequest;
    providerRequest.messages = [Message.text(SYSTEM, "be brief"), Message.text(USER, "hi")];
    providerRequest.tools = [ToolSpec("echo", "Echo", parse(`{"type":"object"}`))];
    auto openaiResponse = openai.generate(providerRequest);
    check(providerPath == "/chat/completions", "openai path");
    check(getString(providerPayload, "model") == "test-model", "openai model");
    check(openaiResponse.message.content == "hello", "openai content");
    check(openaiResponse.message.toolCalls[0].arguments.object["text"].str == "hi",
        "openai arguments");

    ProviderStreamTransport streamTransport = delegate string(string path, JSONValue payload) {
        providerPath = path;
        providerPayload = payload;
        return "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n"
            ~ "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n"
            ~ "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call-1\",\"function\":{\"name\":\"ec\",\"arguments\":\"{\\\"text\\\":\"}}]}}]}\n\n"
            ~ "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}],\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}\n\n"
            ~ "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n"
            ~ "data: [DONE]\n\n";
    };
    auto streamModel = new OpenAICompatibleModel(
        "http://example.test/v1", "test-model", "k", openaiTransport, streamTransport);
    string[] streamDeltas;
    auto streamResponse = streamModel.generateStream(providerRequest,
        delegate void(string delta) { streamDeltas ~= delta; });
    check(providerPath == "/chat/completions", "openai stream path");
    check(getBool(providerPayload, "stream"), "openai stream flag");
    check(streamDeltas == ["he", "llo"], "openai stream deltas");
    check(streamResponse.message.content == "hello", "openai stream content");
    check(streamResponse.message.toolCalls[0].id == "call-1", "openai stream call id");
    check(streamResponse.message.toolCalls[0].name == "echo", "openai stream call name");
    check(streamResponse.message.toolCalls[0].arguments.object["text"].str == "hi",
        "openai stream arguments");
    check(streamResponse.usage.inputTokens == 4 && streamResponse.usage.outputTokens == 2,
        "openai stream usage");

    ProviderTransport anthropicTransport = delegate JSONValue(string path, JSONValue payload) {
        check(path == "/v1/messages", "anthropic path");
        providerPayload = payload;
        return parse(`{"content":[{"type":"text","text":"hello"},{"type":"tool_use","id":"tool-1","name":"echo","input":{"text":"hi"}}],"stop_reason":"end_turn","usage":{"input_tokens":3,"output_tokens":4,"cache_read_input_tokens":2}}`);
    };
    auto anthropic = new AnthropicModel(
        "claude-test", "ak", "http://example.test", "2023-06-01", 1024,
        anthropicTransport);
    auto anthropicResponse = anthropic.generate(providerRequest);
    check(getString(providerPayload, "system") == "be brief", "anthropic system");
    check(anthropicResponse.message.content == "hello", "anthropic content");
    check(anthropicResponse.message.toolCalls[0].arguments.object["text"].str == "hi",
        "anthropic arguments");

    JSONValue[] anthropicEvents = [
        parse(`{"type":"message_start","message":{"usage":{"input_tokens":4,"cache_read_input_tokens":1}}}`),
        parse(`{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}`),
        parse(`{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"he"}}`),
        parse(`{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"llo"}}`),
        parse(`{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"call-1","name":"echo","input":{}}}`),
        parse(`{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"text\":"}}`),
        parse(`{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"hi\"}"}}`),
        parse(`{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":2}}`),
        parse(`{"type":"message_stop"}`),
    ];
    string anthropicStreamText;
    foreach (event; anthropicEvents) {
        anthropicStreamText ~= "data: " ~ stringify(event) ~ "\n\n";
    }
    ProviderStreamTransport anthropicStreamTransport =
        delegate string(string path, JSONValue payload) {
            check(path == "/v1/messages", "anthropic stream path");
            check(getBool(payload, "stream"), "anthropic stream flag");
            return anthropicStreamText;
        };
    auto anthropicStream = new AnthropicModel(
        "claude-test", "ak", "http://example.test", "2023-06-01", 1024,
        null, anthropicStreamTransport);
    string[] anthropicDeltas;
    auto anthropicStreamResponse = anthropicStream.generateStream(
        providerRequest,
        delegate void(string delta) { anthropicDeltas ~= delta; });
    check(anthropicDeltas == ["he", "llo"], "anthropic stream deltas");
    check(anthropicStreamResponse.message.content == "hello",
        "anthropic stream content");
    check(anthropicStreamResponse.message.toolCalls[0].id == "call-1",
        "anthropic stream call id");
    check(anthropicStreamResponse.message.toolCalls[0].name == "echo",
        "anthropic stream call name");
    check(anthropicStreamResponse.message.toolCalls[0].arguments.object["text"].str == "hi",
        "anthropic stream arguments");
    check(anthropicStreamResponse.usage.inputTokens == 4
        && anthropicStreamResponse.usage.outputTokens == 2,
        "anthropic stream usage");
    check(anthropicStreamResponse.usage.cachedTokens == 1,
        "anthropic stream cached");
    check(anthropicStreamResponse.finishReason == "tool_use",
        "anthropic stream finish");

    ProviderTransport geminiTransport = delegate JSONValue(string path, JSONValue payload) {
        check(path.length >= 16 && path[$ - 16 .. $] == ":generateContent",
            "gemini path");
        providerPayload = payload;
        return parse(`{"candidates":[{"content":{"parts":[{"text":"hello"},{"functionCall":{"name":"echo","args":{"text":"hi"}}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":3,"candidatesTokenCount":4}}`);
    };
    auto gemini = new GeminiModel(
        "gemini-test", "gk", "http://example.test", 0, geminiTransport);
    auto geminiResponse = gemini.generate(providerRequest);
    check(get(providerPayload, "system_instruction").type == JSONType.object,
        "gemini system");
    check(geminiResponse.message.content == "hello", "gemini content");
    check(geminiResponse.message.toolCalls[0].name == "echo", "gemini call name");

    ProviderStreamTransport geminiStream = delegate string(string path, JSONValue payload) {
        check(path.length >= 30 && path[$ - 30 .. $] == ":streamGenerateContent?alt=sse",
            "gemini stream path");
        providerPayload = payload;
        return `data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}`
            ~ "\n\n"
            ~ `data: {"candidates":[{"content":{"parts":[{"text":"llo"},{"functionCall":{"name":"echo","args":{"text":"hi"}}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":4,"candidatesTokenCount":2}}`;
    };
    auto geminiStreamModel = new GeminiModel(
        "gemini-test", "gk", "http://example.test", 0, null, geminiStream);
    string geminiDeltas;
    auto geminiStreamResponse = geminiStreamModel.generateStream(providerRequest,
        delegate void(string delta) { geminiDeltas ~= delta; });
    check(geminiDeltas == "hello", "gemini stream deltas");
    check(geminiStreamResponse.message.content == "hello",
        "gemini stream content");
    check(geminiStreamResponse.message.toolCalls[0].name == "echo",
        "gemini stream call");
    check(geminiStreamResponse.usage.inputTokens == 4, "gemini stream input");
    check(geminiStreamResponse.usage.outputTokens == 2, "gemini stream output");
    check(geminiStreamResponse.finishReason == "STOP", "gemini stream finish");

    ProviderStreamTransport geminiIncomplete = delegate string(string path, JSONValue payload) {
        return `data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}`
            ~ "\n\n"
            ~ `data: {"candidates":[{"content":{"parts":[{"text":"llo"}]}}],"usageMetadata":{"promptTokenCount":4,"candidatesTokenCount":2}}`;
    };
    auto geminiIncompleteModel = new GeminiModel(
        "gemini-test", "gk", "http://example.test", 0, null, geminiIncomplete);
    string geminiIncompleteCode;
    try {
        geminiIncompleteModel.generateStream(providerRequest,
            delegate void(string delta) { });
    } catch (PraxoError error) {
        geminiIncompleteCode = error.code;
    }
    check(geminiIncompleteCode == "MODEL_STREAM", "gemini incomplete stream rejected");

    string harmovelaPath = "";
    JSONValue harmovelaBody = JSONValue.init;
    HarmovelaTransport harmovelaTransport = delegate HarmovelaResponse(string baseUrl,
        string path, string body, string[string] headers) {
        harmovelaPath = path;
        check(headers["content-type"] == "application/json", "harmovela content type");
        harmovelaBody = parse(body);
        return HarmovelaResponse(204, "");
    };
    HarmovelaClock harmovelaClock = delegate HarmovelaTimestamp() {
        return HarmovelaTimestamp(1700000000L, 123456789);
    };
    auto harmovelaSink = new HarmovelaSink("http://127.0.0.1:8790/aep/api/",
        "praxo-core", "0.2", harmovelaTransport, harmovelaClock);
    harmovelaSink.emit(Event("tool.call", "s1", "run-123", parse(`{"name":"echo"}`)));
    check(harmovelaPath == "/events", "harmovela path");
    check(getString(harmovelaBody, "spec_version") == "0.2", "harmovela spec version");
    check(getString(harmovelaBody, "id") == "run-123-1700000000123456789", "harmovela id");
    check(getString(harmovelaBody, "type") == "tool.call", "harmovela type");
    check(getString(harmovelaBody, "source") == "praxo-core", "harmovela source");
    check(getString(harmovelaBody, "created_at") == "2023-11-14T22:13:20.123456789Z",
        "harmovela created_at");
    auto harmovelaPayload = get(harmovelaBody, "payload");
    check(getString(harmovelaPayload, "name") == "echo", "harmovela payload name");
    check(getString(harmovelaPayload, "session_id") == "s1", "harmovela payload session");
    check(getString(harmovelaPayload, "run_id") == "run-123", "harmovela payload run");

    HarmovelaTransport harmovelaFailure = delegate HarmovelaResponse(string baseUrl,
        string path, string body, string[string] headers) {
        return HarmovelaResponse(500, "boom");
    };
    auto harmovelaFailSink = new HarmovelaSink("http://127.0.0.1:8790/aep/api",
        "praxo-core", "0.2", harmovelaFailure, harmovelaClock);
    string harmovelaCode = "";
    string harmovelaMessage = "";
    try {
        harmovelaFailSink.emit(Event("tool.call", "s1", "run-123", parse(`{"name":"echo"}`)));
    } catch (PraxoError error) {
        harmovelaCode = error.code;
        harmovelaMessage = error.message.to!string;
    }
    check(harmovelaCode == "HARMOVELA_HTTP", "harmovela error code");
    check(harmovelaMessage.indexOf("500") >= 0, "harmovela error status");
    check(harmovelaMessage.indexOf("boom") >= 0, "harmovela error body");

    auto fakeMcp = new FakeMcpTransport();
    auto mcp = new McpClient(fakeMcp, "2025-03-26");
    mcp.start();
    check(mcp.protocolVersion == "2025-03-26", "mcp http protocol version");
    auto mcpTools = mcp.listTools();
    check(mcpTools.length == 1 && mcpTools[0].name == "echo", "mcp http tools");
    auto mcpResult = mcp.callTool("echo", parse(`{"text":"hi"}`));
    check(mcpResult.str == "http-ok", "mcp http call");
    mcp.close();
    check(fakeMcp.closed, "mcp http close");
    string mcpRejected = "";
    try {
        new HttpMcpTransport("http://example.com/mcp");
    } catch (PraxoError error) {
        mcpRejected = error.code;
    }
    check(mcpRejected == "MCP_TRANSPORT", "mcp http https required");

    auto stallListener = new TcpSocket();
    stallListener.bind(new InternetAddress("127.0.0.1", InternetAddress.PORT_ANY));
    stallListener.listen(1);
    auto stallPort = (cast(InternetAddress) stallListener.localAddress).port;
    auto stallThread = new Thread(delegate void() {
        try {
            auto accepted = stallListener.accept();
            if (accepted !is null) {
                Thread.sleep(500.msecs);
                accepted.close();
            }
        } catch (Exception) {}
        try stallListener.close(); catch (Exception) {}
    });
    stallThread.start();
    string mcpTimeoutCode = "";
    try {
        auto timeoutClient = new McpClient(
            new HttpMcpTransport(
                "http://127.0.0.1:" ~ stallPort.to!string ~ "/mcp"),
            "2025-03-26", "0.5.0", 100.msecs);
        timeoutClient.start();
    } catch (PraxoError error) {
        mcpTimeoutCode = error.code;
    }
    stallThread.join();
    check(mcpTimeoutCode == "MCP_TIMEOUT", "mcp http curl timeout");

    string otelEndpoint = "";
    JSONValue otelBody = JSONValue.init;
    OtelTransport otelTransport = delegate OtelResponse(string endpoint, string body,
        string[string] headers) {
        otelEndpoint = endpoint;
        check(headers["content-type"] == "application/json", "otel content type");
        otelBody = parse(body);
        return OtelResponse(200, "");
    };
    OtelClock otelClock = delegate long() { return 1700000000123456789L; };
    auto otelSink = new OtelSink("http://127.0.0.1:4318/v1/traces", "praxo-core",
        ["name"], otelTransport, otelClock);
    auto otelEvent = Event("tool.call", "s1", "run-123",
        parse(`{"name":"echo","secret":"hidden"}`));
    otelSink.emit(otelEvent);
    check(otelEndpoint == "http://127.0.0.1:4318/v1/traces", "otel endpoint");
    auto resourceSpans = getArray(otelBody, "resourceSpans");
    check(resourceSpans.length == 1, "otel resource spans");
    auto scopeSpans = getArray(resourceSpans[0], "scopeSpans");
    check(scopeSpans.length == 1, "otel scope spans");
    auto spans = getArray(scopeSpans[0], "spans");
    check(spans.length == 1, "otel spans");
    auto span = spans[0];
    auto firstTrace = getString(span, "traceId");
    auto firstSpan = getString(span, "spanId");
    check(firstTrace.length == 32 && firstSpan.length == 16, "otel ids");
    check(getString(span, "name") == "praxo.tool.call", "otel span name");
    check(getString(span, "startTimeUnixNano") == "1700000000123456789",
        "otel timestamp");
    auto attributeText = stringify(get(span, "attributes"));
    check(attributeText.indexOf("praxo.session.id") < 0, "otel session omitted");
    check(attributeText.indexOf("praxo.run.id") < 0, "otel run omitted");
    check(attributeText.indexOf("praxo.event.data.name") >= 0, "otel allowlist");
    check(attributeText.indexOf("hidden") < 0, "otel data excluded");
    otelSink.emit(otelEvent);
    span = getArray(getArray(getArray(otelBody, "resourceSpans")[0], "scopeSpans")[0],
        "spans")[0];
    check(getString(span, "traceId") == firstTrace, "otel deterministic trace");
    check(getString(span, "spanId") == firstSpan, "otel deterministic span");
    JSONValue correlatedBody = JSONValue.init;
    OtelTransport correlatedTransport = delegate OtelResponse(string endpoint,
        string body, string[string] headers) {
        correlatedBody = parse(body);
        return OtelResponse(200, "");
    };
    auto correlatedSink = new OtelSink("http://127.0.0.1:4318/v1/traces",
        "praxo-core", ["name"], correlatedTransport, otelClock, true);
    correlatedSink.emit(otelEvent);
    auto correlatedSpan = getArray(getArray(getArray(correlatedBody,
        "resourceSpans")[0], "scopeSpans")[0], "spans")[0];
    auto correlatedAttributes = stringify(get(correlatedSpan, "attributes"));
    check(correlatedAttributes.indexOf("praxo.session.id") >= 0,
        "otel correlated session attribute");
    check(correlatedAttributes.indexOf("praxo.run.id") >= 0,
        "otel correlated run attribute");

    string otelUrlCode = "";
    try {
        (new OtelSink("", "praxo-core", [], otelTransport, otelClock)).emit(otelEvent);
    } catch (PraxoError error) {
        otelUrlCode = error.code;
    }
    check(otelUrlCode == "OTEL_URL", "otel endpoint required");

    string otelFailureBody = "boom";
    foreach (index; 0 .. 600) otelFailureBody ~= "x";
    OtelTransport otelFailure = delegate OtelResponse(string endpoint, string body,
        string[string] headers) {
        return OtelResponse(500, otelFailureBody);
    };
    auto otelFailureSink = new OtelSink("http://127.0.0.1:4318/v1/traces",
        "praxo-core", [], otelFailure, otelClock);
    string otelHttpCode = "";
    string otelHttpMessage = "";
    try {
        otelFailureSink.emit(otelEvent);
    } catch (PraxoError error) {
        otelHttpCode = error.code;
        otelHttpMessage = error.message.to!string;
    }
    check(otelHttpCode == "OTEL_HTTP", "otel error code");
    check(otelHttpMessage.indexOf("500") >= 0, "otel error status");
    check(otelHttpMessage.indexOf("boom") >= 0, "otel error body");
    check(otelHttpMessage.length <= 512 + 16, "otel bounded body");

    string metricEndpoint = "";
    JSONValue metricBody = JSONValue.init;
    int metricCalls = 0;
    OtelTransport metricTransport = delegate OtelResponse(string endpoint,
        string body, string[string] headers) {
        metricEndpoint = endpoint;
        metricBody = parse(body);
        metricCalls++;
        check(headers["content-type"] == "application/json",
            "otel metrics content type");
        return OtelResponse(200, "");
    };
    auto otelMetrics = new OtelMetrics("http://otel.test/v1/metrics",
        "praxo-test", metricTransport, otelClock);
    otelMetrics.recordFailure([
        "code": "AGENT_MAX_STEPS",
        "category": "resource",
        "operation": "run.execute",
    ]);
    check(metricCalls == 1, "otel metrics request");
    check(metricEndpoint == "http://otel.test/v1/metrics",
        "otel metrics endpoint");
    auto metricResource = getArray(metricBody, "resourceMetrics")[0];
    auto metricResourceValue = get(metricResource, "resource");
    check(getString(getArray(metricResourceValue, "attributes")[0],
        "key") == "service.name", "otel metrics service key");
    auto metricScope = getArray(metricResource, "scopeMetrics")[0];
    auto metricValue = getArray(metricScope, "metrics")[0];
    check(getString(metricValue, "name") == "praxo.execution.failures",
        "otel metrics name");
    check(getString(metricValue, "unit") == "{failure}",
        "otel metrics unit");
    auto metricSum = get(metricValue, "sum");
    check(getInt(metricSum, "aggregationTemporality") == 2,
        "otel metrics temporality");
    check(getBool(metricSum, "isMonotonic"), "otel metrics monotonic");
    auto metricPoint = getArray(metricSum, "dataPoints")[0];
    check(getString(metricPoint, "asInt") == "1", "otel metrics increment");
    check(getString(metricPoint, "startTimeUnixNano") == "1700000000123456789",
        "otel metrics start timestamp");
    check(getString(metricPoint, "timeUnixNano") == "1700000000123456789",
        "otel metrics timestamp");
    auto metricAttributeValues = getArray(metricPoint, "attributes");
    check(metricAttributeValues.length == 3, "otel metrics label count");
    string[string] metricLabels;
    foreach (item; metricAttributeValues) {
        metricLabels[getString(item, "key")] =
            getString(get(item, "value"), "stringValue");
    }
    check(metricLabels["code"] == "AGENT_MAX_STEPS"
        && metricLabels["category"] == "resource"
        && metricLabels["operation"] == "run.execute",
        "otel metrics bounded labels");

    int rejectedMetricCalls = 0;
    OtelTransport rejectingMetricTransport = delegate OtelResponse(
        string endpoint, string body, string[string] headers) {
        rejectedMetricCalls++;
        return OtelResponse(200, "");
    };
    auto rejectingMetrics = new OtelMetrics("http://otel.test/v1/metrics",
        "praxo-core", rejectingMetricTransport, otelClock);
    string rejectedMetricCode = "";
    try {
        rejectingMetrics.recordFailure([
            "code": "AGENT_MAX_STEPS",
            "category": "resource",
            "operation": "run.execute",
            "run_id": "run-123",
        ]);
    } catch (PraxoError error) {
        rejectedMetricCode = error.code;
    }
    check(rejectedMetricCode == "AGENT_INVALID_OPTIONS",
        "otel metrics rejects unbounded label");
    check(rejectedMetricCalls == 0, "otel metrics rejects before transport");
    string rejectedRawCode = "";
    try {
        rejectingMetrics.recordFailure([
            "code": "AGENT_MAX_STEPS",
            "category": "resource",
            "message": "raw secret",
        ]);
    } catch (PraxoError error) {
        rejectedRawCode = error.code;
    }
    check(rejectedRawCode == "AGENT_INVALID_OPTIONS",
        "otel metrics rejects raw labels");
    check(rejectedMetricCalls == 0, "otel metrics raw labels not sent");
    string rejectedEmptyCode = "";
    try {
        rejectingMetrics.recordFailure([
            "code": "",
            "category": "resource",
            "operation": "run.execute",
        ]);
    } catch (PraxoError error) {
        rejectedEmptyCode = error.code;
    }
    check(rejectedEmptyCode == "AGENT_INVALID_OPTIONS",
        "otel metrics rejects empty labels");
    check(rejectedMetricCalls == 0, "otel metrics empty labels not sent");

    string failingMetricBody = "down";
    OtelTransport failingMetricTransport = delegate OtelResponse(string endpoint,
        string body, string[string] headers) {
        return OtelResponse(503, failingMetricBody);
    };
    auto failingMetrics = new OtelMetrics("http://otel.test/v1/metrics",
        "praxo-core", failingMetricTransport, otelClock);
    string failingMetricCode = "";
    string failingMetricMessage = "";
    try {
        failingMetrics.recordFailure([
            "code": "AGENT_MAX_STEPS",
            "category": "resource",
            "operation": "run.execute",
        ]);
    } catch (PraxoError error) {
        failingMetricCode = error.code;
        failingMetricMessage = error.message.to!string;
    }
    check(failingMetricCode == "OTEL_HTTP", "otel metrics error code");
    check(failingMetricMessage.indexOf("503") >= 0, "otel metrics error status");
    check(failingMetricMessage.indexOf("down") >= 0, "otel metrics error body");

    auto defaultMetrics = new OtelMetrics();
    defaultMetrics.transport = metricTransport;
    defaultMetrics.clock = otelClock;
    metricEndpoint = "";
    defaultMetrics.recordFailure([
        "code": "AGENT_MAX_STEPS",
        "category": "resource",
        "operation": "run.execute",
    ]);
    check(metricEndpoint == "http://127.0.0.1:4318/v1/metrics",
        "otel metrics default endpoint");

    auto retrieverDocument = Document("doc-1", "alpha",
        parse(`{"source":"test"}`), 0.5);
    check(retrieverDocument.id == "doc-1", "retriever id");
    check(retrieverDocument.content == "alpha", "retriever content");
    check(getString(retrieverDocument.metadata, "source") == "test",
        "retriever metadata");
    check(retrieverDocument.score == 0.5, "retriever score");
    auto retrieverWire = documentWire(retrieverDocument);
    check(getString(retrieverWire, "id") == "doc-1", "retriever wire id");
    check(get(retrieverWire, "score").floating == 0.5, "retriever wire score");

    string retrieverQuery = "";
    long retrieverLimit = -1;
    Retriever retrieverFunction = delegate Document[](string query, long limit) {
        retrieverQuery = query;
        retrieverLimit = limit;
        return [retrieverDocument];
    };
    auto documents = retrieveDocuments(retrieverFunction, "alpha", 3);
    check(retrieverQuery == "alpha" && retrieverLimit == 3, "retriever args");
    check(documents.length == 1 && documents[0].id == "doc-1", "retriever results");
    auto wrappedRetriever = new FuncRetriever(retrieverFunction);
    check(wrappedRetriever.retrieve("beta", 2).length == 1, "retriever func");
    string retrieverCode = "";
    try {
        retrieveDocuments(retrieverFunction, "alpha", -1);
    } catch (PraxoError error) {
        retrieverCode = error.code;
    }
    check(retrieverCode == "RETRIEVER_INVALID", "retriever negative limit");
    retrieverCode = "";
    try {
        retrieveDocuments(null, "alpha", 1);
    } catch (PraxoError error) {
        retrieverCode = error.code;
    }
    check(retrieverCode == "RETRIEVER_INVALID", "retriever function required");

    SubagentClock subagentClock = delegate string() {
        return "2026-11-13T00:00:00Z";
    };
    auto subagentManager = new SubagentManager(
        delegate SubagentResult(SubagentRequest request) {
            check(request.prompt == "hello", "subagent prompt");
            return SubagentResult("child-output");
        }, subagentClock);
    auto subagentTask = subagentManager.run(
        SubagentRequest("parent", "child", "hello"));
    check(subagentTask.status == "completed", "subagent completed");
    check(subagentTask.output == "child-output", "subagent output");
    check(subagentTask.mode == "isolated", "subagent mode");
    check(subagentTask.createdAt == "2026-11-13T00:00:00Z", "subagent created");
    check(subagentTask.updatedAt == "2026-11-13T00:00:00Z", "subagent updated");
    auto forkTask = subagentManager.run(
        SubagentRequest("parent", "child", "hello", JSONValue.init, "fork"));
    check(forkTask.status == "completed" && forkTask.mode == "fork", "subagent fork");
    auto freeTask = runSubagent(
        delegate SubagentResult(SubagentRequest request) {
            return SubagentResult("free-output");
        }, SubagentRequest("parent", "child", "free"));
    check(freeTask.status == "completed" && freeTask.output == "free-output",
        "subagent free function");

    string subagentCode = "";
    try {
        subagentManager.run(SubagentRequest("", "child", "hello"));
    } catch (PraxoError error) {
        subagentCode = error.code;
    }
    check(subagentCode == "SUBAGENT_INVALID", "subagent parent session required");
    subagentCode = "";
    try {
        subagentManager.run(SubagentRequest("parent", "", "hello"));
    } catch (PraxoError error) {
        subagentCode = error.code;
    }
    check(subagentCode == "SUBAGENT_INVALID", "subagent agent id required");
    subagentCode = "";
    try {
        (new SubagentManager(cast(SubagentRunner) null)).run(
            SubagentRequest("parent", "child", "hello"));
    } catch (PraxoError error) {
        subagentCode = error.code;
    }
    check(subagentCode == "SUBAGENT_INVALID", "subagent runner required");

    auto failedManager = new SubagentManager(
        delegate SubagentResult(SubagentRequest request) {
            throw new PraxoError("SUBAGENT_BOOM", "boom");
        }, subagentClock);
    auto failedTask = failedManager.run(
        SubagentRequest("parent", "child", "hello"));
    check(failedTask.status == "failed", "subagent failed");
    check(failedTask.error == "SUBAGENT_BOOM", "subagent error code preserved");
    auto genericManager = new SubagentManager(
        delegate SubagentResult(SubagentRequest request) {
            throw new Exception("boom");
        }, subagentClock);
    auto genericTask = genericManager.run(
        SubagentRequest("parent", "child", "hello"));
    check(genericTask.status == "failed", "subagent generic failed");
    check(genericTask.error == "SUBAGENT_ERROR", "subagent generic error");

    writeln("D core tests passed");
}

class FakeMcpTransport : McpTransport {
    bool closed;
    string notified;

    JSONValue request(string method, JSONValue params, Duration timeout) {
        JSONValue[string] result;
        switch (method) {
            case "initialize":
                result["protocolVersion"] = JSONValue("2025-03-26");
                result["serverInfo"] = emptyObject();
                return JSONValue(result);
            case "tools/list":
                JSONValue[string] tool;
                tool["name"] = JSONValue("echo");
                tool["description"] = JSONValue("Echo input");
                JSONValue[string] schema;
                schema["type"] = JSONValue("object");
                tool["inputSchema"] = JSONValue(schema);
                result["tools"] = JSONValue([JSONValue(tool)]);
                return JSONValue(result);
            case "tools/call":
                JSONValue[string] content;
                content["type"] = JSONValue("text");
                content["text"] = JSONValue("http-ok");
                result["content"] = JSONValue([JSONValue(content)]);
                return JSONValue(result);
            default:
                return emptyObject();
        }
    }

    void notify(string method, JSONValue params) {
        notified = method;
    }

    void close() {
        closed = true;
    }
}
