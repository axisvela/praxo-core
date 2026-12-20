import XCTest
@testable import PraxoCore

private final class ExecutionHistoryModel: Model {
    let proposal: Message
    var requests: [Request] = []

    init(_ proposal: Message) { self.proposal = proposal }

    func generate(_ request: Request) throws -> Response {
        requests.append(request)
        if requests.count == 1 { return Response(message: proposal) }
        return Response(message: Message.assistant("final"))
    }
}

private final class ExecutionStreamingModel: StreamingModel {
    let plain: String
    let streamed: String
    let delta: String

    init(plain: String = "plain", streamed: String = "streamed", delta: String = "delta") {
        self.plain = plain
        self.streamed = streamed
        self.delta = delta
    }

    func generate(_ request: Request) throws -> Response {
        Response(message: Message.assistant(plain))
    }

    func generateStream(_ request: Request, onDelta: (String) -> Void) throws -> Response {
        onDelta(delta)
        return Response(message: Message.assistant(streamed))
    }
}

private final class ExecutionToolModel: Model {
    let calls: [ToolCall]
    let final: String
    private var step = 0

    init(_ calls: [ToolCall], final: String = "done") {
        self.calls = calls
        self.final = final
    }

    func generate(_ request: Request) throws -> Response {
        step += 1
        if step == 1 { return Response(message: Message.assistant("", toolCalls: calls)) }
        return Response(message: Message.assistant(final))
    }
}

private struct ExecutionAllowPolicy: PolicyHook {
    func authorize(_ action: Action) -> Decision { Decision(allowed: true) }
}

private final class ExecutionCountingTool: Tool {
    let name: String
    let description: String
    let body: ([String: Any]) throws -> Any
    var arguments: [[String: Any]] = []

    init(_ name: String, _ body: @escaping ([String: Any]) throws -> Any) {
        self.name = name
        self.description = name
        self.body = body
    }

    func invoke(_ arguments: [String: Any]) throws -> Any {
        self.arguments.append(arguments)
        return try body(arguments)
    }
}

private final class ExecutionCancelFlag {
    var value = false
}

private final class ExecutionCompletionProbe {
    var calls = 0
    var sawResult = false
    var sawError = false
}

