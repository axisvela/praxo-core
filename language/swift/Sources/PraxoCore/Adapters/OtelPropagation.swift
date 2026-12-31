import Foundation

public struct InvalidTraceParentError: Error, CustomStringConvertible {
    public let code: String
    public let message: String

    public init(_ message: String = "otel: invalid traceparent") {
        self.code = "AGENT_CORRELATION_INVALID"
        self.message = message
    }

    public var description: String { message }
}

private func propagationHasControl(_ value: String) -> Bool {
    value.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
}

public func parseTraceParent(_ value: String) throws -> TraceContext {
    do {
        let parsed = try CorrelationProfile.parseTraceParent(value)
        return TraceContext(traceID: parsed.traceId, spanID: parsed.spanId,
                            flags: parsed.flags, tracestate: "")
    } catch {
        throw InvalidTraceParentError()
    }
}

public func formatTraceParent(traceID: String, spanID: String,
                              flags: String = "01") throws -> String {
    let selected = flags.isEmpty ? "01" : flags
    do {
        return try CorrelationProfile.formatTraceParent(
            traceId: traceID, spanId: spanID, flags: selected)
    } catch {
        throw InvalidTraceParentError()
    }
}

public func parseTraceState(_ value: String) throws -> String {
    if value.isEmpty || value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw InvalidTraceParentError()
    }
    do {
        let members = try CorrelationProfile.parseTraceState(value)
        return members.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
    } catch {
        throw InvalidTraceParentError()
    }
}

public final class W3CPropagator {
    public init() {}

    public func inject(_ context: TraceContext? = nil) -> [String: String] {
        guard let active = context ?? currentTraceContext() else { return [:] }
        guard let parent = try? formatTraceParent(
            traceID: active.traceID, spanID: active.spanID, flags: active.flags) else {
            return [:]
        }
        var headers = ["traceparent": parent]
        if !active.tracestate.isEmpty,
           let state = try? parseTraceState(active.tracestate) {
            headers["tracestate"] = state
        }
        return headers
    }

    public func extract(_ headers: [String: Any],
                        context: TraceContext? = nil) throws -> TraceContext? {
        var lowered: [String: String] = [:]
        for (key, raw) in headers {
            guard let value = raw as? String else {
                throw InvalidTraceParentError()
            }
            if propagationHasControl(value) {
                throw InvalidTraceParentError()
            }
            lowered[key.lowercased()] = value
        }
        guard let rawTraceParent = lowered["traceparent"] else {
            return context
        }
        let parsed = try parseTraceParent(rawTraceParent)
        var traceState = ""
        if let rawTraceState = lowered["tracestate"] {
            traceState = try parseTraceState(rawTraceState)
        }
        return TraceContext(traceID: parsed.traceID, spanID: parsed.spanID,
                            flags: parsed.flags, tracestate: traceState)
    }

    public func withContext<T>(_ headers: [String: Any],
                               _ body: () throws -> T) throws -> T {
        let context = try extract(headers)
        return try withTraceContext(context, body)
    }

    public func use<T>(_ headers: [String: Any],
                       _ body: () throws -> T) throws -> T {
        try withContext(headers, body)
    }
}

public func newW3CPropagator() -> W3CPropagator {
    W3CPropagator()
}

public typealias Propagator = W3CPropagator
