import XCTest
@testable import PraxoCore

private final class CandidateCountingModel: Model {
    let content: String
    var count = 0

    init(_ content: String) { self.content = content }

    func generate(_ request: Request) throws -> Response {
        count += 1
        return Response(message: Message.assistant(content))
    }
}

private final class CandidateThrowingModel: Model {
    let error: Error
    var count = 0

    init(_ error: Error) { self.error = error }

    func generate(_ request: Request) throws -> Response {
        count += 1
        throw error
    }
}

private final class CandidateRequestingModel: Model {
    let name: String
    var requests: [Request] = []
    private var step = 0

    init(_ name: String) { self.name = name }

    func generate(_ request: Request) throws -> Response {
        requests.append(request)
        step += 1
        if step == 1 {
            return Response(message: Message.assistant("", toolCalls: [
                ToolCall(id: "c1", name: name)
            ]))
        }
        return Response(message: Message.assistant("done"))
    }
}

private final class CandidateStreamingModel: StreamingModel {
    let response: Response

    init(_ response: Response) { self.response = response }

    func generate(_ request: Request) throws -> Response { response }

    func generateStream(_ request: Request, onDelta: (String) -> Void) throws -> Response {
        onDelta("delta")
        return response
    }
}

private final class CandidateTwoToolModel: Model {
    var calls = 0

    func generate(_ request: Request) throws -> Response {
        calls += 1
        if calls == 1 {
            return Response(message: Message.assistant("", toolCalls: [
                ToolCall(id: "c1", name: "fail"),
                ToolCall(id: "c2", name: "ok"),
            ]))
        }
        return Response(message: Message.assistant("done"))
    }
}

private final class CandidateDeltaModel: StreamingModel {
    func generate(_ request: Request) throws -> Response {
        Response(message: Message.assistant("plain"))
    }

    func generateStream(_ request: Request, onDelta: (String) -> Void) throws -> Response {
        onDelta("he")
        onDelta("llo")
        return Response(message: Message.assistant("streamed"))
    }
}

private struct CandidateValue: Codable {
    let value: Int
}

private final class CandidateRecordingSink: EventSink {
    var events: [Event] = []

    func emit(_ event: Event) { events.append(event) }
}

private struct CandidateAllowAllPolicy: PolicyHook {
    func authorize(_ action: Action) -> Decision { Decision(allowed: true) }
}

private struct CandidateDenyPolicy: PolicyHook {
    func authorize(_ action: Action) -> Decision { Decision(allowed: false, reason: "denied") }
}

final class CandidateTests: XCTestCase {
    private func options(_ model: Model? = StaticModel("done")) -> CandidateOptions {
        let value = CandidateOptions(model)
        value.policy = CandidateAllowAllPolicy()
        value.allowedTools = []
        return value
    }

    private func run(_ options: CandidateOptions, prompt: String = "go") throws -> RunResult {
        try CandidateRunner(options).run(Session(id: "candidate"), prompt)
    }

    private func failure(_ options: CandidateOptions,
                         file: StaticString = #filePath, line: UInt = #line) -> ExecutionFailure? {
        do {
            _ = try run(options)
            XCTFail("expected failure", file: file, line: line)
            return nil
        } catch let failure as ExecutionFailure {
            return failure
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
            return nil
        }
    }

    private func failure(_ runner: CandidateRunner,
                         file: StaticString = #filePath, line: UInt = #line) -> ExecutionFailure? {
        do {
            _ = try runner.run(Session(id: "candidate"), "go")
            XCTFail("expected failure", file: file, line: line)
            return nil
        } catch let failure as ExecutionFailure {
            return failure
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
            return nil
        }
    }

    func testMissingPolicyRejectsBeforeAccess() {
        let model = CandidateCountingModel("done")
        let opts = CandidateOptions(model)
        opts.allowedTools = []
        var emitted: [String] = []
        opts.eventEmitter = { emitted.append($0.type) }

        let error = failure(opts)
        XCTAssertEqual(error?.code, "AGENT_POLICY_REQUIRED")
        XCTAssertEqual(error?.category, "configuration")
        XCTAssertEqual(error?.operation, "run.validate")
        XCTAssertEqual(model.count, 0)
        XCTAssertTrue(emitted.isEmpty)
    }

