module praxo.contract04.delegation;

public import praxo.contract04.delegation_types;

import core.thread : Thread;
import std.algorithm : canFind;
import std.conv : to;

import praxo.agent : Model, Registry, Tool;
import praxo.errors : PraxoError;
import praxo.hitl : InterruptHandler;
import praxo.json : JSONType, JSONValue, get, getBool, hasKey;
import praxo.models : Action, RunResult, Session;
import praxo.contract04.config_types : Contract04Policy;
import praxo.contract04.json_strict : copyContractJson, emptyJsonObject;

class Contract04Delegation {
    private int maxDepthValue;
    private long[string] limitsValue;
    private Contract04Parent rootValue;
    private Tool[string] frozenTools;
    private Contract04Parent[] allNodes;
    private bool[Contract04Parent] nodeSet;
    private bool[string] identities;
    private Contract04Reservation[string] reservations;
    private bool[string] usedReservations;
    private long[string] consumedValue;
    private long effectsValue = 0;
    private long sequence = 0;
    private int workers;
    private int queueCapacity;
    private Contract04Task[] queue;
    private Contract04Task[] tasks;
    private int active = 0;
    private bool paused = false;
    private Object lockObj;

    this(JSONValue maxDepth, JSONValue limits, string[] tools, string[] delegable,
            string[] ceiling, Registry registry = null, Contract04Policy[] policies = null,
            string[] deniedTools = null, bool policyError = false, int workers = 1,
            int queueCapacity = 64) {
        this.lockObj = new Object;
        initState(maxDepth, limits, tools, delegable, ceiling, registry, policies,
            deniedTools, policyError, workers, queueCapacity);
    }

    this(JSONValue rootConfig, Registry registry = null, Contract04Policy[] policies = null,
            int workers = 1, int queueCapacity = 64) {
        this.lockObj = new Object;
        initState(get(rootConfig, "maxDepth"), get(rootConfig, "limits"),
            jsonStringArray(get(rootConfig, "tools")),
            jsonStringArray(get(rootConfig, "delegable")),
            jsonStringArray(get(rootConfig, "ceiling")), registry, policies,
            jsonStringArray(get(rootConfig, "deniedTools")), getBool(rootConfig, "policyError", false),
            workers, queueCapacity);
    }

    private void initState(JSONValue maxDepth, JSONValue limits, string[] tools,
            string[] delegable, string[] ceiling, Registry registry,
            Contract04Policy[] policies, string[] deniedTools, bool policyError,
            int workers, int queueCapacity) {
        maxDepthValue = cast(int) portableIntField(maxDepth, "maxDepth");
        if (limits.type != JSONType.object || limits.object.length != 3) {
            throw new PraxoError("AGENT_INVALID_OPTIONS", "three explicit budgets required");
        }
        foreach (unit; ["childRuns", "modelCalls", "toolCalls"]) {
            if (!hasKey(limits, unit)) {
                throw new PraxoError("AGENT_INVALID_OPTIONS", "three explicit budgets required");
            }
            limitsValue[unit] = portableIntField(get(limits, unit), unit);
            consumedValue[unit] = 0;
        }
        if (workers < 1 || workers > 1024 || queueCapacity < 1 || queueCapacity > 2147483647) {
            throw new PraxoError("AGENT_INVALID_OPTIONS", "invalid worker bound");
        }
        this.workers = workers;
        this.queueCapacity = queueCapacity;
        auto frozen = intersectNames(tools, ceiling);
        foreach (name; frozen) {
            if (registry is null) continue;
            try {
                auto tool = registry.get(name);
                if (tool !is null) frozenTools[name] = tool;
            } catch (Exception) {
            }
        }
        rootValue = new Contract04Parent(lockObj, null, 0, frozen, uniqueSortedNames(delegable),
            uniqueSortedNames(deniedTools), policies is null ? [] : policies.dup, policyError,
            &isNodeCancelled);
        nodeSet[rootValue] = true;
        allNodes ~= rootValue;
        identities["root"] = true;
    }

