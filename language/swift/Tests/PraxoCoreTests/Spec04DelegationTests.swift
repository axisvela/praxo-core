import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

func delegation04Tests() throws -> Int {
    let fixture = try fixtureObject04("contract-0.4.0/delegation.json")
    let fixtureRoot = Contract04Config.mapping(fixture["root"])
    var traces = 0
    var stepsCount = 0
    for raw in (fixture["cases"] as? [Any] ?? []) {
        guard let item = raw as? [String: Any] else { continue }
        var root = fixtureRoot
        if let overrides = item["root"] as? [String: Any] {
            for (key, value) in overrides { root[key] = value }
        }
        let limits = Contract04Config.mapping(root["limits"])
        let tools = (root["tools"] as? [Any] ?? []).compactMap { $0 as? String }
        let delegable = (root["delegable"] as? [Any] ?? []).compactMap { $0 as? String }
        let ceiling = (root["ceiling"] as? [Any] ?? []).compactMap { $0 as? String }
        let deniedTools = (root["deniedTools"] as? [Any] ?? []).compactMap { $0 as? String }
        let manager = try Contract04Delegation(
            maxDepth: root["maxDepth"], limits: limits, tools: tools,
            delegable: delegable, ceiling: ceiling,
            deniedTools: deniedTools,
            policyError: root["policyError"] as? Bool ?? false)
        var nodes: [String: Contract04Parent] = ["root": manager.root]
        var reservations: [String: Contract04Reservation] = [:]
        for rawStep in (item["steps"] as? [Any] ?? []) {
            guard let step = rawStep as? [String: Any] else { continue }
            let identity = step["id"] as? String
            let reservationId = step["reservation"] as? String
            let outcome: String
            switch step["op"] as? String ?? "" {
            case "launch":
                let parent = step["parent"] as? String
                let result = manager.admit(
                    parent: parent.flatMap { nodes[$0] },
                    tools: (step["tools"] as? [Any] ?? []).compactMap { $0 as? String },
                    identity: identity,
                    deniedTools: (step["deniedTools"] as? [Any] ?? []).compactMap { $0 as? String },
                    request: step)
                outcome = result.outcome
                if let node = result.parent, let id = identity {
                    nodes[id] = node
                }
            case "reserve":
                let result = manager.reserve(
                    parent: identity.flatMap { nodes[$0] },
                    unit: step["unit"] as? String ?? "",
                    identity: reservationId ?? "",
                    tool: step["tool"] as? String)
                outcome = result.outcome
                if let reservation = result.reservation, let rid = reservationId {
                    reservations[rid] = reservation
                }
            case "dispatch":
                outcome = manager.dispatch(reservationId.flatMap { reservations[$0] })
            case "release":
                outcome = manager.release(reservationId.flatMap { reservations[$0] })
            case "cancel":
                outcome = manager.cancel(identity.flatMap { nodes[$0] })
            case "call":
                outcome = manager.call(
                    identity.flatMap { nodes[$0] },
                    unit: step["unit"] as? String ?? "",
                    tool: step["tool"] as? String)
            default:
                throw Spec04CheckFailure(message: "unknown native trace operation")
            }
            try equal04(outcome, step["expect"],
                        "\(item["id"] ?? "case") step \(stepsCount)")
            stepsCount += 1
        }
        try equal04(["effects": manager.effects, "consumed": manager.consumed],
                    item["expect"], "\(item["id"] ?? "case") totals")
        traces += 1
    }
    try check04(traces == 17, "17 native delegation traces")
    try delegationRootEdges04()
    print("SPEC04 delegation traces=\(traces) steps=\(stepsCount) passed")
    return traces
}

private func delegationRootEdges04() throws {
    var checks = 0
    let invalidLimits: [[String: Any]] = [
        [:],
        ["childRuns": 1, "modelCalls": 1],
        ["childRuns": true, "modelCalls": 1, "toolCalls": 1],
        ["childRuns": 1.0, "modelCalls": 1, "toolCalls": 1],
        ["childRuns": -1, "modelCalls": 1, "toolCalls": 1],
        ["childRuns": 2147483648, "modelCalls": 1, "toolCalls": 1],
        ["childRuns": 1, "modelCalls": 1, "toolCalls": 1, "other": 1],
    ]
    for limits in invalidLimits {
        var rejected = false
        do {
            _ = try Contract04Delegation(
                maxDepth: 1, limits: limits, tools: [],
                delegable: [], ceiling: [])
        } catch let error as PraxoError {
            rejected = error.code == "AGENT_INVALID_OPTIONS"
        }
        try check04(rejected, "invalid explicit root limits \(limits)")
        checks += 1
    }
    for depth in [nil, true, 0.5, -1, 2147483648] as [Any?] {
        var rejected = false
        do {
            _ = try Contract04Delegation(
                maxDepth: depth,
                limits: ["childRuns": 0, "modelCalls": 0, "toolCalls": 0],
                tools: [], delegable: [], ceiling: [])
        } catch let error as PraxoError {
            rejected = error.code == "AGENT_INVALID_OPTIONS"
        }
        try check04(rejected, "invalid depth")
        checks += 1
    }
    let manager = try Contract04Delegation(
        maxDepth: 1,
        limits: ["childRuns": 1, "modelCalls": 1, "toolCalls": 1],
        tools: ["read"], delegable: ["read"], ceiling: ["read"])
    let first = manager.reserve(
        parent: manager.root, unit: "modelCalls", identity: "once")
    try check04(manager.release(first.reservation) == "released",
                "release reservation")
    checks += 1
    try check04(manager.reserve(
        parent: manager.root, unit: "modelCalls", identity: "once"
    ).outcome == "reservation-denied",
                "released identity cannot be reused")
    checks += 1
    try check04(manager.dispatch(first.reservation) == "reservation-denied",
                "released handle cannot dispatch")
    checks += 1
    let foreign = try Contract04Delegation(
        maxDepth: 1,
        limits: ["childRuns": 1, "modelCalls": 1, "toolCalls": 1],
        tools: [], delegable: [], ceiling: [])
    try check04(manager.admit(parent: foreign.root, tools: []).outcome == "parent-denied",
                "foreign parent handle denied")
    checks += 1
    var arguments: [String: Any] = ["value": "original"]
    let snapshots = try Contract04Delegation(
        maxDepth: 1,
        limits: ["childRuns": 1, "modelCalls": 1, "toolCalls": 1],
        tools: ["read"], delegable: ["read"], ceiling: ["read"],
        policies: [{ action in
            Decision(allowed: action.arguments?["value"] as? String == "original")
        }])
    let reserved = snapshots.reserve(
        parent: snapshots.root, unit: "toolCalls", identity: "snapshot",
        tool: "read",
        action: Action(kind: "tool.invoke", sessionID: "snapshot",
                       toolName: "read", arguments: arguments))
    arguments["value"] = "changed"
    try check04(reserved.outcome == "reserved" &&
                snapshots.dispatch(reserved.reservation) == "dispatched",
                "reservation owns private argument snapshot")
    checks += 1
    snapshots.shutdown()
    print("SPEC04 delegation root/reservation edges=\(checks) passed")
}