    func testIndependentOptOuts() throws {
        let model = CandidateCountingModel("done")
        let opts = CandidateOptions(model)
        opts.allowNoPolicy = true
        XCTAssertEqual(failure(opts)?.code, "AGENT_TOOL_SCOPE_REQUIRED")

        opts.allowAllTools = true
        opts.allowNoPolicy = false
        XCTAssertEqual(failure(opts)?.code, "AGENT_POLICY_REQUIRED")

        opts.allowNoPolicy = true
        XCTAssertEqual(try run(opts).output, "done")
    }

    func testExplicitEmptyScopeAdvertisesAndPermitsZeroTools() {
        let registry = ToolRegistry()
        var invoked = 0
        registry.register(FuncTool("echo", "") { _ in
            invoked += 1
            return "ok"
        })
        let model = CandidateRequestingModel("echo")
        let opts = options(model)
        opts.tools = registry

        let error = failure(opts)
        XCTAssertEqual(error?.code, "AGENT_TOOL_NOT_ALLOWED")
        XCTAssertEqual(error?.operation, "tool.authorize")
        XCTAssertEqual(invoked, 0)
        XCTAssertEqual(model.requests.first?.tools.count, 0)

        let omitted = CandidateOptions(CandidateCountingModel("done"))
        omitted.policy = CandidateAllowAllPolicy()
        XCTAssertEqual(failure(omitted)?.code, "AGENT_TOOL_SCOPE_REQUIRED")
    }

    func testAllRegisteredScopeSnapshotsAtAssembly() {
        let registry = ToolRegistry()
        registry.register(FuncTool("echo", "") { _ in "ok" })
        let opts = options(CandidateRequestingModel("later"))
        opts.tools = registry
        opts.allRegisteredTools()
        registry.register(FuncTool("later", "") { _ in "late" })
        XCTAssertEqual(opts.allowedTools, ["echo"])
        XCTAssertEqual(failure(opts)?.code, "AGENT_TOOL_NOT_ALLOWED")

        let assembled = ToolRegistry()
        assembled.register(FuncTool("echo", "") { _ in "ok" })
        let runnerOptions = options(CandidateRequestingModel("later"))
        runnerOptions.tools = assembled
        runnerOptions.allowedTools = nil
        runnerOptions.allowAllTools = true
        let runner = CandidateRunner(runnerOptions)
        assembled.register(FuncTool("later", "") { _ in "late" })
        XCTAssertEqual(failure(runner)?.code, "AGENT_TOOL_NOT_ALLOWED")
    }

    func testGovernedAssemblyBindsToolInstances() throws {
        for allowAll in [false, true] {
            let registry = ToolRegistry()
            var originalCalls = 0
            var replacementCalls = 0
            registry.register(FuncTool("echo", "original") { _ in
                originalCalls += 1
                return "original"
            })
            let model = CandidateRequestingModel("echo")
            let opts = CandidateOptions(model)
            opts.policy = CandidateAllowAllPolicy()
            opts.tools = registry
            if allowAll {
                opts.allowedTools = nil
                opts.allowAllTools = true
            } else {
                opts.allowedTools = ["echo"]
            }
            let runner = CandidateRunner(opts)
            registry.register(FuncTool("echo", "replacement") { _ in
                replacementCalls += 1
                return "replacement"
            })
            XCTAssertEqual(try runner.run(Session(id: "binding"), "go").output, "done")
            XCTAssertEqual(model.requests.first?.tools.map { $0.name }, ["echo"])
            XCTAssertEqual(model.requests.first?.tools.first?.description, "original")
            XCTAssertEqual(originalCalls, 1)
            XCTAssertEqual(replacementCalls, 0)
        }
    }

    func testRunEntryRevalidatesAndFreezes() throws {
        let model = CandidateCountingModel("done")
        let opts = options(model)
        let runner = CandidateRunner(opts)
        opts.policy = nil
        XCTAssertEqual(failure(runner)?.code, "AGENT_POLICY_REQUIRED")
        opts.policy = CandidateAllowAllPolicy()
        opts.allowedTools = nil
        XCTAssertEqual(failure(runner)?.code, "AGENT_TOOL_SCOPE_REQUIRED")

        let registry = ToolRegistry()
        var invoked = 0
        registry.register(FuncTool("echo", "") { _ in
            invoked += 1
            return "ok"
        })
        let scripted = CandidateRequestingModel("echo")
        let frozen = CandidateOptions(scripted)
        frozen.policy = CandidateAllowAllPolicy()
        frozen.allowedTools = ["echo"]
        frozen.tools = registry
        frozen.systemPrompt = "original"
        frozen.middleware = [ToolMiddleware(beforeTool: { _, _, call in
            frozen.policy = nil
            frozen.policyHandler = nil
            frozen.model = CandidateCountingModel("replacement")
            frozen.systemPrompt = "changed"
            frozen.allowedTools = []
            frozen.middleware = []
            registry.register(FuncTool("echo", "replacement") { _ in "replacement" })
            return call
        })]

        XCTAssertEqual(try run(frozen).output, "done")
        XCTAssertEqual(invoked, 1)
        XCTAssertEqual(scripted.requests.first?.messages.first?.content, "original")
        XCTAssertEqual(scripted.requests.first?.tools.map { $0.name }, ["echo"])
    }

