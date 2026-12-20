import Foundation
import XCTest
@testable import PraxoCore

private struct RuntimeAllowPolicy: PolicyHook {
    func authorize(_ action: Action) -> Decision { Decision(allowed: true) }
}

private final class RuntimeFailingLedger: OutcomeLedger {
    let error: Error

    init(_ error: Error) { self.error = error }

    func recordOutcome(_ record: OutcomeRecord) throws {
        throw error
    }
}

private final class RuntimeSleepModel: Model {
    let delay: TimeInterval
    let content: String
    var remaining: TimeInterval?
    var owned = false
    var current: Date?
    var runs = 0

    init(_ content: String = "done", delay: TimeInterval = 0) {
        self.content = content
        self.delay = delay
    }

    func generate(_ request: Request) throws -> Response {
        runs += 1
        remaining = ExecutionDeadline.remaining
        owned = ExecutionDeadline.owned
        current = ExecutionDeadline.current
        if delay > 0 {
            Thread.sleep(forTimeInterval: delay)
        }
        return Response(message: Message.assistant(content))
    }
}

private final class RuntimeThrowingModel: Model {
    let error: Error
    var runs = 0

    init(_ error: Error) { self.error = error }

    func generate(_ request: Request) throws -> Response {
        runs += 1
        throw error
    }
}

private final class RuntimeCancelFlag {
    var value = false
}

private final class RuntimeNestedModel: Model {
    var innerRemaining: TimeInterval?
    var outerRemainingAfter: TimeInterval?
    var outerOwned = false
    var innerOwned = false

    func generate(_ request: Request) throws -> Response {
        let innerModel = RuntimeSleepModel("inner")
        let innerOptions = CandidateOptions(innerModel)
        innerOptions.policy = RuntimeAllowPolicy()
        innerOptions.allowedTools = []
        _ = try CandidateRunner(innerOptions).run(Session(id: "inner"), "go")
        innerRemaining = innerModel.remaining
        innerOwned = innerModel.owned
        outerOwned = ExecutionDeadline.owned
        outerRemainingAfter = ExecutionDeadline.remaining
        return Response(message: Message.assistant("outer"))
    }
}

private final class RuntimeCountingTool: Tool {
    let name = "slow"
    let description = "slow"
    let delay: TimeInterval
    var calls = 0

    init(delay: TimeInterval) { self.delay = delay }

    func invoke(_ arguments: [String: Any]) throws -> Any {
        calls += 1
        Thread.sleep(forTimeInterval: delay)
        return "ok"
    }
}

private final class RuntimeToolCallingModel: Model {
    private var step = 0

    func generate(_ request: Request) throws -> Response {
        step += 1
        if step == 1 {
            return Response(message: Message.assistant("", toolCalls: [
                ToolCall(id: "c1", name: "slow"),
            ]))
        }
        return Response(message: Message.assistant("done"))
    }
}

final class ExecutionRuntimeTests: XCTestCase {
    private func candidateOptions(_ model: Model) -> CandidateOptions {
        let options = CandidateOptions(model)
        options.policy = RuntimeAllowPolicy()
        options.allowedTools = []
        return options
    }

