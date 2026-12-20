module praxo.candidate.snapshot;

import std.algorithm : canFind;
import praxo.agent : Model, Registry, Tool;
import praxo.candidate.execution : BeforeToolHandler, Cancellation, Metrics,
    OutcomeLedger, RunEndpoint, ToolResultObserver;
import praxo.errors : PraxoError;
import praxo.hitl : InterruptApproval, InterruptHandler;
import praxo.json : JSONType, JSONValue;
import praxo.middleware : ModelMiddleware;
import praxo.models : Action, Decision, StreamPart, ToolCall, ToolSpec;
import praxo.runtime : ContextBudget, EventSink;

package class RegistrySnapshot {
    private Tool[string] bound;
    private ToolSpec[] snapshot;

    this(Tool[string] bound, ToolSpec[] snapshot) {
        this.bound = bound;
        this.snapshot = snapshot;
    }

    Tool get(string name) {
        if (name !in bound) throw new PraxoError("TOOL_NOT_FOUND",
            "tool not found: " ~ name);
        return bound[name];
    }

    ToolSpec[] specs() {
        return snapshot.dup;
    }

    bool has(string name) {
        return (name in bound) !is null;
    }
}

package string[] registryNames(Registry registry) {
    if (registry is null) return [];
    string[] names;
    foreach (spec; registry.specs()) names ~= spec.name;
    return names;
}

package RegistrySnapshot snapshotRegistry(Registry registry, string[] names) {
    Tool[string] bound;
    ToolSpec[] specs;
    if (registry !is null) {
        foreach (spec; registry.specs()) {
            if (names.canFind(spec.name)) {
                bound[spec.name] = registry.get(spec.name);
                specs ~= spec;
            }
        }
    }
    return new RegistrySnapshot(bound, specs);
}

package RegistrySnapshot scopedRegistry(RegistrySnapshot source, string[] names) {
    Tool[string] bound;
    ToolSpec[] specs;
    foreach (spec; source.snapshot) {
        if (names.canFind(spec.name)) {
            bound[spec.name] = source.bound[spec.name];
            specs ~= spec;
        }
    }
    return new RegistrySnapshot(bound, specs);
}

package class Effective {
    Model model;
    RegistrySnapshot tools;
    EventSink events;
    Decision delegate(Action) policy;
    string systemPrompt;
    ContextBudget* context;
    long maxSteps;
    long maxTokens;
    string[] interruptOn;
    InterruptHandler onInterruptDecision;
    InterruptApproval onInterrupt;
    BeforeToolHandler[] beforeToolMiddleware;
    ModelMiddleware[] modelMiddleware;
    ToolResultObserver onToolResult;
    RunEndpoint onRunError;
    RunEndpoint onCleanup;
    Cancellation cancellation;
    Metrics metrics;
    void delegate(string) onDelta;
    void delegate(StreamPart) onStream;
    string[] allowedNames;
    long deadlineMs = -1;
    OutcomeLedger outcomeLedger;
}

package struct InterruptOutcome {
    bool skip;
    bool edited;
    string response;
}

package ToolCall cloneToolCall(ToolCall call) {
    return ToolCall(call.id, call.name, copyJson(call.arguments));
}

package JSONValue copyJson(JSONValue value) {
    switch (value.type) {
        case JSONType.null_:
            return JSONValue(null);
        case JSONType.string:
            return JSONValue(value.str);
        case JSONType.integer:
            return JSONValue(value.integer);
        case JSONType.uinteger:
            return JSONValue(value.uinteger);
        case JSONType.float_:
            return JSONValue(value.floating);
        case JSONType.true_:
            return JSONValue(true);
        case JSONType.false_:
            return JSONValue(false);
        case JSONType.array:
            JSONValue[] items;
            foreach (item; value.array) items ~= copyJson(item);
            return JSONValue(items);
        case JSONType.object:
            JSONValue[string] result;
            foreach (key, item; value.object) result[key] = copyJson(item);
            return JSONValue(result);
        default:
            return JSONValue(null);
    }
}
