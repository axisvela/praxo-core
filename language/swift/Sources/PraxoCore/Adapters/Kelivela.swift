import Foundation

public struct KelivelaConfig {
    public var endpoint: String
    public var token: String
    public var templateID: String
    public var templateVersion: String
    public var ttlSeconds: Int
    public var capabilities: [String]
    public var network: String
    public var isolation: String
    public var cleanup: String
    public var transport: ProviderTransport
    public var idempotencyKey: () -> String

    public init(endpoint: String, token: String, templateID: String,
                templateVersion: String, ttlSeconds: Int = 60,
                capabilities: [String] = ["files.read", "files.write", "commands.execute"],
                network: String = "deny", isolation: String = "none",
                cleanup: String = "destroy",
                transport: ProviderTransport = URLSessionTransport(errorCode: "KELIVELA_HTTP"),
                idempotencyKey: @escaping () -> String = { UUID().uuidString }) {
        self.endpoint = endpoint
        self.token = token
        self.templateID = templateID
        self.templateVersion = templateVersion
        self.ttlSeconds = ttlSeconds
        self.capabilities = capabilities
        self.network = network
        self.isolation = isolation
        self.cleanup = cleanup
        self.transport = transport
        self.idempotencyKey = idempotencyKey
    }
}

public final class KelivelaSession {
    public let config: KelivelaConfig
    public let id: String
    public private(set) var sandbox: [String: Any]

    public init(config: KelivelaConfig, id: String, sandbox: [String: Any]) {
        self.config = config
        self.id = id
        self.sandbox = sandbox
    }

    public var cleanup: String { config.cleanup }

