import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

struct Spec04CheckFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

func check04(_ condition: Bool,
             _ message: @autoclosure () -> String = "") throws {
    if !condition { throw Spec04CheckFailure(message: message()) }
}

func equal04(_ actual: Any?, _ expected: Any?,
             _ message: String) throws {
    if !Contract04Json.equals(actual, expected) {
        throw Spec04CheckFailure(
            message: "\(message): actual=\(String(describing: actual)) expected=\(String(describing: expected))")
    }
}

func copy04(_ value: Any?) -> Any? {
    Contract04Json.deepCopy(value)
}

func copyDict04(_ value: Any?) -> [String: Any] {
    Contract04Json.deepCopy(value) as? [String: Any] ?? [:]
}

func specRoot04() throws -> String {
    let environment = ProcessInfo.processInfo.environment
    if let configured = environment["PRAXO_SPEC_ROOT"], !configured.isEmpty {
        let path = configured + "/contract-0.4.0/governance.json"
        try check04(FileManager.default.fileExists(atPath: path),
                    "configured fixture root missing: \(configured)")
        return configured
    }
    var directory = FileManager.default.currentDirectoryPath
    while true {
        let candidate = directory + "/spec"
        if FileManager.default.fileExists(
            atPath: candidate + "/contract-0.4.0/governance.json") {
            return candidate
        }
        let parent = URL(fileURLWithPath: directory)
            .deletingLastPathComponent().path
        if parent == directory {
            throw Spec04CheckFailure(message: "active spec fixtures missing")
        }
        directory = parent
    }
}

func fixtureData04(_ relative: String) throws -> Data {
    let root = try specRoot04()
    let path = root + "/" + relative
    guard let data = FileManager.default.contents(atPath: path) else {
        throw Spec04CheckFailure(message: "missing fixture: \(path)")
    }
    return data
}

func fixtureText04(_ relative: String) throws -> String {
    let data = try fixtureData04(relative)
    guard let text = String(data: data, encoding: .utf8) else {
        throw Spec04CheckFailure(message: "fixture is not UTF-8: \(relative)")
    }
    return text
}

func fixtureObject04(_ relative: String) throws -> [String: Any] {
    try Contract04Json.parseDocument(try fixtureData04(relative))
}

final class Spec04EventLog {
    private let lock = NSLock()
    private var storage: [String] = []

    func add(_ event: String) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func clear() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

final class Spec04Gate {
    private let condition = NSCondition()
    private var done = false
    private var stored: Any?

    func wait() -> Any? {
        condition.lock()
        while !done { condition.wait() }
        let value = stored
        condition.unlock()
        return value
    }

    func complete(_ value: Any? = nil) {
        condition.lock()
        stored = value
        done = true
        condition.broadcast()
        condition.unlock()
    }
}

final class Spec04AtomicCounter {
    private let lock = NSLock()
    private var count = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

func waitUntil04(_ timeout: TimeInterval = 2.0,
                 _ predicate: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !predicate() && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.002)
    }
    return predicate()
}

enum Spec04FailureInfo {
    static func code(_ error: Error?) -> String? {
        guard let error = error else { return nil }
        if let failure = error as? ExecutionFailure { return failure.code }
        if let praxo = error as? PraxoError { return praxo.code }
        if let execution = error as? ExecutionError { return execution.code }
        return nil
    }

    static func text(_ error: Error?) -> String {
        guard let error = error else { return "" }
        if let failure = error as? ExecutionFailure {
            var out = failure.code
            if let cause = failure.cause { out += " \(text(cause))" }
            for secondary in failure.secondaryErrors {
                out += " \(text(secondary))"
            }
            return out
        }
        if let praxo = error as? PraxoError {
            var out = praxo.message
            for secondary in praxo.secondaryErrors {
                out += " \(text(secondary))"
            }
            return out
        }
        if let execution = error as? ExecutionError {
            return "\(text(execution.primary)) " +
                execution.secondaryErrors.map { text($0) }.joined(separator: " ")
        }
        return "\(error)"
    }
}

final class Spec04ScriptModel: Model {
    let steps: [[String: Any]]
    var history: [Request] = []
    var calls = 0

    init(_ script: [Any]) {
        self.steps = script.compactMap { $0 as? [String: Any] }
            .map { Contract04Json.deepCopyDictionary($0) }
    }

    init(steps: [[String: Any]]) {
        self.steps = steps.map { Contract04Json.deepCopyDictionary($0) }
    }