    int maxDepth() { return maxDepthValue; }

    long[string] limits() {
        synchronized (lockObj) {
            return ["childRuns": limitsValue["childRuns"],
                "modelCalls": limitsValue["modelCalls"],
                "toolCalls": limitsValue["toolCalls"]];
        }
    }

    Contract04Parent root() { return rootValue; }

    long[string] consumed() {
        synchronized (lockObj) {
            return ["childRuns": consumedValue["childRuns"],
                "modelCalls": consumedValue["modelCalls"],
                "toolCalls": consumedValue["toolCalls"]];
        }
    }

    long effects() {
        synchronized (lockObj) {
            return effectsValue;
        }
    }

    package(praxo.contract04) Tool frozenTool(string name) {
        synchronized (lockObj) {
            if (name !in frozenTools) return null;
            return frozenTools[name];
        }
    }

    package(praxo.contract04) bool hasNode(Contract04Parent node) {
        synchronized (lockObj) {
            return node !is null && (node in nodeSet);
        }
    }

    package(praxo.contract04) bool isNodeCancelled(Contract04Parent node) {
        synchronized (lockObj) {
            return node is null || node.cancelledValue;
        }
    }

    private bool availableLocked(string unit) {
        long held = 0;
        foreach (key, item; reservations) {
            if (item.unit == unit) held++;
        }
        return consumedValue[unit] + held < limitsValue[unit];
    }

    private Contract04Admission admitLocked(Contract04Parent parent, string[] tools,
            string identity, string[] deniedTools, Contract04Policy policy, JSONValue request) {
        if (request.type == JSONType.object) {
            foreach (forbidden; CONTRACT04_FORBIDDEN_RESET_KEYS) {
                if (hasKey(request, forbidden)) {
                    return new Contract04Admission("reset-denied");
                }
            }
        }
        if (parent is null || (parent !in nodeSet)) {
            return new Contract04Admission("parent-denied");
        }
        if (parent.cancelledValue) return new Contract04Admission("cancelled");
        string id = identity.length == 0 ? "child-" ~ (++sequence).to!string : identity;
        if (id in identities) return new Contract04Admission("identity-denied");
        if (parent.depthValue + 1 > maxDepthValue) return new Contract04Admission("depth-denied");
        auto names = uniqueSortedNames(tools);
        auto allowedScope = intersectNames(parent.toolNamesValue, parent.delegableValue);
        foreach (name; names) {
            if (!allowedScope.canFind(name)) return new Contract04Admission("scope-denied");
        }
        if (!availableLocked("childRuns")) return new Contract04Admission("budget-denied");
        consumedValue["childRuns"] += 1;
        auto childPolicies = parent.policiesValue.dup;
        if (policy !is null) childPolicies ~= policy;
        auto node = new Contract04Parent(lockObj, parent, parent.depthValue + 1, names,
            intersectNames(names, parent.delegableValue),
            uniqueSortedNames(parent.deniedValue ~ (deniedTools is null ? [] : deniedTools)),
            childPolicies, parent.policyErrorValue, &isNodeCancelled);
        nodeSet[node] = true;
        allNodes ~= node;
        identities[id] = true;
        return new Contract04Admission("admitted", node);
    }

    Contract04Admission admit(Contract04Parent parent, string[] tools,
            string identity = null, string[] deniedTools = null,
            Contract04Policy policy = null, JSONValue request = JSONValue.init) {
        synchronized (lockObj) {
            return admitLocked(parent, tools, identity, deniedTools, policy, request);
        }
    }

