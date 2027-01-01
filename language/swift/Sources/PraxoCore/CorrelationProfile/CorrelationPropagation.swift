import Foundation

extension CorrelationProfile {
    static func zeroHex(_ value: String) -> Bool {
        !value.isEmpty && value.unicodeScalars.allSatisfy { $0.value == 0x30 }
    }

    public static func parseTraceParent(_ value: Any?) throws -> CorrelationTraceParent {
        guard let text = value as? String, text.unicodeScalars.count <= 55 else {
            throw invalid("traceparent must be a string of at most 55 characters")
        }
        guard matches("^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$", text) else {
            throw invalid("traceparent must be strict lowercase version 00")
        }
        let parts = text.split(separator: "-")
        guard parts.count == 4 else {
            throw invalid("traceparent must be strict lowercase version 00")
        }
        let traceId = String(parts[1])
        let spanId = String(parts[2])
        let flags = String(parts[3])
        if zeroHex(traceId) {
            throw invalid("traceparent trace-id must not be all zero")
        }
        if zeroHex(spanId) {
            throw invalid("traceparent parent-id must not be all zero")
        }
        let flagValue = Int(flags, radix: 16) ?? 0
        return CorrelationTraceParent(version: "00", traceId: traceId, spanId: spanId,
                                      flags: flags, sampled: (flagValue & 1) == 1)
    }

    public static func formatTraceParent(traceId: Any?, spanId: Any?,
                                         flags: Any? = "01") throws -> String {
        guard let traceId = traceId as? String,
              matches("^[0-9a-f]{32}$", traceId), !zeroHex(traceId) else {
            throw invalid("trace-id must be 32 lowercase hex characters")
        }
        guard let spanId = spanId as? String,
              matches("^[0-9a-f]{16}$", spanId), !zeroHex(spanId) else {
            throw invalid("span-id must be 16 lowercase hex characters")
        }
        guard let flags = flags as? String, matches("^[0-9a-f]{2}$", flags) else {
            throw invalid("trace flags must be 2 lowercase hex characters")
        }
        let value = "00-\(traceId)-\(spanId)-\(flags)"
        _ = try parseTraceParent(value)
        return value
    }

    static func validTraceStateKey(_ key: String) -> Bool {
        matches("^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$", key)
    }

    static func validTraceStateValue(_ value: String) -> Bool {
        if value.isEmpty || value.hasPrefix(" ") || value.hasSuffix(" ") { return false }
        for scalar in value.unicodeScalars {
            let code = scalar.value
            let allowed = (code >= 0x20 && code <= 0x2B) ||
                (code >= 0x2D && code <= 0x3C) ||
                (code >= 0x3E && code <= 0x7E)
            if !allowed { return false }
        }
        return true
    }

    public static func parseTraceState(_ value: Any?) throws -> [CorrelationTraceStateMember] {
        if value == nil || value is NSNull { return [] }
        guard let text = value as? String else {
            throw invalid("tracestate must be a string")
        }
        if hasControl(text) {
            throw invalid("tracestate contains control characters")
        }
        if text.utf8.count > maxTraceStateBytes {
            throw invalid("tracestate exceeds byte limit")
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw invalid("tracestate must not be empty when present")
        }
        let members = text.components(separatedBy: ",")
        if members.count > maxTraceStateMembers {
            throw invalid("tracestate exceeds member limit")
        }
        var seen = Set<String>()
        var parsed: [CorrelationTraceStateMember] = []
        for member in members {
            let item = member.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let separator = item.firstIndex(of: "=") else {
                throw invalid("tracestate member missing '='")
            }
            let key = String(item[..<separator])
            let val = String(item[item.index(after: separator)...])
            guard validTraceStateKey(key) else { throw invalid("tracestate key invalid") }
            if seen.contains(key) { throw invalid("duplicate tracestate key") }
            guard validTraceStateValue(val) else { throw invalid("tracestate value invalid") }
            seen.insert(key)
            parsed.append(CorrelationTraceStateMember(key: key, value: val))
        }
        return parsed
    }

    static func formatTraceState(_ members: [CorrelationTraceStateMember]) throws -> String {
        if members.isEmpty { return "" }
        let value = members.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        _ = try parseTraceState(value)
        return value
    }

    public static func encodeObservation(traceId: Any? = nil, spanId: Any? = nil,
                                         flags: Any? = "01", tracestate: Any? = nil,
                                         traceparent: Any? = nil) throws -> [String: String] {
        var effectiveFlags: Any? = flags == nil ? "01" : flags
        var effectiveTraceId = traceId
        var effectiveSpanId = spanId
        if let traceparent = traceparent {
            let parsed = try parseTraceParent(traceparent)
            if traceId != nil || spanId != nil {
                throw invalid("provide traceparent or trace_id/span_id, not both")
            }
            effectiveTraceId = parsed.traceId
            effectiveSpanId = parsed.spanId
            effectiveFlags = parsed.flags
        }
        let header = try formatTraceParent(traceId: effectiveTraceId,
                                           spanId: effectiveSpanId,
                                           flags: effectiveFlags)
        var headers: [String: String] = ["traceparent": header]
        if let tracestate = tracestate {
            let parsed = try parseTraceState(tracestate)
            if !parsed.isEmpty {
                headers["tracestate"] = try formatTraceState(parsed)
            }
        }
        return headers
    }