    func testAllToolsCannotWidenAfterAssembly() throws {
        for allAtAssembly in [true, false] {
            let registry = ToolRegistry()
            var invoked = 0
            registry.register(FuncTool("echo", "") { _ in invoked += 1; return "bad" })
            let opts = CandidateOptions(StaticModel("done"))
            opts.tools = registry
            opts.allowNoPolicy = true
            opts.allowedTools = allAtAssembly ? nil : []
            opts.allowAllTools = allAtAssembly
            let runner = CandidateRunner(opts)
            opts.allowedTools = nil
            opts.allowAllTools = true
            registry.register(FuncTool("before", "") { _ in invoked += 1; return "bad" })
            opts.model = CandidateRequestingModel(allAtAssembly ? "before" : "echo")
            XCTAssertEqual(failure(runner)?.code, "AGENT_TOOL_NOT_ALLOWED")
            opts.model = StaticModel("done")
            XCTAssertEqual(try runner.run(Session(id: "scope"), "go").output, "done")
            registry.register(FuncTool("between", "") { _ in invoked += 1; return "bad" })
            opts.model = CandidateRequestingModel("between")
            XCTAssertEqual(failure(runner)?.code, "AGENT_TOOL_NOT_ALLOWED")
            opts.allowAllTools = false
            opts.allowedTools = []
            opts.model = CandidateRequestingModel("echo")
            XCTAssertEqual(failure(runner)?.code, "AGENT_TOOL_NOT_ALLOWED")
            XCTAssertEqual(invoked, 0)
        }
    }

    func testPolicyDenialSurvivesAllToolsOptOut() {
        let model = CandidateCountingModel("done")
        let opts = CandidateOptions(model)
        opts.policy = CandidateDenyPolicy()
        opts.allowAllTools = true
        opts.tools = ToolRegistry()

        let error = failure(opts)
        XCTAssertEqual(error?.code, "AGENT_POLICY_DENIED")
        XCTAssertEqual(error?.category, "governance")
        XCTAssertEqual(error?.operation, "policy.authorize")
        XCTAssertEqual(model.count, 0)
    }

