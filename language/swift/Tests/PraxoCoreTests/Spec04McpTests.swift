import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

private final class Spec04TrackedTransport: McpTransport {
    let inner: McpTransport
    var closes = 0

    init(_ inner: McpTransport) {
        self.inner = inner
    }

    func request(_ method: String, _ params: [String: Any],
                 timeout: TimeInterval) throws -> [String: Any] {
        try inner.request(method, params, timeout: timeout)
    }

    func notify(_ method: String, _ params: [String: Any]) throws {
        try inner.notify(method, params)
    }

    func close() {
        closes += 1
        inner.close()
    }
}

private func readLineProto(_ handle: FileHandle) throws -> String {
    var buffer = Data()
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        let chunk = handle.availableData
        if chunk.isEmpty {
            Thread.sleep(forTimeInterval: 0.01)
            continue
        }
        buffer.append(chunk)
        if let index = buffer.firstIndex(of: 0x0A) {
            let line = buffer[..<index]
            return String(decoding: line, as: UTF8.self)
                .trimmingCharacters(in: .newlines)
        }
    }
    throw Spec04CheckFailure(message: "timed out reading fake MCP HTTP server URL")
}

private func waitForProcessExit(_ process: Process, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while process.isRunning && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.02)
    }
    if !process.isRunning {
        process.waitUntilExit()
    }
    return !process.isRunning
}

private func resolveSpec04Python(_ environment: [String: String]) -> String {
    var directories = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
    directories.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"])
    if let configured = environment["PYTHON"], configured.hasPrefix("/"),
       FileManager.default.isExecutableFile(atPath: configured) {
        return configured
    }
    for directory in directories {
        for name in ["python3", "python"] {
            let candidate = directory + "/" + name
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate, isDirectory: &isDirectory),
               !isDirectory.boolValue,
               FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
    }
    return "/usr/bin/python3"
}

