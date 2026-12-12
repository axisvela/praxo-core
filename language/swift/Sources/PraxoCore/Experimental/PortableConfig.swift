import Foundation

enum PortableConfig {
    enum Status: Equatable {
        case ok
        case invalidJson
        case invalidSchema
        case invalidSemantics
    }

    struct Report: Equatable {
        let code: String
        let path: String
    }

    struct Config: Equatable {
        let localId: String
        let appName: String
        let appDescription: String
        let modelId: String
        let logLevel: String
        let profileMode: String
        let profileEffort: String
        let tools: [String]

        static let empty = Config(
            localId: "",
            appName: "",
            appDescription: "",
            modelId: "",
            logLevel: "",
            profileMode: "",
            profileEffort: "",
            tools: []
        )
    }

    typealias Known = (String) -> Bool

    static func validate(_ text: String, known: Known? = nil) -> (Status, Report) {
        var scanner = PortableScanner(text)
        guard scanner.scanValue() else {
            return invalidJson()
        }
        scanner.skipWhitespace()
        guard scanner.position == scanner.bytes.count else {
            return invalidJson()
        }
        guard let root = try? Json.parse(text) else {
            return invalidJson()
        }
        if let report = portableSchemaRoot(root) {
            return (.invalidSchema, report)
        }
        guard let object = root as? [String: Any] else {
            return (.invalidSchema, Report(code: "INVALID_SCHEMA", path: "config"))
        }
        if let report = portableSemanticsTools(object) {
            return (.invalidSchema, report)
        }
        if let report = portableSemanticsIdentity(object) {
            return (.invalidSemantics, report)
        }
        if let report = portableSemanticsExtensions(object, known) {
            return (.invalidSemantics, report)
        }
        return (.ok, Report(code: "", path: ""))
    }

    static func load(_ text: String, known: Known? = nil) -> (Status, Config, Report) {
        let (status, report) = validate(text, known: known)
        guard status == .ok else {
            return (status, .empty, report)
        }
        guard let root = try? Json.parse(text), let object = root as? [String: Any] else {
            return (.invalidJson, .empty, report)
        }
        let app = object["app"] as? [String: Any]
        let model = object["model"] as? [String: Any]
        let observability = object["observability"] as? [String: Any]
        let profile = object["profile"] as? [String: Any]
        let names = (object["tools"] as? [Any] ?? []).compactMap { value -> String? in
            guard let tool = value as? [String: Any] else { return nil }
            return portableTextAt(tool, "name")
        }
        let config = Config(
            localId: portableTextAt(object, "localId"),
            appName: app.map { portableTextAt($0, "name") } ?? "",
            appDescription: app.map { portableTextAt($0, "description") } ?? "",
            modelId: model.map { portableTextAt($0, "id") } ?? "",
            logLevel: observability.map { portableTextAt($0, "log_level") } ?? "",
            profileMode: profile.map { portableTextAt($0, "mode") } ?? "",
            profileEffort: profile.map { portableTextAt($0, "effort") } ?? "",
            tools: names
        )
        return (.ok, config, report)
    }

    static func allowsTool(_ config: Config, _ name: String) -> Bool {
        config.tools.contains(name)
    }

    private static func invalidJson() -> (Status, Report) {
        (.invalidJson, Report(code: "INVALID_JSON", path: "config"))
    }
}

private struct PortableScanner {
    let bytes: [UInt8]
    var position = 0
    var keys: [[UInt8]] = []

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    mutating func skipWhitespace() {
        while position < bytes.count, portableIsSpace(bytes[position]) {
            position += 1
        }
    }

    mutating func scanValue() -> Bool {
        skipWhitespace()
        guard position < bytes.count else { return false }
        switch bytes[position] {
        case 0x22:
            return scanString() != nil
        case 0x7B:
            return scanObject()
        case 0x5B:
            return scanArray()
        case 0x74:
            return match("true")
        case 0x66:
            return match("false")
        case 0x6E:
            return match("null")
        default:
            return scanNumber()
        }
    }

    mutating func match(_ literal: String) -> Bool {
        let target = Array(literal.utf8)
        guard position + target.count <= bytes.count else { return false }
        guard Array(bytes[position..<position + target.count]) == target else { return false }
        position += target.count
        return true
    }