    public static func open(_ config: KelivelaConfig,
                            idempotencyKey: String) throws -> KelivelaSession {
        try kelivelaValidate(config)
        guard !idempotencyKey.isEmpty else {
            throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                             "kelivela: idempotency key is required")
        }
        let created = try kelivelaRequest(
            config, method: "POST", path: "/sandboxes", key: idempotencyKey,
            body: [
                "templateId": config.templateID,
                "templateVersion": config.templateVersion,
                "ttlSeconds": config.ttlSeconds,
                "capabilities": config.capabilities,
                "requirements": [
                    "network": config.network,
                    "isolation": config.isolation,
                ],
            ])
        let sandboxID = Json.string(created, "id") ?? ""
        guard !sandboxID.isEmpty else {
            throw PraxoError("KELIVELA_RESPONSE",
                             "kelivela: create response has no sandbox id")
        }
        let sandbox = try kelivelaWaitSandbox(config, id: sandboxID,
                                             timeout: 30, closed: false)
        let state = Json.string(sandbox, "state") ?? ""
        guard state == "ready" else {
            throw PraxoError("KELIVELA_UNAVAILABLE",
                             "kelivela: sandbox is \(state)")
        }
        return KelivelaSession(config: config, id: sandboxID, sandbox: sandbox)
    }

    public static func attach(_ config: KelivelaConfig,
                              sandboxID: String) throws -> KelivelaSession {
        try kelivelaValidate(config)
        guard !sandboxID.isEmpty else {
            throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                             "kelivela: sandbox id is required")
        }
        let sandbox = kelivelaObject(try kelivelaRequest(
            config, method: "POST",
            path: "/sandboxes/\(kelivelaEscape(sandboxID))/attach"))
        let id = Json.string(sandbox, "id") ?? ""
        return KelivelaSession(config: config,
                               id: id.isEmpty ? sandboxID : id,
                               sandbox: sandbox)
    }

    public func read(_ path: String) throws -> String {
        let response = try kelivelaRequest(config, method: "GET",
                                           path: filesPath(path))
        guard let encoded = Json.string(response, "contentBase64") else {
            throw PraxoError("KELIVELA_RESPONSE",
                             "kelivela: read response has no content")
        }
        guard let data = Data(base64Encoded: encoded) else {
            throw PraxoError("KELIVELA_RESPONSE",
                             "kelivela: invalid base64 content")
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func write(_ path: String, _ content: String) throws -> [String: Any] {
        let encoded = Data(content.utf8).base64EncodedString()
        return kelivelaObject(try kelivelaRequest(
            config, method: "PUT", path: filesPath(path),
            body: ["contentBase64": encoded]))
    }

    public func list(_ path: String = "") throws -> [Any] {
        let response = try kelivelaRequest(
            config, method: "GET",
            path: "/sandboxes/\(kelivelaEscape(id))/entries"
                + "?path=\(kelivelaEscape(path))")
        return Json.array(response, "entries")
    }

    public func delete(_ path: String, recursive: Bool = false) throws {
        let suffix = recursive ? "&recursive=true" : ""
        _ = try kelivelaRequest(config, method: "DELETE",
                                path: filesPath(path) + suffix)
    }

    public func execute(_ argv: [String], cwd: String = "",
                        timeoutMs: Int = 30000) throws -> [String: Any] {
        guard !argv.isEmpty else {
            throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                             "kelivela: argv is required")
        }
        var body: [String: Any] = [
            "kind": "command",
            "argv": argv,
            "timeoutMs": timeoutMs,
        ]
        if !cwd.isEmpty { body["dir"] = cwd }
        let operation = kelivelaObject(try kelivelaRequest(
            config, method: "POST",
            path: "/sandboxes/\(kelivelaEscape(id))/operations",
            key: config.idempotencyKey(), body: body))
        let operationID = Json.string(operation, "id") ?? ""
        guard !operationID.isEmpty else {
            throw PraxoError("KELIVELA_RESPONSE",
                             "kelivela: submit response has no operation id")
        }
        let finished = try kelivelaWaitOperation(
            config, id: operationID,
            timeout: TimeInterval(timeoutMs + 5000) / 1000)
        let state = Json.string(finished, "state") ?? ""
        guard state == "succeeded" else {
            let code = Json.string(Json.get(finished, "error"), "code") ?? ""
            let suffix = code.isEmpty ? "" : " (\(code))"
            throw PraxoError("KELIVELA_OPERATION_FAILED",
                             "kelivela: operation ended \(state)\(suffix)")
        }
        return finished
    }

    public func close() throws -> [String: Any] {
        if cleanup == "detach" { return sandbox }
        _ = try kelivelaRequest(
            config, method: "POST",
            path: "/sandboxes/\(kelivelaEscape(id))/close",
            key: config.idempotencyKey())
        let sandbox = try kelivelaWaitSandbox(config, id: id, timeout: 30,
                                             closed: true)
        return sandbox
    }

    public func tools() -> [Tool] {
        [
            FuncTool("fs.read",
                     "Read a UTF-8 file from the remote sandbox.") { arguments in
                let path = try kelivelaArgument("path", arguments)
                let data = try self.read(path)
                return ["path": path, "content": data,
                        "bytes": data.utf8.count]
            },
            FuncTool("fs.write",
                     "Write a UTF-8 file in the remote sandbox.") { arguments in
                let path = try kelivelaArgument("path", arguments)
                let content = try kelivelaArgument("content", arguments)
                return try self.write(path, content)
            },
            FuncTool("fs.list",
                     "List files in a remote sandbox directory.") { arguments in
                let path = arguments["path"] as? String ?? ""
                return ["entries": try self.list(path)]
            },
            FuncTool("fs.delete",
                     "Delete a file or directory in the remote sandbox.") { arguments in
                let path = try kelivelaArgument("path", arguments)
                let recursive = arguments["recursive"] as? Bool ?? false
                try self.delete(path, recursive: recursive)
                return ["path": path, "status": "deleted"]
            },
            FuncTool("fs.execute",
                     "Execute a command in the remote sandbox.") { arguments in
                let argv = arguments["command"] is [Any]
                    ? try kelivelaArguments("command", arguments)
                    : try kelivelaArguments("argv", arguments)
                let cwd = arguments["cwd"] as? String ?? ""
                let timeoutMs = arguments["timeoutMs"] as? Int ?? 30000
                let operation = try self.execute(argv, cwd: cwd,
                                                 timeoutMs: timeoutMs)
                return [
                    "exitCode": Json.int(operation, "exitCode", fallback: 0),
                    "stdout": Json.string(operation, "stdout") ?? "",
                    "stderr": Json.string(operation, "stderr") ?? "",
                ]
            },
        ]
    }

    private func filesPath(_ path: String) -> String {
        "/sandboxes/\(kelivelaEscape(id))/files"
            + "?path=\(kelivelaEscape(path))"
    }
}

private func kelivelaValidate(_ config: KelivelaConfig) throws {
    guard let components = URLComponents(string: config.endpoint),
          let host = components.host, !host.isEmpty else {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: endpoint is invalid")
    }
    if components.user != nil || components.password != nil
        || components.query != nil || components.fragment != nil {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: endpoint must not contain credentials, query, or fragment")
    }
    switch components.scheme {
    case "https":
        break
    case "http":
        let loopback = host == "localhost" || host == "::1"
            || host == "[::1]" || host.hasPrefix("127.")
        guard loopback else {
            throw PraxoError("KELIVELA_INVALID_CONFIG",
                             "kelivela: plain http is limited to loopback")
        }
    default:
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: endpoint must use https or loopback http")
    }
    if config.token.isEmpty || config.templateID.isEmpty
        || config.templateVersion.isEmpty {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: token, template id and version are required")
    }
    if config.ttlSeconds <= 0 || config.ttlSeconds > 86400 {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: ttl must be within (0, 86400]")
    }
    if config.cleanup != "destroy" && config.cleanup != "detach" {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: cleanup must be destroy or detach")
    }
    if config.capabilities.isEmpty {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: at least one capability is required")
    }
}

