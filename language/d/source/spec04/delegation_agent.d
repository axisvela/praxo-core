module spec04.delegation_agent;

import core.sync.condition : Condition;
import core.sync.mutex : Mutex;
import std.algorithm : canFind;
import std.conv : to;
import std.stdio : writeln;

import praxo.agent : FuncTool, Model, Registry, Tool;
import praxo.errors : PraxoError;
import praxo.hitl : INTERRUPT_EDIT, Interrupt, InterruptDecision;
import praxo.json : JSONType, JSONValue, equals, get, getArray, getBool, getInt,
    getString, hasKey, parse, stringify;
import praxo.models : Action, Decision, Message, Request, Response, RunResult,
    Session, Usage;
import praxo.contract04.config_types : Contract04Policy;
import praxo.contract04.delegation : Contract04Delegation;
import praxo.contract04.delegation_types : Contract04Parent, Contract04Task,
    Contract04TaskResult;

import spec04.support;

private class CallbackModel04 : Model {
    Response delegate(Request) callback;
    long calls = 0;

    this(Response delegate(Request) callback) {
        this.callback = callback;
    }

    Response generate(Request request) {
        calls++;
        return callback(request);
    }
}

private class BlockingModel04 : Model {
    Mutex mutex;
    Condition cond;
    bool entered;
    bool released;
    long calls = 0;

    this() {
        mutex = new Mutex;
        cond = new Condition(mutex);
    }

    Response generate(Request request) {
        mutex.lock();
        calls++;
        entered = true;
        cond.notifyAll();
        while (!released) {
            cond.wait();
        }
        mutex.unlock();
        return Response(Message.assistant("late output"), Usage());
    }

    void awaitEntered() {
        mutex.lock();
        while (!entered) {
            cond.wait();
        }
        mutex.unlock();
    }

    void release() {
        mutex.lock();
        released = true;
        cond.notifyAll();
        mutex.unlock();
    }
}

private Contract04Delegation manager04(Registry registry, long children = 2,
        long models = 4, long tools = 2, Contract04Policy[] policies = null,
        string[] denied = null, bool policyError = false, int workers = 1) {
    JSONValue[string] limits;
    limits["childRuns"] = JSONValue(children);
    limits["modelCalls"] = JSONValue(models);
    limits["toolCalls"] = JSONValue(tools);
    return new Contract04Delegation(JSONValue(2L), JSONValue(limits),
        ["read", "write"], ["read"], ["read", "write"], registry, policies,
        denied, policyError, workers, 64);
}

private void checkConsumed(Contract04Delegation manager, long childRuns,
        long modelCalls, long toolCalls, string label) {
    auto consumed = manager.consumed;
    check04(consumed["childRuns"] == childRuns && consumed["modelCalls"] == modelCalls &&
        consumed["toolCalls"] == toolCalls,
        label ~ ": consumed={" ~ to!string(consumed) ~ "}");
}