func mcp04Tests() throws -> Int {
    var scenarios = 0
    let environment = ProcessInfo.processInfo.environment
    let specRoot = try specRoot04()
    let fixtures = specRoot + "/portable-config/fixtures"
    let tempParent = environment["PRAXO_TEST_TEMP"].flatMap {
        $0.isEmpty ? nil : $0
    } ?? FileManager.default.temporaryDirectory.path
    let temporary = tempParent + "/swift-spec04-mcp-\(UUID().uuidString)"
    try FileManager.default.createDirectory(
        atPath: temporary, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: temporary) }
    let python = resolveSpec04Python(environment)

    for http in [false, true] {
        for scenario in ["allow", "deny", "approval", "scope", "rollback"] {
            let logPath = temporary + "/\(http ? "http" : "stdio")-\(scenario).jsonl"
            var serverProcess: Process?
            var tracked: Spec04TrackedTransport?
            var client: McpClient?
            var activeHandle: Contract04AssemblyHandle?
            defer {
                if let handle = activeHandle { _ = handle.close() }
                if let tracked = tracked, tracked.closes == 0 {
                    client?.close()
                }
                if let process = serverProcess, process.isRunning {
                    process.terminate()
                    _ = waitForProcessExit(process, timeout: 5)
                }
            }
            let inner: McpTransport
            if http {
                let process = Process()
                #if os(Windows)
                process.executableURL = URL(fileURLWithPath: python)
                process.arguments = [fixtures + "/fake_mcp_http_server.py",
                                     "--exit-on-delete"]
                #else
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.arguments = [python,
                                     fixtures + "/fake_mcp_http_server.py",
                                     "--exit-on-delete"]
                #endif
                var merged = environment
                merged["PRAXO_FAKE_MCP_LOG"] = logPath
                process.environment = merged
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                try process.run()
                serverProcess = process
                let line = try readLineProto(pipe.fileHandleForReading)
                let decoded = try Contract04Json.parseDocument(line)
                guard let endpoint = decoded["url"] as? String else {
                    throw Spec04CheckFailure(message: "missing fake MCP HTTP url")
                }
                inner = try HttpMcpTransport(endpoint: endpoint)
            } else {
                inner = StdioMcpTransport(
                    command: python,
                    args: [fixtures + "/fake_mcp_server.py", "--mode", "contract"],
                    environment: ["PRAXO_FAKE_MCP_LOG": logPath])
            }
            let wrapper = Spec04TrackedTransport(inner)
            tracked = wrapper
            let mcpClient = McpClient(
                transport: wrapper,
                protocolVersion: http ? McpClient.httpProtocolVersion
                    : McpClient.defaultProtocolVersion)
            client = mcpClient
            var opened = false
            var results: [Any] = []
            var document = minimal04(tools: scenario == "scope" ? [] : ["echo"])
            document["mcpServers"] = [[
                "id": "catalog.v1", "binding": "mcp.catalog.v1",
                "transport": "host-bound",
                "capabilities": ["tools.list", "tools.call"],
            ] as [String: Any]]
            if scenario == "rollback" {
                document["extensions"] = [["id": "middleware.test.v1"]]
            }
            var handle: Contract04AssemblyHandle?
            do {
                handle = try Contract04Config.assemble(
                    try Json.stringify(document),
                    bindings04(
                        model: oneTool04("echo"),
                        policy: scenario == "deny" ? denyTools04 : allow04,
                        tool: { name, _ in
                            FuncTool(name, "") { arguments in
                                let reply = try mcpClient.callTool(name, arguments)
                                results.append(reply)
                                return ["scheduled": true]
                            }
                        },
                        mcpServers: [
                            "mcp.catalog.v1": Contract04McpPlan(
                                binding: Contract04McpServerBinding(
                                    "catalog.v1", "mcp.catalog.v1",
                                    capabilities: ["tools.list", "tools.call"]),
                                open: {
                                    opened = true
                                    for attempt in 0..<2 {
                                        do {
                                            _ = try mcpClient.start()
                                            let tools = try mcpClient.listTools()
                                            try check04(tools.contains { $0.name == "echo" },
                                                        "real MCP discovery")
                                            return mcpClient
                                        } catch {
                                            let detail = "\(error)"
                                            fputs("SPEC04-MCP-OPEN-ERROR http=\(http) scenario=\(scenario) attempt=\(attempt) err=\(detail)\n", stderr)
                                            if attempt == 1 {
                                                throw Contract04PartialResourceException(mcpClient)
                                            }
                                            Thread.sleep(forTimeInterval: 0.1)
                                        }
                                    }
                                    throw Contract04PartialResourceException(mcpClient)
                                },
                                close: { resource in
                                    (resource as? McpClient)?.close()
                                }),
                        ],
                        installer: installer04(failActivate: scenario == "rollback")))
            } catch let error as Contract04ConfigException {
                let diagSummary = error.diagnostics.map {
                    "\($0.stage)/\($0.code)[\($0.path.joined(separator: "."))]:\($0.message)"
                }.joined(separator: " | ")
                fputs("SPEC04-MCP-CFG-ERROR http=\(http) scenario=\(scenario) diags=\(diagSummary)\n", stderr)
                try check04(
                    scenario == "rollback" &&
                        error.primaryCode == "CONFIG_EXTENSION_UNRESOLVED",
                    "real transport rollback primary: \(error.primaryCode) diags: \(diagSummary)")
            }
            if scenario != "rollback" {
                guard let handle = handle else {
                    throw Spec04CheckFailure(message: "successful native assembly")
                }
                activeHandle = handle
                if scenario == "approval" {
                    handle.interruptOn = ["echo"]
                    handle.onInterruptDecision = { _ in
                        InterruptDecision(action: INTERRUPT_REJECT)
                    }
                }
                var errorCode: String?
                do {
                    _ = try handle.run(Session(id: "mcp04"), "go")
                } catch {
                    errorCode = Spec04FailureInfo.code(error)
                }
                if scenario == "allow" {
                    try check04(errorCode == nil && results.count == 1,
                                "governed actual request initiated once")
                    try equal04(results, ["hello"], "actual MCP echo reply")
                } else {
                    let expected = scenario == "deny" ? "AGENT_POLICY_DENIED"
                        : scenario == "approval" ? "AGENT_APPROVAL_DENIED"
                        : "AGENT_TOOL_NOT_ALLOWED"
                    try check04(
                        results.isEmpty && errorCode == expected,
                        "MCP declaration grants no implicit tools or policy authority code=\(errorCode ?? "nil")")
                }
                _ = handle.close()
                _ = handle.close()
                activeHandle = nil
            }
            try check04(opened && wrapper.closes == 1,
                        "real transport closed exactly once closes=\(wrapper.closes)")
            if http {
                if let process = serverProcess {
                    try check04(waitForProcessExit(process, timeout: 10) &&
                                process.terminationStatus == 0,
                                "HTTP DELETE session teardown exits fake server")
                } else {
                    throw Spec04CheckFailure(message: "missing HTTP server process")
                }
            } else {
                let stdio = inner as? StdioMcpTransport
                let pid = stdio?.processIdentifier ?? 0
                try check04(pid > 0, "stdio real process started")
                try check04(waitUntil04(5.0) { !(stdio?.isRunning ?? true) },
                            "stdio child reaped")
            }
            var entries: [[String: Any]] = []
            if FileManager.default.fileExists(atPath: logPath),
               let text = try? String(contentsOfFile: logPath, encoding: .utf8) {
                for line in text.split(whereSeparator: { $0.isNewline }) {
                    if let value = try? Contract04Json.parseAny(String(line)) as? [String: Any] {
                        entries.append(value)
                    }
                }
            }
            let toolCalls = entries.filter { ($0["method"] as? String) == "tools/call" }
            try check04(toolCalls.count == (scenario == "allow" ? 1 : 0),
                        "actual remote allow/deny effects")
            if http {
                let deletes = entries.filter { ($0["method"] as? String) == "DELETE" }
                try check04(deletes.count == 1, "HTTP session DELETE once")
            }
            scenarios += 1
        }
    }
    print("SPEC04 MCP real scenarios=\(scenarios) passed; reaping/DELETE/rollback passed")
    return scenarios
}