private func kelivelaBaseURL(_ config: KelivelaConfig) -> String {
    var endpoint = config.endpoint
    while endpoint.hasSuffix("/") { endpoint.removeLast() }
    return endpoint + "/sandbox/v1"
}

private func kelivelaEscape(_ value: String) -> String {
    let allowed = CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "-._~"))
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

private func kelivelaErrorCode(_ code: String) -> String {
    switch code {
    case "": return "KELIVELA_HTTP"
    case "NOT_FOUND": return "KELIVELA_NOT_FOUND"
    case "PERMISSION_DENIED": return "KELIVELA_PERMISSION_DENIED"
    case "DEADLINE_EXCEEDED": return "KELIVELA_DEADLINE_EXCEEDED"
    case "CONFLICT": return "KELIVELA_CONFLICT"
    case "UNAUTHENTICATED": return "KELIVELA_UNAUTHENTICATED"
    case "INVALID_ARGUMENT": return "KELIVELA_INVALID_ARGUMENT"
    default: return "KELIVELA_ERROR"
    }
}

private func kelivelaAPIError(_ status: Int, _ body: String) -> PraxoError {
    var code = ""
    var message = ""
    if let parsed = try? Json.parse(body), let error = Json.get(parsed, "error") {
        code = Json.string(error, "code") ?? ""
        message = Json.string(error, "message") ?? ""
    }
    let detail = code.isEmpty
        ? "kelivela: HTTP \(status)"
        : "kelivela: \(code): \(message.isEmpty ? "request failed" : message)"
    return PraxoError(kelivelaErrorCode(code), detail)
}

private func kelivelaObject(_ value: Any) -> [String: Any] {
    value as? [String: Any] ?? [:]
}

private func kelivelaRequest(_ config: KelivelaConfig, method: String,
                             path: String, key: String? = nil,
                             body: Any? = nil) throws -> Any {
    var headers = ["Authorization": "Bearer \(config.token)"]
    var payload = ""
    if let body = body {
        headers["Content-Type"] = "application/json"
        payload = try Json.stringify(body)
    }
    if let key = key, !key.isEmpty {
        headers["Idempotency-Key"] = key
    }
    let response = try config.transport.send(ProviderHTTPRequest(
        method: method,
        url: kelivelaBaseURL(config) + path,
        headers: headers,
        body: payload,
        timeout: 60
    ))
    guard (200..<300).contains(response.statusCode) else {
        throw kelivelaAPIError(response.statusCode, response.body)
    }
    let trimmed = response.body.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return [String: Any]() }
    do {
        return try Json.parse(trimmed)
    } catch {
        throw PraxoError("KELIVELA_RESPONSE", "kelivela: invalid response")
    }
}

private func kelivelaWaitSandbox(_ config: KelivelaConfig, id: String,
                                 timeout: TimeInterval,
                                 closed: Bool) throws -> [String: Any] {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        let sandbox = kelivelaObject(try kelivelaRequest(
            config, method: "GET", path: "/sandboxes/\(kelivelaEscape(id))"))
        let state = Json.string(sandbox, "state") ?? ""
        let terminal = closed
            ? ["closed", "failed", "cleanup_unknown"].contains(state)
            : ["ready", "closed", "failed", "cleanup_unknown"].contains(state)
        if terminal { return sandbox }
        if Date() >= deadline {
            throw PraxoError("KELIVELA_TIMEOUT",
                             "kelivela: timed out waiting for sandbox")
        }
        Thread.sleep(forTimeInterval: 0.05)
    }
}

private func kelivelaWaitOperation(_ config: KelivelaConfig, id: String,
                                   timeout: TimeInterval) throws -> [String: Any] {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        let operation = kelivelaObject(try kelivelaRequest(
            config, method: "GET", path: "/operations/\(kelivelaEscape(id))"))
        let state = Json.string(operation, "state") ?? ""
        if ["succeeded", "failed", "canceled", "outcome_unknown"].contains(state) {
            return operation
        }
        if Date() >= deadline {
            throw PraxoError("KELIVELA_TIMEOUT",
                             "kelivela: timed out waiting for operation")
        }
        Thread.sleep(forTimeInterval: 0.05)
    }
}

private func kelivelaArgument(_ name: String,
                              _ arguments: [String: Any]) throws -> String {
    guard let value = arguments[name] as? String else {
        throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                         "kelivela: \(name) is required")
    }
    return value
}

private func kelivelaArguments(_ name: String,
                               _ arguments: [String: Any]) throws -> [String] {
    guard let values = arguments[name] as? [Any] else {
        throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                         "kelivela: \(name) is required")
    }
    return try values.map { value in
        guard let text = value as? String else {
            throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                             "kelivela: \(name) must contain strings")
        }
        return text
    }
}