    mutating func scanString() -> [UInt8]? {
        guard position < bytes.count, bytes[position] == 0x22 else { return nil }
        position += 1
        var output: [UInt8] = []
        while position < bytes.count {
            let byte = bytes[position]
            position += 1
            if byte == 0x22 {
                return output
            }
            if byte != 0x5C {
                output.append(byte)
                continue
            }
            guard position < bytes.count else { return nil }
            let escape = bytes[position]
            position += 1
            if escape == 0x75 {
                guard position + 4 <= bytes.count else { return nil }
                let hex = bytes[position..<position + 4]
                guard hex.allSatisfy({ portableIsHex($0) }) else { return nil }
                output.append(contentsOf: hex)
                position += 4
            } else {
                switch escape {
                case 0x22: output.append(0x22)
                case 0x5C: output.append(0x5C)
                case 0x2F: output.append(0x2F)
                case 0x62: output.append(0x08)
                case 0x66: output.append(0x0C)
                case 0x6E: output.append(0x0A)
                case 0x72: output.append(0x0D)
                case 0x74: output.append(0x09)
                default: return nil
                }
            }
        }
        return nil
    }

    mutating func scanObject() -> Bool {
        position += 1
        let start = keys.count
        skipWhitespace()
        if position < bytes.count, bytes[position] == 0x7D {
            position += 1
            return true
        }
        while true {
            skipWhitespace()
            guard let key = scanString() else { return false }
            if keys[start...].contains(key) {
                return false
            }
            keys.append(key)
            skipWhitespace()
            guard position < bytes.count, bytes[position] == 0x3A else { return false }
            position += 1
            guard scanValue() else { return false }
            skipWhitespace()
            guard position < bytes.count else { return false }
            if bytes[position] == 0x2C {
                position += 1
                continue
            }
            if bytes[position] == 0x7D {
                position += 1
                keys.removeSubrange(start..<keys.count)
                return true
            }
            return false
        }
    }

    mutating func scanArray() -> Bool {
        position += 1
        skipWhitespace()
        if position < bytes.count, bytes[position] == 0x5D {
            position += 1
            return true
        }
        while true {
            guard scanValue() else { return false }
            skipWhitespace()
            guard position < bytes.count else { return false }
            if bytes[position] == 0x2C {
                position += 1
                continue
            }
            if bytes[position] == 0x5D {
                position += 1
                return true
            }
            return false
        }
    }

    mutating func scanNumber() -> Bool {
        let start = position
        if position < bytes.count, bytes[position] == 0x2D {
            position += 1
        }
        while position < bytes.count, portableIsDigit(bytes[position]) {
            position += 1
        }
        if position < bytes.count, bytes[position] == 0x2E {
            position += 1
            while position < bytes.count, portableIsDigit(bytes[position]) {
                position += 1
            }
        }
        if position < bytes.count,
            bytes[position] == 0x65 || bytes[position] == 0x45 {
            position += 1
            if position < bytes.count,
                bytes[position] == 0x2B || bytes[position] == 0x2D {
                position += 1
            }
            while position < bytes.count, portableIsDigit(bytes[position]) {
                position += 1
            }
        }
        return position > start
    }
}

private func portableIsSpace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
}

private func portableIsDigit(_ byte: UInt8) -> Bool {
    byte >= 0x30 && byte <= 0x39
}

private func portableIsHex(_ byte: UInt8) -> Bool {
    portableIsDigit(byte) || (byte >= 0x61 && byte <= 0x66) || (byte >= 0x41 && byte <= 0x46)
}

private func portableIsAlnum(_ byte: UInt8) -> Bool {
    portableIsDigit(byte) || (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x41 && byte <= 0x5A)
}

private func portableTextAt(_ object: [String: Any], _ key: String) -> String {
    object[key] as? String ?? ""
}

private func portableOnlyKeys(_ object: [String: Any], _ allowed: [String]) -> Bool {
    let set = Set(allowed)
    return object.keys.allSatisfy { set.contains($0) }
}

private func portableIsObject(_ value: Any) -> Bool {
    value is [String: Any]
}

private func portableIsArray(_ value: Any) -> Bool {
    value is [Any]
}

private func portableIsNull(_ value: Any) -> Bool {
    value is NSNull
}

private func portableIsBool(_ value: Any) -> Bool {
    if let number = value as? NSNumber {
        return String(cString: number.objCType) == "c"
    }
    return value is Bool
}

private func portableEnumValue(_ value: Any, _ allowed: [String]) -> Bool {
    guard let text = value as? String else { return false }
    return allowed.contains(text)
}

private func portableTokenText(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    guard let first = bytes.first, let last = bytes.last else { return false }
    return !portableIsSpace(first) && !portableIsSpace(last)
}

private func portableIdentSegment(_ segment: [UInt8]) -> Bool {
    !segment.isEmpty && segment.allSatisfy { portableIsAlnum($0) || $0 == 0x5F }
}

