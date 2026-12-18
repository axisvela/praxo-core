import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct PluginProcessConfig {
    public var pluginId: String
    public var path: String
    public var args: [String]
    public var env: [String: String]?
    public var token: String
    public var tokenEnvVar: String
    public var startTimeout: TimeInterval
    public var invokeTimeout: TimeInterval
    public var gracePeriod: TimeInterval

    public init(pluginId: String, path: String, args: [String] = [],
                env: [String: String]? = nil, token: String = "",
                tokenEnvVar: String = "PRAXOVELA_PLUGIN_TOKEN",
                startTimeout: TimeInterval = 10,
                invokeTimeout: TimeInterval = 30,
                gracePeriod: TimeInterval = 5) {
        self.pluginId = pluginId
        self.path = path
        self.args = args
        self.env = env
        self.token = token
        self.tokenEnvVar = tokenEnvVar
        self.startTimeout = startTimeout
        self.invokeTimeout = invokeTimeout
        self.gracePeriod = gracePeriod
    }
}

public struct PluginProcessError: Error, CustomStringConvertible {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String = "") {
        let known = ["CAPABILITY_DENIED", "NOT_ACTIVE", "NOT_FOUND",
                     "INVALID_REQUEST", "TIMEOUT", "INTERNAL", "CANCELED"]
        self.code = known.contains(code) ? code : "INTERNAL"
        self.message = message.isEmpty ? self.code : message
    }

    public var description: String { "\(code): \(message)" }
}

public final class PluginProcessHost {
    public static let protocolVersion = 1
    public static let controlService = "host.control"
    private static let maxFrameBytes = 8 * 1024 * 1024

    public let config: PluginProcessConfig
    private let token: String
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var error: FileHandle?
    private var buffer = ""
    private var stderrText = ""
    private let stderrLock = NSLock()
    private var sequence = 0
    private var active = false

    public init(_ config: PluginProcessConfig) throws {
        guard !config.pluginId.isEmpty else {
            throw PluginProcessError("INVALID_REQUEST", "plugin: PluginID is required")
        }
        guard !config.path.isEmpty else {
            throw PluginProcessError("INVALID_REQUEST", "plugin: path is required")
        }
        self.config = config
        self.token = config.token.isEmpty
            ? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            : config.token
    }

    public var isActive: Bool { active }