    func generate(_ request: Request) throws -> Response {
        history.append(request)
        let index = calls
        calls += 1
        guard index < steps.count else {
            throw PraxoError("SCRIPT", "script exhausted")
        }
        let step = steps[index]
        var toolCalls: [ToolCall] = []
        for raw in (step["toolCalls"] as? [Any] ?? []) {
            guard let call = raw as? [String: Any] else { continue }
            toolCalls.append(ToolCall(
                id: call["id"] as? String ?? "",
                name: call["name"] as? String ?? "",
                arguments: copyDict04(call["arguments"])))
        }
        return Response(message: Message.assistant(
            step["content"] as? String ?? "", toolCalls: toolCalls))
    }
}

func oneTool04(_ name: String) -> Spec04ScriptModel {
    Spec04ScriptModel(steps: [
        [
            "toolCalls": [[
                "id": "c1", "name": name,
                "arguments": ["text": "hello"],
            ]],
        ],
        ["content": "done"],
    ])
}

func allow04(_ action: Action) throws -> Decision {
    Decision(allowed: true)
}

func denyTools04(_ action: Action) throws -> Decision {
    Decision(allowed: action.kind != "tool.invoke", reason: "denied")
}

func installer04(
    observe: ((String) -> Void)? = nil,
    failActivate: Bool = false,
    failCleanup: Bool = false
) -> Contract04ExtensionInstaller {
    Contract04ExtensionInstaller(
        plan: { id, _ in
            observe?("plan:\(id)")
            return Contract04ExtensionPlan(id)
        },
        verify: { plan in
            observe?("verify:\(plan.id)")
            return true
        },
        install: { plan in
            observe?("install:\(plan.id)")
            return plan.id
        },
        activate: { resource in
            observe?("activate:\(resource)")
            if failActivate {
                throw NSError(domain: "spec04", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "activation failed"])
            }
        },
        cleanup: { resource in
            observe?("cleanup:\(resource)")
            if failCleanup {
                throw NSError(domain: "spec04", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "cleanup failed"])
            }
        }
    )
}

func bindings04(
    model: Model? = nil,
    policy: Contract04Policy? = nil,
    tool: ((String, String) throws -> Tool?)? = nil,
    mcpServers: [String: Any]? = nil,
    capabilities: [String] = ["final-tool-reauthorization"],
    installer: Contract04ExtensionInstaller? = nil
) -> Contract04Bindings {
    let resolvedPolicy: Contract04Policy = policy ?? allow04
    let defaultServers: [String: Any] = [
        "calendar.remote.v1": Contract04McpServerBinding(
            "calendar.calendar-read.v1", "calendar.remote.v1",
            capabilities: ["tools.list", "tools.call"]),
    ]
    return Contract04Bindings(
        model: { _, _, _ in model ?? StaticModel("done") },
        tool: tool ?? { name, _ in FuncTool(name, name, { args in args }) },
        policy: { _ in resolvedPolicy },
        capabilities: capabilities,
        mcpServers: mcpServers ?? defaultServers,
        extensionInstaller: installer ?? installer04()
    )
}

func minimal04(tools: [String] = []) -> [String: Any] {
    [
        "apiVersion": "praxo.config/v1",
        "contractVersion": "0.4.0",
        "agent": [
            "model": ["adapter": "fixture", "model": "fixture"],
            "governance": [
                "policy": ["mode": "required", "binding": "policy.read.v1"],
                "toolScope": ["mode": "all-registered"],
            ],
            "tools": tools.map { ["name": $0, "binding": "tool.\($0).v1"] },
        ],
    ]
}

func minimal04Text(tools: [String] = []) throws -> String {
    try Json.stringify(minimal04(tools: tools))
}

func fixtureInventory04() throws {
    let governance = try fixtureObject04("contract-0.4.0/governance.json")
    try check04((governance["vectors"] as? [Any])?.count == 12,
                "governance fixture vector inventory")
    let configuration = try fixtureObject04("contract-0.4.0/configuration.json")
    try check04((configuration["cases"] as? [Any])?.count == 8,
                "configuration fixture inventory")
    let manifest = try fixtureObject04("contract-0.4.0/config-manifest.json")
    try check04((manifest["cases"] as? [Any])?.count == 40,
                "config-manifest fixture inventory")
    let delegation = try fixtureObject04("contract-0.4.0/delegation.json")
    try check04((delegation["cases"] as? [Any])?.count == 17,
                "delegation fixture inventory")
    let reference = try fixtureObject04("portable-config/fixtures/manifest.json")
    try check04(!((reference["cases"] as? [Any]) ?? []).isEmpty,
                "portable-config manifest fixture inventory")
}