private func portableIdText(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    let count = bytes.count
    guard count >= 3 else { return false }
    var version = -1
    for index in 0...(count - 3) {
        if bytes[index] == 0x2E,
            bytes[index + 1] == 0x76,
            portableIsDigit(bytes[index + 2]) {
            version = index
        }
    }
    guard version > 0 else { return false }
    guard let dot = bytes.firstIndex(of: 0x2E), dot < version else { return false }
    for index in (version + 2)..<count {
        if !portableIsDigit(bytes[index]) { return false }
    }
    var start = 0
    for index in 0...version {
        if index == version || bytes[index] == 0x2E {
            guard portableIdentSegment(Array(bytes[start..<index])) else { return false }
            start = index + 1
        }
    }
    return true
}

private func portableModelText(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    guard let first = bytes.first, portableIsAlnum(first) else { return false }
    return bytes.dropFirst().allSatisfy { byte in
        portableIsAlnum(byte) || byte == 0x2E || byte == 0x5F || byte == 0x3A
            || byte == 0x2F || byte == 0x2D
    }
}

private func portableToolText(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    guard !bytes.isEmpty else { return false }
    return bytes.allSatisfy { byte in
        portableIsAlnum(byte) || byte == 0x5F || byte == 0x2E || byte == 0x3A || byte == 0x2D
    }
}

private func portableSchemaFail(_ path: String) -> PortableConfig.Report {
    PortableConfig.Report(code: "INVALID_SCHEMA", path: path)
}

private func portableSemanticsFail(_ path: String) -> PortableConfig.Report {
    PortableConfig.Report(code: "INVALID_SEMANTICS", path: path)
}

private func portableSchemaRoot(_ root: Any) -> PortableConfig.Report? {
    guard let object = root as? [String: Any] else {
        return portableSchemaFail("config")
    }
    let allowed = [
        "localId", "core_config_version", "app", "model", "tools", "policy",
        "mcp_servers", "observability", "extensions", "profile",
    ]
    guard portableOnlyKeys(object, allowed) else { return portableSchemaFail("config") }
    guard portableTokenText(portableTextAt(object, "localId")) else {
        return portableSchemaFail("localId")
    }
    guard portableTextAt(object, "core_config_version") == "1.0" else {
        return portableSchemaFail("core_config_version")
    }
    if let report = portableSchemaApp(object) { return report }
    if let report = portableSchemaModel(object) { return report }
    if let report = portableSchemaTools(object) { return report }
    if let report = portableSchemaMcp(object) { return report }
    if let report = portableSchemaPolicy(object) { return report }
    if let report = portableSchemaObservability(object) { return report }
    if let report = portableSchemaProfile(object) { return report }
    return portableSchemaExtensions(object)
}

private func portableSchemaApp(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["app"], let app = value as? [String: Any] else {
        return portableSchemaFail("app")
    }
    guard portableOnlyKeys(app, ["name", "description"]) else {
        return portableSchemaFail("app")
    }
    guard portableTokenText(portableTextAt(app, "name")) else {
        return portableSchemaFail("app.name")
    }
    if let description = app["description"], !(description is String) {
        return portableSchemaFail("app.description")
    }
    return nil
}

private func portableSchemaModel(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["model"], let model = value as? [String: Any] else {
        return portableSchemaFail("model")
    }
    guard portableOnlyKeys(model, ["id", "params"]) else {
        return portableSchemaFail("model")
    }
    guard portableModelText(portableTextAt(model, "id")) else {
        return portableSchemaFail("model.id")
    }
    if let paramsValue = model["params"] {
        guard let params = paramsValue as? [String: Any] else {
            return portableSchemaFail("model.params")
        }
        for (_, value) in params {
            if portableIsObject(value) || portableIsArray(value) || portableIsNull(value) {
                return portableSchemaFail("model.params")
            }
        }
    }
    return nil
}

private func portableSchemaTool(_ tool: [String: Any]) -> PortableConfig.Report? {
    guard portableOnlyKeys(tool, ["name", "description", "inputSchema", "approval"]) else {
        return portableSchemaFail("tools")
    }
    guard portableToolText(portableTextAt(tool, "name")) else {
        return portableSchemaFail("tools[].name")
    }
    if let description = tool["description"], !(description is String) {
        return portableSchemaFail("tools[].description")
    }
    if let inputSchema = tool["inputSchema"],
        !(portableIsObject(inputSchema) || portableIsArray(inputSchema)
            || portableIsBool(inputSchema)) {
        return portableSchemaFail("tools[].inputSchema")
    }
    if let approval = tool["approval"], !(approval is [String: Any]) {
        return portableSchemaFail("tools[].approval")
    }
    return nil
}