final class ExecutionContractTests: XCTestCase {
    private func run(_ options: CandidateOptions) throws -> RunResult {
        try CandidateRunner(options).run(Session(id: "exec"), "go")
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

    private func terminalCount(_ types: [String]) -> Int {
        types.filter { $0 == "run.completed" || $0 == "run.failed" }.count
    }

    private func argumentString(_ value: [String: Any]) throws -> String {
        try Json.stringify(value)
    }

    func testEXEC01EffectiveCallHistory() throws {
        let modes = ["middleware-replace", "middleware-in-place", "hitl-edit", "hitl-respond", "batch"]
        for mode in modes {
            let echo = ExecutionCountingTool("echo") { _ in "echo-result" }
            let replacement = ExecutionCountingTool("replacement") { _ in "replacement-result" }
            let untouched = ExecutionCountingTool("untouched") { _ in "untouched-result" }
            let registry = ToolRegistry()
            registry.register(echo)
            registry.register(replacement)
            registry.register(untouched)

            let proposal = Message.assistant("tool proposal", toolCalls: [
                ToolCall(id: "original-id", name: "echo",
                         arguments: ["value": ["text": "original"]]),
                ToolCall(id: "untouched-id", name: "untouched",
                         arguments: ["value": "untouched"]),
            ])
            let model = ExecutionHistoryModel(proposal)
            let options = CandidateOptions(model)
            options.policy = ExecutionAllowPolicy()
            options.tools = registry
            options.allowedTools = ["echo", "replacement", "untouched"]

            switch mode {
            case "middleware-replace", "batch":
                options.maxParallelTools = mode == "batch" ? 2 : 1
                options.middleware = [ToolMiddleware(beforeTool: { _, _, call in
                    if call.id != "original-id" { return call }
                    var replacementCall = call
                    replacementCall.id = "replacement-id"
                    replacementCall.name = "replacement"
                    replacementCall.arguments = ["value": ["text": "edited"]]
                    return replacementCall
                })]
            case "middleware-in-place":
                options.middleware = [ToolMiddleware(beforeTool: { _, _, call in
                    if call.id != "original-id" { return call }
                    var working = call
                    if var nested = working.arguments["value"] as? [String: Any] {
                        nested["text"] = "edited"
                        working.arguments["value"] = nested
                    }
                    return working
                })]
            case "hitl-edit":
                options.interruptOn = ["echo"]
                options.onInterruptDecision = { _ in
                    InterruptDecision(action: INTERRUPT_EDIT,
                                      arguments: ["value": ["text": "edited"]])
                }
            default:
                options.interruptOn = ["echo"]
                options.onInterruptDecision = { _ in
                    InterruptDecision(action: INTERRUPT_RESPOND, response: "synthetic")
                }
            }

            let result = try run(options)
            XCTAssertEqual(result.output, "final", mode)
            XCTAssertEqual(model.requests.count, 2, mode)

            let next = model.requests[1].messages
            guard let assistant = next.first(where: {
                $0.role == Roles.assistant && !$0.toolCalls.isEmpty
            }) else {
                XCTFail("missing assistant history: \(mode)")
                continue
            }
            XCTAssertEqual(assistant.toolCalls.count, 2, mode)

            let expectedFirst: ToolCall
            switch mode {
            case "middleware-replace", "batch":
                expectedFirst = ToolCall(id: "replacement-id", name: "replacement",
                                         arguments: ["value": ["text": "edited"]])
            case "middleware-in-place", "hitl-edit":
                expectedFirst = ToolCall(id: "original-id", name: "echo",
                                         arguments: ["value": ["text": "edited"]])
            default:
                expectedFirst = ToolCall(id: "original-id", name: "echo",
                                         arguments: ["value": ["text": "original"]])
            }
            let first = assistant.toolCalls[0]
            XCTAssertEqual(first.id, expectedFirst.id, mode)
            XCTAssertEqual(first.name, expectedFirst.name, mode)
            XCTAssertEqual(try argumentString(first.arguments),
                           try argumentString(expectedFirst.arguments), mode)
            XCTAssertEqual(assistant.toolCalls[1].id, "untouched-id", mode)
            XCTAssertEqual(assistant.toolCalls[1].name, "untouched", mode)

            let toolMessages = next.filter { $0.role == Roles.tool }
            XCTAssertEqual(toolMessages.map { $0.toolID ?? "" },
                           assistant.toolCalls.map { $0.id }, mode)

            XCTAssertEqual(proposal.toolCalls[0].id, "original-id", mode)
            XCTAssertEqual(proposal.toolCalls[0].name, "echo", mode)
            XCTAssertEqual(try argumentString(proposal.toolCalls[0].arguments),
                           try argumentString(["value": ["text": "original"]]), mode)

            switch mode {
            case "hitl-respond":
                XCTAssertTrue(echo.arguments.isEmpty, mode)
                XCTAssertEqual(toolMessages[0].content, "\"synthetic\"", mode)
            case "middleware-replace", "batch":
                XCTAssertEqual(echo.arguments.count, 0, mode)
                XCTAssertEqual(replacement.arguments.count, 1, mode)
                XCTAssertEqual(try argumentString(replacement.arguments[0]),
                               try argumentString(["value": ["text": "edited"]]), mode)
            default:
                XCTAssertEqual(echo.arguments.count, 1, mode)
                XCTAssertEqual(try argumentString(echo.arguments[0]),
                               try argumentString(["value": ["text": "edited"]]), mode)
            }
        }
    }

    func testEXEC02ModelMiddlewareOrdering() throws {
        for streaming in [false, true] {
            var order: [String] = []
            let factory: (String) -> ModelMiddleware = { label in
                { next in
                    { request in
                        order.append(label)
                        return try next(request)
                    }
                }
            }
            let options = CandidateOptions(ExecutionStreamingModel())
            options.policy = ExecutionAllowPolicy()
            options.allowedTools = []
            options.modelMiddleware = [factory("outer"), factory("inner")]
            if streaming {
                options.onDelta = { _ in }
            }
            let result = try run(options)
            XCTAssertEqual(result.output, streaming ? "streamed" : "plain")
            XCTAssertEqual(order, ["outer", "inner"], "stream=\(streaming)")
        }
    }

    func testEXEC03BatchOutcomeObservation() throws {
        let native = NSError(domain: "tool-native", code: 3)
        let failTool = ExecutionCountingTool("fail") { _ in throw native }
        let okTool = ExecutionCountingTool("ok") { _ in "ok-result" }
        let registry = ToolRegistry()
        registry.register(failTool)
        registry.register(okTool)

        let model = ExecutionToolModel([
            ToolCall(id: "one", name: "fail"),
            ToolCall(id: "two", name: "ok"),
        ])
        var observed: [(name: String, value: Any?, code: String?)] = []
        let options = CandidateOptions(model)
        options.policy = ExecutionAllowPolicy()
        options.tools = registry
        options.allowedTools = ["fail", "ok"]
        options.maxParallelTools = 2
        options.onToolResult = { call, value, error in
            observed.append((call.name, value, (error as? ExecutionFailure)?.code))
        }

        let error = failure(options)
        XCTAssertEqual(error?.code, "TOOL_INVOCATION_FAILED")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "tool-native")
        XCTAssertEqual(failTool.arguments.count, 1)
        XCTAssertEqual(okTool.arguments.count, 1)
        XCTAssertEqual(observed.map { $0.name }, ["fail", "ok"])
        XCTAssertEqual(observed[0].code, "TOOL_INVOCATION_FAILED")
        XCTAssertNil(observed[0].value)
        XCTAssertEqual(observed[1].value as? String, "ok-result")
        XCTAssertNil(observed[1].code)
        XCTAssertEqual(observed.count, 2)
    }