    public static func decodeObservation(_ headers: Any?) throws -> CorrelationObservation {
        guard let object = headers as? [String: Any] else {
            throw invalid("headers must be an object")
        }
        var lowered: [String: String] = [:]
        for (key, raw) in object {
            guard let value = raw as? String else {
                throw invalid("header names and values must be strings")
            }
            if hasControl(value) {
                throw invalid("header value contains control characters")
            }
            lowered[key.lowercased()] = value
        }
        guard let rawTraceParent = lowered["traceparent"] else {
            throw invalid("traceparent header is required")
        }
        let parsed = try parseTraceParent(rawTraceParent)
        var normalizedState: String?
        if let rawState = lowered["tracestate"] {
            let state = try parseTraceState(rawState)
            let normalized = try formatTraceState(state)
            normalizedState = normalized.isEmpty ? nil : normalized
        }
        return CorrelationObservation(traceId: parsed.traceId, spanId: parsed.spanId,
                                      flags: parsed.flags, sampled: parsed.sampled,
                                      tracestate: normalizedState)
    }

    public static func encodeEnvelope(_ snapshot: CorrelationSnapshot) throws
        -> CorrelationEnvelope {
        let validated = try validateSnapshot(snapshot)
        guard let runId = validated.runId, let rootRunId = validated.rootRunId else {
            throw invalid("propagated snapshot requires runId and rootRunId")
        }
        if validated.domainRefs.count > maxWorkerEnvelopeDomainRefs {
            throw invalid("domainRefs exceeds propagation limit")
        }
        if validated.causalLinks.count > maxPropagationCausalLinks {
            throw invalid("causalLinks exceeds propagation limit")
        }
        func projected(_ ref: CorrelationRef?) -> CorrelationRef? {
            guard var ref = ref else { return nil }
            ref.verified = false
            return ref
        }
        var envelope = CorrelationEnvelope(
            kind: propagationKind, version: propagationVersion,
            runId: runId, rootRunId: rootRunId, sessionId: validated.sessionId,
            correlationRef: projected(validated.correlationRef),
            sessionRef: projected(validated.sessionRef),
            processRef: projected(validated.processRef),
            checkpointRef: projected(validated.checkpointRef),
            domainRefs: validated.domainRefs.map { ref -> CorrelationRef in
                var item = ref
                item.verified = false
                return item
            },
            causalLinks: validated.causalLinks.map { link -> CorrelationCausalLink in
                var target = link.target
                target.verified = false
                return CorrelationCausalLink(type: link.type, target: target)
            }
        )
        envelope.kind = propagationKind
        if canonicalJSON(envelope.toJSON()).utf8.count > maxEnvelopeBytes {
            throw invalid("envelope exceeds byte budget")
        }
        return envelope
    }

    public static func decodeEnvelope(_ value: Any?) throws -> CorrelationSnapshot {
        guard let object = value as? [String: Any] else {
            throw invalid("envelope must be an object")
        }
        let allowed: Set<String> = [
            "kind", "version", "runId", "rootRunId", "sessionId", "correlationRef",
            "sessionRef", "processRef", "checkpointRef", "domainRefs", "causalLinks",
        ]
        if object.keys.contains(where: { !allowed.contains($0) }) {
            throw invalid("envelope contains unknown fields")
        }
        guard (object["kind"] as? String) == propagationKind,
              (object["version"] as? String) == propagationVersion else {
            throw invalid("envelope kind or version mismatch")
        }
        if canonicalJSON(object).utf8.count > maxEnvelopeBytes {
            throw invalid("envelope exceeds byte budget")
        }
        guard object.keys.contains("runId"), object.keys.contains("rootRunId") else {
            throw invalid("envelope requires runId and rootRunId")
        }
        var snapshot: [String: Any] = [:]
        for key in ["runId", "rootRunId", "sessionId"] where object.keys.contains(key) {
            snapshot[key] = object[key]!
        }
        for key in ["correlationRef", "sessionRef", "processRef", "checkpointRef"]
            where object.keys.contains(key) {
            snapshot[key] = object[key]!
        }
        if object.keys.contains("domainRefs") {
            guard let raw = object["domainRefs"] as? [Any],
                  raw.count <= maxWorkerEnvelopeDomainRefs else {
                throw invalid("envelope domainRefs exceeds propagation limit")
            }
            snapshot["domainRefs"] = raw
        }
        if object.keys.contains("causalLinks") {
            guard let raw = object["causalLinks"] as? [Any],
                  raw.count <= maxPropagationCausalLinks else {
                throw invalid("envelope causalLinks exceeds propagation limit")
            }
            snapshot["causalLinks"] = raw
        }
        let validated = try validateJSON(snapshot, untrusted: true)
        return snapshotFromValidated(validated)
    }