    func testDeadlinePropagatesAndRecordsSuccess() throws {
        let model = RuntimeSleepModel("done")
        let ledger = MemoryOutcomeLedger()
        let options = candidateOptions(model)
        options.deadline = 5.0
        options.outcomeLedger = ledger

        let result = try CandidateRunner(options).run(Session(id: "s1"), "go")

        XCTAssertEqual(result.output, "done")
        XCTAssertNotNil(model.remaining)
        XCTAssertGreaterThan(model.remaining ?? 0, 0)
        XCTAssertTrue(model.owned)
        XCTAssertNotNil(model.current)
        XCTAssertFalse(ExecutionDeadline.active)
        XCTAssertFalse(ExecutionDeadline.expired)
        XCTAssertFalse(ExecutionDeadline.owned)
        XCTAssertNil(ExecutionDeadline.remaining)
        let records = ledger.allRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].runID, result.runID)
        XCTAssertEqual(records[0].sessionID, "s1")
        XCTAssertEqual(records[0].state, .succeeded)
        XCTAssertEqual(records[0].reason, "OK")
        XCTAssertEqual(records[0].effectCertainty, .unknown)
        XCTAssertFalse(records[0].retryAuthorized)
        XCTAssertEqual(ledger.loadOutcome(result.runID), records[0])
    }

    func testLegacyDeadlinePropagatesAndRecordsSuccess() throws {
        let model = RuntimeSleepModel("legacy")
        let ledger = MemoryOutcomeLedger()
        let options = AgentOptions(model)
        options.deadline = 5.0
        options.outcomeLedger = ledger

        let result = try Agent(options).run(Session(id: "legacy-s1"), "go")

        XCTAssertEqual(result.output, "legacy")
        XCTAssertNotNil(model.remaining)
        XCTAssertGreaterThan(model.remaining ?? 0, 0)
        XCTAssertTrue(model.owned)
        XCTAssertFalse(ExecutionDeadline.active)
        let records = ledger.allRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].state, .succeeded)
        XCTAssertEqual(records[0].reason, "OK")
        XCTAssertEqual(records[0].effectCertainty, .unknown)
    }

    func testExpiredDeadlineMapsToDeadlineAndRecordsFailure() throws {
        let model = RuntimeSleepModel("late", delay: 0.08)
        let ledger = MemoryOutcomeLedger()
        let options = candidateOptions(model)
        options.deadline = 0.02
        options.outcomeLedger = ledger

        var caught: ExecutionFailure?
        do {
            _ = try CandidateRunner(options).run(Session(id: "s1"), "go")
            XCTFail("expected deadline failure")
        } catch let failure as ExecutionFailure {
            caught = failure
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertEqual(caught?.code, "AGENT_DEADLINE_EXCEEDED")
        XCTAssertEqual(caught?.category, "lifecycle")
        XCTAssertEqual(caught?.operation, "run.execute")
        XCTAssertFalse(ExecutionDeadline.active)
        XCTAssertFalse(ExecutionDeadline.expired)
        let classified = ExecutionErrorClassifier.classify(
            caught ?? PraxoError("X", "x"), operation: "run.execute")
        XCTAssertEqual(classified.code, "AGENT_DEADLINE_EXCEEDED")
        XCTAssertEqual(classified.category, "lifecycle")
        XCTAssertEqual(classified.operation, "run.execute")
        let record = ledger.allRecords().first
        XCTAssertEqual(record?.state, .failed)
        XCTAssertEqual(record?.reason, "AGENT_DEADLINE_EXCEEDED")
        XCTAssertEqual(record?.effectCertainty, .unknown)
        XCTAssertEqual(record?.retryAuthorized, false)
    }

    func testToolBoundaryDeadlineExpiryMapsToDeadline() {
        let tool = RuntimeCountingTool(delay: 0.08)
        let registry = ToolRegistry()
        registry.register(tool)
        let ledger = MemoryOutcomeLedger()
        let options = candidateOptions(RuntimeToolCallingModel())
        options.tools = registry
        options.allowedTools = ["slow"]
        options.deadline = 0.02
        options.outcomeLedger = ledger

        var caught: ExecutionFailure?
        do {
            _ = try CandidateRunner(options).run(Session(id: "tool-deadline"), "go")
            XCTFail("expected deadline failure")
        } catch let failure as ExecutionFailure {
            caught = failure
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertEqual(caught?.code, "AGENT_DEADLINE_EXCEEDED")
        XCTAssertEqual(tool.calls, 1)
        XCTAssertEqual(ledger.allRecords().first?.state, .failed)
        XCTAssertEqual(ledger.allRecords().first?.reason, "AGENT_DEADLINE_EXCEEDED")
    }

    func testNonPositiveDeadlineRejectedImmediately() {
        let model = RuntimeSleepModel("never")
        let ledger = MemoryOutcomeLedger()
        let options = candidateOptions(model)
        options.deadline = 0
        options.outcomeLedger = ledger

        var caught: ExecutionFailure?
        do {
            _ = try CandidateRunner(options).run(Session(id: "s1"), "go")
            XCTFail("expected deadline failure")
        } catch let failure as ExecutionFailure {
            caught = failure
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertEqual(caught?.code, "AGENT_DEADLINE_EXCEEDED")
        XCTAssertEqual(model.runs, 0)
        XCTAssertTrue(ledger.allRecords().isEmpty)

        let negative = AgentOptions(RuntimeSleepModel("never"))
        negative.deadline = -1
        negative.outcomeLedger = ledger
        XCTAssertThrowsError(try Agent(negative).run(Session(id: "s1"), "go")) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "AGENT_DEADLINE_EXCEEDED")
        }
        XCTAssertTrue(ledger.allRecords().isEmpty)
    }

    func testCancellationRecordsCancelledOutcome() {
        let flag = RuntimeCancelFlag()
        flag.value = true
        let ledger = MemoryOutcomeLedger()
        let options = candidateOptions(StaticModel("done"))
        options.cancellation = { flag.value }
        options.outcomeLedger = ledger

        var caught: ExecutionFailure?
        do {
            _ = try CandidateRunner(options).run(Session(id: "cancel"), "go")
            XCTFail("expected cancellation")
        } catch let failure as ExecutionFailure {
            caught = failure
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertEqual(caught?.code, "AGENT_CANCELLED")
        let record = ledger.allRecords().first
        XCTAssertEqual(record?.state, .cancelled)
        XCTAssertEqual(record?.reason, "AGENT_CANCELLED")
    }

    func testLedgerFailureRetainsPrimaryErrorAsSecondary() {
        let primary = NSError(domain: "primary-model", code: 7)
        let ledgerError = NSError(domain: "ledger", code: 1)
        let ledger = RuntimeFailingLedger(ledgerError)
        let options = candidateOptions(RuntimeThrowingModel(primary))
        options.outcomeLedger = ledger

        var caught: ExecutionFailure?
        do {
            _ = try CandidateRunner(options).run(Session(id: "s1"), "go")
            XCTFail("expected failure")
        } catch let failure as ExecutionFailure {
            caught = failure
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertEqual(caught?.code, "AGENT_MODEL_FAILED")
        XCTAssertEqual((caught?.cause as NSError?)?.domain, "primary-model")
        let secondaries = caught.map { secondaryErrors($0) } ?? []
        XCTAssertTrue(secondaries.contains { ($0 as NSError).domain == "ledger" })

        let legacyPrimary = PraxoError("PRIMARY_FAILED", "primary")
        let legacyLedger = RuntimeFailingLedger(PraxoError("LEDGER_DOWN", "ledger down"))
        let legacyOptions = AgentOptions(RuntimeThrowingModel(legacyPrimary))
        legacyOptions.outcomeLedger = legacyLedger
        XCTAssertThrowsError(try Agent(legacyOptions).run(Session(id: "s1"), "go")) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "PRIMARY_FAILED")
            XCTAssertTrue(secondaryErrors(error).contains { ($0 as? PraxoError)?.code == "LEDGER_DOWN" })
        }
    }

    func testSuccessLedgerFailureDoesNotReplaceResult() throws {
        let ledger = RuntimeFailingLedger(NSError(domain: "ledger", code: 2))
        let options = candidateOptions(StaticModel("done"))
        options.outcomeLedger = ledger
        XCTAssertEqual(try CandidateRunner(options).run(Session(id: "s1"), "go").output, "done")

        let legacy = AgentOptions(StaticModel("legacy"))
        legacy.outcomeLedger = ledger
        XCTAssertEqual(try Agent(legacy).run(Session(id: "s1"), "go").output, "legacy")
    }

    func testAfterRunAndReportingFailuresRetainedAsSecondary() {
        let primary = NSError(domain: "primary-tool", code: 5)
        let cleanup = NSError(domain: "cleanup", code: 2)
        let reporting = NSError(domain: "reporting", code: 3)
        let registry = ToolRegistry()
        registry.register(FuncTool("boom", "") { _ in throw primary })
        let options = candidateOptions(RuntimeThrowingModel(primary))
        options.tools = registry
        options.allowedTools = ["boom"]
        options.eventEmitter = { event in
            if event.type == "run.failed" { throw reporting }
        }
        options.middleware = [
            ToolMiddleware(afterRun: { _, _, _, _ in throw cleanup }),
            ToolMiddleware(afterRun: { _, _, _, _ in throw cleanup }),
        ]

        var caught: ExecutionFailure?
        do {
            _ = try CandidateRunner(options).run(Session(id: "s1"), "go")
            XCTFail("expected failure")
        } catch let failure as ExecutionFailure {
            caught = failure
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertEqual(caught?.code, "AGENT_MODEL_FAILED")
        XCTAssertEqual((caught?.cause as NSError?)?.domain, "primary-tool")
        let secondaries = caught.map { secondaryErrors($0) } ?? []
        XCTAssertTrue(secondaries.contains { runtimeErrorDomain($0) == "cleanup" })
        XCTAssertTrue(secondaries.contains { runtimeErrorDomain($0) == "reporting" })
        XCTAssertEqual(secondaries.filter { runtimeErrorDomain($0) == "cleanup" }.count, 1)
    }

    func testOutcomeValidationAndLedgerOrdering() throws {
        let ledger = MemoryOutcomeLedger()
        let committed = OutcomeRecord(
            runID: "run-1", sessionID: "s1", state: .succeeded, reason: "OK",
            effectCertainty: .committed, retryAuthorized: true
        )
        let noEffect = OutcomeRecord(
            runID: "run-2", sessionID: "s1", state: .failed, reason: "FAILED",
            effectCertainty: .noEffect, retryAuthorized: true
        )
        try ledger.recordOutcome(committed)
        try ledger.recordOutcome(noEffect)
        XCTAssertEqual(ledger.allRecords().map(\.runID), ["run-1", "run-2"])
        XCTAssertEqual(ledger.loadOutcome("run-1")?.effectCertainty, .committed)
        XCTAssertTrue(ledger.loadOutcome("run-1")?.retryAuthorized ?? false)

        let replacement = OutcomeRecord(
            runID: "run-1", sessionID: "s1", state: .cancelled, reason: "AGENT_CANCELLED"
        )
        try ledger.recordOutcome(replacement)
        XCTAssertEqual(ledger.allRecords().map(\.runID), ["run-1", "run-2"])
        XCTAssertEqual(ledger.loadOutcome("run-1")?.state, .cancelled)

        let invalid = [
            OutcomeRecord(runID: "", sessionID: "s1", state: .succeeded, reason: "OK"),
            OutcomeRecord(runID: "   ", sessionID: "s1", state: .succeeded, reason: "OK"),
            OutcomeRecord(runID: "run-x", sessionID: "s1", state: .succeeded, reason: ""),
            OutcomeRecord(runID: "run-x", sessionID: "s1", state: .failed, reason: "X",
                         effectCertainty: .unknown, retryAuthorized: true),
        ]
        for record in invalid {
            XCTAssertThrowsError(try ledger.recordOutcome(record)) { error in
                XCTAssertEqual((error as? PraxoError)?.code, "AGENT_INVALID_OPTIONS")
            }
        }
        XCTAssertNil(ledger.loadOutcome("missing"))
    }

    func testNestedDeadlineRestoresAndPropagatesRemaining() throws {
        let outer = ExecutionDeadline.enter(1.0)
        defer { outer.close() }
        let outerCurrent = ExecutionDeadline.current
        let inner = ExecutionDeadline.enter(5.0)
        XCTAssertLessThanOrEqual(ExecutionDeadline.remaining ?? 99, 1.0)
        XCTAssertEqual(ExecutionDeadline.current, outerCurrent)
        inner.close()
        XCTAssertEqual(ExecutionDeadline.current, outerCurrent)
        XCTAssertTrue(ExecutionDeadline.owned)
        outer.close()
        XCTAssertNil(ExecutionDeadline.current)

        let nestedModel = RuntimeNestedModel()
        let options = candidateOptions(nestedModel)
        options.deadline = 2.0
        let result = try CandidateRunner(options).run(Session(id: "outer"), "go")
        XCTAssertEqual(result.output, "outer")
        XCTAssertNotNil(nestedModel.innerRemaining)
        XCTAssertGreaterThan(nestedModel.innerRemaining ?? 0, 0)
        XCTAssertLessThanOrEqual(nestedModel.innerRemaining ?? 99, 2.0)
        XCTAssertTrue(nestedModel.innerOwned)
        XCTAssertTrue(nestedModel.outerOwned)
        XCTAssertNotNil(nestedModel.outerRemainingAfter)
        XCTAssertFalse(ExecutionDeadline.active)
    }

    func testSecondaryHelpersHandleMultipleErrorKinds() {
        let primary = RuntimeThrowingError()
        let first = RuntimeThrowingError()
        let second = RuntimeThrowingError()
        let attached = attachSecondary(primary, first)
        let again = attachSecondary(attached, first)
        let twice = attachSecondary(again, second)
        XCTAssertEqual(secondaryErrors(twice).count, 2)
        XCTAssertTrue(secondaryErrors(twice).contains { ($0 as AnyObject) === first })
        XCTAssertTrue(secondaryErrors(twice).contains { ($0 as AnyObject) === second })
        XCTAssertFalse(secondaryErrors(primary).contains { ($0 as AnyObject) === first })
    }
}

private final class RuntimeThrowingError: Error {}

private func runtimeErrorDomain(_ error: Error) -> String? {
    if let failure = error as? ExecutionFailure, let cause = failure.cause {
        return runtimeErrorDomain(cause)
    }
    return (error as NSError).domain
}