    private string authorizeLocked(Contract04Parent node, string unit, string tool,
            Action action, bool hasAction) {
        if (node is null || (node !in nodeSet)) return "parent-denied";
        if (node.cancelledValue) return "cancelled";
        if (unit != "modelCalls" && unit != "toolCalls") return "unit-denied";
        if (unit == "toolCalls" && !node.toolNamesValue.canFind(tool)) return "scope-denied";
        if (node.policyErrorValue) return "policy-error";
        if (unit == "toolCalls" && node.deniedValue.canFind(tool)) return "policy-denied";
        foreach (policyFn; node.policiesValue) {
            Action pa;
            pa.kind = hasAction && action.kind.length > 0 ? action.kind
                : (unit == "modelCalls" ? "model.generate" : "tool.invoke");
            pa.sessionId = action.sessionId;
            pa.toolName = tool.length > 0 ? tool : action.toolName;
            pa.arguments = hasAction ? copyContractJson(action.arguments)
                : emptyJsonObject();
            try {
                auto decision = policyFn(pa);
                if (!decision.allowed) return "policy-denied";
            } catch (Exception) {
                return "policy-error";
            }
        }
        return "allowed";
    }

    string authorizeCode(Contract04Parent node, string unit, string tool = null,
            Action action = Action.init, bool hasAction = false) {
        synchronized (lockObj) {
            return authorizeLocked(node, unit, tool, action, hasAction);
        }
    }

    private Contract04ReservationResult reserveLocked(Contract04Parent parent,
            string unit, string identity, string tool, Action action, bool hasAction) {
        auto auth = authorizeLocked(parent, unit, tool, action, hasAction);
        if (auth != "allowed") return new Contract04ReservationResult(auth);
        if (identity in usedReservations) return new Contract04ReservationResult("reservation-denied");
        if (!availableLocked(unit)) return new Contract04ReservationResult("budget-denied");
        Action savedAction;
        savedAction.kind = action.kind;
        savedAction.sessionId = action.sessionId;
        savedAction.toolName = action.toolName;
        savedAction.arguments = hasAction ? copyContractJson(action.arguments)
            : emptyJsonObject();
        auto reservation = new Contract04Reservation(parent, unit, tool, savedAction,
            hasAction, identity);
        usedReservations[identity] = true;
        reservations[identity] = reservation;
        return new Contract04ReservationResult("reserved", reservation);
    }

    Contract04ReservationResult reserve(Contract04Parent parent, string unit,
            string identity, string tool = null, Action action = Action.init,
            bool hasAction = false) {
        synchronized (lockObj) {
            return reserveLocked(parent, unit, identity, tool, action, hasAction);
        }
    }

    private string dispatchLocked(Contract04Reservation target) {
        if (target is null) return "reservation-denied";
        string foundKey;
        bool found = false;
        foreach (key, item; reservations) {
            if (item is target) {
                foundKey = key;
                found = true;
                break;
            }
        }
        if (!found) return "reservation-denied";
        auto saved = reservations[foundKey];
        reservations.remove(foundKey);
        auto auth = authorizeLocked(saved.node, saved.unit, saved.tool, saved.action, saved.hasAction);
        if (auth != "allowed") return auth;
        consumedValue[saved.unit] += 1;
        if (saved.unit == "toolCalls") effectsValue += 1;
        return "dispatched";
    }

    string dispatch(Contract04Reservation target) {
        synchronized (lockObj) {
            return dispatchLocked(target);
        }
    }

    string release(Contract04Reservation target) {
        synchronized (lockObj) {
            if (target is null) return "reservation-denied";
            string foundKey;
            bool found = false;
            foreach (key, item; reservations) {
                if (item is target) {
                    foundKey = key;
                    found = true;
                    break;
                }
            }
            if (!found) return "reservation-denied";
            reservations.remove(foundKey);
            return "released";
        }
    }

    string call(Contract04Parent parent, string unit, string tool = null,
            Action action = Action.init, bool hasAction = false) {
        synchronized (lockObj) {
            string key = "call-" ~ (++sequence).to!string;
            auto reserved = reserveLocked(parent, unit, key, tool, action, hasAction);
            if (reserved.outcome != "reserved") return reserved.outcome;
            return dispatchLocked(reserved.reservation);
        }
    }