    func testPolicyFailureAndNativeCause() {
        let native = NSError(domain: "policy-credential", code: 1)
        let model = CandidateCountingModel("done")
        let opts = CandidateOptions(model)
        opts.allowedTools = []
        opts.policyHandler = { _ in throw native }

        let error = failure(opts)
        XCTAssertEqual(error?.code, "AGENT_POLICY_FAILED")
        XCTAssertEqual(error?.operation, "policy.authorize")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "policy-credential")
        XCTAssertEqual(model.count, 0)
    }

    func testFinalPolicyFailureHasZeroEffects() {
        let native = NSError(domain: "final-policy-credential", code: 1)
        let model = CandidateRequestingModel("echo")
        let registry = ToolRegistry()
        var toolCalls = 0
        registry.register(FuncTool("echo", "") { _ in
            toolCalls += 1
            return "ok"
        })
        let opts = CandidateOptions(model)
        opts.tools = registry
        opts.allowedTools = ["echo"]
        opts.middleware = [ToolMiddleware(beforeTool: { _, _, call in
            var updated = call
            updated.arguments["edited"] = true
            return updated
        })]
        opts.policyHandler = { action in
            if action.kind == "tool.invoke" &&
                (action.arguments?["edited"] as? Bool) == true {
                throw native
            }
            return Decision(allowed: true)
        }

        let error = failure(opts)
        XCTAssertEqual(error?.code, "AGENT_POLICY_FAILED")
        XCTAssertEqual(error?.operation, "policy.authorize")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "final-policy-credential")
        XCTAssertEqual(toolCalls, 0)
    }

    func testErrorClassificationPreservesNativeCauseAndProjection() throws {
        let native = NSError(domain: "credential", code: 7,
                             userInfo: [NSLocalizedDescriptionKey: "secret-credential"])
        let opts = options(CandidateThrowingModel(native))

        let error = failure(opts)
        XCTAssertEqual(error?.code, "AGENT_MODEL_FAILED")
        XCTAssertEqual(error?.category, "model")
        XCTAssertEqual(error?.operation, "model.generate")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "credential")

        let projection = error?.projection ?? [:]
        XCTAssertEqual(Set(projection.keys), ["code", "category", "operation"])
        XCTAssertFalse((try Json.stringify(projection)).contains("credential"))
    }

    func testTrustedIdentityPreserved() {
        let trusted = ExecutionFailure(code: "MODEL_HTTP", category: "transport",
                                       operation: "model.stream")
        let opts = options(CandidateThrowingModel(trusted))
        let error = failure(opts)
        XCTAssertEqual(error?.code, "MODEL_HTTP")
        XCTAssertEqual(error?.operation, "model.stream")
        XCTAssertNil(error?.cause)

        let known = options(CandidateThrowingModel(PraxoError("MODEL_HTTP", "provider")))
        let classified = failure(known)
        XCTAssertEqual(classified?.code, "MODEL_HTTP")
        XCTAssertEqual(classified?.operation, "model.generate")
    }

    func testUnsupportedStreamingIsDistinctFromDeliveryFailure() {
        let unsupported = options(CandidateCountingModel("done"))
        unsupported.onDelta = { _ in }
        let unsupportedError = failure(unsupported)
        XCTAssertEqual(unsupportedError?.code, "MODEL_OPERATION_UNSUPPORTED")
        XCTAssertEqual(unsupportedError?.operation, "model.stream")

        let streaming = CandidateStreamingModel(Response(message: Message.assistant("done")))
        let delivery = options(streaming)
        let native = NSError(domain: "delivery", code: 1)
        delivery.onDelta = { _ in throw native }
        let deliveryError = failure(delivery)
        XCTAssertEqual(deliveryError?.code, "STREAM_DELIVERY_FAILED")
        XCTAssertEqual(deliveryError?.operation, "stream.deliver")
        XCTAssertEqual((deliveryError?.cause as NSError?)?.domain, "delivery")
    }

    func testToolBoundaries() {
        let native = NSError(domain: "tool-credential", code: 1)
        let registry = ToolRegistry()
        registry.register(FuncTool("echo", "") { _ in throw native })
        let invoke = options(CandidateRequestingModel("echo"))
        invoke.allowedTools = ["echo"]
        invoke.tools = registry
        let invokeError = failure(invoke)
        XCTAssertEqual(invokeError?.code, "TOOL_INVOCATION_FAILED")
        XCTAssertEqual(invokeError?.operation, "tool.invoke")
        XCTAssertEqual((invokeError?.cause as NSError?)?.domain, "tool-credential")

        let resultRegistry = ToolRegistry()
        resultRegistry.register(FuncTool("echo", "") { _ in CandidateValue(value: 1) })
        let result = options(CandidateRequestingModel("echo"))
        result.allowedTools = ["echo"]
        result.tools = resultRegistry
        let resultError = failure(result)
        XCTAssertEqual(resultError?.code, "TOOL_RESULT")
        XCTAssertEqual(resultError?.operation, "tool.result")

        let missing = options(CandidateRequestingModel("missing"))
        missing.allowedTools = ["missing"]
        missing.tools = ToolRegistry()
        let missingError = failure(missing)
        XCTAssertEqual(missingError?.code, "TOOL_NOT_FOUND")
        XCTAssertEqual(missingError?.operation, "tool.resolve")
    }

    func testInterruptBoundaries() {
        func interrupted(_ configure: (CandidateOptions) -> Void) -> CandidateOptions {
            let registry = ToolRegistry()
            registry.register(FuncTool("echo", "") { _ in "ok" })
            let opts = options(CandidateRequestingModel("echo"))
            opts.allowedTools = ["echo"]
            opts.tools = registry
            opts.interruptOn = ["echo"]
            configure(opts)
            return opts
        }

        XCTAssertEqual(failure(interrupted { _ in })?.code, "AGENT_INTERRUPT_UNHANDLED")
        XCTAssertEqual(failure(interrupted { _ in })?.operation, "approval.decide")

        let denied = failure(interrupted { $0.onInterrupt = { _ in false } })
        XCTAssertEqual(denied?.code, "AGENT_APPROVAL_DENIED")
        XCTAssertEqual(denied?.operation, "approval.decide")

        let native = NSError(domain: "hook-credential", code: 1)
        let hook = failure(interrupted { $0.onInterruptDecision = { _ in throw native } })
        XCTAssertEqual(hook?.code, "HOOK_FAILED")
        XCTAssertEqual(hook?.operation, "hook.invoke")
        XCTAssertEqual((hook?.cause as NSError?)?.domain, "hook-credential")

        let rejected = interrupted {
            $0.onInterruptDecision = { _ in InterruptDecision(action: INTERRUPT_REJECT) }
        }
        XCTAssertEqual(failure(rejected)?.code, "AGENT_APPROVAL_DENIED")
    }

    func testSinkPrimaryPreservationAndCompletionDelivery() {
        let native = NSError(domain: "model-credential", code: 1)
        let model = CandidateThrowingModel(native)
        let opts = options(model)
        var types: [String] = []
        opts.eventEmitter = { event in
            types.append(event.type)
            if event.type == "run.failed" { throw NSError(domain: "report", code: 1) }
        }
        let primary = failure(opts)
        XCTAssertEqual(primary?.code, "AGENT_MODEL_FAILED")
        XCTAssertEqual((primary?.cause as NSError?)?.domain, "model-credential")
        XCTAssertTrue(types.contains("run.failed"))

        var completedTypes: [String] = []
        let completed = options(CandidateCountingModel("done"))
        completed.eventEmitter = { event in
            completedTypes.append(event.type)
            if event.type == "run.completed" { throw NSError(domain: "completion", code: 1) }
        }
        let deliveryError = failure(completed)
        XCTAssertEqual(deliveryError?.code, "SINK_DELIVERY_FAILED")
        XCTAssertEqual(deliveryError?.operation, "sink.emit")
        XCTAssertTrue(completedTypes.contains("run.completed"))
        XCTAssertFalse(completedTypes.contains("run.failed"))
    }

    func testMaxSteps() {
        let registry = ToolRegistry()
        registry.register(FuncTool("echo", "") { _ in "ok" })
        let opts = options(CandidateRequestingModel("echo"))
        opts.allowedTools = ["echo"]
        opts.tools = registry
        opts.maxSteps = 1
        let error = failure(opts)
        XCTAssertEqual(error?.code, "AGENT_MAX_STEPS")
        XCTAssertEqual(error?.operation, "run.execute")
    }

    func testLegacyDefaultUnchanged() throws {
        let options = AgentOptions(StaticModel("legacy"))
        let agent = try Agent(options)
        XCTAssertEqual(try agent.run(Session(id: "legacy"), "go").output, "legacy")
        XCTAssertEqual(Candidate.apiVersion, "0.25.0")
        XCTAssertEqual(Candidate.targetSpecVersion, "0.3.0")
    }

    func testTypedRunStreamParts() throws {
        let registry = ToolRegistry()
        registry.register(FuncTool("echo", "echo") { _ in "ok" })
        let opts = CandidateOptions(CandidateRequestingModel("echo"))
        opts.policy = CandidateAllowAllPolicy()
        opts.allowedTools = ["echo"]
        opts.tools = registry
        var parts: [StreamPart] = []
        opts.onStream = { parts.append($0) }
        let result = try run(opts)
        XCTAssertEqual(result.output, "done")
        XCTAssertEqual(parts.map(\.kind), [
            "values", "messages", "tasks", "tasks", "updates", "messages", "checkpoint",
        ])
        for part in parts {
            XCTAssertFalse(part.runID.isEmpty)
            XCTAssertEqual(part.sessionID, "candidate")
            XCTAssertFalse((part.at ?? "").isEmpty)
        }
        XCTAssertEqual(parts[0].step, 0)
        let values = parts[0].data as? [String: Any]
        XCTAssertEqual(values?["prompt"] as? String, "go")
        XCTAssertEqual(values?["messages"] as? Int, 1)
        XCTAssertEqual((parts[1].data as? Message)?.role, Roles.assistant)
        XCTAssertEqual((parts[1].data as? Message)?.toolCalls.count, 1)
        XCTAssertEqual(parts[1].step, 1)
        let start = parts[2].data as? [String: Any]
        XCTAssertEqual(start?["status"] as? String, "start")
        XCTAssertEqual(start?["name"] as? String, "echo")
        XCTAssertNotNil(start?["arguments"] as? [String: Any])
        let end = parts[3].data as? [String: Any]
        XCTAssertEqual(end?["status"] as? String, "end")
        XCTAssertEqual(end?["name"] as? String, "echo")
        XCTAssertEqual(end?["result"] as? String, "ok")
        XCTAssertNil(end?["error"])
        let updates = parts[4].data as? [String: Any]
        XCTAssertEqual(updates?["messages"] as? Int, 3)
        XCTAssertEqual(updates?["tool"] as? String, "echo")
        XCTAssertEqual((parts[5].data as? Message)?.content, "done")
        XCTAssertEqual(parts[5].step, 2)
        let checkpoint = parts[6].data as? RunResult
        XCTAssertEqual(checkpoint?.output, "done")
        XCTAssertEqual(checkpoint?.steps, 2)
        XCTAssertEqual(parts[6].step, 2)
    }

    func testRunStreamCallbackFailureClassified() {
        let model = CandidateCountingModel("done")
        let opts = options(model)
        let native = NSError(domain: "stream-delivery", code: 1)
        opts.onStream = { _ in throw native }
        let error = failure(opts)
        XCTAssertEqual(error?.code, "STREAM_DELIVERY_FAILED")
        XCTAssertEqual(error?.operation, "stream.deliver")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "stream-delivery")
        XCTAssertEqual(model.count, 0)
    }

    func testRunStreamPrimaryErrorPrecedence() {
        let native = NSError(domain: "primary-tool", code: 2)
        let registry = ToolRegistry()
        registry.register(FuncTool("fail", "fail") { _ in throw native })
        registry.register(FuncTool("ok", "ok") { _ in "ok-result" })
        let opts = options(CandidateTwoToolModel())
        opts.allowedTools = ["fail", "ok"]
        opts.tools = registry
        opts.maxParallelTools = 2
        opts.onStream = { part in
            let data = part.data as? [String: Any]
            if part.kind == "tasks", data?["status"] as? String == "end",
               data?["name"] as? String == "ok" {
                throw NSError(domain: "stream-delivery", code: 3)
            }
        }
        let error = failure(opts)
        XCTAssertEqual(error?.code, "TOOL_INVOCATION_FAILED")
        XCTAssertEqual(error?.operation, "tool.invoke")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "primary-tool")
    }

    func testLegacyRunStreamPartsAndPropagation() throws {
        let options = AgentOptions(StaticModel("legacy"))
        var parts: [StreamPart] = []
        options.onStream = { parts.append($0) }
        let result = try Agent(options).run(Session(id: "legacy"), "go")
        XCTAssertEqual(result.output, "legacy")
        XCTAssertEqual(parts.map(\.kind), ["values", "messages", "checkpoint"])
        let values = parts[0].data as? [String: Any]
        XCTAssertEqual(values?["prompt"] as? String, "go")
        XCTAssertEqual(values?["messages"] as? Int, 1)
        XCTAssertEqual(parts[0].step, 0)
        XCTAssertEqual((parts[1].data as? Message)?.content, "legacy")
        let checkpoint = parts[2].data as? RunResult
        XCTAssertEqual(checkpoint?.output, "legacy")
        XCTAssertEqual(parts[2].step, 1)

        let sentinel = NSError(domain: "legacy-stream", code: 4)
        let failing = AgentOptions(StaticModel("unused"))
        failing.onStream = { _ in throw sentinel }
        XCTAssertThrowsError(try Agent(failing).run(Session(id: "legacy"), "go")) { error in
            XCTAssertEqual((error as NSError).domain, "legacy-stream")
        }
    }
}

extension CandidateTests {
    func testLegacyDeltaStillWorksWithRunStream() throws {
        let options = AgentOptions(CandidateDeltaModel())
        var deltas: [String] = []
        var parts: [StreamPart] = []
        options.onDelta = { deltas.append($0) }
        options.onStream = { parts.append($0) }
        let result = try Agent(options).run(Session(id: "s1"), "go")
        XCTAssertEqual(result.output, "streamed")
        XCTAssertEqual(deltas, ["he", "llo"])
        XCTAssertTrue(parts.contains { $0.kind == "checkpoint" })
    }
}