void delegationAgentSuite() {
    int tests = 0;
    auto effects = new EffectsBox();
    auto registry = new Registry();
    registry.register(new FuncTool("read", "read", (JSONValue args) {
        effects.inc();
        return JSONValue("read");
    }));
    registry.register(new FuncTool("write", "write", (JSONValue args) {
        effects.inc();
        return JSONValue("write");
    }));

    // 1. Real Agent child + descendant share root budget.
    auto good = manager04(registry);
    auto task = good.launchAgent(good.root, ["read"], oneTool04("read"),
        Session("child"), "go");
    auto firstResult = task.wait();
    check04(firstResult.state == "completed" && effects.value == 1,
        "real Agent child succeeds: " ~ firstResult.state);
    checkConsumed(good, 1, 2, 1, "actual model/tool budget");
    auto childNode = task.parent();
    check04(childNode !is null && childNode.depth() == 1, "task exposes parent node");
    auto descendant = good.launchAgent(childNode, ["read"], oneTool04("read"),
        Session("descendant"), "go");
    auto descendantResult = descendant.wait();
    check04(descendantResult.state == "completed" && effects.value == 2,
        "real descendant shares budget: " ~ descendantResult.state);
    checkConsumed(good, 2, 4, 2, "root ledger shared");
    bool deniedLaunch = false;
    auto untouched = oneTool04("read");
    try {
        good.launchAgent(good.root, ["read"], untouched, Session("overflow"), "go");
    } catch (PraxoError error) {
        deniedLaunch = error.code == "AGENT_INVALID_OPTIONS";
    }
    check04(deniedLaunch && untouched.calls == 0 && effects.value == 2,
        "exhausted admission has no effects");
    tests++;

    // 2. Shared actual model limit blocks sibling before model call.
    auto budgets = manager04(registry, 2, 2, 1);
    auto a = budgets.launchAgent(budgets.root, ["read"], oneTool04("read"), Session("a"), "go");
    check04(a.wait().state == "completed", "first sibling completes");
    auto secondModel = oneTool04("read");
    auto b = budgets.launchAgent(budgets.root, ["read"], secondModel, Session("b"), "go");
    auto blocked = b.wait();
    check04(blocked.error !is null && cast(PraxoError) blocked.error !is null &&
        (cast(PraxoError) blocked.error).code == "AGENT_MODEL_CALL_LIMIT" &&
        secondModel.calls == 0, "shared actual model limit");
    tests++;

    // 3. Shared tool limit blocks before invocation.
    auto toolBudget = manager04(registry, 2, 4, 1);
    auto firstTool = toolBudget.launchAgent(toolBudget.root, ["read"], oneTool04("read"),
        Session("t1"), "go");
    firstTool.wait();
    auto beforeEffects = effects.value;
    auto secondTool = toolBudget.launchAgent(toolBudget.root, ["read"], oneTool04("read"),
        Session("t2"), "go");
    auto toolBlocked = secondTool.wait();
    check04(toolBlocked.error !is null && cast(PraxoError) toolBlocked.error !is null &&
        (cast(PraxoError) toolBlocked.error).code == "AGENT_TOOL_CALL_LIMIT" &&
        effects.value == beforeEffects, "tool limit before actual invocation");
    tests++;

    // 4. Inherited parent policy cannot be replaced or bypassed.
    foreach (errorBackend; [false, true]) {
        Contract04Policy inherited = (Action action) {
            if (action.kind == "tool.invoke") {
                if (errorBackend) throw new Exception("backend failed");
                return Decision(false, "parent denied");
            }
            return Decision(true, "");
        };
        auto denied = manager04(registry, 2, 4, 2, [inherited]);
        auto currentEffects = effects.value;
        auto child = denied.launchAgent(denied.root, ["read"], oneTool04("read"),
            Session("deny"), "go", allowPolicy04());
        auto result = child.wait();
        string expectedCode = errorBackend ? "POLICY_ERROR" : "AGENT_POLICY_DENIED";
        check04(result.error !is null && cast(PraxoError) result.error !is null &&
            (cast(PraxoError) result.error).code == expectedCode &&
            effects.value == currentEffects,
            "inherited policy cannot be replaced: expected " ~ expectedCode ~
            " got " ~ (result.error is null ? "none" : result.error.toString()));
        tests++;
    }

    // 5. Child policy narrows; empty scope valid; widening denied.
    auto narrowed = manager04(registry);
    auto narrow = narrowed.launchAgent(narrowed.root, ["read"], oneTool04("read"),
        Session("narrow"), "go", denyToolsPolicy04());
    check04(narrow.wait().state == "failed", "child policy narrows");
    auto emptyModel = new ScriptModel04(parse(`[{"content":"empty"}]`));
    auto empty = narrowed.launchAgent(narrowed.root, [], emptyModel, Session("empty"), "go");
    check04(empty.wait().result.output == "empty", "empty tool scope is valid");
    check04(narrowed.admit(narrowed.root, ["write"]).outcome == "scope-denied",
        "widening rejected before budget");
    tests++;

    // 6. Frozen tool identity across later registry changes.
    auto frozen = manager04(registry);
    auto replacement = new EffectsBox();
    registry.register(new FuncTool("read", "replaced", (JSONValue args) {
        replacement.inc();
        return JSONValue("replaced");
    }));
    registry.register(new FuncTool("new", "new", (JSONValue args) {
        replacement.inc();
        return JSONValue("new");
    }));
    auto frozenTask = frozen.launchAgent(frozen.root, ["read"], oneTool04("read"),
        Session("frozen"), "go");
    check04(frozenTask.wait().state == "completed" && replacement.value == 0,
        "tool identity frozen");
    check04(frozen.admit(frozen.root, ["new"]).outcome == "scope-denied",
        "registry cannot widen");
    tests++;

    // 7. Failed dispatch never refunds sibling budget.
    auto failed = manager04(registry, 2, 1, 0);
    long entered = 0;
    Response delegate(Request) badCallback = (Request request) {
        entered++;
        throw new Exception("model failed");
    };
    auto badModel = new CallbackModel04(badCallback);
    auto bad = failed.launchAgent(failed.root, [], badModel, Session("bad"), "go");
    check04(bad.wait().state == "failed", "child failure observed");
    auto siblingModel = new CallbackModel04((Request request) {
        entered++;
        return Response(Message.assistant("no"), Usage());
    });
    auto sibling = failed.launchAgent(failed.root, [], siblingModel, Session("sibling"), "go");
    auto siblingResult = sibling.wait();
    check04(siblingResult.state == "failed" && entered == 1 &&
        failed.consumed["modelCalls"] == 1,
        "failed dispatch never refunds sibling budget");
    tests++;

    // 8. Final child HITL edit reauthorized.
    Contract04Policy textPolicy = (Action action) {
        return Decision(action.kind != "tool.invoke" ||
            (action.arguments.type == JSONType.object &&
                getString(action.arguments, "text") == "hello"), "denied");
    };
    auto edited = manager04(registry, 2, 4, 2, [textPolicy]);
    InterruptDecision editDecision(Interrupt interrupt) {
        return InterruptDecision(INTERRUPT_EDIT, parse(`{"text":"changed"}`));
    }
    auto editTask = edited.launchAgent(edited.root, ["read"], oneTool04("read"),
        Session("edit"), "go", null, JSONValue.init, &editDecision, ["read"]);
    auto editResult = editTask.wait();
    check04(editResult.error !is null && cast(PraxoError) editResult.error !is null &&
        (cast(PraxoError) editResult.error).code == "AGENT_POLICY_DENIED" &&
        edited.consumed["toolCalls"] == 0,
        "final child HITL edit reauthorized");

    // 9. Queued cancellation releases capacity without refunding admission.
    auto canceled = manager04(registry);
    canceled.pause();
    auto queuedModel = oneTool04("read");
    auto queued = canceled.launchAgent(canceled.root, ["read"], queuedModel,
        Session("queued"), "go");
    canceled.cancel(canceled.root);
    canceled.resume();
    auto queuedResult = queued.wait();
    check04(queuedResult.state == "cancelled" && queuedModel.calls == 0 &&
        canceled.consumed["childRuns"] == 1, "queued cancel has zero runner entries");

    JSONValue[string] capLimits;
    capLimits["childRuns"] = JSONValue(4L);
    capLimits["modelCalls"] = JSONValue(4L);
    capLimits["toolCalls"] = JSONValue(0L);
    auto capManager = new Contract04Delegation(JSONValue(2L), JSONValue(capLimits),
        ["read", "write"], ["read"], ["read", "write"], registry, null, null, false, 1, 1);
    capManager.pause();
    auto capCalls = new EffectsBox();
    auto capModel = new CallbackModel04((Request request) {
        capCalls.inc();
        return Response(Message.assistant("unexpected"), Usage());
    });
    auto capFirst = capManager.launchAgent(capManager.root, ["read"], capModel,
        Session("cap-1"), "go");
    auto capSecond = capManager.launchAgent(capManager.root, ["read"], capModel,
        Session("cap-2"), "go");
    bool capRejected = false;
    try {
        capManager.launchAgent(capManager.root, ["read"], capModel, Session("cap-3"), "go");
    } catch (PraxoError error) {
        capRejected = error.code == "AGENT_INVALID_OPTIONS";
    }
    check04(capRejected, "queue capacity full before cancel");
    check04(capManager.cancel(capFirst.parent()) == "cancelled", "cancel queued task");
    check04(capFirst.wait().state == "cancelled", "queued canceled terminal immediate");
    checkConsumed(capManager, 2, 0, 0, "queued cancel keeps admission debit");
    auto capReplacement = capManager.launchAgent(capManager.root, ["read"], capModel,
        Session("cap-4"), "go");
    checkConsumed(capManager, 3, 0, 0, "queue capacity reused after cancel");
    check04(capManager.cancel(capManager.root) == "cancelled", "cancel remaining queued");
    capManager.resume();
    check04(capSecond.wait().state == "cancelled" &&
        capReplacement.wait().state == "cancelled" && capCalls.value == 0 &&
        capManager.consumed["modelCalls"] == 0, "queue reuse has zero runner entries");
    tests++;

    // 10. Running cancellation waits for runner exit and suppresses late result.
    auto running = manager04(registry);
    auto blocking = new BlockingModel04();
    auto runningTask = running.launchAgent(running.root, [], blocking,
        Session("running"), "go");
    blocking.awaitEntered();
    running.cancel(running.root);
    bool runningTimedOut = false;
    try {
        runningTask.wait(30);
    } catch (Exception) {
        runningTimedOut = true;
    }
    check04(runningTimedOut && runningTask.state == "running",
        "running cancel keeps running state until runner exits");
    blocking.release();
    auto runningResult = runningTask.wait();
    check04(runningResult.state == "cancelled" && runningResult.result.output == "" &&
        runningResult.error is null && blocking.calls == 1 &&
        running.consumed["modelCalls"] == 1 && running.consumed["childRuns"] == 1,
        "running cancellation suppresses late output/error: " ~ runningResult.state);
    check04(runningTask.wait().state == "cancelled" && runningTask.wait().result.output == "",
        "single terminal result");

    auto terminal = manager04(registry, 2, 4, 2);
    auto terminalTask = terminal.launchAgent(terminal.root, ["read"], oneTool04("read"),
        Session("terminal"), "go");
    auto completedResult = terminalTask.wait();
    check04(completedResult.state == "completed" && completedResult.result.output == "done",
        "completed baseline");
    terminal.cancel(terminalTask.parent());
    auto preservedCompleted = terminalTask.wait();
    check04(preservedCompleted.state == "completed" &&
        preservedCompleted.result.output == completedResult.result.output &&
        preservedCompleted.error is null, "completed terminal snapshot preserved");

    auto failedTerminal = manager04(registry, 2, 1, 0);
    auto failedTask = failedTerminal.launchAgent(failedTerminal.root, [],
        new CallbackModel04((Request request) {
            throw new Exception("failed terminal");
            return Response(Message.assistant("unreachable"), Usage());
        }), Session("failed-terminal"), "go");
    auto failedResult = failedTask.wait();
    check04(failedResult.state == "failed" && failedResult.error !is null,
        "failed baseline");
    failedTerminal.cancel(failedTask.parent());
    auto preservedFailed = failedTask.wait();
    check04(preservedFailed.state == "failed" && preservedFailed.error is failedResult.error,
        "failed terminal snapshot preserved");
    tests++;

    // 11. Concurrent admission exact capacity without oversubscription.
    auto concurrent = manager04(registry, 4, 4, 0, null, null, false, 4);
    auto enteredCounter = new EffectsBox();
    Contract04Task[] accepted;
    long refused = 0;
    foreach (index; 0 .. 24) {
        try {
            auto model = new CallbackModel04((Request request) {
                enteredCounter.inc();
                return Response(Message.assistant("ok"), Usage());
            });
            auto acceptedTask = concurrent.launchAgent(concurrent.root, [], model,
                Session("parallel-" ~ to!string(index)), "go");
            accepted ~= acceptedTask;
        } catch (PraxoError error) {
            check04(error.code == "AGENT_INVALID_OPTIONS", "concurrent refusal code");
            refused++;
        }
    }
    foreach (acceptedTask; accepted) {
        check04(acceptedTask.wait().state == "completed", "concurrent task completed");
    }
    check04(accepted.length == 4 && refused == 20 && enteredCounter.value == 4,
        "atomic concurrent admission exact capacity: accepted=" ~ to!string(accepted.length) ~
        " refused=" ~ to!string(refused) ~ " entered=" ~ to!string(enteredCounter.value));
    checkConsumed(concurrent, 4, 4, 0, "no concurrent oversubscription");
    tests++;

    writeln("SPEC04 real Agent tests=", tests,
        " concurrency=1 admitted=4 denied=20 passed");
}
