import Foundation
import XCTest
@testable import PraxoCore

private final class PortableSharedScriptModel: Model {
    private let steps: [Message]
    private var index = 0

    init(_ steps: [Message]) {
        self.steps = steps
    }

    func generate(_ request: Request) throws -> Response {
        guard index < steps.count else {
            throw PraxoError("SCRIPT", "exhausted")
        }
        let step = steps[index]
        index += 1
        return Response(message: step)
    }
}

private final class PortableSharedRecordingTool: Tool {
    let name: String
    let description: String
    var calls: [[String: Any]] = []

    init(_ name: String) {
        self.name = name
        self.description = name
    }

    func invoke(_ arguments: [String: Any]) throws -> Any {
        calls.append(arguments)
        return ["ok": true]
    }
}

private struct PortableSharedAllowPolicy: PolicyHook {
    func authorize(_ action: Action) -> Decision {
        Decision(allowed: true)
    }
}

private struct PortableSharedDenyToolPolicy: PolicyHook {
    func authorize(_ action: Action) -> Decision {
        Decision(allowed: action.kind != "tool.invoke", reason: "tool denied")
    }
}

private final class PortableSharedRecordingInstaller: PortableSharedExtensionInstaller {
    var events: [String] = []
    var failPlanFor: String?
    var failInstall = false
    var failActivate = false
    var failInstallFor: String?
    var failActivateFor: String?

    func plan(id: String, config: [String: Any]) throws -> PortableSharedExtensionPlan {
        events.append("plan:\(id)")
        if failPlanFor == id {
            throw PraxoError("EXTENSION_PLAN", "plan failed")
        }
        return PortableSharedExtensionPlan(id: id, version: "1.0.0", digest: "sha256:test")
    }

    func install(_ plan: PortableSharedExtensionPlan) throws -> Any {
        events.append("install:\(plan.id)")
        if failInstall || failInstallFor == plan.id {
            throw PraxoError("EXTENSION_INSTALL", "install failed")
        }
        return plan.id
    }

    func activate(_ installed: Any) throws {
        let identifier = installed as? String ?? ""
        events.append("activate:\(identifier)")
        if failActivate || failActivateFor == identifier {
            throw PraxoError("EXTENSION_ACTIVATE", "activate failed")
        }
    }

    func cleanup(_ plan: PortableSharedExtensionPlan) throws {
        events.append("cleanup:\(plan.id)")
    }
}