    string cancel(Contract04Parent parent) {
        synchronized (lockObj) {
            if (parent is null || (parent !in nodeSet)) return "parent-denied";
            foreach (node; allNodes) {
                auto cur = node;
                while (cur !is null) {
                    if (cur is parent) {
                        node.cancelledValue = true;
                        break;
                    }
                    cur = cur.parentNode;
                }
            }
            string[] toRemove;
            foreach (key, item; reservations) {
                if (item.node.cancelledValue) toRemove ~= key;
            }
            foreach (key; toRemove) reservations.remove(key);
            foreach (task; tasks) {
                if (task.node.cancelledValue && task.stateValue == "queued") {
                    task.stateValue = "cancelled";
                    task.doneValue = true;
                }
            }
            Contract04Task[] kept;
            foreach (task; queue) {
                if (task.node.cancelledValue && task.stateValue == "cancelled") {
                    continue;
                }
                kept ~= task;
            }
            queue = kept;
            return "cancelled";
        }
    }

    void pause() {
        synchronized (lockObj) {
            paused = true;
        }
    }

    void resume() {
        synchronized (lockObj) {
            paused = false;
            pumpLocked();
        }
    }

    Contract04Task launchAgent(Contract04Parent parent, string[] tools, Model model,
            Session session, string prompt, Contract04Policy policy = null,
            JSONValue request = JSONValue.init, InterruptHandler onInterruptDecision = null,
            string[] interruptOn = null) {
        synchronized (lockObj) {
            long queuedCount = 0;
            foreach (t; queue) if (t.stateValue == "queued") queuedCount++;
            if (queuedCount + active >= queueCapacity + workers) {
                rejectDelegation("queue-denied", "childRuns");
            }
            auto admission = admitLocked(parent, tools, null, null, policy, request);
            if (admission.parent is null) rejectDelegation(admission.outcome, "childRuns");
            auto boundModel = model;
            auto boundSession = session;
            auto boundPrompt = prompt;
            auto boundInterrupt = onInterruptDecision;
            auto boundInterruptOn = interruptOn.dup;
            auto boundNode = admission.parent;
            auto self = this;
            auto task = new Contract04Task(lockObj, boundNode, delegate RunResult() {
                return self.runAgent(boundNode, boundModel, boundSession, boundPrompt,
                    boundInterrupt, boundInterruptOn);
            }, () => self.onTaskComplete());
            tasks ~= task;
            queue ~= task;
            pumpLocked();
            return task;
        }
    }

    package(praxo.contract04) void onTaskComplete() {
        synchronized (lockObj) {
            if (active > 0) active--;
            pumpLocked();
        }
    }

    RunResult runAgent(Contract04Parent parent, Model model, Session session,
            string prompt, InterruptHandler onInterruptDecision = null,
            string[] interruptOn = null) {
        import praxo.contract04.delegation_agent : runDelegatedAgent;
        return runDelegatedAgent(this, parent, model, session, prompt,
            onInterruptDecision, interruptOn);
    }

    private void pumpLocked() {
        while (!paused && active < workers) {
            Contract04Task nextTask = null;
            while (queue.length > 0) {
                auto candidate = queue[0];
                queue = queue[1 .. $];
                if (candidate.stateValue != "queued") continue;
                if (candidate.node.cancelledValue) {
                    candidate.stateValue = "cancelled";
                    candidate.doneValue = true;
                    continue;
                }
                nextTask = candidate;
                break;
            }
            if (nextTask is null) return;
            nextTask.stateValue = "running";
            active++;
            auto taskRef = nextTask;
            try {
                auto worker = new Thread(delegate void() {
                    taskRef.executeBody();
                });
                worker.isDaemon = true;
                worker.start();
            } catch (Throwable failure) {
                active--;
                throw failure;
            }
        }
    }
}
