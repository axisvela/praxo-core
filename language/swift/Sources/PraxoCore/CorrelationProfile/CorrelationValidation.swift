import Foundation

struct CorrelationRefKey: Hashable {
    let source: String
    let type: String
    let id: String
    let version: String?
}

struct CorrelationLinkKey: Hashable {
    let type: String
    let target: CorrelationRefKey
}

extension CorrelationProfile {
    public static func invalid(_ detail: String) -> PraxoError {
        PraxoError(errorCodeInvalid, detail)
    }

    public static func conflict(_ detail: String) -> PraxoError {
        PraxoError(errorCodeConflict, detail)
    }

    static func strictBool(_ value: Any?) -> Bool? {
        if value == nil || value is NSNull { return nil }
        if type(of: value!) == Bool.self { return value as? Bool }
        guard let number = value as? NSNumber else { return nil }
        return String(cString: number.objCType) == "c" ? number.boolValue : nil
    }

    static func hasControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    static func matches(_ pattern: String, _ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(location: 0, length: text.utf16.count)
        return regex.firstMatch(in: text, options: [], range: range)?.range == range
    }

    public static func validID(_ value: Any?) throws -> String {
        guard let text = value as? String else {
            throw invalid("id must be a non-empty trimmed string")
        }
        if text.isEmpty || text != text.trimmingCharacters(in: .whitespacesAndNewlines) {
            throw invalid("id must be a non-empty trimmed string")
        }
        if text.unicodeScalars.count > maxIDLength || hasControl(text) {
            throw invalid("id exceeds length or contains control characters")
        }
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:-")
        if text.isEmpty || text.unicodeScalars.contains(where: { !allowed.contains(Character($0)) }) {
            throw invalid("id format rejected")
        }
        return text
    }

    static func validSessionID(_ value: Any?) throws -> String {
        guard let text = value as? String else { throw invalid("sessionId invalid") }
        if text.isEmpty || text.unicodeScalars.count > maxIDLength ||
            text != text.trimmingCharacters(in: .whitespacesAndNewlines) ||
            hasControl(text) {
            throw invalid("sessionId invalid")
        }
        return text
    }

    public static func validateRef(_ value: Any?, allowedTypes: [String]? = nil,
                                   untrusted: Bool = false) throws -> CorrelationRef {
        guard let object = value as? [String: Any] else {
            throw invalid("ref must be an object")
        }
        let allowedKeys: Set<String> = ["source", "type", "id", "version", "verified"]
        if object.keys.contains(where: { !allowedKeys.contains($0) }) {
            throw invalid("ref contains unknown fields")
        }
        guard let source = object["source"] as? String,
              matches("^[a-z0-9][a-z0-9._-]{0,63}$", source) else {
            throw invalid("ref source invalid")
        }
        guard let type = object["type"] as? String,
              refTypes.contains(type),
              matches("^[a-z][a-zA-Z0-9]{0,63}$", type) else {
            throw invalid("ref type not in frozen enum")
        }
        if let allowedTypes = allowedTypes, !allowedTypes.contains(type) {
            throw invalid("ref type not allowed for this field or edge")
        }
        guard let id = object["id"] as? String, !id.isEmpty,
              id == id.trimmingCharacters(in: .whitespacesAndNewlines),
              id.unicodeScalars.count <= maxRefIDLength,
              !hasControl(id) else {
            throw invalid("ref id invalid")
        }
        var version: String?
        if object.keys.contains("version") {
            guard let rawVersion = object["version"] as? String, !rawVersion.isEmpty,
                  rawVersion.unicodeScalars.count <= maxRefVersionLength,
                  !hasControl(rawVersion) else {
                throw invalid("ref version invalid")
            }
            version = rawVersion
        }
        var verified = false
        if object.keys.contains("verified") {
            guard let raw = strictBool(object["verified"]) else {
                throw invalid("ref verified must be a boolean")
            }
            verified = raw
        }
        return CorrelationRef(source: source, type: type, id: id,
                              version: version, verified: untrusted ? false : verified)
    }

    static func refKey(_ ref: CorrelationRef) -> CorrelationRefKey {
        CorrelationRefKey(source: ref.source, type: ref.type, id: ref.id, version: ref.version)
    }

    static func linkKey(_ link: CorrelationCausalLink) -> CorrelationLinkKey {
        CorrelationLinkKey(type: link.type, target: refKey(link.target))
    }

    public static func validateLink(_ value: Any?,
                                    untrusted: Bool = false) throws -> CorrelationCausalLink {
        guard let object = value as? [String: Any],
              Set(object.keys) == ["type", "target"] else {
            throw invalid("causal link must have exactly type and target")
        }
        guard let type = object["type"] as? String,
              let allowed = causalEdges[type] else {
            throw invalid("causal edge type not in frozen enum")
        }
        let target = try validateRef(object["target"], allowedTypes: allowed,
                                     untrusted: untrusted)
        return CorrelationCausalLink(type: type, target: target)
    }

