import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

func lifecycle04Tests() throws -> Int {
    var tests = 0
    let events = Spec04EventLog()
    func plan(_ id: String, fail: Bool = false, closeFail: Bool = false) -> Contract04McpPlan {
        Contract04McpPlan(
            binding: Contract04McpServerBinding(
                "\(id).v1", "mcp.\(id).v1",
                capabilities: ["tools.list", "tools.call"]),
            open: {
                events.add("open:\(id)")
                if fail {
                    throw Contract04PartialResourceException(id)
                }
                return id
            },
            close: { resource in
                events.add("close:\(resource)")
                if closeFail {
                    throw NSError(domain: "spec04", code: 3,
                                  userInfo: [NSLocalizedDescriptionKey: "close failed"])
                }
            })
    }
    func withServers(_ ids: [String]) -> [String: Any] {
        var document = minimal04()
        document["mcpServers"] = ids.map { id in
            [
                "id": "\(id).v1", "binding": "mcp.\(id).v1",
                "transport": "host-bound",
                "capabilities": ["tools.list", "tools.call"],
            ] as [String: Any]
        }
        return document
    }
    do {
        let document = withServers(["a", "b"])
        do {
            _ = try Contract04Config.assemble(
                try Json.stringify(document),
                bindings04(mcpServers: [
                    "mcp.a.v1": plan("a"),
                    "mcp.b.v1": plan("b", fail: true, closeFail: true),
                ]))
            throw Spec04CheckFailure(message: "partial assembly escaped")
        } catch let error as Contract04ConfigException {
            try check04(error.primaryCode == "CONFIG_BINDING_UNRESOLVED" &&
                        error.cleanupDiagnostics.contains {
                            $0.code == "CONFIG_CLEANUP_FAILED"
                        },
                        "primary preserved through rollback failure")
        }
        try equal04(events.events, ["open:a", "open:b", "close:b", "close:a"],
                    "reverse exactly-once partial rollback")
        tests += 1
    }
    events.clear()
    do {
        var extDocument = withServers(["a", "b"])
        extDocument["extensions"] = [["id": "middleware.test.v1"]]
        do {
            _ = try Contract04Config.assemble(
                try Json.stringify(extDocument),
                bindings04(mcpServers: [
                    "mcp.a.v1": plan("a"), "mcp.b.v1": plan("b"),
                ], installer: installer04(observe: { events.add($0) },
                                          failActivate: true)))
            throw Spec04CheckFailure(message: "extension activation failure escaped")
        } catch let error as Contract04ConfigException {
            try check04(error.primaryCode == "CONFIG_EXTENSION_UNRESOLVED",
                        "activation primary preserved: \(error.primaryCode)")
        }
        try equal04(events.events, [
            "plan:middleware.test.v1", "verify:middleware.test.v1",
            "open:a", "open:b", "install:middleware.test.v1",
            "activate:middleware.test.v1", "cleanup:middleware.test.v1",
            "close:b", "close:a",
        ], "preflight then activation then reverse cleanup")
        tests += 1
    }
    events.clear()
    do {
        var extDocument = withServers(["a", "b"])
        extDocument["extensions"] = [["id": "middleware.test.v1"]]
        do {
            _ = try Contract04Config.assemble(
                try Json.stringify(extDocument),
                Contract04Bindings(
                    mcpServers: ["mcp.a.v1": plan("a"), "mcp.b.v1": plan("b")],
                    supportsExtension: { _ in false }))
            throw Spec04CheckFailure(message: "missing extension not rejected")
        } catch let error as Contract04ConfigException {
            try check04(error.primaryCode == "CONFIG_EXTENSION_UNSUPPORTED",
                        "preflight missing extension: \(error.primaryCode)")
        }
        try check04(events.events.isEmpty,
                    "no transports opened before complete preflight")
        tests += 1
    }
    events.clear()
    do {
        let document = withServers(["a", "b"])
        let borrowed = Contract04McpServerBinding(
            "b.v1", "mcp.b.v1",
            capabilities: ["tools.list", "tools.call"], value: NSObject())
        let successful = try Contract04Config.assemble(
            try Json.stringify(document),
            bindings04(mcpServers: ["mcp.a.v1": plan("a"), "mcp.b.v1": borrowed]))
        try check04(successful.revision.count == 64 &&
                    successful.definitionDigest.count == 64,
                    "run revision pinned")
        try check04(try successful.run(Session(id: "revision"), "go").output == "done",
                    "assembly runs")
        _ = successful.close()
        _ = successful.release()
        _ = successful.dispose()
        try equal04(events.events, ["open:a", "close:a"],
                    "borrowed untouched; release closes once")
        var closedRejected = false
        do {
            _ = try successful.run(Session(id: "closed"), "go")
        } catch {
            closedRejected = Spec04FailureInfo.code(error) == "AGENT_INVALID_OPTIONS"
        }
        try check04(closedRejected, "released handle cannot run")
        tests += 1
    }
    events.clear()
    do {
        let lateGate = Spec04Gate()
        let opening = withServers(["a"])
        do {
            _ = try Contract04Config.assemble(
                try Json.stringify(opening),
                bindings04(mcpServers: [
                    "mcp.a.v1": Contract04McpPlan(
                        binding: Contract04McpServerBinding(
                            "a.v1", "mcp.a.v1",
                            capabilities: ["tools.list", "tools.call"]),
                        open: { lateGate.wait() },
                        close: { _ in events.add("late-close") }),
                ]),
                openTimeout: 0.02, cleanupTimeout: 0.01)
            throw Spec04CheckFailure(message: "unbounded open not rejected")
        } catch let error as Contract04ConfigException {
            try check04(
                error.primaryCode == "CONFIG_BINDING_UNRESOLVED" &&
                error.cleanupDiagnostics.contains {
                    $0.code == "CONFIG_CLEANUP_INCOMPLETE"
                },
                "bounded open and cleanup timeout")
        }
        lateGate.complete("late")
        try check04(waitUntil04 { events.events == ["late-close"] },
                    "late owned resource reaped once: \(events.events)")
        tests += 1
    }
    events.clear()
    do {
        let slowClose = Spec04Gate()
        let bounded = try Contract04Config.assemble(
            try Json.stringify(withServers(["a"])),
            bindings04(mcpServers: [
                "mcp.a.v1": Contract04McpPlan(
                    binding: Contract04McpServerBinding(
                        "a.v1", "mcp.a.v1",
                        capabilities: ["tools.list", "tools.call"]),
                    open: { "a" },
                    close: { _ in
                        events.add("close")
                        _ = slowClose.wait()
                    }),
            ]),
            cleanupTimeout: 0.02)
        let diagnostics = bounded.close()
        try check04(diagnostics.contains { $0.code == "CONFIG_CLEANUP_INCOMPLETE" },
                    "bounded teardown")
        _ = bounded.close()
        slowClose.complete(nil)
        try check04(waitUntil04 { events.events == ["close"] },
                    "timed out close never duplicated")
        tests += 1
    }
    do {
        var original = 0
        var replaced = 0
        var binding: Tool = FuncTool("read", "") { _ in
            original += 1
            return "old"
        }
        let frozen = try Contract04Config.assemble(
            try Json.stringify(minimal04(tools: ["read"])),
            bindings04(model: oneTool04("read"),
                       tool: { _, _ in binding }))
        binding = FuncTool("read", "") { _ in
            replaced += 1
            return "new"
        }
        _ = try frozen.run(Session(id: "frozen"), "go")
        try check04(original == 1 && replaced == 0,
                    "assembly-time tool identity snapshot")
        _ = frozen.close()
        tests += 1
    }
    do {
        for field in ["maxSteps", "timeoutMs"] {
            for value in [true, 0, -1, 1.5, 2147483648] as [Any] {
                var definition = minimal04()
                var agent = Contract04Config.mapping(definition["agent"])
                if field == "maxSteps" {
                    agent["limits"] = ["maxSteps": value]
                } else {
                    var model = Contract04Config.mapping(agent["model"])
                    model[field] = value
                    agent["model"] = model
                }
                definition["agent"] = agent
                let diagnostics = Contract04Config.validate(try Json.stringify(definition))
                try check04(diagnostics.contains { $0.code == "CONFIG_SCHEMA_INVALID" },
                            "strict numeric \(field)/\(value)")
            }
        }
        for token in ["NaN", "Infinity", "-Infinity", "1e999",
                      "999999999999999999999999"] {
            let raw = try minimal04Text().replacingOccurrences(
                of: "\"agent\":",
                with: "\"extensions\":[{\"id\":\"middleware.test.v1\",\"config\":{\"nested\":[\(token)]}}],\"agent\":")
            let diagnostics = Contract04Config.validate(raw)
            try check04(diagnostics.contains { $0.code == "CONFIG_JSON_INVALID" },
                        "nested invalid numeric token \(token)")
        }
        let tooLarge = String(repeating: " ", count: (1 << 20) + 1)
        try check04(Contract04Config.validate(tooLarge)
            .contains { $0.code == "CONFIG_JSON_TOO_LARGE" },
                    "bounded UTF-8 input")
        tests += 1
    }
    print("SPEC04 config lifecycle/strictness tests=\(tests) passed")
    return tests
}
