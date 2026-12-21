import Foundation
import XCTest
@testable import PraxoCore

private final class TestSink: EventSink {
    var types: [String] = []
    var events: [Event] = []
    func emit(_ event: Event) {
        types.append(event.type)
        events.append(event)
    }
}

private final class ScriptedTestModel: Model {
    private let steps: [Message]
    private var next = 0

    init(_ steps: [Message]) { self.steps = steps }

    func generate(_ request: Request) throws -> Response {
        guard next < steps.count else { throw PraxoError("SCRIPT", "exhausted") }
        let step = steps[next]
        next += 1
        return Response(message: step)
    }
}

final class CoreTests: XCTestCase {
    func testContextEstimateAndCompact() {
        let messages = [Message.text(Roles.system, "sys")]
            + (0...9).map { Message.text(Roles.user, "message \($0)") }
        XCTAssertEqual(ContextEstimator.estimate(messages), 64)

        let (out, ok) = ContextBudget(maxTokens: 30, keepRecent: 2).compact(messages)
        XCTAssertTrue(ok)
        XCTAssertEqual(ContextEstimator.estimate(out), 25)
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0].content, "sys")
        XCTAssertEqual(out[1].content, "[context compacted: 8 older messages omitted]")
        XCTAssertEqual(out[2].content, "message 9")
    }

    func testContextFailsClosedForImpossibleBudget() {
        let messages = [Message.text(Roles.system, String(repeating: "x", count: 100))]
        XCTAssertFalse(ContextBudget(maxTokens: 2, keepRecent: 0).compact(messages).1)
    }

    func testMemorySearchNewestFirst() {
        let store = MemoryStore()
        store.put("s1", MemoryRecord(
            id: "m1", frame: "event", content: "Alpha", createdAt: "2026-01-01T00:00:00Z"
        ))
        store.put("s1", MemoryRecord(
            id: "m2", frame: "event", content: "beta", createdAt: "2026-01-02T00:00:00Z"
        ))
        store.put("s1", MemoryRecord(
            id: "m3", frame: "decision", content: "ALPHABET", createdAt: "2026-01-03T00:00:00Z"
        ))
        XCTAssertEqual(store.search("s1", "alpha", 10).map(\.id), ["m3", "m1"])
        XCTAssertEqual(store.search("s1", "", 1).map(\.id), ["m3"])
    }

    func testCheckpointAllowlist() throws {
        let allowlist = CheckpointAllowlist()
        try allowlist.register("spec.payload")
        let envelope = try allowlist.marshal("spec.payload", ["value": "x"])
        let decoded = try allowlist.unmarshal(envelope) as? [String: Any]
        XCTAssertEqual(decoded?["value"] as? String, "x")

        XCTAssertThrowsError(try allowlist.marshal("spec.missing", [:])) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "CHECKPOINT_TYPE_NOT_ALLOWED")
        }
    }

    func testPathCheckerConfinesRoots() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("praxo-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("root")
        let sibling = base.appendingPathComponent("root-evil")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)

        let checker = PathChecker([PathGrant(root: root.path, access: "readwrite")])
        XCTAssertTrue(try checker.check(root.appendingPathComponent("a.txt").path, "read").allowed)
        XCTAssertFalse(try checker.check(sibling.appendingPathComponent("x.txt").path, "read").allowed)
        XCTAssertThrowsError(try checker.check(root.path, "execute"))
    }

    func testMiddlewareBehaviors() throws {
        XCTAssertEqual(PiiRedactor().redact("email a@b.com"), "email [REDACTED:email]")

        let schema: [String: Any] = [
            "type": "object",
            "properties": ["value": ["type": "integer"]],
            "required": ["value"],
        ]
        let structured = StructuredOutput(schema: schema, maxRepairs: 0)
        XCTAssertEqual(structured.apply("{\"value\":1}").0, "{\"value\":1}")
        XCTAssertEqual(structured.apply("not json").1, "AGENT_STRUCTURED_OUTPUT")

        let limit = CallLimit(modelLimit: 1, toolLimit: 0)
        try limit.beforeModel()
        XCTAssertThrowsError(try limit.beforeModel()) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "AGENT_MODEL_CALL_LIMIT")
        }

        let selection = ToolSelection(["echo"])
        XCTAssertEqual(selection.filter([ToolSpec(name: "echo"), ToolSpec(name: "other")]).map(\.name),
                       ["echo"])
        XCTAssertThrowsError(try selection.reject("other")) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "AGENT_TOOL_NOT_SELECTED")
        }

        let middleware = Fallback.wrap(StaticModel("fallback"))
        let handler = middleware { _ in
            throw PraxoError("PRIMARY_FAILED", "primary")
        }
        XCTAssertEqual(try handler(Request()).message.content, "fallback")
    }

    func testToolSpecProviderMetadata() throws {
        let registry = ToolRegistry()
        registry.register(FuncTool("plain", "Plain tool") { $0 })
        registry.register(FuncTool(
            spec: ToolSpec(
                name: "custom",
                description: "Custom tool",
                parameters: [
                    "type": "object",
                    "properties": ["value": ["type": "string"]],
                ],
                risk: "read")) { $0 })
        let specs = registry.specs()
        XCTAssertEqual(specs.map(\.name), ["custom", "plain"])
        XCTAssertEqual(specs[0].risk, "read")
        XCTAssertEqual(specs[0].parameters?["type"] as? String, "object")
        XCTAssertNil(specs[1].parameters)
        XCTAssertEqual(specs[1].description, "Plain tool")
    }

    func testAgentLoopRunsToolThenAnswers() throws {
        var invocations = 0
        let registry = ToolRegistry()
        registry.register(FuncTool("echo", "Echo arguments") { arguments in
            invocations += 1
            return arguments
        })
        let model = ScriptedTestModel([
            Message.assistant("", toolCalls: [
                ToolCall(id: "c1", name: "echo", arguments: ["text": "hi"]),
            ]),
            Message.assistant("done"),
        ])
        let sink = TestSink()
        let options = AgentOptions(model)
        options.tools = registry
        options.events = sink

        let result = try Agent(options).run(Session(id: "s1"), "use the tool")
        XCTAssertEqual(result.output, "done")
        XCTAssertEqual(result.steps, 2)
        XCTAssertEqual(invocations, 1)
        XCTAssertEqual(sink.types, ["run.started", "tool.call", "run.completed"])
    }

    final class AllowAllPolicy: PolicyHook {
        func authorize(_ action: Action) -> Decision {
            Decision(allowed: true, reason: "ok")
        }
    }

    func testAgentRequirePolicyRejectsMissingPolicy() {
        let options = AgentOptions(StaticModel("ok"))
        options.requirePolicy = true
        XCTAssertThrowsError(try Agent(options)) { error in
            let praxo = error as? PraxoError
            XCTAssertEqual(praxo?.code, "AGENT_INVALID_OPTIONS")
            XCTAssertEqual(praxo?.message, "agent: require policy: policy is required")
        }
    }

    func testAgentRequirePolicyAcceptsConfiguredPolicy() throws {
        let options = AgentOptions(StaticModel("ok"))
        options.requirePolicy = true
        options.policy = AllowAllPolicy()
        let result = try Agent(options).run(Session(id: "s1"), "hello")
        XCTAssertEqual(result.output, "ok")
    }

    func testAgentRequireToolScopeRejectsEmptyScope() {
        let options = AgentOptions(StaticModel("ok"))
        options.requireToolScope = true
        XCTAssertThrowsError(try Agent(options)) { error in
            let praxo = error as? PraxoError
            XCTAssertEqual(praxo?.code, "AGENT_INVALID_OPTIONS")
            XCTAssertEqual(praxo?.message, "agent: require tool scope: allowedTools must not be empty")
        }
    }

    func testAgentRequireToolScopeAcceptsAllowedTools() throws {
        let options = AgentOptions(StaticModel("ok"))
        options.requireToolScope = true
        options.allowedTools = ["echo"]
        let result = try Agent(options).run(Session(id: "s1"), "hello")
        XCTAssertEqual(result.output, "ok")
    }

    func testRunIdsAreUnique() throws {
        let first = try Agent(AgentOptions(StaticModel("ok"))).run(Session(id: "s1"), "hi")
        let second = try Agent(AgentOptions(StaticModel("ok"))).run(Session(id: "s1"), "hi")
        XCTAssertNotEqual(first.runID, second.runID)
    }

    func testAgentSafeDefaultsPreserveBehavior() throws {
        let options = AgentOptions(StaticModel("ok"))
        XCTAssertFalse(options.requirePolicy)
        XCTAssertFalse(options.requireToolScope)
        XCTAssertTrue(options.allowedTools.isEmpty)
        let result = try Agent(options).run(Session(id: "s1"), "hello")
        XCTAssertEqual(result.output, "ok")
    }

    func testAgentLoopFailsClosedAtMaxSteps() {
        let registry = ToolRegistry()
        registry.register(FuncTool("echo", "Echo arguments") { $0 })
        let model = ScriptedTestModel([
            Message.assistant("", toolCalls: [ToolCall(id: "c1", name: "echo")]),
            Message.assistant("", toolCalls: [ToolCall(id: "c2", name: "echo")]),
        ])
        let options = AgentOptions(model)
        options.tools = registry
        options.maxSteps = 1

        XCTAssertThrowsError(try Agent(options).run(Session(id: "s1"), "loop")) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "AGENT_MAX_STEPS")
        }
    }

    func testEventSinks() {
        let first = TestSink()
        let second = TestSink()
        let multi = MultiSink([first, second])
        multi.emit(Event(type: "run.started", sessionID: "s1"))
        multi.emit(Event(type: "run.completed", sessionID: "s1"))
        XCTAssertEqual(first.types, ["run.started", "run.completed"])
        XCTAssertEqual(second.types, ["run.started", "run.completed"])

        let filtered = TestSink()
        let filter = FilterSink(filtered) { $0.type == "run.started" }
        multi.emit(Event(type: "tool.call", sessionID: "s1"))
        filter.emit(Event(type: "run.started", sessionID: "s1"))
        filter.emit(Event(type: "tool.call", sessionID: "s1"))
        XCTAssertEqual(filtered.types, ["run.started"])

        let rawPiiSink = TestSink()
        let redactedSink = PiiRedactedSink(rawPiiSink, PiiRedactor())
        let piiEvent = Event(
            type: "tool",
            sessionID: "s1",
            runID: "r1",
            data: [
                "email": "a@b.com",
                "nested": ["note": "ssn 123-45-6789"],
            ]
        )
        redactedSink.emit(piiEvent)
        XCTAssertEqual(piiEvent.data?["email"] as? String, "a@b.com")
        XCTAssertEqual(rawPiiSink.events.count, 1)
        let delivered = rawPiiSink.events[0]
        XCTAssertEqual(delivered.data?["email"] as? String, "[REDACTED:email]")
        XCTAssertEqual(
            (delivered.data?["nested"] as? [String: Any])?["note"] as? String,
            "ssn [REDACTED:ssn]"
        )
        XCTAssertEqual(delivered.type, "tool")
        XCTAssertEqual(delivered.sessionID, "s1")
        XCTAssertEqual(delivered.runID, "r1")

        var deep: Any = ["email": "a@b.com"]
        for _ in 0..<34 {
            deep = ["nested": deep]
        }
        let many: [String: Any] = [
            "items": Array(repeating: "x", count: 4096)
        ]
        let large: [String: Any] = [
            "value": String(repeating: "x", count: (1 << 20) + 1)
        ]
        for boundedData in [deep as? [String: Any], many, large].compactMap({ $0 }) {
            let boundedSink = TestSink()
            let wrapped = PiiRedactedSink(boundedSink, PiiRedactor())
            wrapped.emit(Event(
                type: "tool",
                sessionID: "s1",
                runID: "r1",
                data: boundedData
            ))
            XCTAssertTrue(boundedSink.events.isEmpty)
        }
    }

    func testPathCheckerDeniesRelativeTraversal() throws {
        let checker = PathChecker([PathGrant(root: "allowed", access: "readwrite")])
        XCTAssertFalse(try checker.check("../allowed/secret", "read").allowed)
        XCTAssertFalse(try checker.check("../../allowed/secret", "read").allowed)
    }

    func testPathCheckerRejectsEmptyRoot() {
        let checker = PathChecker([PathGrant(root: "", access: "read")])
        XCTAssertThrowsError(try checker.check("any", "read"))
    }

    func testPathCheckerRejectsExcessiveDepth() {
        let checker = PathChecker([PathGrant(root: "/tmp", access: "read")])
        let deep = "/tmp/" + Array(repeating: "x", count: 300).joined(separator: "/") + "/file"
        XCTAssertThrowsError(try checker.check(deep, "read"))
    }

    func testPathCheckerResolvesSymlinks() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("praxo-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("root")
        let outside = base.appendingPathComponent("outside")
        let subdir = outside.appendingPathComponent("subdir")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: true)
        let checker = PathChecker([PathGrant(root: root.path, access: "readwrite")])
        let link = root.appendingPathComponent("link")
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: subdir)
        } catch {
            throw XCTSkip("symlinks unavailable: \(error)")
        }
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        XCTAssertFalse(
            try checker.check(link.appendingPathComponent("..")
                .appendingPathComponent("secret.txt").path, "read").allowed
        )
        XCTAssertFalse(
            try checker.check(link.appendingPathComponent("new.txt").path, "write").allowed
        )
        let dangling = root.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(
            at: dangling,
            withDestinationURL: outside.appendingPathComponent("new.txt")
        )
        XCTAssertFalse(try checker.check(dangling.path, "write").allowed)
    }
}
