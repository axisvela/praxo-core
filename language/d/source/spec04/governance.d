module spec04.governance;

import std.algorithm : canFind;
import std.conv : to;
import std.stdio : stdout, writeln;
import std.string : indexOf, split;

import praxo.agent : FuncTool, Registry;
import praxo.candidate : Options, Runner, ToolCallState;
import praxo.errors : PraxoError;
import praxo.hitl : INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_REJECT, Interrupt,
    InterruptDecision, InterruptHandler;
import praxo.json : JSONType, JSONValue, equals, get, getArray, getBool, getInt,
    getString, hasKey, parse, stringify;
import praxo.models : Action, Decision, Event, Message, RunResult, Session,
    TOOL, ToolCall;
import praxo.runtime : EventSink;
import praxo.contract04.json_strict : mergeJsonObject;

import spec04.support;

private class Sink04 : EventSink {
    string[] events;
    void emit(Event event) {
        events ~= event.type;
    }
}

void governanceSuite() {
    auto fixture = governanceFixture();
    int common = 0;
    int skipped = 0;
    foreach (raw; getArray(fixture, "vectors")) {
        auto vector = raw;
        if (getString(vector, "scope") == "seam") {
            check04(hasKey(fixture, "seams") &&
                hasKey(fixture.object["seams"], getString(vector, "requiresSeam")),
                "seam skip must be declared in fixture seams");
            skipped++;
            continue;
        }
        auto names = getStrArray(vector, "tools");
        JSONValue[] invoked;
        string[] invokedNames;
        auto registry = new Registry();
        foreach (name; names) {
            registry.register(new FuncTool(name, name, (JSONValue args) {
                invoked ~= copy04(args);
                invokedNames ~= name;
                return JSONValue("recorded");
            }));
        }
        auto sink = new Sink04();
        auto model = new ScriptModel04(get(vector, "script"));
        string lastAuthorized;
        bool hasLastAuthorized = false;
        string policyErrorOnTool = optString(vector, "policyErrorOnTool");

        Decision policy(Action action) {
            if (action.kind != "tool.invoke") return allow04(action);
            lastAuthorized = action.toolName;
            hasLastAuthorized = true;
            if (policyErrorOnTool.length > 0 && action.toolName == policyErrorOnTool) {
                throw new Exception("backend failed");
            }
            auto definition = hasKey(vector, "policy") ? copy04(get(vector, "policy")) : parse("{}");
            if (strArray(get(definition, "denyTools")).canFind(action.toolName)) {
                return Decision(false, "denied");
            }
            string path = optString(definition, "allowNestedPath");
            if (path is null) path = optString(definition, "allowArgument");
            if (path !is null) {
                JSONValue value = action.arguments;
                foreach (key; path.split(".")) {
                    value = (value.type == JSONType.object) ? get(value, key) : JSONValue(null);
                }
                bool allowed = false;
                foreach (candidate; getArray(definition, "allowValues")) {
                    if (equals(value, candidate)) allowed = true;
                }
                return Decision(allowed, allowed ? "" : "denied");
            }
            return allow04(action);
        }

        auto options = new Options(model);
        options.tools = registry;
        options.policy = &policy;
        options.requirePolicy = true;
        options.allowNoPolicy = false;
        options.toolScopeProvided = true;
        options.toolScope = names.dup;
        options.allowAllTools = false;
        options.requireToolScope = true;
        options.events = sink;
        options.maxSteps = getInt(vector, "maxSteps", 8);

        void beforeTool(ToolCallState state, string runId, string sessionId) {
            bool hasDeepPatch = hasKey(vector, "beforeToolDeepPatch");
            bool hasPatch = hasKey(vector, "beforeToolPatch");
            if (hasDeepPatch || hasPatch) {
                auto patch = copy04(hasDeepPatch ? get(vector, "beforeToolDeepPatch")
                                                 : get(vector, "beforeToolPatch"));
                mergeJsonObject(state.call.arguments, patch);
            }
            auto renameTo = optString(vector, "beforeToolRename");
            if (renameTo !is null) state.call.name = renameTo;
        }
        options.beforeToolMiddleware ~= &beforeTool;

        if (hasKey(vector, "interruptTool") &&
                get(vector, "interruptTool").type == JSONType.string) {
            options.interruptOn = [getString(vector, "interruptTool")];
            string mode = getString(vector, "interrupt");
            InterruptDecision onInterrupt(Interrupt interrupt) {
                if (hasKey(vector, "approvalCallbackPatch")) {
                    auto patch = copy04(get(vector, "approvalCallbackPatch"));
                    mergeJsonObject(interrupt.call.arguments, patch);
                }
                if (mode == "edit") {
                    return InterruptDecision(INTERRUPT_EDIT,
                        copy04(get(vector, "interruptArguments")));
                }
                if (mode == "reject") {
                    return InterruptDecision(INTERRUPT_REJECT, JSONValue(null), "",
                        "fixture rejected");
                }
                return InterruptDecision(INTERRUPT_APPROVE);
            }
            options.onInterruptDecision = &onInterrupt;
        }

        Throwable failure;
        RunResult result;
        bool hasResult = false;
        try {
            auto runner = new Runner(options);
            result = runner.run(Session("gov04"), "go");
            hasResult = true;
        } catch (Throwable error) {
            failure = error;
        }
        auto expectation = get(vector, "expect");
        JSONValue[] outcomes;
        if (hasKey(expectation, "acceptedOutcomes")) {
            outcomes = getArray(expectation, "acceptedOutcomes");
        } else {
            outcomes = [expectation];
        }
        bool matches(JSONValue expected) {
            bool expectError = getBool(expected, "error", false);
            if (expectError != (failure !is null)) return false;
            if (hasKey(expected, "errorCode")) {
                auto praxoErr = cast(PraxoError) failure;
                if (praxoErr is null || praxoErr.code != getString(expected, "errorCode")) return false;
            }
            if (hasKey(expected, "errorContains")) {
                if (failure is null ||
                        failure.msg.indexOf(getString(expected, "errorContains")) < 0) return false;
            }
            if (hasKey(expected, "output")) {
                if (!hasResult || result.output != getString(expected, "output")) return false;
            }
            if (hasKey(expected, "toolInvocations")) {
                if (cast(long) invoked.length != getInt(expected, "toolInvocations")) return false;
            }
            if (hasKey(expected, "events")) {
                JSONValue[] arr;
                foreach (eventName; sink.events) arr ~= JSONValue(eventName);
                if (!equals(JSONValue(arr), get(expected, "events"))) return false;
            }
            if (hasKey(expected, "invokedArguments") &&
                    !equals(JSONValue(invoked), get(expected, "invokedArguments"))) return false;
            if (hasKey(expected, "invokedToolNames")) {
                JSONValue[] arr;
                foreach (name; invokedNames) arr ~= JSONValue(name);
                if (!equals(JSONValue(arr), get(expected, "invokedToolNames"))) return false;
            }
            if (hasKey(expected, "lastAuthorizedToolName")) {
                if (!hasLastAuthorized || lastAuthorized != getString(expected, "lastAuthorizedToolName")) {
                    return false;
                }
            }
            return true;
        }
        bool matched = false;
        foreach (expected; outcomes) {
            if (matches(expected)) matched = true;
        }
        check04(matched, getString(vector, "id") ~ ": failure=" ~
            (failure is null ? "null" : failure.toString()) ~
            " effects=" ~ to!string(invoked.length) ~
            " result=" ~ (hasResult ? result.output : "<none>"));
        if (failure is null && invoked.length > 0) {
            auto history = model.history[model.history.length - 1];
            ToolCall[] calls;
            Message[] results;
            foreach (message; history) {
                foreach (call; message.toolCalls) calls ~= call;
                if (message.role == TOOL) results ~= message;
            }
            check04(calls.length == invoked.length, "final history call count");
            foreach (index, call; calls) {
                check04(equals(call.arguments, invoked[index]), "final arguments/history");
                check04(call.name == invokedNames[index], "final names/history");
            }
            check04(calls.length == results.length, "final ids/history count");
            foreach (index, message; results) {
                check04(message.toolId == calls[index].id, "final ids/history");
            }
        }
        common++;
    }
    check04(common == 11 && skipped == 1, "complete active governance inventory");
    writeln("SPEC04 governance common=", common, " passed; skipped=", skipped,
        " Go-only on-tool-call seam");
}
