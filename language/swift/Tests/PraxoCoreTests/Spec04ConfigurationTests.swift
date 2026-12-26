import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

func configuration04Tests() throws -> (manifest: Int, scenarios: Int) {
    let manifest = try fixtureObject04("contract-0.4.0/config-manifest.json")
    var count = 0
    var requiredPairs = Set<String>()
    var observedPairs = Set<String>()
    for raw in (manifest["cases"] as? [Any] ?? []) {
        guard let item = raw as? [String: Any],
              let file = item["file"] as? String,
              let valid = item["valid"] as? Bool else { continue }
        let original = try fixtureData04("portable-config/\(file)")
        var bytes = original
        if let text = String(data: original, encoding: .utf8) {
            let replaced = text.replacingOccurrences(
                of: "\"contractVersion\": \"0.3.0\"",
                with: "\"contractVersion\": \"0.4.0\"")
            bytes = Data(replaced.utf8)
        }
        let allowNoPolicy = item["hostAllowNoPolicy"] as? Bool ?? false
        var handle: Contract04AssemblyHandle?
        var diagnostics: [Contract04Diagnostic] = []
        do {
            handle = try Contract04Config.assemble(
                bytes, bindings04(), hostAllowNoPolicy: allowNoPolicy)
        } catch let error as Contract04ConfigException {
            diagnostics = error.diagnostics
        }
        let keys = Set(diagnostics.map { "\($0.stage)/\($0.code)" })
        observedPairs.formUnion(keys)
        try check04((handle != nil) == valid,
                    "\(file): expected valid=\(valid), diagnostics=\(keys)")
        for expected in (item["expect"] as? [[String: Any]] ?? []) {
            let key = "\(expected["stage"] as? String ?? "")/\(expected["code"] as? String ?? "")"
            requiredPairs.insert(key)
            try check04(keys.contains(key), "\(file) missing \(key)")
        }
        if let handle = handle {
            let result = try handle.run(Session(id: "manifest"), "go")
            try check04(result.output == "done", "valid native run \(file)")
            _ = handle.close()
            let document = try Contract04Json.parseDocument(bytes)
            let agent = Contract04Config.mapping(document["agent"])
            let names = (agent["tools"] as? [Any] ?? []).compactMap {
                ($0 as? [String: Any])?["name"] as? String
            }
            let governance = Contract04Config.mapping(agent["governance"])
            let scope = Contract04Config.mapping(governance["toolScope"])
            let mode = scope["mode"] as? String ?? ""
            let allowed = mode == "named"
                ? (scope["names"] as? [Any] ?? []).compactMap { $0 as? String }
                : mode == "none" ? [] : names
            if let first = allowed.first {
                for deny in [false, true] {
                    var effects = 0
                    var mutable = copyDict04(document)
                    var agentCopy = Contract04Config.mapping(mutable["agent"])
                    var governanceCopy = Contract04Config.mapping(agentCopy["governance"])
                    let oldPolicy = Contract04Config.mapping(governanceCopy["policy"])
                    governanceCopy["policy"] = [
                        "mode": "required",
                        "binding": oldPolicy["binding"] as? String ?? "policy.test.v1",
                    ]
                    agentCopy["governance"] = governanceCopy
                    mutable["agent"] = agentCopy
                    let text = try Json.stringify(mutable)
                    let loaded = try Contract04Config.assemble(
                        text,
                        bindings04(
                            model: oneTool04(first),
                            policy: deny ? denyTools04 : allow04,
                            tool: { name, _ in
                                FuncTool(name, name) { _ in
                                    effects += 1
                                    return "ok"
                                }
                            }))
                    var failureCode: String?
                    do {
                        _ = try loaded.run(Session(id: "allow-deny"), "go")
                    } catch {
                        failureCode = Spec04FailureInfo.code(error)
                    }
                    try check04(effects == (deny ? 0 : 1) &&
                                (deny ? failureCode == "AGENT_POLICY_DENIED" : failureCode == nil),
                                "manifest real allow/deny \(file)")
                    _ = loaded.release()
                }
            }
        }
        count += 1
    }
    try check04(count == 40 && observedPairs.isSuperset(of: requiredPairs),
                "40 manifest diagnostics")
    let shared = try fixtureObject04("contract-0.4.0/configuration.json")
    var scenarios = 0
    for raw in (shared["cases"] as? [Any] ?? []) {
        guard let item = raw as? [String: Any] else { continue }
        var document = copyDict04(shared["document"])
        if var servers = document["mcpServers"] as? [[String: Any]],
           !servers.isEmpty {
            if let required = item["required"] {
                servers[0]["required"] = copy04(required) ?? NSNull()
            }
            if let inline = item["inlineCommand"] {
                servers[0]["command"] = copy04(inline) ?? NSNull()
            }
            document["mcpServers"] = servers
        }
        let bindingSpec = Contract04Config.mapping(shared["binding"])
        let bindingsMode = item["bindings"] as? String ?? "absent"
        var supplied: [String: Any] = [:]
        if bindingsMode != "absent" {
            let bindingId = bindingSpec["binding"] as? String ?? ""
            let caps: [String]
            switch bindingsMode {
            case "missing-capability":
                caps = ["tools.list"]
            default:
                caps = (bindingSpec["capabilities"] as? [Any] ?? [])
                    .compactMap { $0 as? String }
            }
            supplied[bindingId] = Contract04McpServerBinding(
                bindingSpec["id"] as? String ?? "",
                bindingsMode == "mismatched"
                    ? "mcp.other.v1" : bindingId,
                capabilities: caps)
        }
        var decision = "accepted"
        var skipped: [String] = []
        do {
            let handle = try Contract04Config.assemble(
                try Json.stringify(document),
                bindings04(
                    mcpServers: supplied,
                    capabilities: (item["hostCapabilities"] as? [Any] ??
                                   ["final-tool-reauthorization"]).compactMap { $0 as? String }),
                installedContract: item["installedContract"] as? String)
            skipped = handle.report.skippedMcpServers
            _ = handle.close()
        } catch let error as Contract04ConfigException {
            switch error.primaryCode {
            case "CONFIG_SCHEMA_INVALID": decision = "schema-denied"
            case "CONFIG_CONTRACT_UNSUPPORTED": decision = "contract-denied"
            case "CONFIG_CAPABILITY_UNSUPPORTED": decision = "capability-denied"
            default: decision = "binding-denied"
            }
        }
        try equal04(["decision": decision, "skipped": skipped],
                    item["expect"], "\(item["id"] ?? "scenario")")
        scenarios += 1
    }
    let oldText = try minimal04Text().replacingOccurrences(
        of: "\"0.4.0\"", with: "\"0.3.0\"")
    try check04(PortableSharedConfig.validate(oldText).isEmpty,
                "legacy accepts own version")
    try check04(PortableSharedConfig.validate(try minimal04Text())
        .contains { $0.code == "CONFIG_CONTRACT_UNSUPPORTED" },
                "legacy validate rejects 0.4.0")
    let legacyModel = Spec04LegacyModel()
    let legacyBindings = PortableSharedBindings(
        model: { _, _ in legacyModel },
        tool: { name, _ in FuncTool(name, "", { _ in NSNull() }) },
        policy: { _ in LegacyAllowPolicy() },
        capabilities: ["final-tool-reauthorization"])
    let legacyAgent = try PortableSharedConfig.load(oldText, bindings: legacyBindings)
    try check04(try legacyAgent.run(Session(id: "legacy"), "go").output == "done",
                "legacy loader runs 0.3.0")
    let callsBefore = legacyModel.calls
    var legacyRejected = false
    do {
        _ = try PortableSharedConfig.load(try minimal04Text(), bindings: legacyBindings)
    } catch let error as PortableSharedConfigError {
        legacyRejected = error.diagnostics.contains {
            $0.code == "CONFIG_CONTRACT_UNSUPPORTED"
        } && legacyModel.calls == callsBefore
    }
    try check04(legacyRejected &&
                legacyModel.calls == callsBefore,
                "legacy load rejects 0.4.0 before model resolution")
    var newRejected = false
    do {
        _ = try Contract04Config.assemble(oldText, bindings04(),
                                          installedContract: "0.3.0")
    } catch let error as Contract04ConfigException {
        newRejected = error.primaryCode == "CONFIG_CONTRACT_UNSUPPORTED"
    }
    try check04(newRejected, "new loader exact version")
    print("SPEC04 config manifest=\(count) scenarios=\(scenarios) passed; legacy-isolation=1")
    return (count, scenarios)
}

private final class Spec04LegacyModel: Model {
    var calls = 0
    func generate(_ request: Request) throws -> Response {
        calls += 1
        return Response(message: Message.assistant("done"))
    }
}

private struct LegacyAllowPolicy: PolicyHook {
    func authorize(_ action: Action) -> Decision { Decision(allowed: true) }
}
