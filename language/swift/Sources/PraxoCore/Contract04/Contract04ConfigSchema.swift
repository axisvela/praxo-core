import Foundation

public enum Contract04ConfigSchema {
    public static let maxPortableInt = 2147483647
    private static let semver = "^[0-9]+\\.[0-9]+\\.[0-9]+$"
    private static let mcpId = "^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)*\\.v[0-9]+$"
    private static let extensionId = "^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$"
    private static let envName = "^[A-Za-z_][A-Za-z0-9_]*$"
    private static let requirement = "^[a-z0-9][a-z0-9.-]*$"

    static func isSemver(_ value: String) -> Bool {
        matches(value, semver)
    }

    static func matches(_ value: String, _ pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }

    public static func isPortableInt(_ value: Any?, min: Int = 0) -> Bool {
        guard let int = Contract04Json.intValue(value) else { return false }
        return int >= min && int <= maxPortableInt
    }

    public static func schemaDiagnostics(
        _ document: [String: Any]
    ) -> [Contract04Diagnostic] {
        var out: [Contract04Diagnostic] = []
        func add(_ path: [String], _ message: String) {
            out.append(Contract04Diagnostic("schema", "CONFIG_SCHEMA_INVALID", path, message))
        }
        checkKeys(document, allowed: ["apiVersion", "contractVersion", "agent",
                                      "extensions", "mcpServers"],
                  required: ["apiVersion", "contractVersion", "agent"],
                  path: [], add: add)
        if (document["apiVersion"] as? String) != "praxo.config/v1" {
            add(["apiVersion"], "unsupported apiVersion")
        }
        if let contract = document["contractVersion"] as? String {
            if !isSemver(contract) {
                add(["contractVersion"], "contractVersion must be a semantic version string")
            }
        } else {
            add(["contractVersion"], "contractVersion must be a semantic version string")
        }
        if let agent = document["agent"] { checkAgent(agent, add) }
        if let extensions = document["extensions"] { checkExtensions(extensions, add) }
        if let servers = document["mcpServers"] { checkMcpServers(servers, add) }
        return out
    }

    private static func checkKeys(_ object: [String: Any], allowed: [String],
                                  required: [String], path: [String],
                                  add: ([String], String) -> Void) {
        let allowedSet = Set(allowed)
        for key in required where object[key] == nil {
            add(path + [key], "required field is missing")
        }
        for key in object.keys where !allowedSet.contains(key) {
            add(path + [key], "unknown field")
        }
    }

    private static func checkAgent(_ value: Any, _ add: ([String], String) -> Void) {
        guard let agent = value as? [String: Any] else {
            add(["agent"], "agent must be an object")
            return
        }
        checkKeys(agent, allowed: ["model", "governance", "tools", "limits", "requirements"],
                  required: ["model", "governance"], path: ["agent"], add: add)
        if let model = agent["model"] { checkModel(model, add) }
        if let governance = agent["governance"] { checkGovernance(governance, add) }
        if let tools = agent["tools"] { checkTools(tools, add) }
        if let limits = agent["limits"] { checkLimits(limits, add) }
        if let requirements = agent["requirements"] { checkRequirements(requirements, add) }
    }

    private static func checkModel(_ value: Any, _ add: ([String], String) -> Void) {
        let path = ["agent", "model"]
        guard let model = value as? [String: Any] else {
            add(path, "model must be an object")
            return
        }
        checkKeys(model, allowed: ["adapter", "model", "baseUrl", "credentials", "timeoutMs"],
                  required: ["adapter", "model"], path: path, add: add)
        for field in ["adapter", "model"] {
            if !nonEmpty(model[field]) {
                add(path + [field], "\(field) must be a non-empty string")
            }
        }
        if let baseValue = model["baseUrl"] {
            var valid = false
            if let base = baseValue as? String,
               base.hasPrefix("http://") || base.hasPrefix("https://") {
                valid = !containsWhitespaceOrControl(base)
                if valid, let url = URL(string: base), let host = url.host, !host.isEmpty {
                    valid = true
                } else {
                    valid = false
                }
            }
            if !valid { add(path + ["baseUrl"], "baseUrl must be an HTTP(S) URI") }
        }
        if let credentials = model["credentials"] {
            checkCredentials(credentials, path + ["credentials"], add)
        }
        if model["timeoutMs"] != nil && !isPortableInt(model["timeoutMs"], min: 1) {
            add(path + ["timeoutMs"], "timeoutMs is outside the portable range")
        }
    }