    func testEXEC04CancellationTerminalOrdering() throws {
        let preCommit = ExecutionCancelFlag()
        var firstTypes: [String] = []
        var firstProjections: [[String: Any]] = []
        let first = CandidateOptions(StaticModel("done"))
        first.policy = ExecutionAllowPolicy()
        first.allowedTools = []
        first.cancellation = { preCommit.value }
        first.eventEmitter = { event in firstTypes.append(event.type) }
        first.onStream = { part in
            if part.kind == "values", let data = part.data as? [String: Any],
               data["status"] != nil {
                firstProjections.append(data)
            }
        }
        first.middleware = [ToolMiddleware(afterRun: { _, _, _, _ in
            preCommit.value = true
        })]
        let cancelled = failure(first)
        XCTAssertEqual(cancelled?.code, "AGENT_CANCELLED")
        XCTAssertEqual(cancelled?.operation, "run.execute")
        XCTAssertEqual(firstTypes, ["run.started", "run.failed"])
        XCTAssertEqual(terminalCount(firstTypes), 1)
        XCTAssertEqual(firstProjections.count, 1)
        XCTAssertEqual(firstProjections.first?["status"] as? String, "cancelled")
        XCTAssertEqual(firstProjections.first?["reason"] as? String, "AGENT_CANCELLED")

        let throwingCancel = ExecutionCancelFlag()
        throwingCancel.value = true
        var throwingTypes: [String] = []
        let throwingOptions = CandidateOptions(StaticModel("done"))
        throwingOptions.policy = ExecutionAllowPolicy()
        throwingOptions.allowedTools = []
        throwingOptions.cancellation = { throwingCancel.value }
        throwingOptions.eventEmitter = { event in throwingTypes.append(event.type) }
        throwingOptions.onStream = { part in
            if part.kind == "values", let data = part.data as? [String: Any],
               data["status"] != nil {
                throw NSError(domain: "stream", code: 1)
            }
        }
        let throwingFailure = failure(throwingOptions)
        XCTAssertEqual(throwingFailure?.code, "AGENT_CANCELLED")
        XCTAssertEqual(throwingFailure?.operation, "run.execute")
        XCTAssertEqual(throwingTypes, ["run.started", "run.failed"])
        XCTAssertEqual(terminalCount(throwingTypes), 1)

        let committedFlag = ExecutionCancelFlag()
        var secondTypes: [String] = []
        let second = CandidateOptions(StaticModel("done"))
        second.policy = ExecutionAllowPolicy()
        second.allowedTools = []
        second.cancellation = { committedFlag.value }
        second.eventEmitter = { event in
            secondTypes.append(event.type)
            if event.type == "run.completed" { committedFlag.value = true }
        }
        let result = try run(second)
        XCTAssertEqual(result.output, "done")
        XCTAssertEqual(secondTypes, ["run.started", "run.completed"])
        XCTAssertEqual(terminalCount(secondTypes), 1)
    }