final class PortableSharedConfigTests: XCTestCase {
    private var proposalDirectory: URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while directory.path != "/" {
            let candidate = directory.appendingPathComponent("spec/proposals/portable-config")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            directory = directory.deletingLastPathComponent()
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("spec/proposals/portable-config")
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: proposalDirectory.appendingPathComponent(name))
    }

    private func fixtureText(_ name: String) throws -> String {
        guard let text = String(data: try fixture(name), encoding: .utf8) else {
            throw PraxoError("FIXTURE", "fixture is not UTF-8")
        }
        return text
    }

    func testManifestStagesAndCodes() throws {
        for manifestName in ["manifest.json", "mcp-manifest.json"] {
            let manifestData = try fixture("fixtures/\(manifestName)")
            let manifest = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
            let cases = try XCTUnwrap(manifest?["cases"] as? [[String: Any]])
            XCTAssertFalse(cases.isEmpty)

            for item in cases {
                let file = try XCTUnwrap(item["file"] as? String)
                let valid = try XCTUnwrap(item["valid"] as? Bool)
                let allowNoPolicy = (item["hostAllowNoPolicy"] as? Bool) ?? false
                let diagnostics = PortableSharedConfig.validate(try fixture(file), allowNoPolicy: allowNoPolicy)
                let codes = Set(diagnostics.map { "\($0.stage.rawValue)/\($0.code)" })
                XCTAssertEqual(diagnostics.isEmpty, valid, "\(file) got \(codes)")
                for expected in (item["expect"] as? [[String: Any]]) ?? [] {
                    let stage = try XCTUnwrap(expected["stage"] as? String)
                    let code = try XCTUnwrap(expected["code"] as? String)
                    XCTAssertTrue(codes.contains("\(stage)/\(code)"),
                                  "\(file) missing \(stage)/\(code); got \(codes)")
                }
            }
        }
    }

    func testMcpBindingRequiredOptionalAndCapabilities() throws {
        let data = try fixture("valid/with-mcp-servers.json")
        let model: PortableSharedBindings.ModelFactory = { _, _ in
            PortableSharedScriptModel([Message.assistant("done")])
        }
        let tool: PortableSharedBindings.ToolFactory = { name, _ in
            PortableSharedRecordingTool(name)
        }
        let policy: PortableSharedBindings.PolicyFactory = { _ in
            PortableSharedAllowPolicy()
        }
        let base = PortableSharedBindings(
            model: model,
            tool: tool,
            policy: policy,
            capabilities: ["final-tool-reauthorization"]
        )
        XCTAssertThrowsError(try PortableSharedConfig.load(data, bindings: base)) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?.diagnostics.contains {
                $0.stage == .binding && $0.code == "CONFIG_BINDING_UNRESOLVED"
            } ?? false)
        }
        var bound = base
        bound.mcpServers["calendar.remote.v1"] = PortableSharedMCPServerBinding(
            id: "calendar.calendar-read.v1",
            binding: "calendar.remote.v1",
            capabilities: ["tools.list", "tools.call"]
        )
        let result = try PortableSharedConfig.loadWithReport(data, bindings: bound)
        XCTAssertEqual(result.report.mcpServers, ["calendar.calendar-read.v1"])
        XCTAssertTrue(result.report.skippedMcpServers.isEmpty)

        let optionalText = try fixtureText("valid/with-mcp-servers.json")
            .replacingOccurrences(of: "\"required\": true", with: "\"required\": false")
        let skipped = try PortableSharedConfig.loadWithReport(
            optionalText, bindings: base
        )
        XCTAssertTrue(skipped.report.mcpServers.isEmpty)
        XCTAssertEqual(skipped.report.skippedMcpServers, ["calendar.calendar-read.v1"])
    }

    func testValidLoadRunsOneToolCall() throws {
        let tool = PortableSharedRecordingTool("catalog.lookup")
        let model = PortableSharedScriptModel([
            Message.assistant("", toolCalls: [
                ToolCall(id: "c1", name: "catalog.lookup", arguments: ["value": "x"])
            ]),
            Message.assistant("done"),
        ])
        let bindings = PortableSharedBindings(
            model: { _, _ in model },
            tool: { name, _ in
                guard name == tool.name else { throw PraxoError("UNKNOWN", "unknown tool") }
                return tool
            },
            policy: { _ in PortableSharedAllowPolicy() },
            capabilities: ["final-tool-reauthorization"]
        )

        let result = try PortableSharedConfig.loadWithReport(
            try fixture("example.catalog-read.json"), bindings: bindings
        )
        XCTAssertEqual(result.options.maxSteps, 8)
        XCTAssertEqual(result.options.allowedTools, ["catalog.lookup"])
        XCTAssertTrue(result.options.requirePolicy)
        XCTAssertTrue(result.options.requireToolScope)
        XCTAssertNotNil(result.options.policy as? PortableSharedAllowPolicy)

        let run = try result.agent.run(Session(id: "s"), "go")
        XCTAssertEqual(run.output, "done")
        XCTAssertEqual(tool.calls.count, 1)
    }

    func testPolicyDenialHasZeroToolCalls() throws {
        let tool = PortableSharedRecordingTool("catalog.lookup")
        let model = PortableSharedScriptModel([
            Message.assistant("", toolCalls: [
                ToolCall(id: "c1", name: "catalog.lookup", arguments: [:])
            ]),
            Message.assistant("done"),
        ])
        let bindings = PortableSharedBindings(
            model: { _, _ in model },
            tool: { _, _ in tool },
            policy: { _ in PortableSharedDenyToolPolicy() },
            capabilities: ["final-tool-reauthorization"]
        )

        let agent = try PortableSharedConfig.load(
            try fixture("example.catalog-read.json"), bindings: bindings
        )
        XCTAssertThrowsError(try agent.run(Session(id: "s"), "go")) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "AGENT_POLICY_DENIED")
        }
        XCTAssertEqual(tool.calls.count, 0)
    }

    func testRejectedDefinitionDoesNotCallFactories() throws {
        var calls = 0
        let bindings = PortableSharedBindings(
            model: { _, _ in
                calls += 1
                return PortableSharedScriptModel([Message.assistant("done")])
            },
            tool: { name, _ in
                calls += 1
                return PortableSharedRecordingTool(name)
            },
            policy: { _ in
                calls += 1
                return PortableSharedAllowPolicy()
            }
        )

        XCTAssertThrowsError(
            try PortableSharedConfig.load(
                try fixture("semantics/binding-looks-like-url.json"), bindings: bindings
            )
        ) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_BINDING_INVALID" } ?? false)
        }
        XCTAssertEqual(calls, 0)
    }

    func testUnsupportedContractRejectsBeforeBinding() throws {
        var calls = 0
        let text = try fixtureText("example.catalog-read.json")
            .replacingOccurrences(of: "\"0.3.0\"", with: "\"0.4.0\"")
        let bindings = PortableSharedBindings(
            model: { _, _ in
                calls += 1
                return PortableSharedScriptModel([Message.assistant("done")])
            },
            tool: { name, _ in PortableSharedRecordingTool(name) },
            policy: { _ in PortableSharedAllowPolicy() },
            capabilities: ["final-tool-reauthorization"]
        )

        XCTAssertThrowsError(try PortableSharedConfig.load(text, bindings: bindings)) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_CONTRACT_UNSUPPORTED" } ?? false)
        }
        XCTAssertEqual(calls, 0)
    }

    func testDefaultMaxStepsRespectsCeilingBeforeBinding() throws {
        let text = try fixtureText("example.catalog-read.json")
            .replacingOccurrences(of: "\"limits\": { \"maxSteps\": 8 },", with: "")
        var modelCalls = 0
        let bindings = PortableSharedBindings(
            model: { _, _ in
                modelCalls += 1
                return PortableSharedScriptModel([Message.assistant("done")])
            },
            tool: { name, _ in PortableSharedRecordingTool(name) },
            policy: { _ in PortableSharedAllowPolicy() },
            capabilities: ["final-tool-reauthorization"]
        )

        XCTAssertThrowsError(
            try PortableSharedConfig.load(text, bindings: bindings, maxStepsCeiling: 4)
        ) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_LIMIT_EXCEEDS_CEILING" } ?? false)
        }
        XCTAssertEqual(modelCalls, 0)

        let result = try PortableSharedConfig.loadWithReport(
            text, bindings: bindings, maxStepsCeiling: 8
        )
        XCTAssertEqual(result.options.maxSteps, 8)
        XCTAssertEqual(modelCalls, 1)
    }

    func testMissingCapabilityRejectsBeforeBinding() throws {
        var calls = 0
        let bindings = PortableSharedBindings(
            model: { _, _ in
                calls += 1
                return PortableSharedScriptModel([Message.assistant("done")])
            },
            tool: { name, _ in PortableSharedRecordingTool(name) },
            policy: { _ in PortableSharedAllowPolicy() }
        )

        XCTAssertThrowsError(
            try PortableSharedConfig.load(
                try fixture("example.catalog-read.json"), bindings: bindings
            )
        ) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_CAPABILITY_UNSUPPORTED" } ?? false)
        }
        XCTAssertEqual(calls, 0)
    }

    func testExtensionsRequiredOptionalAndResolved() throws {
        let model = PortableSharedScriptModel([Message.assistant("done")])
        var resolved: [String] = []
        let base = PortableSharedBindings(
            model: { _, _ in model },
            tool: { name, _ in PortableSharedRecordingTool(name) },
            policy: { _ in PortableSharedAllowPolicy() }
        )

        XCTAssertThrowsError(
            try PortableSharedConfig.load(try fixture("valid/with-extensions.json"), bindings: base)
        ) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_EXTENSION_UNSUPPORTED" } ?? false)
        }

        var optional = base
        optional.extensions = [
            "middleware.pii-redaction.v1": { config in
                resolved.append(config["mode"] as? String ?? "")
            },
        ]
        let skipped = try PortableSharedConfig.loadWithReport(
            try fixture("valid/with-extensions.json"), bindings: optional
        )
        XCTAssertEqual(skipped.report.extensions, ["middleware.pii-redaction.v1"])
        XCTAssertEqual(skipped.report.skippedExtensions, ["memory.vector.v1"])
        XCTAssertEqual(resolved, ["mask"])

        optional.extensions["memory.vector.v1"] = { config in
            resolved.append(config["storeRef"] as? String ?? "")
        }
        let complete = try PortableSharedConfig.loadWithReport(
            try fixture("valid/with-extensions.json"), bindings: optional
        )
        XCTAssertTrue(complete.report.skippedExtensions.isEmpty)
        XCTAssertEqual(Set(complete.report.extensions),
                       Set(["middleware.pii-redaction.v1", "memory.vector.v1"]))
        XCTAssertTrue(resolved.contains("primary"))
    }

    func testScopeNoneHasNoPermissiveFallback() throws {
        let text = """
        {"apiVersion":"praxo.config/v1","contractVersion":"0.3.0","agent":{"model":{"adapter":"openai-compatible","model":"example-model"},"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}},"tools":[{"name":"catalog.lookup","binding":"tool.catalog-lookup.v1"}]}}
        """
        let tool = PortableSharedRecordingTool("catalog.lookup")
        let model = PortableSharedScriptModel([
            Message.assistant("", toolCalls: [
                ToolCall(id: "c1", name: "catalog.lookup", arguments: [:])
            ]),
            Message.assistant("done"),
        ])
        let bindings = PortableSharedBindings(
            model: { _, _ in model },
            tool: { _, _ in tool }
        )

        let result = try PortableSharedConfig.loadWithReport(
            text, bindings: bindings, allowNoPolicy: true
        )
        XCTAssertFalse(result.options.allowedTools.isEmpty)
        XCTAssertFalse(result.options.allowedTools.contains("catalog.lookup"))
        XCTAssertTrue(result.options.requireToolScope)
        XCTAssertThrowsError(try result.agent.run(Session(id: "s"), "go")) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "AGENT_TOOL_NOT_ALLOWED")
        }
        XCTAssertEqual(tool.calls.count, 0)
    }

    func testPolicyNoModeRequiresHostOptIn() throws {
        let bindings = PortableSharedBindings(
            model: { _, _ in PortableSharedScriptModel([Message.assistant("done")]) },
            tool: { name, _ in PortableSharedRecordingTool(name) }
        )
        XCTAssertThrowsError(
            try PortableSharedConfig.load(try fixture("semantics/no-policy.json"), bindings: bindings)
        ) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_POLICY_NOT_PERMITTED" } ?? false)
        }
        XCTAssertNoThrow(
            try PortableSharedConfig.load(
                try fixture("semantics/no-policy.json"),
                bindings: bindings,
                allowNoPolicy: true
            )
        )
    }

    func testInputSizeAndDepthAreBounded() {
        let tooLarge = Data(repeating: 0x20, count: PortableSharedConfig.maxInputBytes + 1)
        XCTAssertTrue(PortableSharedConfig.validate(tooLarge).contains {
            $0.code == "CONFIG_JSON_TOO_LARGE"
        })

        let deep = "{\"agent\":"
            + String(repeating: "[", count: PortableSharedConfig.maxDepth)
            + String(repeating: "]", count: PortableSharedConfig.maxDepth)
            + "}"
        XCTAssertTrue(PortableSharedConfig.validate(deep).contains {
            $0.code == "CONFIG_JSON_TOO_DEEP"
        })
    }

    func testModelHintsForwarded() throws {
        var fallbackCalls = 0
        var captured: PortableSharedModelHints?
        let bindings = PortableSharedBindings(
            model: { _, _ in
                fallbackCalls += 1
                return PortableSharedScriptModel([Message.assistant("done")])
            },
            modelWithHints: { _, _, hints in
                captured = hints
                return PortableSharedScriptModel([Message.assistant("done")])
            },
            tool: { name, _ in PortableSharedRecordingTool(name) },
            policy: { _ in PortableSharedAllowPolicy() },
            capabilities: ["final-tool-reauthorization"]
        )

        _ = try PortableSharedConfig.load(
            try fixture("example.catalog-read.json"), bindings: bindings
        )
        XCTAssertEqual(fallbackCalls, 0)
        XCTAssertEqual(captured?.baseURL, "https://models.example.com/v1")
        XCTAssertEqual(captured?.credentialEnv, "PRAXO_API_KEY")
        XCTAssertEqual(captured?.timeoutMs, 30000)
    }

    func testExtensionInstallerPlanInstallActivateOrder() throws {
        let installer = PortableSharedRecordingInstaller()
        let bindings = PortableSharedBindings(
            model: { _, _ in PortableSharedScriptModel([Message.assistant("done")]) },
            tool: { name, _ in PortableSharedRecordingTool(name) },
            policy: { _ in PortableSharedAllowPolicy() },
            extensionInstaller: installer
        )

        let result = try PortableSharedConfig.loadWithReport(
            try fixture("valid/with-extensions.json"), bindings: bindings
        )
        XCTAssertEqual(result.report.extensions.count, 2)
        XCTAssertEqual(installer.events, [
            "plan:middleware.pii-redaction.v1",
            "plan:memory.vector.v1",
            "install:middleware.pii-redaction.v1",
            "activate:middleware.pii-redaction.v1",
            "install:memory.vector.v1",
            "activate:memory.vector.v1",
        ])
    }

    func testExtensionInstallerRequiredOptional() throws {
        let data = try fixture("valid/with-extensions.json")
        let model: PortableSharedBindings.ModelFactory = { _, _ in
            PortableSharedScriptModel([Message.assistant("done")])
        }
        let tool: PortableSharedBindings.ToolFactory = { name, _ in
            PortableSharedRecordingTool(name)
        }
        let policy: PortableSharedBindings.PolicyFactory = { _ in
            PortableSharedAllowPolicy()
        }

        let requiredFail = PortableSharedRecordingInstaller()
        requiredFail.failPlanFor = "middleware.pii-redaction.v1"
        XCTAssertThrowsError(
            try PortableSharedConfig.load(
                data,
                bindings: PortableSharedBindings(
                    model: model, tool: tool, policy: policy,
                    extensionInstaller: requiredFail
                )
            )
        ) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_EXTENSION_UNSUPPORTED" } ?? false)
        }

        let optionalFail = PortableSharedRecordingInstaller()
        optionalFail.failPlanFor = "memory.vector.v1"
        let skipped = try PortableSharedConfig.loadWithReport(
            data,
            bindings: PortableSharedBindings(
                model: model, tool: tool, policy: policy,
                extensionInstaller: optionalFail
            )
        )
        XCTAssertEqual(skipped.report.extensions, ["middleware.pii-redaction.v1"])
        XCTAssertEqual(skipped.report.skippedExtensions, ["memory.vector.v1"])
        XCTAssertEqual(optionalFail.events, [
            "plan:middleware.pii-redaction.v1",
            "plan:memory.vector.v1",
            "install:middleware.pii-redaction.v1",
            "activate:middleware.pii-redaction.v1",
        ])

        let cleanupFail = PortableSharedRecordingInstaller()
        cleanupFail.failInstallFor = "memory.vector.v1"
        XCTAssertThrowsError(
            try PortableSharedConfig.load(
                data,
                bindings: PortableSharedBindings(
                    model: model, tool: tool, policy: policy,
                    extensionInstaller: cleanupFail
                )
            )
        )
        XCTAssertTrue(cleanupFail.events.contains("cleanup:middleware.pii-redaction.v1"))

        let installFail = PortableSharedRecordingInstaller()
        installFail.failInstall = true
        XCTAssertThrowsError(
            try PortableSharedConfig.load(
                data,
                bindings: PortableSharedBindings(
                    model: model, tool: tool, policy: policy,
                    extensionInstaller: installFail
                )
            )
        ) { error in
            XCTAssertTrue((error as? PortableSharedConfigError)?
                .diagnostics.contains { $0.code == "CONFIG_EXTENSION_UNRESOLVED" } ?? false)
        }
    }
}
