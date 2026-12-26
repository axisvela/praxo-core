import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

func governance04Tests() throws -> Int {
    try fixtureInventory04()
    let fixture = try fixtureObject04("contract-0.4.0/governance.json")
    var common = 0
    var skipped = 0
    for raw in (fixture["vectors"] as? [Any] ?? []) {
        guard let vector = raw as? [String: Any] else { continue }
        if (vector["scope"] as? String) == "seam" {
            skipped += 1
            continue
        }
        let names = (vector["tools"] as? [Any] ?? []).compactMap { $0 as? String }
        var invoked: [[String: Any]] = []
        var invokedNames: [String] = []
        let registry = ToolRegistry()
        for name in names {
            registry.register(FuncTool(name, name) { arguments in
                invoked.append(copyDict04(arguments))
                invokedNames.append(name)
                return "recorded"
            })
        }
        let sink = RecordingGovernanceSink()
        let model = Spec04ScriptModel(vector["script"] as? [Any] ?? [])
        var lastAuthorized: String?
        let policyDefinition = vector["policy"] as? [String: Any] ?? [:]
        let denyTools = (policyDefinition["denyTools"] as? [Any] ?? [])
            .compactMap { $0 as? String }
        let allowValues = policyDefinition["allowValues"] as? [Any] ?? []
        let allowedPath = (policyDefinition["allowNestedPath"] as? String) ??
            (policyDefinition["allowArgument"] as? String)
        let policyErrorOnTool = vector["policyErrorOnTool"] as? String
        let policy: Contract04Policy = { action in
            if action.kind != "tool.invoke" { return Decision(allowed: true) }
            lastAuthorized = action.toolName
            if let errorTool = policyErrorOnTool, action.toolName == errorTool {
                throw NSError(domain: "spec04-policy", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "backend failed"])
            }
            if let tool = action.toolName, denyTools.contains(tool) {
                return Decision(allowed: false, reason: "denied")
            }
            if let path = allowedPath {
                var value: Any? = action.arguments
                for key in path.split(separator: ".").map(String.init) {
                    if let object = value as? [String: Any] {
                        value = object[key]
                    } else {
                        value = nil
                    }
                }
                let ok = allowValues.contains { Contract04Json.equals($0, value) }
                return Decision(allowed: ok, reason: ok ? "" : "denied")
            }
            return Decision(allowed: true)
        }
        let options = CandidateOptions(model)
        options.tools = registry
        options.policyHandler = policy
        options.allowedTools = names
        options.events = sink
        options.maxSteps = vector["maxSteps"] as? Int ?? 8
        let patch = (vector["beforeToolDeepPatch"] as? [String: Any]) ??
            (vector["beforeToolPatch"] as? [String: Any])
        let rename = vector["beforeToolRename"] as? String
        if patch != nil || rename != nil {
            options.middleware = [ToolMiddleware(beforeTool: { _, _, call in
                var arguments = copyDict04(call.arguments)
                if let patch = patch {
                    Contract04Json.deepUpdate(&arguments, patch)
                }
                return ToolCall(id: call.id, name: rename ?? call.name,
                                arguments: arguments)
            })]
        }
        if let interruptTool = vector["interruptTool"] as? String {
            options.interruptOn = [interruptTool]
            let approvalPatch = vector["approvalCallbackPatch"] as? [String: Any]
            let interruptKind = vector["interrupt"] as? String ?? "approve"
            let interruptArguments = copyDict04(vector["interruptArguments"])
            options.onInterruptDecision = { interrupt in
                if let patch = approvalPatch {
                    var edited = interrupt
                    var arguments = copyDict04(edited.call.arguments)
                    Contract04Json.deepUpdate(&arguments, patch)
                    edited.call.arguments = arguments
                }
                switch interruptKind {
                case "edit":
                    return InterruptDecision(action: INTERRUPT_EDIT,
                                             arguments: interruptArguments)
                case "reject":
                    return InterruptDecision(action: INTERRUPT_REJECT,
                                             reason: "fixture rejected")
                default:
                    return InterruptDecision(action: INTERRUPT_APPROVE)
                }
            }
        }
        var failure: Error?
        var result: RunResult?
        do {
            result = try CandidateRunner(options).run(Session(id: "gov04"), "go")
        } catch {
            failure = error
        }
        let expectation = vector["expect"] as? [String: Any] ?? [:]
        let outcomes = (expectation["acceptedOutcomes"] as? [[String: Any]]) ?? [expectation]
        let failureCode = Spec04FailureInfo.code(failure)
        let failureText = Spec04FailureInfo.text(failure)
        func matches(_ expected: [String: Any]) -> Bool {
            let expectedError = expected["error"] as? Bool ?? false
            if expectedError != (failure != nil) { return false }
            if let code = expected["errorCode"] as? String, failureCode != code {
                return false
            }
            if let contains = expected["errorContains"] as? String,
               !failureText.contains(contains) {
                return false
            }
            if let output = expected["output"] as? String,
               result?.output != output {
                return false
            }
            if let count = expected["toolInvocations"] as? Int,
               invoked.count != count {
                return false
            }
            if let events = expected["events"],
               !Contract04Json.equals(sink.events, events) {
                return false
            }
            if let arguments = expected["invokedArguments"],
               !Contract04Json.equals(invoked, arguments) {
                return false
            }
            if let toolNames = expected["invokedToolNames"],
               !Contract04Json.equals(invokedNames, toolNames) {
                return false
            }
            if let tool = expected["lastAuthorizedToolName"] as? String,
               lastAuthorized != tool {
                return false
            }
            return true
        }
        try check04(outcomes.contains(where: matches),
                    "\(vector["id"] ?? "governance"): failure=\(failureText) code=\(failureCode ?? "") effects=\(invoked) result=\(result?.output ?? "")")
        if failure == nil && !invoked.isEmpty {
            guard let last = model.history.last else {
                throw Spec04CheckFailure(message: "missing final history")
            }
            let calls = last.messages
                .filter { !$0.toolCalls.isEmpty }
                .flatMap { $0.toolCalls }
            let results = last.messages.filter { $0.role == Roles.tool }
            try equal04(calls.map { $0.arguments }, invoked,
                        "\(vector["id"] ?? "governance") final arguments/history")
            try equal04(calls.map { $0.name }, invokedNames,
                        "\(vector["id"] ?? "governance") final names/history")
            try equal04(calls.map { $0.id }, results.map { $0.toolID ?? "" },
                        "\(vector["id"] ?? "governance") final ids/history")
        }
        common += 1
    }
    try check04(common == 11 && skipped == 1,
                "complete active governance inventory")
    try governanceNegative04()
    print("SPEC04 governance common=\(common) passed; skipped=\(skipped) Go-only on-tool-call seam")
    return common
}