    func testEXEC05PrimaryErrorPrecedence() throws {
        let native = NSError(domain: "primary-tool", code: 5)
        let boom = ExecutionCountingTool("boom") { _ in throw native }
        let registry = ToolRegistry()
        registry.register(boom)
        let model = ExecutionToolModel([ToolCall(id: "b1", name: "boom")])
        var types: [String] = []
        let options = CandidateOptions(model)
        options.policy = ExecutionAllowPolicy()
        options.tools = registry
        options.allowedTools = ["boom"]
        options.eventEmitter = { event in
            types.append(event.type)
            if event.type == "run.failed" { throw NSError(domain: "reporting", code: 1) }
        }
        options.middleware = [ToolMiddleware(afterRun: { _, _, _, _ in
            throw NSError(domain: "cleanup", code: 2)
        })]

        let error = failure(options)
        XCTAssertEqual(error?.code, "TOOL_INVOCATION_FAILED")
        XCTAssertEqual(error?.operation, "tool.invoke")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "primary-tool")
        let runTypes = types.filter { $0.hasPrefix("run.") }
        XCTAssertEqual(runTypes, ["run.started", "run.failed"])
        XCTAssertEqual(terminalCount(types), 1)
    }

    func testEXEC06CompletionDeliveryFailure() throws {
        let probe = ExecutionCompletionProbe()
        var types: [String] = []
        let options = CandidateOptions(StaticModel("done"))
        options.policy = ExecutionAllowPolicy()
        options.allowedTools = []
        options.eventEmitter = { event in
            types.append(event.type)
            if event.type == "run.completed" { throw NSError(domain: "completion", code: 9) }
        }
        options.middleware = [ToolMiddleware(afterRun: { _, _, result, error in
            probe.calls += 1
            probe.sawResult = result != nil
            probe.sawError = error != nil
        })]

        let error = failure(options)
        XCTAssertEqual(error?.code, "SINK_DELIVERY_FAILED")
        XCTAssertEqual(error?.operation, "sink.emit")
        XCTAssertEqual((error?.cause as NSError?)?.domain, "completion")
        XCTAssertEqual(types, ["run.started", "run.completed"])
        XCTAssertFalse(types.contains("run.failed"))
        XCTAssertEqual(terminalCount(types), 1)
        XCTAssertEqual(probe.calls, 1)
        XCTAssertTrue(probe.sawResult)
        XCTAssertFalse(probe.sawError)
    }

    func testERR03EffectCertainty() throws {
        let cancelled = ExecutionFailure(code: "AGENT_CANCELLED", category: "lifecycle",
                                         operation: "run.execute")
        let base = try cancelled.outcome()
        XCTAssertEqual(base.state, .failed)
        XCTAssertEqual(base.reason, "AGENT_CANCELLED")
        XCTAssertEqual(base.effectCertainty, .unknown)
        XCTAssertFalse(base.retryAuthorized)

        for code in ["TOOL_INVOCATION_FAILED", "AGENT_DEADLINE_EXCEEDED", "MODEL_HTTP"] {
            let current = try ExecutionFailure(code: code, category: "internal",
                                               operation: "run.execute").outcome()
            XCTAssertEqual(current.effectCertainty, .unknown, code)
            XCTAssertFalse(current.retryAuthorized, code)
        }

        let committedEvidence = try EffectEvidence(effectVerified: true)
        XCTAssertEqual(committedEvidence.certainty, .committed)
        XCTAssertFalse(committedEvidence.retryAuthorized)
        let committed = try cancelled.outcome(effectVerified: true)
        XCTAssertEqual(committed.effectCertainty, .committed)
        XCTAssertFalse(committed.retryAuthorized)

        let noEffectEvidence = try EffectEvidence(preEffectVerified: true)
        XCTAssertEqual(noEffectEvidence.certainty, .noEffect)
        let noEffect = try cancelled.outcome(preEffectVerified: true)
        XCTAssertEqual(noEffect.effectCertainty, .noEffect)
        XCTAssertFalse(noEffect.retryAuthorized)

        let retryEvidence = try EffectEvidence(effectVerified: true, retrySafe: true)
        XCTAssertTrue(retryEvidence.retryAuthorized)
        let retryNoEffect = try EffectEvidence(preEffectVerified: true, retrySafe: true)
        XCTAssertTrue(retryNoEffect.retryAuthorized)

        XCTAssertThrowsError(try EffectEvidence(effectVerified: true, preEffectVerified: true))
        XCTAssertThrowsError(try ExecutionOutcome(state: .failed, reason: "X",
                                                  effectCertainty: .unknown,
                                                  retryAuthorized: true))

        let success = try ExecutionOutcome.fromSuccess(
            "COMPLETED", try EffectEvidence(effectVerified: true))
        XCTAssertEqual(success.state, .succeeded)
        XCTAssertEqual(success.reason, "COMPLETED")
        XCTAssertEqual(success.effectCertainty, .committed)

        let explicitlyCancelled = try cancelled.outcome(state: .cancelled)
        XCTAssertEqual(explicitlyCancelled.state, .cancelled)
        XCTAssertEqual(explicitlyCancelled.effectCertainty, .unknown)
    }

    func testOBS01MetricLabels() throws {
        let failure = ExecutionFailure(code: "TOOL_INVOCATION_FAILED", category: "tool",
                                       operation: "tool.invoke")
        let labels = failure.metricLabels()
        XCTAssertEqual(labels, ["code": "TOOL_INVOCATION_FAILED", "category": "tool",
                                "operation": "tool.invoke"])
        XCTAssertEqual(Set(labels.keys), ["code", "category", "operation"])
        XCTAssertEqual((failure.projection as? [String: String]) ?? [:], labels)

        for key in ["runId", "sessionId", "message", "toolName", "url", "arguments", "cause"] {
            var input: [String: Any] = [:]
            for (name, value) in labels { input[name] = value }
            input[key] = "unbounded"
            XCTAssertThrowsError(try ExecutionMetricLabels.project(input), key)
        }

        var missing: [String: Any] = [:]
        for (name, value) in labels where name != "operation" { missing[name] = value }
        XCTAssertThrowsError(try ExecutionMetricLabels.project(missing))

        var nonString: [String: Any] = [:]
        for (name, value) in labels { nonString[name] = value }
        nonString["operation"] = 42
        XCTAssertThrowsError(try ExecutionMetricLabels.project(nonString))

        let projected = try ExecutionMetricLabels.project(labels)
        XCTAssertEqual(projected, labels)
        XCTAssertFalse((try Json.stringify(projected)).contains("credential"))
    }
}
