import Foundation

public enum Contract04Config {
    public static let supportedContract = "0.4.0"
    public static let legacyContract = "0.3.0"
    public static let maxPortableInt = 2147483647

    public static func validate(_ text: String,
                                hostAllowNoPolicy: Bool = false) -> [Contract04Diagnostic] {
        validate(Data(text.utf8), hostAllowNoPolicy: hostAllowNoPolicy)
    }

    public static func validate(_ data: Data,
                                hostAllowNoPolicy: Bool = false) -> [Contract04Diagnostic] {
        parse(data, hostAllowNoPolicy: hostAllowNoPolicy).diagnostics
    }

    public static func validateFile(
        _ path: String, hostAllowNoPolicy: Bool = false
    ) -> [Contract04Diagnostic] {
        guard let data = FileManager.default.contents(atPath: path) else {
            return [Contract04Diagnostic("parse", "CONFIG_JSON_INVALID",
                                         [], "configuration file could not be read")]
        }
        if data.count > Contract04Json.maxInputBytes {
            return [Contract04Diagnostic("parse", "CONFIG_JSON_TOO_LARGE",
                                         [], "configuration exceeds the input limit")]
        }
        return validate(data, hostAllowNoPolicy: hostAllowNoPolicy)
    }

    public static func parse(
        _ text: String, hostAllowNoPolicy: Bool = false
    ) -> Contract04ParseResult {
        parse(Data(text.utf8), hostAllowNoPolicy: hostAllowNoPolicy)
    }

    public static func parse(
        _ data: Data, hostAllowNoPolicy: Bool = false
    ) -> Contract04ParseResult {
        let document: [String: Any]
        do {
            document = try Contract04Json.parseDocument(data)
        } catch let error as Contract04JsonException {
            return Contract04ParseResult(
                document: nil,
                diagnostics: [Contract04Diagnostic("parse", error.code, [], error.message)]
            )
        } catch {
            return Contract04ParseResult(
                document: nil,
                diagnostics: [Contract04Diagnostic("parse", "CONFIG_JSON_INVALID", [],
                                                   "configuration is not valid JSON")]
            )
        }
        return Contract04ParseResult(
            document: document,
            diagnostics: validateDocument(document, hostAllowNoPolicy: hostAllowNoPolicy)
        )
    }

    public static func validateDocument(
        _ document: [String: Any], hostAllowNoPolicy: Bool = false
    ) -> [Contract04Diagnostic] {
        var out = Contract04ConfigSchema.schemaDiagnostics(document)
        out.append(contentsOf: semanticDiagnostics(document,
                                                   hostAllowNoPolicy: hostAllowNoPolicy))
        out.sort(by: compareDiagnostics)
        return out
    }

    public static func semanticDiagnostics(
        _ document: [String: Any], hostAllowNoPolicy: Bool = false
    ) -> [Contract04Diagnostic] {
        var out: [Contract04Diagnostic] = []
        func add(_ code: String, _ path: [String], _ message: String) {
            out.append(Contract04Diagnostic("semantics", code, path, message))
        }
        let version = document["contractVersion"] as? String
        if let version = version, Contract04ConfigSchema.isSemver(version),
           version != supportedContract {
            add("CONFIG_CONTRACT_UNSUPPORTED", ["contractVersion"],
                "execution contract must match the installed release")
        }
        let agent = mapping(document["agent"])
        let governance = mapping(agent["governance"])
        let policyValue = governance["policy"]
        if policyValue == nil {
            add("CONFIG_POLICY_REQUIRED", ["agent", "governance", "policy"],
                "policy must be explicitly configured or explicitly opted out")
        }
        let policy = mapping(policyValue)
        if (policy["mode"] as? String) == "none" && !hostAllowNoPolicy {
            add("CONFIG_POLICY_NOT_PERMITTED",
                ["agent", "governance", "policy", "mode"],
                "no-policy mode requires a trusted host opt-in")
        }
        if let binding = policy["binding"] as? String, !bindingSafe(binding) {
            add("CONFIG_BINDING_INVALID",
                ["agent", "governance", "policy", "binding"],
                "binding must be a stable identifier, not a URL or path")
        }
        var declaredTools = Set<String>()
        var duplicateTools = Set<String>()
        if let tools = agent["tools"] as? [Any] {
            for (index, item) in tools.enumerated() {
                let tool = mapping(item)
                if let name = tool["name"] as? String {
                    if !declaredTools.insert(name).inserted {
                        duplicateTools.insert(name)
                    }
                }
                if let binding = tool["binding"] as? String, !bindingSafe(binding) {
                    add("CONFIG_BINDING_INVALID",
                        ["agent", "tools", String(index), "binding"],
                        "binding must be a stable identifier, not a URL or path")
                }
            }
        }
        for _ in duplicateTools.sorted() {
            add("CONFIG_DUPLICATE_TOOL", ["agent", "tools"], "duplicate tool name")
        }
        let scope = mapping(governance["toolScope"])
        if (scope["mode"] as? String) == "named", let names = scope["names"] as? [Any] {
            for (index, item) in names.enumerated() {
                if let name = item as? String, !declaredTools.contains(name) {
                    add("CONFIG_SCOPE_UNKNOWN_TOOL",
                        ["agent", "governance", "toolScope", "names", String(index)],
                        "named scope references undeclared tool")
                }
            }
        }
        var declaredExtensions = Set<String>()
        var duplicateExtension = false
        if let extensions = document["extensions"] as? [Any] {
            for item in extensions {
                if let id = mapping(item)["id"] as? String {
                    if !declaredExtensions.insert(id).inserted { duplicateExtension = true }
                }
            }
        }
        if duplicateExtension {
            add("CONFIG_DUPLICATE_EXTENSION", ["extensions"], "duplicate extension id")
        }
        var declaredServers = Set<String>()
        var duplicateServer = false
        if let servers = document["mcpServers"] as? [Any] {
            for (index, item) in servers.enumerated() {
                let server = mapping(item)
                if let id = server["id"] as? String {
                    if !declaredServers.insert(id).inserted { duplicateServer = true }
                }
                if let binding = server["binding"] as? String,
                   !binding.isEmpty, !bindingSafe(binding) {
                    add("CONFIG_BINDING_INVALID",
                        ["mcpServers", String(index), "binding"],
                        "binding must be a stable identifier, not a URL or path")
                }
            }
        }
        if duplicateServer {
            add("CONFIG_DUPLICATE_MCP_SERVER", ["mcpServers"],
                "duplicate MCP server id")
        }
        return out
    }

    public static func compareDiagnostics(
        _ left: Contract04Diagnostic, _ right: Contract04Diagnostic
    ) -> Bool {
        let order: [String: Int] = ["parse": 0, "schema": 1, "semantics": 2,
                                    "binding": 3, "run": 4]
        let leftStage = order[left.stage] ?? 9
        let rightStage = order[right.stage] ?? 9
        if leftStage != rightStage { return leftStage < rightStage }
        let leftPath = left.path.joined(separator: ".")
        let rightPath = right.path.joined(separator: ".")
        if leftPath != rightPath { return leftPath < rightPath }
        return left.code < right.code
    }

    static func mapping(_ value: Any?) -> [String: Any] {
        if let object = value as? [String: Any] { return object }
        return [:]
    }

    static func bindingSafe(_ value: String) -> Bool {
        if value.isEmpty || value.hasPrefix(".") { return false }
        for token in ["://", "/", "\\", " ", "\t", "\n"] where value.contains(token) {
            return false
        }
        return true
    }
}
