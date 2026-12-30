module governance;

import std.json : JSONValue;
import std.stdio : writeln;

import praxo.contract04.config_types : Contract04Policy;
import praxo.contract04.delegation : Contract04Delegation;
import praxo.json : getString;
import praxo.models : Action, Decision;

void check(bool condition, string message) {
    if (!condition) throw new Exception("governance: " ~ message);
}

JSONValue objectWith(string key, string value) {
    JSONValue[string] map;
    map[key] = JSONValue(value);
    return JSONValue(map);
}

string targetOf(Action action) {
    auto target = getString(action.arguments, "target");
    return target is null ? "" : target;
}

Decision permissiveRecord(Action action) {
    if (action.kind == "model.generate") return Decision(true, "");
    if (action.kind == "tool.invoke" && action.toolName == "record") {
        return Decision(true, "");
    }
    return Decision(false, "child may only record");
}

Decision parentBlocked(Action action) {
    if (action.kind == "model.generate") return Decision(true, "");
    if (action.kind != "tool.invoke" || action.toolName != "record") {
        return Decision(false, "parent tool is not allowed");
    }
    if (targetOf(action) == "blocked") return Decision(false, "blocked target");
    return Decision(true, "");
}

Decision parentDeniesTools(Action action) {
    if (action.kind == "model.generate") return Decision(true, "");
    return Decision(false, "parent denies tools");
}

Action recordAction(string target) {
    Action action;
    action.kind = "tool.invoke";
    action.sessionId = "governance-child";
    action.toolName = "record";
    action.arguments = objectWith("target", target);
    return action;
}

Contract04Delegation makeManager(long children = 4, long models = 4,
        long tools = 4, Contract04Policy[] policies = null) {
    JSONValue[string] limits;
    limits["childRuns"] = JSONValue(children);
    limits["modelCalls"] = JSONValue(models);
    limits["toolCalls"] = JSONValue(tools);
    return new Contract04Delegation(JSONValue(1L), JSONValue(limits),
        ["record", "write"], ["record"], ["record", "write"],
        null, policies);
}

void main() {
    Contract04Policy permissive = (Action action) { return permissiveRecord(action); };
    Contract04Policy denyAll = (Action action) { return parentDeniesTools(action); };
    Contract04Policy blockedParent = (Action action) { return parentBlocked(action); };
    auto scopeManager = makeManager(2, 2, 2);
    check(scopeManager.admit(scopeManager.root, ["write"], "escape").outcome ==
        "scope-denied", "child scope narrowing");
    auto scopeChild = scopeManager.admit(scopeManager.root, ["record"], "child");
    check(scopeChild.outcome == "admitted" && scopeChild.parent !is null,
        "child admission");
    check(scopeManager.effects == 0, "scope denial has zero effects");

    auto composed = makeManager(4, 4, 4, [denyAll]);
    auto composedChild = composed.admit(
        composed.root, ["record"], "child", null, permissive);
    check(composedChild.outcome == "admitted" && composedChild.parent !is null,
        "composed child admission");
    check(composed.call(composedChild.parent, "toolCalls", "record",
        recordAction("sibling"), true) == "policy-denied",
        "parent/child policy composition");
    check(composed.effects == 0, "policy composition has zero effects");

    auto budget = makeManager(2, 2, 1);
    auto first = budget.admit(budget.root, ["record"], "first");
    auto second = budget.admit(budget.root, ["record"], "second");
    check(first.outcome == "admitted" && second.outcome == "admitted",
        "sibling admissions");
    check(budget.call(first.parent, "toolCalls", "record",
        recordAction("sibling"), true) == "dispatched",
        "first sibling dispatch");
    check(budget.call(second.parent, "toolCalls", "record",
        recordAction("sibling"), true) == "budget-denied",
        "shared sibling budget");
    check(budget.effects == 1 && budget.consumed["toolCalls"] == 1,
        "sibling budget preserves single effect");

    auto limited = makeManager(1, 2, 2);
    check(limited.admit(limited.root, ["record"], "first").outcome == "admitted",
        "first child");
    check(limited.admit(limited.root, ["record"], "second").outcome ==
        "budget-denied", "child count limit");

    auto depth = makeManager(4, 2, 2);
    auto depthChild = depth.admit(depth.root, ["record"], "child");
    check(depthChild.outcome == "admitted" && depthChild.parent !is null,
        "depth child");
    check(depth.admit(depthChild.parent, ["record"], "grandchild").outcome ==
        "depth-denied", "depth limit");

    auto cancel = makeManager(2, 2, 2);
    auto cancelChild = cancel.admit(cancel.root, ["record"], "child");
    check(cancelChild.outcome == "admitted" && cancelChild.parent !is null,
        "cancel child");
    check(cancel.cancel(cancelChild.parent) == "cancelled", "cancellation");
    check(cancel.call(cancelChild.parent, "toolCalls", "record",
        recordAction("cancel"), true) == "cancelled",
        "cancellation blocks later calls");
    check(cancel.effects == 0, "cancellation has zero effects");

    auto edited = makeManager(4, 4, 4, [blockedParent]);
    auto editChild = edited.admit(
        edited.root, ["record"], "edit", null, permissive);
    check(editChild.outcome == "admitted" && editChild.parent !is null,
        "edit child");
    check(edited.call(editChild.parent, "toolCalls", "record",
        recordAction("blocked"), true) == "policy-denied",
        "final-argument reauthorization");
    check(edited.effects == 0,
        "final-argument reauthorization has zero effects");

    writeln("D advanced delegation governance: 6/6 passed");
}
