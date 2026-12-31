import Foundation
import XCTest
@testable import PraxoCore

private final class LifecycleCapture: OtelTransport {
    var requests: [OtelHTTPRequest] = []
    var status = 200

    func send(_ request: OtelHTTPRequest) throws -> OtelHTTPResponse {
        requests.append(request)
        return OtelHTTPResponse(statusCode: status, body: String(repeating: "x", count: 2048))
    }
}

private final class LifecycleScriptModel: Model {
    var calls = 0

    func generate(_ request: Request) throws -> Response {
        calls += 1
        if calls == 1 {
            return Response(message: Message.assistant("", toolCalls: [
                ToolCall(id: "call-private", name: "echo", arguments: ["text": "argument-private"]),
            ]))
        }
        return Response(message: Message.assistant("result-private"))
    }
}

private struct LifecyclePolicy: PolicyHook {
    let allowTool: Bool

    func authorize(_ action: Action) -> Decision {
        Decision(allowed: allowTool || action.kind != "tool.invoke", reason: "decision-private")
    }
}

final class LifecycleOtelTests: XCTestCase {
    private func attrs(_ span: [String: Any]) -> [String: String] {
        var values: [String: String] = [:]
        for item in span["attributes"] as? [[String: Any]] ?? [] {
            if let key = item["key"] as? String,
               let value = item["value"] as? [String: Any] {
                values[key] = value["stringValue"] as? String
            }
        }
        return values
    }

    private func options(_ observer: LifecycleObserver, allowTool: Bool = true) -> AgentOptions {
        let options = AgentOptions(LifecycleScriptModel())
        let tools = ToolRegistry()
        tools.register(FuncTool("echo", "Echo") { args in args["text"] ?? "" })
        options.tools = tools
        options.allowedTools = ["echo"]
        options.policy = LifecyclePolicy(allowTool: allowTool)
        options.lifecycle = observer
        return options
    }

    private func pair(_ adapter: Lifecycle, outcome: LifecycleOutcome = .completed,
                      error: LifecycleError? = nil) {
        adapter.observeLifecycle(LifecycleEvent(
            kind: .run, phase: .start, runID: "run-private", rootRunID: "root-private",
            sessionID: "session-private", at: Date(timeIntervalSince1970: 100)))
        adapter.observeLifecycle(LifecycleEvent(
            kind: .run, phase: .end, runID: "run-private",
            at: Date(timeIntervalSince1970: 102), outcome: outcome, error: error))
    }

    func testAgentTopologyMetricsAndPrivacy() throws {
        let capture = LifecycleCapture()
        let adapter = try Lifecycle(LifecycleOptions(transport: capture))
        let result = try Agent(options(adapter)).run(Session(id: "session-private"), "prompt-private")
        XCTAssertEqual(result.output, "result-private")
        XCTAssertTrue(capture.requests.isEmpty)
        XCTAssertEqual(adapter.activeCount, 0)
        let spans = adapter.completedSpans()
        let groups = Dictionary(grouping: spans) { $0["name"] as? String ?? "" }
        for (name, count) in ["agent.run": 1, "model.generate": 2, "model.attempt": 2,
                              "tool.invoke": 1, "tool.attempt": 1, "policy.evaluate": 3] {
            XCTAssertEqual(groups[name]?.count, count, name)
        }
        let root = try XCTUnwrap(groups["agent.run"]?.first)
        XCTAssertNil(root["parentSpanId"])
        let byID = Dictionary(uniqueKeysWithValues: spans.map { ($0["spanId"] as! String, $0) })
        for span in spans {
            XCTAssertEqual(span["traceId"] as? String, root["traceId"] as? String)
            XCTAssertEqual((span["traceId"] as? String)?.count, 32)
            XCTAssertEqual((span["spanId"] as? String)?.count, 16)
            let start = Int64(span["startTimeUnixNano"] as? String ?? "") ?? -1
            let end = Int64(span["endTimeUnixNano"] as? String ?? "") ?? -1
            XCTAssertGreaterThanOrEqual(end, start)
            guard let parentID = span["parentSpanId"] as? String else { continue }
            let parent = try XCTUnwrap(byID[parentID])
            let expected: [String]
            switch span["name"] as? String {
            case "model.attempt": expected = ["model.generate"]
            case "tool.attempt": expected = ["tool.invoke"]
            case "policy.evaluate": expected = ["model.generate", "tool.invoke"]
            default: expected = ["agent.run"]
            }
            XCTAssertTrue(expected.contains(parent["name"] as? String ?? ""), "\(span["name"] ?? "") parent")
        }
        XCTAssertEqual(adapter.metricPoints().count, 5)
        for point in adapter.metricPoints() {
            let labels = point["labels"] as? [String: String] ?? [:]
            XCTAssertTrue(Set(labels.keys).isSubset(of: ["kind", "outcome", "code", "category", "operation"]))
        }
        try adapter.flush()
        XCTAssertEqual(capture.requests.count, 2)
        XCTAssertTrue(capture.requests[0].url.hasSuffix("/v1/traces"))
        XCTAssertTrue(capture.requests[1].url.hasSuffix("/v1/metrics"))
        for request in capture.requests {
            XCTAssertEqual(request.method, "POST")
            XCTAssertEqual(request.headers["content-type"], "application/json")
            XCTAssertFalse(request.body.contains("private"))
            XCTAssertFalse(request.body.contains(result.runID))
            _ = try JSONSerialization.jsonObject(with: Data(request.body.utf8))
        }
        try adapter.flush()
        XCTAssertEqual(capture.requests.count, 2)
    }