    public static func validateJSON(_ value: Any?,
                                    untrusted: Bool = false) throws -> [String: Any] {
        guard let object = value as? [String: Any] else {
            throw invalid("snapshot must be an object")
        }
        let fields: Set<String> = [
            "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
            "sessionId", "scopeRef", "correlationRef", "sessionRef", "processRef",
            "checkpointRef", "domainRefs", "causalLinks",
        ]
        if object.keys.contains(where: { !fields.contains($0) }) {
            throw invalid("snapshot contains unknown fields")
        }
        var result: [String: Any] = [:]
        for key in ["runId", "rootRunId", "parentRunId", "actionId", "attemptId"] {
            if object.keys.contains(key) {
                result[key] = try validID(object[key])
            }
        }
        if object.keys.contains("sessionId") {
            result["sessionId"] = try validSessionID(object["sessionId"])
        }
        if let runId = result["runId"] as? String,
           let parentRunId = result["parentRunId"] as? String,
           runId == parentRunId {
            throw invalid("run cannot be its own parent")
        }
        let refFields: [(String, String)] = [
            ("scopeRef", "scope"), ("correlationRef", "correlation"),
            ("sessionRef", "session"), ("processRef", "process"),
            ("checkpointRef", "checkpoint"),
        ]
        for (key, type) in refFields where object.keys.contains(key) {
            if object[key] == nil || object[key] is NSNull {
                throw invalid("\(key) must be omitted when absent, not null")
            }
            result[key] = try validateRef(object[key], allowedTypes: [type],
                                          untrusted: untrusted).toJSON()
        }
        if object.keys.contains("domainRefs") {
            guard let raw = object["domainRefs"] as? [Any],
                  raw.count <= maxDomainRefs else {
                throw invalid("domainRefs exceeds limit")
            }
            var merged: [CorrelationRefKey: CorrelationRef] = [:]
            var order: [CorrelationRefKey] = []
            for item in raw {
                let ref = try validateRef(item, untrusted: untrusted)
                let key = refKey(ref)
                if merged[key] == nil {
                    merged[key] = ref
                    order.append(key)
                }
            }
            if !order.isEmpty {
                result["domainRefs"] = order.map { merged[$0]!.toJSON() as Any }
            }
        }
        if object.keys.contains("causalLinks") {
            guard let raw = object["causalLinks"] as? [Any],
                  raw.count <= maxCausalLinks else {
                throw invalid("causalLinks exceeds limit")
            }
            var merged: [CorrelationLinkKey: CorrelationCausalLink] = [:]
            var order: [CorrelationLinkKey] = []
            for item in raw {
                let link = try validateLink(item, untrusted: untrusted)
                let key = linkKey(link)
                if merged[key] == nil {
                    merged[key] = link
                    order.append(key)
                }
            }
            if !order.isEmpty {
                result["causalLinks"] = order.map { merged[$0]!.toJSON() as Any }
            }
        }
        if canonicalJSON(result).utf8.count > maxSnapshotBytes {
            throw invalid("snapshot exceeds byte budget")
        }
        return result
    }

    static func refFromValidated(_ value: Any?) throws -> CorrelationRef {
        try validateRef(value, allowedTypes: nil, untrusted: false)
    }

    public static func snapshotFromValidated(_ result: [String: Any]) -> CorrelationSnapshot {
        func string(_ key: String) -> String? { result[key] as? String }
        func ref(_ key: String) -> CorrelationRef? {
            (result[key] as? [String: Any]).flatMap { try? validateRef($0) }
        }
        let domain = (result["domainRefs"] as? [Any] ?? []).compactMap {
            ($0 as? [String: Any]).flatMap { try? validateRef($0) }
        }
        let links = (result["causalLinks"] as? [Any] ?? []).compactMap {
            ($0 as? [String: Any]).flatMap { try? validateLink($0) }
        }
        return CorrelationSnapshot(
            runId: string("runId"), rootRunId: string("rootRunId"),
            parentRunId: string("parentRunId"), actionId: string("actionId"),
            attemptId: string("attemptId"), sessionId: string("sessionId"),
            scopeRef: ref("scopeRef"), correlationRef: ref("correlationRef"),
            sessionRef: ref("sessionRef"), processRef: ref("processRef"),
            checkpointRef: ref("checkpointRef"),
            domainRefs: domain, causalLinks: links
        )
    }

    public static func projectRef(_ ref: CorrelationRef) -> [String: Any] {
        ref.toJSON(includeVerified: false)
    }

    public static func canonicalJSON(_ value: Any?) -> String {
        guard let value = value else { return "null" }
        if value is NSNull { return "null" }
        if type(of: value) == Bool.self, let bool = value as? Bool {
            return bool ? "true" : "false"
        }
        if let number = value as? NSNumber {
            if String(cString: number.objCType) == "c" {
                return number.boolValue ? "true" : "false"
            }
            let double = number.doubleValue
            if double.rounded() == double && abs(double) < 1e15 {
                return String(number.int64Value)
            }
            return String(double)
        }
        if let string = value as? String {
            return quoteJSON(string)
        }
        if let array = value as? [Any] {
            return "[" + array.map { canonicalJSON($0) }.joined(separator: ",") + "]"
        }
        if let object = value as? [String: Any] {
            let keys = object.keys.sorted()
            return "{" + keys.map {
                quoteJSON($0) + ":" + canonicalJSON(object[$0])
            }.joined(separator: ",") + "}"
        }
        return "null"
    }

    static func quoteJSON(_ text: String) -> String {
        var result = "\""
        let hex = Array("0123456789abcdef")
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: result += "\\\""
            case 0x5C: result += "\\\\"
            case 0x08: result += "\\b"
            case 0x0C: result += "\\f"
            case 0x0A: result += "\\n"
            case 0x0D: result += "\\r"
            case 0x09: result += "\\t"
            case 0..<0x20:
                let value = Int(scalar.value)
                result += "\\u00"
                result.append(hex[(value >> 4) & 0xF])
                result.append(hex[value & 0xF])
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        result += "\""
        return result
    }
}