private func portableSchemaTools(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["tools"] else { return nil }
    guard let tools = value as? [Any] else { return portableSchemaFail("tools") }
    for item in tools {
        guard let tool = item as? [String: Any] else { return portableSchemaFail("tools") }
        if let report = portableSchemaTool(tool) { return report }
    }
    return nil
}

private func portableSchemaMcp(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["mcp_servers"] else { return nil }
    guard let servers = value as? [String: Any] else {
        return portableSchemaFail("mcp_servers")
    }
    for (_, serverValue) in servers {
        guard let server = serverValue as? [String: Any] else {
            return portableSchemaFail("mcp_servers")
        }
        guard portableOnlyKeys(server, ["ref", "transport"]) else {
            return portableSchemaFail("mcp_servers")
        }
        guard portableTokenText(portableTextAt(server, "ref")) else {
            return portableSchemaFail("mcp_servers[].ref")
        }
        if let transport = server["transport"],
            !portableEnumValue(transport, ["stdio", "http", "sse"]) {
            return portableSchemaFail("mcp_servers[].transport")
        }
    }
    return nil
}

private func portableSchemaPolicy(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["policy"] else { return nil }
    guard let policy = value as? [String: Any] else { return portableSchemaFail("policy") }
    guard portableOnlyKeys(policy, ["file"]) else { return portableSchemaFail("policy") }
    if let file = policy["file"], !(file is String) {
        return portableSchemaFail("policy.file")
    }
    return nil
}

private func portableSchemaObservability(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["observability"] else { return nil }
    guard let observability = value as? [String: Any] else {
        return portableSchemaFail("observability")
    }
    guard portableOnlyKeys(observability, ["log_level"]) else {
        return portableSchemaFail("observability")
    }
    if let level = observability["log_level"],
        !portableEnumValue(level, ["debug", "info", "warn", "error"]) {
        return portableSchemaFail("observability.log_level")
    }
    return nil
}

private func portableSchemaProfile(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["profile"] else { return nil }
    guard let profile = value as? [String: Any] else {
        return portableSchemaFail("profile")
    }
    guard portableOnlyKeys(profile, ["mode", "effort"]) else {
        return portableSchemaFail("profile")
    }
    if let mode = profile["mode"],
        !portableEnumValue(mode, ["neutral", "react", "reflexion"]) {
        return portableSchemaFail("profile.mode")
    }
    if let effort = profile["effort"],
        !portableEnumValue(effort, ["low", "medium", "high"]) {
        return portableSchemaFail("profile.effort")
    }
    return nil
}

private func portableSchemaExtensions(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["extensions"] else { return nil }
    guard let extensions = value as? [Any] else {
        return portableSchemaFail("extensions")
    }
    for item in extensions {
        guard let item = item as? [String: Any] else {
            return portableSchemaFail("extensions")
        }
        guard portableOnlyKeys(item, ["id", "required", "config"]) else {
            return portableSchemaFail("extensions")
        }
        guard portableIdText(portableTextAt(item, "id")) else {
            return portableSchemaFail("extensions[].id")
        }
        if let required = item["required"], !portableIsBool(required) {
            return portableSchemaFail("extensions[].required")
        }
    }
    return nil
}

private func portableSemanticsTools(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["tools"], let tools = value as? [Any] else { return nil }
    var names = Set<String>()
    for item in tools {
        guard let tool = item as? [String: Any] else { continue }
        let name = portableTextAt(tool, "name")
        if names.contains(name) {
            return portableSchemaFail("tools[].name")
        }
        names.insert(name)
    }
    return nil
}

private func portableSemanticsIdentity(_ root: [String: Any]) -> PortableConfig.Report? {
    guard let value = root["app"], let app = value as? [String: Any] else { return nil }
    if portableTextAt(app, "name") == portableTextAt(root, "localId") {
        return portableSemanticsFail("app.name")
    }
    return nil
}

private func portableSemanticsExtensions(
    _ root: [String: Any],
    _ known: PortableConfig.Known?
) -> PortableConfig.Report? {
    guard let value = root["extensions"], let extensions = value as? [Any] else {
        return nil
    }
    var identifiers = Set<String>()
    for item in extensions {
        guard let item = item as? [String: Any] else { continue }
        let identifier = portableTextAt(item, "id")
        if identifiers.contains(identifier) {
            return portableSemanticsFail("extensions[].id")
        }
        identifiers.insert(identifier)
        var required = true
        if let requiredValue = item["required"] {
            required = (requiredValue as? NSNumber)?.boolValue ?? true
        }
        if required, !(known?(identifier) ?? false) {
            return portableSemanticsFail("extensions[].id")
        }
    }
    return nil
}