    public func start() throws {
        guard process == nil else {
            throw PluginProcessError("INVALID_REQUEST", "plugin: host already started")
        }
        let child = Process()
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/setsid") {
            child.executableURL = URL(fileURLWithPath: "/usr/bin/setsid")
            child.arguments = [config.path] + config.args
        } else {
            child.executableURL = URL(fileURLWithPath: config.path)
            child.arguments = config.args
        }
        var environment = config.env ?? ProcessInfo.processInfo.environment
        environment[config.tokenEnvVar] = token
        child.environment = environment
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        child.standardInput = stdinPipe
        child.standardOutput = stdoutPipe
        child.standardError = stderrPipe
        try child.run()
        process = child
        input = stdinPipe.fileHandleForWriting
        output = stdoutPipe.fileHandleForReading
        error = stderrPipe.fileHandleForReading
        DispatchQueue.global().async { [weak self] in
            guard let self, let error = self.error else { return }
            while true {
                let data = error.availableData
                if data.isEmpty { break }
                self.appendStderr(data)
            }
        }
        do {
            _ = try call(Self.controlService, "health", "", timeout: config.startTimeout)
        } catch {
            terminate()
            throw error
        }
        active = true
    }

    public func invoke(_ service: String, _ method: String,
                       payload: String = "", timeout: TimeInterval? = nil) throws -> String {
        guard active else {
            throw PluginProcessError("NOT_ACTIVE", "plugin: host is not active")
        }
        return try call(service, method, payload,
                        timeout: timeout ?? config.invokeTimeout)
    }

    public func stop() {
        guard process != nil else { return }
        if active {
            _ = try? call(Self.controlService, "shutdown", "", timeout: config.gracePeriod)
        }
        active = false
        terminate()
    }

    private func call(_ service: String, _ method: String,
                      _ payload: String, timeout: TimeInterval) throws -> String {
        guard input != nil else {
            throw PluginProcessError("INTERNAL", "plugin: process is closed")
        }
        sequence += 1
        let requestId = "req-\(sequence)"
        let frame: [String: Any] = [
            "id": requestId,
            "version": Self.protocolVersion,
            "plugin_id": config.pluginId,
            "service": service,
            "method": method,
            "token": token,
            "payload": Data(payload.utf8).base64EncodedString(),
        ]
        let encoded = try Json.stringify(frame) + "\n"
        let deadline = Date().addingTimeInterval(timeout)
        try writeFrame(Data(encoded.utf8), timeout: timeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                terminate()
                throw PluginProcessError("TIMEOUT", "plugin: invocation timed out")
            }
            let line = try readLine(timeout: remaining)
            guard let root = try? Json.parse(line) as? [String: Any] else { continue }
            guard Json.string(root, "id") == requestId else { continue }
            guard Json.get(root, "ok") as? Bool == true else {
                throw PluginProcessError(Json.string(root, "code") ?? "INTERNAL",
                                         Json.string(root, "message") ?? "")
            }
            let encodedPayload = Json.string(root, "payload") ?? ""
            guard let decoded = Data(base64Encoded: encodedPayload),
                  let text = String(data: decoded, encoding: .utf8) else {
                throw PluginProcessError("INTERNAL", "plugin: invalid payload")
            }
            return text
        }
    }

    private func writeFrame(_ data: Data, timeout: TimeInterval) throws {
        guard let input else {
            throw PluginProcessError("INTERNAL", "plugin: process is closed")
        }
        #if canImport(Darwin)
        let descriptor = dup(input.fileDescriptor)
        guard descriptor >= 0 else {
            throw PluginProcessError("INTERNAL", "plugin: cannot duplicate input: \(errno)")
        }
        let writer = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fcntl(descriptor, F_SETNOSIGPIPE, 1) == 0 else {
            let code = errno
            try? writer.close()
            throw PluginProcessError("INTERNAL", "plugin: cannot protect input: \(code)")
        }
        #else
        let writer = input
        #endif
        let semaphore = DispatchSemaphore(value: 0)
        let box = WriteOutcome()
        DispatchQueue.global().async {
            #if canImport(Darwin)
            defer { try? writer.close() }
            #endif
            do {
                try writer.write(contentsOf: data)
            } catch {
                box.error = error
            }
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            terminate()
            throw PluginProcessError("TIMEOUT", "plugin: request write timed out")
        }
        if let error = box.error {
            terminate()
            throw PluginProcessError("INTERNAL", "plugin: write failed: \(error)")
        }
    }

    private func appendStderr(_ data: Data) {
        stderrLock.lock()
        defer { stderrLock.unlock() }
        let limit = 16 * 1024
        if stderrText.utf8.count >= limit { return }
        stderrText += String(data: data, encoding: .utf8) ?? ""
        if stderrText.utf8.count > limit {
            stderrText = String(stderrText.prefix(limit))
        }
    }

    private func readLine(timeout: TimeInterval) throws -> String {
        if let index = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<index])
            buffer = String(buffer[buffer.index(after: index)...])
            return line.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let semaphore = DispatchSemaphore(value: 0)
        let stateLock = NSLock()
        var chunk = Data()
        var done = false
        var overflow = false
        DispatchQueue.global().async { [weak self] in
            guard let self, let output = self.output else {
                semaphore.signal()
                return
            }
            while true {
                stateLock.lock()
                let stopped = done
                stateLock.unlock()
                if stopped {
                    break
                }
                let data = output.availableData
                if data.isEmpty {
                    break
                }
                chunk.append(data)
                if chunk.count > PluginProcessHost.maxFrameBytes {
                    stateLock.lock()
                    overflow = true
                    stateLock.unlock()
                    break
                }
                if data.contains(0x0A) {
                    break
                }
            }
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            stateLock.lock()
            done = true
            stateLock.unlock()
            terminate()
            throw PluginProcessError("TIMEOUT", "plugin: invocation timed out")
        }
        stateLock.lock()
        done = true
        let didOverflow = overflow
        stateLock.unlock()
        if didOverflow {
            throw PluginProcessError("INTERNAL", "plugin: response exceeds maximum frame size")
        }
        buffer += String(data: chunk, encoding: .utf8) ?? ""
        if buffer.utf8.count > PluginProcessHost.maxFrameBytes {
            throw PluginProcessError("INTERNAL", "plugin: response exceeds maximum frame size")
        }
        if let index = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<index])
            buffer = String(buffer[buffer.index(after: index)...])
            return line.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return buffer
    }

    private func terminate() {
        active = false
        if let process, process.isRunning {
            #if os(Windows)
            process.terminate()
            #else
            let pid = process.processIdentifier
            if pid > 0 {
                _ = kill(-pid, SIGKILL)
            }
            process.terminate()
            #endif
        }
        input?.closeFile()
        output?.closeFile()
        error?.closeFile()
        process = nil
        input = nil
        output = nil
        error = nil
    }
}

private final class WriteOutcome {
    var error: Error?
}