    private static func checkCredentials(_ value: Any, _ path: [String],
                                         _ add: ([String], String) -> Void) {
        guard let credentials = value as? [String: Any] else {
            add(path, "credentials must be an object")
            return
        }
        checkKeys(credentials, allowed: ["apiKeyEnv"], required: ["apiKeyEnv"],
                  path: path, add: add)
        if let env = credentials["apiKeyEnv"] as? String, matches(env, envName) {
            return
        }
        add(path + ["apiKeyEnv"], "apiKeyEnv must be an environment variable name")
    }

    private static func checkGovernance(_ value: Any, _ add: ([String], String) -> Void) {
        let path = ["agent", "governance"]
        guard let governance = value as? [String: Any] else {
            add(path, "governance must be an object")
            return
        }
        checkKeys(governance, allowed: ["policy", "toolScope"], required: ["toolScope"],
                  path: path, add: add)
        if let policy = governance["policy"] {
            checkPolicy(policy, path + ["policy"], add)
        }
        if let scope = governance["toolScope"] {
            checkToolScope(scope, path + ["toolScope"], add)
        }
    }

    private static func checkPolicy(_ value: Any, _ path: [String],
                                    _ add: ([String], String) -> Void) {
        guard let policy = value as? [String: Any] else {
            add(path, "policy must be an object")
            return
        }
        checkKeys(policy, allowed: ["mode", "binding"], required: ["mode"],
                  path: path, add: add)
        let mode = policy["mode"] as? String
        if mode != "required" && mode != "none" {
            add(path + ["mode"], "unsupported policy mode")
        }
        if policy["binding"] != nil && !nonEmpty(policy["binding"]) {
            add(path + ["binding"], "binding must be a non-empty string")
        }
        if mode == "required" {
            if policy["binding"] == nil {
                add(path + ["binding"], "required policy needs a binding")
            }
        } else if mode == "none" && policy["binding"] != nil {
            add(path + ["binding"], "binding is not permitted for this policy mode")
        }
    }

    private static func checkToolScope(_ value: Any, _ path: [String],
                                       _ add: ([String], String) -> Void) {
        guard let scope = value as? [String: Any] else {
            add(path, "toolScope must be an object")
            return
        }
        checkKeys(scope, allowed: ["mode", "names"], required: ["mode"],
                  path: path, add: add)
        let mode = scope["mode"] as? String
        if mode != "none" && mode != "named" && mode != "all-registered" {
            add(path + ["mode"], "unsupported tool scope mode")
        }
        if let namesValue = scope["names"] {
            let names = namesValue as? [Any]
            let valid = names != nil && !(names!.isEmpty) && uniqueStrings(names!) &&
                names!.allSatisfy { nonEmpty($0) }
            if !valid {
                add(path + ["names"], "names must be a non-empty unique string array")
            }
        }
        if mode == "named" {
            if scope["names"] == nil {
                add(path + ["names"], "named scope requires names")
            }
        } else if scope["names"] != nil {
            add(path + ["names"], "names are not permitted for this scope mode")
        }
    }

    private static func checkTools(_ value: Any, _ add: ([String], String) -> Void) {
        let path = ["agent", "tools"]
        guard let tools = value as? [Any] else {
            add(path, "tools must be an array")
            return
        }
        for (index, item) in tools.enumerated() {
            let entryPath = path + [String(index)]
            guard let tool = item as? [String: Any] else {
                add(entryPath, "tool entry must be an object")
                continue
            }
            checkKeys(tool, allowed: ["name", "binding"], required: ["name", "binding"],
                      path: entryPath, add: add)
            for field in ["name", "binding"] where !nonEmpty(tool[field]) {
                add(entryPath + [field], "\(field) must be a non-empty string")
            }
        }
    }