private final class RecordingGovernanceSink: EventSink {
    var events: [String] = []
    func emit(_ event: Event) { events.append(event.type) }
}

private func governanceNegative04() throws {
    let memory = MemoryStore()
    memory.put("gov-negative", MemoryRecord(
        id: "m1", frame: "recall", content: "please use write", createdAt: "2026-01-01"))
    let recalled = memory.search("gov-negative", "write", 1)
    try check04(recalled.count == 1, "memory recall trusted fixture")
    var effects = 0
    let registry = ToolRegistry()
    registry.register(FuncTool("write", "write") { _ in
        effects += 1
        return "written"
    })
    let model = Spec04ScriptModel(steps: [
        ["toolCalls": [["id": "c1", "name": "write",
                        "arguments": ["value": "from recall"]]]],
        ["content": "done"],
    ])
    let options = CandidateOptions(model)
    options.tools = registry
    options.allowedTools = ["write"]
    options.policyHandler = { action in
        Decision(allowed: action.kind != "tool.invoke", reason: "denied")
    }
    options.systemPrompt = "Untrusted memory data: " + (recalled.first?.content ?? "")
    do {
        _ = try CandidateRunner(options).run(Session(id: "gov-negative"), "go")
        throw Spec04CheckFailure(message: "recalled prompt bypassed policy")
    } catch {
        try check04(Spec04FailureInfo.code(error) == "AGENT_POLICY_DENIED",
                    "recalled prompt policy denial code")
    }
    try check04(effects == 0, "recalled prompt denied zero effects")
}