    public static func encodeWorker(_ snapshot: CorrelationSnapshot) throws -> String {
        let envelope = try encodeEnvelope(snapshot)
        let encoded = canonicalJSON(envelope.toJSON())
        if encoded.utf8.count > maxEnvelopeBytes {
            throw invalid("worker envelope exceeds byte budget")
        }
        return encoded
    }

    public static func decodeWorker(_ payload: Any?) throws -> CorrelationSnapshot {
        let text: String
        if let string = payload as? String {
            text = string
        } else if let data = payload as? Data {
            guard let decoded = String(data: data, encoding: .utf8) else {
                throw invalid("worker payload is not valid JSON")
            }
            text = decoded
        } else {
            throw invalid("worker payload must be a JSON string")
        }
        if text.utf8.count > maxEnvelopeBytes {
            throw invalid("worker envelope exceeds byte budget")
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(
                with: Data(text.utf8), options: [.fragmentsAllowed]
            )
        } catch {
            throw invalid("worker payload is not valid JSON")
        }
        return try decodeEnvelope(parsed)
    }

    public static func encodeMCPMeta(_ snapshot: CorrelationSnapshot) throws -> [String: Any] {
        [mcpMetaKey: try encodeEnvelope(snapshot).toJSON()]
    }

    public static func decodeMCPMeta(_ meta: Any?) throws -> CorrelationSnapshot {
        guard let object = meta as? [String: Any] else {
            throw invalid("MCP _meta must be an object")
        }
        guard object.keys.contains(mcpMetaKey) else {
            throw invalid("MCP _meta missing correlation entry")
        }
        return try decodeEnvelope(object[mcpMetaKey])
    }

    static func projectUntrusted(_ ref: CorrelationRef) -> CorrelationRef {
        CorrelationRef(source: ref.source, type: ref.type, id: ref.id,
                       version: ref.version, verified: false)
    }

    public static func adoptContext(_ incoming: CorrelationSnapshot,
                                    localRunId: String,
                                    sessionId: String? = nil,
                                    hostScopeRef: CorrelationRef? = nil) throws
        -> CorrelationSnapshot {
        let validatedIncoming = try validateSnapshot(incoming, untrusted: true)
        guard let incomingRunId = validatedIncoming.runId else {
            throw invalid("propagated context has no runId")
        }
        let runId = try validID(localRunId)
        if runId == incomingRunId {
            throw invalid("adopted runId must differ from propagated runId")
        }
        var result = CorrelationSnapshot(runId: runId, rootRunId: runId)
        if let sessionId = sessionId {
            result.sessionId = sessionId
        } else if let incomingSession = validatedIncoming.sessionId {
            result.sessionId = incomingSession
        }
        result.correlationRef = validatedIncoming.correlationRef.map(projectUntrusted)
        result.sessionRef = validatedIncoming.sessionRef.map(projectUntrusted)
        result.processRef = validatedIncoming.processRef.map(projectUntrusted)
        result.checkpointRef = validatedIncoming.checkpointRef.map(projectUntrusted)
        if let hostScopeRef = hostScopeRef {
            result.scopeRef = try validateRef(hostScopeRef.toJSON(),
                                              allowedTypes: ["scope"], untrusted: false)
        }
        result.domainRefs = validatedIncoming.domainRefs
            .prefix(maxWorkerEnvelopeDomainRefs).map(projectUntrusted)
        var links = validatedIncoming.causalLinks.map { link -> CorrelationCausalLink in
            CorrelationCausalLink(type: link.type,
                                  target: projectUntrusted(link.target))
        }
        let newLink = CorrelationCausalLink(
            type: "links-run",
            target: CorrelationRef(source: "praxo-core", type: "run",
                                   id: incomingRunId, version: nil, verified: false)
        )
        if !links.contains(where: { linkKey($0) == linkKey(newLink) }) {
            links.append(newLink)
        }
        if !links.isEmpty {
            if links.count > maxCausalLinks {
                throw invalid("adopted causalLinks exceed snapshot limit")
            }
            result.causalLinks = links
        }
        return try validateSnapshot(result)
    }

    public static func adoptWorkerContext(payload: Any?, localRunId: String,
                                          sessionId: String? = nil,
                                          hostScopeRef: CorrelationRef? = nil) throws
        -> CorrelationSnapshot {
        try adoptContext(try decodeWorker(payload), localRunId: localRunId,
                         sessionId: sessionId, hostScopeRef: hostScopeRef)
    }

    public static func adoptMCPContext(meta: Any?, localRunId: String,
                                       sessionId: String? = nil,
                                       hostScopeRef: CorrelationRef? = nil) throws
        -> CorrelationSnapshot {
        try adoptContext(try decodeMCPMeta(meta), localRunId: localRunId,
                         sessionId: sessionId, hostScopeRef: hostScopeRef)
    }
}