    private static func checkLimits(_ value: Any, _ add: ([String], String) -> Void) {
        let path = ["agent", "limits"]
        guard let limits = value as? [String: Any] else {
            add(path, "limits must be an object")
            return
        }
        checkKeys(limits, allowed: ["maxSteps"], required: [], path: path, add: add)
        if limits["maxSteps"] != nil && !isPortableInt(limits["maxSteps"], min: 1) {
            add(path + ["maxSteps"], "maxSteps is outside the portable range")
        }
    }

    private static func checkRequirements(_ value: Any, _ add: ([String], String) -> Void) {
        let path = ["agent", "requirements"]
        guard let requirements = value as? [Any] else {
            add(path, "requirements must be an array")
            return
        }
        if !uniqueStrings(requirements) {
            add(path, "requirements must be unique")
        }
        for (index, item) in requirements.enumerated() {
            if !(item is String) || !matches(item as! String, requirement) {
                add(path + [String(index)], "invalid capability identifier")
            }
        }
    }

    private static func checkExtensions(_ value: Any, _ add: ([String], String) -> Void) {
        let path = ["extensions"]
        guard let extensions = value as? [Any] else {
            add(path, "extensions must be an array")
            return
        }
        for (index, item) in extensions.enumerated() {
            let entryPath = path + [String(index)]
            guard let ext = item as? [String: Any] else {
                add(entryPath, "extension entry must be an object")
                continue
            }
            checkKeys(ext, allowed: ["id", "required", "config"], required: ["id"],
                      path: entryPath, add: add)
            if let id = ext["id"] as? String, matches(id, extensionId) {
            } else {
                add(entryPath + ["id"], "extension id must be a versioned stable identifier")
            }
            if ext["required"] != nil && Contract04Json.boolValue(ext["required"]) == nil {
                add(entryPath + ["required"], "required must be a boolean")
            }
            if ext["config"] != nil && !(ext["config"] is [String: Any]) {
                add(entryPath + ["config"], "extension config must be a JSON object")
            }
        }
    }

    private static func checkMcpServers(_ value: Any, _ add: ([String], String) -> Void) {
        let path = ["mcpServers"]
        guard let servers = value as? [Any] else {
            add(path, "mcpServers must be an array")
            return
        }
        let allowedCapabilities: Set<String> = ["tools.list", "tools.call", "tools.read"]
        for (index, item) in servers.enumerated() {
            let entryPath = path + [String(index)]
            guard let server = item as? [String: Any] else {
                add(entryPath, "MCP server entry must be an object")
                continue
            }
            checkKeys(server, allowed: ["id", "transport", "required", "capabilities", "binding"],
                      required: ["id", "transport", "binding"],
                      path: entryPath, add: add)
            if let id = server["id"] as? String, matches(id, mcpId) {
            } else {
                add(entryPath + ["id"], "invalid MCP server id")
            }
            if (server["transport"] as? String) != "host-bound" {
                add(entryPath + ["transport"], "transport must be host-bound")
            }
            if server["required"] != nil && Contract04Json.boolValue(server["required"]) == nil {
                add(entryPath + ["required"], "required must be a boolean")
            }
            if !nonEmpty(server["binding"]) {
                add(entryPath + ["binding"], "binding must be a non-empty string")
            }
            if server["capabilities"] != nil {
                let caps = server["capabilities"] as? [Any]
                let valid = caps != nil && uniqueStrings(caps!) &&
                    caps!.allSatisfy { ($0 as? String).map(allowedCapabilities.contains) ?? false }
                if !valid {
                    add(entryPath + ["capabilities"],
                        "unsupported or duplicate MCP capability")
                }
            }
        }
    }

    private static func nonEmpty(_ value: Any?) -> Bool {
        if let text = value as? String { return !text.isEmpty }
        return false
    }

    private static func uniqueStrings(_ items: [Any]) -> Bool {
        var seen = Set<String>()
        for item in items {
            guard let text = item as? String, seen.insert(text).inserted else {
                return false
            }
        }
        return true
    }

    private static func containsWhitespaceOrControl(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            if scalar.value <= 0x1F || CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return true
            }
        }
        return false
    }
}