    func testDeniedToolHasActionButNoAttempt() throws {
        let adapter = try Lifecycle(LifecycleOptions(transport: LifecycleCapture()))
        XCTAssertThrowsError(try Agent(options(adapter, allowTool: false)).run(Session(id: "s"), "p"))
        XCTAssertEqual(adapter.activeCount, 0)
        let tools = adapter.spans.filter { $0["name"] as? String == "tool.invoke" }
        XCTAssertEqual(tools.count, 1)
        XCTAssertEqual(tools.first.map(attrs)?["praxo.outcome"], "policy-denied")
        XCTAssertFalse(adapter.spans.contains { $0["name"] as? String == "tool.attempt" })
    }

    func testOutcomeStatusMappingAndDuration() throws {
        for (outcome, status) in [(LifecycleOutcome.completed, 1), (.policyDenied, 0),
                                   (.unknown, 0), (.failed, 2), (.cancelled, 2), (.timeout, 2)] {
            let adapter = try Lifecycle(LifecycleOptions(transport: LifecycleCapture()))
            pair(adapter, outcome: outcome)
            let span = try XCTUnwrap(adapter.spans.first)
            XCTAssertEqual((span["status"] as? [String: Any])?["code"] as? Int, status)
            XCTAssertEqual(attrs(span)["praxo.outcome"], outcome.rawValue)
            XCTAssertEqual(span["startTimeUnixNano"] as? String, "100000000000")
            XCTAssertEqual(span["endTimeUnixNano"] as? String, "102000000000")
        }
    }

    func testGovernedToolLifecycleAndDenial() throws {
        for allowTool in [true, false] {
            let adapter = try Lifecycle(LifecycleOptions(transport: LifecycleCapture()))
            let source = options(adapter, allowTool: allowTool)
            let governed = CandidateOptions(source.model)
            governed.tools = source.tools
            governed.policy = source.policy
            governed.allowedTools = source.allowedTools
            governed.lifecycle = adapter
            let runner = CandidateRunner(governed)
            if allowTool {
                XCTAssertEqual(try runner.run(Session(id: "s"), "p").output, "result-private")
            } else {
                XCTAssertThrowsError(try runner.run(Session(id: "s"), "p"))
            }
            XCTAssertEqual(adapter.activeCount, 0)
            let action = try XCTUnwrap(adapter.spans.first { $0["name"] as? String == "tool.invoke" })
            XCTAssertEqual(attrs(action)["praxo.outcome"], allowTool ? "completed" : "policy-denied")
            let policy = try XCTUnwrap(adapter.spans.first {
                $0["name"] as? String == "policy.evaluate" &&
                $0["parentSpanId"] as? String == action["spanId"] as? String
            })
            XCTAssertEqual(attrs(policy)["praxo.outcome"], allowTool ? "completed" : "policy-denied")
            XCTAssertEqual(adapter.spans.filter { $0["name"] as? String == "tool.attempt" }.count, allowTool ? 1 : 0)
        }
    }

    func testPropagationLinksAndCorrelationOptIn() throws {
        let propagator = W3CPropagator()
        let headers: [String: Any] = [
            "TraceParent": "00-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bbbbbbbbbbbbbbbb-00",
            "TraceState": "vendor=state", "baggage": "secret=private",
        ]
        let context = try XCTUnwrap(propagator.extract(headers))
        XCTAssertFalse(context.sampled)
        XCTAssertNil(propagator.inject(context)["baggage"])
        let adapter = try Lifecycle(LifecycleOptions(
            includeCorrelationIds: true, links: { _ in [context] }, transport: LifecycleCapture()))
        try propagator.withContext(headers) {
            pair(adapter)
        }
        XCTAssertNil(currentTraceContext())
        let span = try XCTUnwrap(adapter.spans.first)
        XCTAssertEqual(span["traceId"] as? String, context.traceID)
        XCTAssertEqual(span["parentSpanId"] as? String, context.spanID)
        XCTAssertEqual(span["traceState"] as? String, "vendor=state")
        XCTAssertEqual((span["links"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(attrs(span)["praxo.run.id"], "run-private")
        XCTAssertEqual(attrs(span)["praxo.root_run.id"], "root-private")
        XCTAssertEqual(attrs(span)["praxo.session.id"], "session-private")
    }

    func testInvalidPropagationAndMode() throws {
        let propagator = W3CPropagator()
        for parent in ["invalid", "00-00000000000000000000000000000000-bbbbbbbbbbbbbbbb-01",
                       "00-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bbbbbbbbbbbbbbbb-01\r\nx: y"] {
            XCTAssertThrowsError(try propagator.extract(["traceparent": parent]))
        }
        XCTAssertThrowsError(try propagator.extract([
            "traceparent": "00-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bbbbbbbbbbbbbbbb-01",
            "tracestate": "vendor=a,vendor=b",
        ]))
        XCTAssertThrowsError(try Lifecycle(LifecycleOptions(mode: LifecycleProfile.legacyEventProjection)))
    }

    func testTransportFailurePreservesExecutionAndPendingExport() throws {
        let capture = LifecycleCapture()
        capture.status = 503
        let adapter = try Lifecycle(LifecycleOptions(transport: capture))
        let result = try Agent(options(adapter)).run(Session(id: "s"), "p")
        XCTAssertEqual(result.output, "result-private")
        XCTAssertThrowsError(try adapter.flush()) { error in
            XCTAssertFalse(String(describing: error).contains(String(repeating: "x", count: 513)))
        }
        capture.status = 200
        try adapter.export()
        XCTAssertEqual(capture.requests.count, 3)
        XCTAssertEqual(capture.requests[0].body, capture.requests[1].body)
    }
}
