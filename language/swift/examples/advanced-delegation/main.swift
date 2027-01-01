import Foundation
import PraxoCore

func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw PraxoError("GOVERNANCE", message)
    }
}

func childNode(_ admission: Contract04Admission,
               _ label: String) throws -> Contract04Parent {
    try check(admission.outcome == "admitted", label)
    guard let parent = admission.parent else {
        throw PraxoError("GOVERNANCE", "missing admitted parent")
    }
    return parent
}

func permissiveRecord(_ action: Action) -> Decision {
    if action.kind == "model.generate" { return Decision(allowed: true) }
    if action.kind == "tool.invoke" && action.toolName == "record" {
        return Decision(allowed: true)
    }
    return Decision(allowed: false, reason: "child may only record")
}

func parentBlocked(_ action: Action) -> Decision {
    if action.kind == "model.generate" { return Decision(allowed: true) }
    guard action.kind == "tool.invoke", action.toolName == "record" else {
        return Decision(allowed: false, reason: "parent tool is not allowed")
    }
    let target = action.arguments?["target"] as? String ?? ""
    if target == "blocked" {
        return Decision(allowed: false, reason: "blocked target")
    }
    return Decision(allowed: true)
}

func parentDeniesTools(_ action: Action) -> Decision {
    if action.kind == "model.generate" { return Decision(allowed: true) }
    return Decision(allowed: false, reason: "parent denies tools")
}

func recordAction(_ target: String) -> Action {
    Action(kind: "tool.invoke", sessionID: "governance-child",
           toolName: "record", arguments: ["target": target])
}

func makeManager(children: Int = 4, models: Int = 4, tools: Int = 4,
                 policies: [Contract04Policy] = []) throws -> Contract04Delegation {
    try Contract04Delegation(
        maxDepth: 1,
        limits: ["childRuns": children, "modelCalls": models,
                 "toolCalls": tools],
        tools: ["record", "write"], delegable: ["record"],
        ceiling: ["record", "write"], policies: policies)
}

func main() throws {
    let scope = try makeManager(children: 2, models: 2, tools: 2)
    try check(scope.admit(parent: scope.root, tools: ["write"],
                          identity: "escape").outcome == "scope-denied",
              "child scope narrowing")
    _ = try childNode(scope.admit(parent: scope.root, tools: ["record"],
                                  identity: "child"),
                      "child admission")
    try check(scope.effects == 0, "scope denial has zero effects")
    scope.shutdown()

    let composed = try makeManager(policies: [parentDeniesTools])
    let composedChild = try childNode(
        composed.admit(parent: composed.root, tools: ["record"],
                       identity: "child", policy: permissiveRecord),
        "composed child admission")
    try check(composed.call(composedChild, unit: "toolCalls", tool: "record",
                            action: recordAction("sibling")) == "policy-denied",
              "parent/child policy composition")
    try check(composed.effects == 0, "policy composition has zero effects")
    composed.shutdown()

    let budget = try makeManager(children: 2, models: 2, tools: 1)
    let first = try childNode(
        budget.admit(parent: budget.root, tools: ["record"], identity: "first"),
        "first sibling admission")
    let second = try childNode(
        budget.admit(parent: budget.root, tools: ["record"], identity: "second"),
        "second sibling admission")
    try check(budget.call(first, unit: "toolCalls", tool: "record",
                          action: recordAction("sibling")) == "dispatched",
              "first sibling dispatch")
    try check(budget.call(second, unit: "toolCalls", tool: "record",
                          action: recordAction("sibling")) == "budget-denied",
              "shared sibling budget")
    try check(budget.effects == 1 && budget.consumed["toolCalls"] == 1,
              "sibling budget preserves single effect")
    budget.shutdown()

    let limited = try makeManager(children: 1, models: 2, tools: 2)
    _ = try childNode(
        limited.admit(parent: limited.root, tools: ["record"], identity: "first"),
        "first child")
    try check(limited.admit(parent: limited.root, tools: ["record"],
                            identity: "second").outcome == "budget-denied",
              "child count limit")
    limited.shutdown()

    let depth = try makeManager(children: 4, models: 2, tools: 2)
    let depthChild = try childNode(
        depth.admit(parent: depth.root, tools: ["record"], identity: "child"),
        "depth child")
    try check(depth.admit(parent: depthChild, tools: ["record"],
                          identity: "grandchild").outcome == "depth-denied",
              "depth limit")
    depth.shutdown()

    let cancel = try makeManager(children: 2, models: 2, tools: 2)
    let cancelChild = try childNode(
        cancel.admit(parent: cancel.root, tools: ["record"], identity: "child"),
        "cancel child")
    try check(cancel.cancel(cancelChild) == "cancelled", "cancellation")
    try check(cancel.call(cancelChild, unit: "toolCalls", tool: "record",
                          action: recordAction("cancel")) == "cancelled",
              "cancellation blocks later calls")
    try check(cancel.effects == 0, "cancellation has zero effects")
    cancel.shutdown()

    let edited = try makeManager(policies: [parentBlocked])
    let editChild = try childNode(
        edited.admit(parent: edited.root, tools: ["record"], identity: "edit",
                     policy: permissiveRecord),
        "edit child")
    try check(edited.call(editChild, unit: "toolCalls", tool: "record",
                          action: recordAction("blocked")) == "policy-denied",
              "final-argument reauthorization")
    try check(edited.effects == 0,
              "final-argument reauthorization has zero effects")
    edited.shutdown()

    print("Swift advanced delegation governance: 6/6 passed")
}

try main()
