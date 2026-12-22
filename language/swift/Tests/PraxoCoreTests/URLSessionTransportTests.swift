import Foundation
import XCTest
@testable import PraxoCore

private func urlSessionTestPythonExecutable() -> String {
    let environment = ProcessInfo.processInfo.environment
    if let configured = environment["PYTHON"], !configured.isEmpty {
        return configured
    }
    #if os(Windows)
    let separator: Character = ";"
    let suffix = ".exe"
    let fallback = "python.exe"
    #else
    let separator: Character = ":"
    let suffix = ""
    let fallback = "python3"
    #endif
    if let location = environment["pythonLocation"], !location.isEmpty {
        let candidate = URL(fileURLWithPath: location)
            .appendingPathComponent("bin")
            .appendingPathComponent("python3" + suffix).path
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
    }
    let pathValue = environment["PATH"] ?? environment["Path"] ?? ""
    for directory in pathValue.split(separator: separator) {
        for name in ["python3", "python"] {
            let candidate = URL(fileURLWithPath: String(directory))
                .appendingPathComponent(name + suffix).path
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
    }
    #if !os(Windows)
    for candidate in ["/usr/bin/python3", "/opt/homebrew/bin/python3",
                      "/usr/local/bin/python3"] {
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
    }
    #endif
    return fallback
}

private func urlSessionFixturePath(_ name: String) -> String {
    let current = FileManager.default.currentDirectoryPath
    let candidates = [
        current + "/Tests/PraxoCoreTests/fixtures/" + name,
        current + "/language/swift/Tests/PraxoCoreTests/fixtures/" + name,
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("fixtures/" + name).path,
    ]
    for candidate in candidates where FileManager.default.fileExists(atPath: candidate) {
        return candidate
    }
    return candidates[0]
}

private final class URLSessionHttpFixture {
    private let process = Process()
    private let portFile: String
    private let logFile: String
    private let errorFile: String
    private var errorHandle: FileHandle?
    private(set) var port = 0

    init() throws {
        let base = NSTemporaryDirectory() + "praxo-swift-http-" + UUID().uuidString
        portFile = base + ".port"
        logFile = base + ".log"
        errorFile = base + ".err"
        FileManager.default.createFile(atPath: portFile, contents: nil)
        FileManager.default.createFile(atPath: logFile, contents: nil)
        FileManager.default.createFile(atPath: errorFile, contents: nil)
        let python = urlSessionTestPythonExecutable()
        let script = urlSessionFixturePath("urlsession_http_fixture.py")
        if !FileManager.default.fileExists(atPath: script) {
            throw PraxoError("TEST_FIXTURE",
                "urlsession fixture missing: python=\(python) script=\(script)")
        }
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [script, portFile, logFile]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        errorHandle = FileHandle(forWritingAtPath: errorFile)
        process.standardError = errorHandle ?? FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let text = try? String(contentsOfFile: portFile, encoding: .utf8),
               let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                port = value
                return
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        let stderr = (try? String(contentsOfFile: errorFile, encoding: .utf8)) ?? ""
        let running = process.isRunning
        let status = process.isRunning ? -1 : process.terminationStatus
        stop()
        throw PraxoError("TEST_FIXTURE",
            "urlsession fixture did not start: python=\(python) script=\(script) "
            + "running=\(running) status=\(status) stderr=\(stderr)")
    }

    func url(_ prefix: String = "") -> String {
        return "http://127.0.0.1:\(port)\(prefix)"
    }

    func paths() -> [String] {
        let text = (try? String(contentsOfFile: logFile, encoding: .utf8)) ?? ""
        var result: [String] = []
        for line in text.split(whereSeparator: { $0.isNewline }) {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let value = object as? [String: Any],
                  let path = value["path"] as? String else {
                continue
            }
            result.append(path)
        }
        return result
    }

    func stop() {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        try? errorHandle?.close()
        errorHandle = nil
        try? FileManager.default.removeItem(atPath: portFile)
        try? FileManager.default.removeItem(atPath: logFile)
        try? FileManager.default.removeItem(atPath: errorFile)
    }
}

private func sampleEvent() -> Event {
    Event(type: "tool.call", sessionID: "s1", runID: "run-123",
          data: ["name": "echo"])
}

final class URLSessionTransportTests: XCTestCase {
    func testOpenAICompatibleDefaultTransportLoopbackBoundaries() throws {
        let fixture = try URLSessionHttpFixture()
        defer { fixture.stop() }
        let request = Request(messages: [Message.text(Roles.user, "hi")])

        let okModel = OpenAICompatibleModel(OpenAICompatibleConfig(
            baseURL: fixture.url("/ok"), model: "test-model", timeout: 5
        ))
        let ok = try okModel.generate(request)
        XCTAssertEqual(ok.message.content, "hello")
        XCTAssertEqual(ok.usage.inputTokens, 2)
        XCTAssertEqual(ok.usage.outputTokens, 3)

        let redirectModel = OpenAICompatibleModel(OpenAICompatibleConfig(
            baseURL: fixture.url("/redirect"), model: "test-model", timeout: 5
        ))
        XCTAssertThrowsError(try redirectModel.generate(request)) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "PROVIDER_HTTP")
        }
        XCTAssertFalse(fixture.paths().contains { $0.hasPrefix("/target") })

        let failModel = OpenAICompatibleModel(OpenAICompatibleConfig(
            baseURL: fixture.url("/fail"), model: "test-model", timeout: 5
        ))
        XCTAssertThrowsError(try failModel.generate(request)) { error in
            let raised = error as? PraxoError
            XCTAssertEqual(raised?.code, "PROVIDER_HTTP")
            XCTAssertTrue(raised?.message.contains("exceeds size limit") ?? false)
        }

        let stallModel = OpenAICompatibleModel(OpenAICompatibleConfig(
            baseURL: fixture.url("/stall"), model: "test-model", timeout: 1
        ))
        let started = Date()
        XCTAssertThrowsError(try stallModel.generate(request)) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "PROVIDER_HTTP")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testHarmovelaAndOtelDefaultTransportsLoopbackBoundaries() throws {
        let fixture = try URLSessionHttpFixture()
        defer { fixture.stop() }
        let event = sampleEvent()

        let okHarmovela = HarmovelaSink(baseURL: fixture.url("/accepted"))
        try okHarmovela.emit(event)

        let redirectHarmovela = HarmovelaSink(baseURL: fixture.url("/redirect"))
        XCTAssertThrowsError(try redirectHarmovela.emit(event)) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "HARMOVELA_HTTP")
        }
        XCTAssertFalse(fixture.paths().contains { $0.hasPrefix("/target") })

        let failHarmovela = HarmovelaSink(baseURL: fixture.url("/fail"))
        XCTAssertThrowsError(try failHarmovela.emit(event)) { error in
            let raised = error as? PraxoError
            XCTAssertEqual(raised?.code, "HARMOVELA_HTTP")
            XCTAssertTrue(raised?.message.contains("exceeds size limit") ?? false)
        }

        let okOtel = OtelSink(endpoint: fixture.url("/accepted"))
        try okOtel.emit(event)

        let redirectOtel = OtelSink(endpoint: fixture.url("/redirect"))
        XCTAssertThrowsError(try redirectOtel.emit(event)) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "OTEL_HTTP")
        }
        XCTAssertFalse(fixture.paths().contains { $0.hasPrefix("/target") })

        let failOtel = OtelSink(endpoint: fixture.url("/fail"))
        XCTAssertThrowsError(try failOtel.emit(event)) { error in
            let raised = error as? PraxoError
            XCTAssertEqual(raised?.code, "OTEL_HTTP")
            XCTAssertTrue(raised?.message.contains("exceeds size limit") ?? false)
        }
    }

    func testMcpDefaultTransportLoopbackBoundaries() throws {
        let fixture = try URLSessionHttpFixture()
        defer { fixture.stop() }

        let redirectTransport = try HttpMcpTransport(
            endpoint: fixture.url("/redirect/mcp"), timeout: 5
        )
        let redirectClient = McpClient(transport: redirectTransport, timeout: 5)
        XCTAssertThrowsError(try redirectClient.start()) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "MCP_TRANSPORT")
        }
        XCTAssertFalse(fixture.paths().contains { $0.hasPrefix("/target") })

        let failTransport = try HttpMcpTransport(
            endpoint: fixture.url("/fail/mcp"), timeout: 5
        )
        let failClient = McpClient(transport: failTransport, timeout: 5)
        XCTAssertThrowsError(try failClient.start()) { error in
            let raised = error as? PraxoError
            XCTAssertEqual(raised?.code, "MCP_TRANSPORT")
            XCTAssertTrue(raised?.message.contains("exceeds size limit") ?? false)
        }
    }
}
