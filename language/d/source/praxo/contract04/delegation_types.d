module praxo.contract04.delegation_types;

import core.thread : Thread;
import core.time : msecs, MonoTime;
import std.algorithm : canFind, sort;
import std.conv : to;

import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue;
import praxo.models : Action, RunResult;
import praxo.contract04.config_schema : isPortableInt;
import praxo.contract04.config_types : Contract04Policy;

immutable string[] CONTRACT04_FORBIDDEN_RESET_KEYS = [
    "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy"
];

string[] uniqueSortedNames(string[] values) {
    string[] copy;
    foreach (v; values) if (!copy.canFind(v)) copy ~= v;
    sort(copy);
    return copy;
}

string[] intersectNames(string[] a, string[] b) {
    string[] result;
    foreach (v; a) if (b.canFind(v) && !result.canFind(v)) result ~= v;
    sort(result);
    return result;
}

string[] jsonStringArray(JSONValue value) {
    string[] result;
    if (value.type == JSONType.array) {
        foreach (item; value.array) if (item.type == JSONType.string) result ~= item.str;
    }
    return result;
}

long portableIntField(JSONValue value, string label) {
    if (!isPortableInt(value, 0)) {
        throw new PraxoError("AGENT_INVALID_OPTIONS", "invalid portable integer: " ~ label);
    }
    if (value.type == JSONType.uinteger) return cast(long) value.uinteger;
    return value.integer;
}

void rejectDelegation(string outcome, string unit) {
    string code;
    switch (outcome) {
        case "scope-denied":
            code = unit == "childRuns" ? "AGENT_INVALID_OPTIONS" : "AGENT_TOOL_NOT_ALLOWED";
            break;
        case "policy-denied":
            code = "AGENT_POLICY_DENIED";
            break;
        case "policy-error":
            code = "POLICY_ERROR";
            break;
        case "cancelled":
            code = "AGENT_CANCELLED";
            break;
        case "budget-denied":
            if (unit == "modelCalls") code = "AGENT_MODEL_CALL_LIMIT";
            else if (unit == "toolCalls") code = "AGENT_TOOL_CALL_LIMIT";
            else code = "AGENT_INVALID_OPTIONS";
            break;
        default:
            code = "AGENT_INVALID_OPTIONS";
            break;
    }
    throw new PraxoError(code, "governed delegation " ~ outcome);
}

class Contract04Parent {
    package(praxo.contract04) Contract04Parent parentNode;
    package(praxo.contract04) int depthValue;
    package(praxo.contract04) string[] toolNamesValue;
    package(praxo.contract04) string[] delegableValue;
    package(praxo.contract04) string[] deniedValue;
    package(praxo.contract04) Contract04Policy[] policiesValue;
    package(praxo.contract04) bool policyErrorValue;
    package(praxo.contract04) bool cancelledValue;

    private Object lockFn;
    private bool delegate(Contract04Parent) cancelledFn;

    package(praxo.contract04) this(Object lockFn, Contract04Parent parentNode,
            int depthValue, string[] toolNamesValue, string[] delegableValue,
            string[] deniedValue, Contract04Policy[] policiesValue,
            bool policyErrorValue, bool delegate(Contract04Parent) cancelledFn) {
        this.lockFn = lockFn;
        this.parentNode = parentNode;
        this.depthValue = depthValue;
        this.toolNamesValue = toolNamesValue.dup;
        this.delegableValue = delegableValue.dup;
        this.deniedValue = deniedValue.dup;
        this.policiesValue = policiesValue.dup;
        this.policyErrorValue = policyErrorValue;
        this.cancelledValue = false;
        this.cancelledFn = cancelledFn;
    }

    int depth() {
        return depthValue;
    }

    string[] tools() {
        return toolNamesValue.dup;
    }

    bool isCancelled() {
        return cancelledFn !is null ? cancelledFn(this) : cancelledValue;
    }
}

class Contract04Admission {
    string outcome;
    Contract04Parent parent;

    this(string outcome, Contract04Parent parent = null) {
        this.outcome = outcome;
        this.parent = parent;
    }
}

class Contract04Reservation {
    package(praxo.contract04) Contract04Parent node;
    package(praxo.contract04) string unit;
    package(praxo.contract04) string tool;
    package(praxo.contract04) Action action;
    package(praxo.contract04) bool hasAction;
    package(praxo.contract04) string identity;

    package(praxo.contract04) this(Contract04Parent node, string unit, string tool,
            Action action, bool hasAction, string identity) {
        this.node = node;
        this.unit = unit;
        this.tool = tool;
        this.action = action;
        this.hasAction = hasAction;
        this.identity = identity;
    }

    string unitName() { return unit; }
    string toolName() { return tool; }
}

class Contract04ReservationResult {
    string outcome;
    Contract04Reservation reservation;

    this(string outcome, Contract04Reservation reservation = null) {
        this.outcome = outcome;
        this.reservation = reservation;
    }
}

class Contract04TaskResult {
    string state;
    RunResult result;
    Throwable error;

    this(string state, RunResult result = RunResult.init, Throwable error = null) {
        this.state = state;
        this.result = result;
        this.error = error;
    }
}

class Contract04Task {
    package(praxo.contract04) Object lockObj;
    package(praxo.contract04) Contract04Parent node;
    package(praxo.contract04) string stateValue = "queued";
    package(praxo.contract04) bool doneValue = false;
    package(praxo.contract04) RunResult resultValue;
    package(praxo.contract04) Throwable errorValue;
    private RunResult delegate() runFn;
    private void delegate() onCompleteFn;

    package(praxo.contract04) this(Object lockObj, Contract04Parent node,
            RunResult delegate() runFn, void delegate() onCompleteFn) {
        this.lockObj = lockObj;
        this.node = node;
        this.runFn = runFn;
        this.onCompleteFn = onCompleteFn;
    }

    Contract04Parent parent() {
        return node;
    }

    string state() {
        synchronized (lockObj) {
            return stateValue;
        }
    }

    bool done() {
        synchronized (lockObj) {
            return doneValue;
        }
    }

    RunResult result() {
        synchronized (lockObj) {
            return resultValue;
        }
    }

    Throwable error() {
        synchronized (lockObj) {
            return errorValue;
        }
    }

    Contract04TaskResult wait(long timeoutMs = 10000) {
        auto deadline = MonoTime.currTime + timeoutMs.msecs;
        while (true) {
            synchronized (lockObj) {
                if (doneValue) {
                    return new Contract04TaskResult(stateValue, resultValue, errorValue);
                }
            }
            if (MonoTime.currTime >= deadline) {
                throw new Exception("contract04 delegation task wait timed out");
            }
            Thread.sleep(1.msecs);
        }
    }

    package(praxo.contract04) void executeBody() {
        RunResult r;
        Throwable failure;
        try {
            r = runFn();
        } catch (Throwable error) {
            failure = error;
        }
        synchronized (lockObj) {
            if (!doneValue) {
                if (node.cancelledValue) {
                    resultValue = RunResult.init;
                    errorValue = null;
                    stateValue = "cancelled";
                } else {
                    resultValue = r;
                    errorValue = failure;
                    stateValue = failure is null ? "completed" : "failed";
                }
                doneValue = true;
                if (onCompleteFn !is null) onCompleteFn();
            }
        }
    }
}
