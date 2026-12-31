import Foundation

public final class LifecycleOptions {
    public var mode: String
    public var includeCorrelationIds: Bool
    public var links: ((LifecycleEvent) -> [TraceContext])?
    public var endpoint: String
    public var metricsEndpoint: String
    public var serviceName: String
    public var transport: OtelTransport
    public var timeoutMs: Int
    public var deduplicateLegacyEvents: Bool

    public init(
        mode: String = LifecycleProfile.lifecycleV1,
        includeCorrelationIds: Bool = false,
        links: ((LifecycleEvent) -> [TraceContext])? = nil,
        endpoint: String = "http://127.0.0.1:4318/v1/traces",
        metricsEndpoint: String = "http://127.0.0.1:4318/v1/metrics",
        serviceName: String = "praxo-core",
        transport: OtelTransport = URLSessionOtelTransport(),
        timeoutMs: Int = 30000,
        deduplicateLegacyEvents: Bool = true
    ) {
        self.mode = mode
        self.includeCorrelationIds = includeCorrelationIds
        self.links = links
        self.endpoint = endpoint
        self.metricsEndpoint = metricsEndpoint
        self.serviceName = serviceName
        self.transport = transport
        self.timeoutMs = timeoutMs
        self.deduplicateLegacyEvents = deduplicateLegacyEvents
    }
}

private struct LifecycleSpanKey: Hashable {
    let kind: String
    let runID: String
    let actionID: String
    let attemptID: String
}

private final class ActiveLifecycleSpan {
    var span: [String: Any]
    let startedAt: Date
    let event: LifecycleEvent

    init(span: [String: Any], startedAt: Date, event: LifecycleEvent) {
        self.span = span
        self.startedAt = startedAt
        self.event = event
    }
}

public final class Lifecycle: LifecycleObserver, EventSink {
    public let options: LifecycleOptions
    private var active: [LifecycleSpanKey: ActiveLifecycleSpan] = [:]
    private var completed: [[String: Any]] = []
    private var pendingSpans: [[String: Any]] = []
    private var recorded: [[String: Any]] = []
    private var pendingMetrics: [[String: Any]] = []
    private var seenLegacy = Set<String>()
    private var legacySink: OtelSink?

    public init(_ options: LifecycleOptions = LifecycleOptions()) throws {
        if options.mode != LifecycleProfile.lifecycleV1 {
            throw PraxoError("OTEL_MODE", "otel: lifecycle mode must be lifecycle-v1")
        }
        if options.serviceName.isEmpty {
            options.serviceName = "praxo-core"
        }
        self.options = options
    }

    public var spans: [[String: Any]] { completed }
    public var metrics: [[String: Any]] { recorded }
    public var activeCount: Int { active.count }
    public func completedSpans() -> [[String: Any]] { completed }
    public func metricPoints() -> [[String: Any]] { recorded }

    public func observeLifecycle(_ event: LifecycleEvent) {
        switch event.phase {
        case .start: start(event)
        case .end: end(event)
        }
    }

    public func emit(_ event: Event) {
        let dataText = (try? Json.stringify(event.data ?? [:])) ?? "{}"
        let key = [event.sessionID, event.runID ?? "", event.type, dataText]
            .joined(separator: "|")
        if seenLegacy.contains(key) { return }
        seenLegacy.insert(key)
        if options.deduplicateLegacyEvents &&
            ["run.started", "run.completed", "run.failed", "tool.call"].contains(event.type) {
            return
        }
        if legacySink == nil {
            legacySink = OtelSink(
                endpoint: options.endpoint,
                serviceName: options.serviceName,
                allowedDataKeys: [],
                includeCorrelationIds: options.includeCorrelationIds,
                transport: options.transport
            )
        }
        if let sink = legacySink,
           let request = try? sink.buildRequest(event),
           let span = OtelLifecyclePayload.extractLegacySpan(request.body) {
            pendingSpans.append(span)
        }
    }

    private func key(_ event: LifecycleEvent) -> LifecycleSpanKey {
        var actionID = event.actionID
        var attemptID = event.attemptID
        if event.kind == .run {
            actionID = ""
            attemptID = ""
        }
        if event.kind == .modelAction || event.kind == .toolAction {
            attemptID = ""
        }
        return LifecycleSpanKey(kind: event.kind.rawValue, runID: event.runID,
                                actionID: actionID, attemptID: attemptID)
    }

    private func parent(_ key: LifecycleSpanKey,
                        _ event: LifecycleEvent) -> [String: Any]? {
        var candidates: [LifecycleSpanKey] = []
        switch event.kind {
        case .modelAttempt:
            candidates = [LifecycleSpanKey(kind: LifecycleKind.modelAction.rawValue,
                                           runID: key.runID, actionID: key.actionID,
                                           attemptID: "")]
        case .toolAttempt:
            candidates = [LifecycleSpanKey(kind: LifecycleKind.toolAction.rawValue,
                                           runID: key.runID, actionID: key.actionID,
                                           attemptID: "")]
        case .policy:
            candidates = [
                LifecycleSpanKey(kind: LifecycleKind.modelAction.rawValue,
                                 runID: key.runID, actionID: key.actionID, attemptID: ""),
                LifecycleSpanKey(kind: LifecycleKind.toolAction.rawValue,
                                 runID: key.runID, actionID: key.actionID, attemptID: ""),
                LifecycleSpanKey(kind: LifecycleKind.run.rawValue,
                                 runID: key.runID, actionID: "", attemptID: ""),
            ]
        case .modelAction, .toolAction:
            candidates = [LifecycleSpanKey(kind: LifecycleKind.run.rawValue,
                                           runID: key.runID, actionID: "",
                                           attemptID: "")]
        case .run:
            break
        }
        for candidate in candidates {
            if let current = active[candidate],
               let traceID = current.span["traceId"] as? String,
               let spanID = current.span["spanId"] as? String,
               OtelLifecyclePayload.validSpanContext(traceID, spanID) {
                return current.span
            }
        }
        return nil
    }

    private func start(_ event: LifecycleEvent) {
        let key = self.key(event)
        let parentSpan = parent(key, event)
        var traceID = ""
        var parentSpanID = ""
        var traceState = ""
        if let parentSpan = parentSpan {
            traceID = (parentSpan["traceId"] as? String) ?? ""
            parentSpanID = (parentSpan["spanId"] as? String) ?? ""
            traceState = (parentSpan["traceState"] as? String) ?? ""
        } else if event.kind == .run, let incoming = currentTraceContext(),
                  OtelLifecyclePayload.validSpanContext(incoming.traceID, incoming.spanID) {
            traceID = incoming.traceID
            parentSpanID = incoming.spanID
            traceState = incoming.tracestate
        }
        if traceID.isEmpty {
            traceID = OtelLifecyclePayload.newTraceID()
        }
        let spanID = OtelLifecyclePayload.newSpanID()
        let stamp = String(OtelLifecyclePayload.unixNanos(event.at))
        var span: [String: Any] = [
            "traceId": traceID,
            "spanId": spanID,
            "name": LifecycleProfile.spanNames[event.kind.rawValue] ?? "execution.unknown",
            "kind": 1,
            "startTimeUnixNano": stamp,
            "endTimeUnixNano": stamp,
            "attributes": OtelLifecyclePayload.lifecycleAttributes(
                event, options.includeCorrelationIds),
        ]
        if !parentSpanID.isEmpty { span["parentSpanId"] = parentSpanID }
        if !traceState.isEmpty { span["traceState"] = traceState }
        if let callback = options.links {
            let links = OtelLifecyclePayload.normalizeLinks(callback(event))
            if !links.isEmpty { span["links"] = links }
        }
        active[key] = ActiveLifecycleSpan(span: span, startedAt: event.at, event: event)
    }

    private func end(_ event: LifecycleEvent) {
        let key = self.key(event)
        guard let current = active.removeValue(forKey: key) else { return }
        let startNanos = Int64((current.span["startTimeUnixNano"] as? String) ?? "0") ?? 0
        let endNanos = max(startNanos, OtelLifecyclePayload.unixNanos(event.at))
        current.span["endTimeUnixNano"] = String(endNanos)
        var attributes = (current.span["attributes"] as? [[String: Any]]) ?? []
        attributes.append(OtelLifecyclePayload.attribute(
            "praxo.outcome", event.outcome?.rawValue ?? ""))
        if let error = event.error {
            attributes.append(OtelLifecyclePayload.attribute("praxo.error.code", error.code))
            attributes.append(OtelLifecyclePayload.attribute("praxo.error.category", error.category))
            attributes.append(OtelLifecyclePayload.attribute("praxo.error.operation", error.operation))
        }
        current.span["attributes"] = attributes
        current.span["status"] = OtelLifecyclePayload.status(event)
        completed.append(current.span)
        pendingSpans.append(current.span)
        recordMetrics(current, event, String(endNanos))
    }

    private func recordMetrics(_ current: ActiveLifecycleSpan, _ event: LifecycleEvent,
                               _ timeUnixNano: String) {
        if event.kind == .run {
            let elapsed = max(0, event.at.timeIntervalSince(current.startedAt))
            var labels: [String: String] = ["outcome": event.outcome?.rawValue ?? ""]
            if let error = event.error {
                labels["code"] = error.code
                labels["category"] = error.category
                labels["operation"] = error.operation
            }
            guard let bounded = try? OtelLifecyclePayload.boundedLabels(labels) else { return }
            addMetric(name: "praxo.execution.runs", kind: "sum", labels: bounded,
                      value: 1, unit: "{run}", timeUnixNano: timeUnixNano)
            addMetric(name: "praxo.execution.run.duration", kind: "histogram",
                      labels: bounded, value: elapsed, unit: "s",
                      timeUnixNano: timeUnixNano)
            return
        }
        if event.kind == .modelAttempt || event.kind == .toolAttempt {
            let labels = ["kind": event.kind.rawValue,
                          "outcome": event.outcome?.rawValue ?? ""]
            guard let bounded = try? OtelLifecyclePayload.boundedLabels(labels) else { return }
            addMetric(name: "praxo.execution.attempts", kind: "sum",
                      labels: bounded, value: 1, unit: "{attempt}",
                      timeUnixNano: timeUnixNano)
        }
    }

    private func addMetric(name: String, kind: String, labels: [String: String],
                           value: Any, unit: String, timeUnixNano: String) {
        let point: [String: Any] = [
            "name": name, "kind": kind, "labels": labels,
            "value": value, "unit": unit, "timeUnixNano": timeUnixNano,
        ]
        recorded.append(point)
        pendingMetrics.append(point)
    }

    public func flush() throws {
        if !pendingSpans.isEmpty {
            let spans = pendingSpans
            try postJson(options.endpoint,
                         OtelLifecyclePayload.tracesPayload(
                            serviceName: options.serviceName, spans: spans))
            pendingSpans.removeAll()
        }
        if !pendingMetrics.isEmpty {
            let metrics = pendingMetrics
            try postJson(options.metricsEndpoint,
                         OtelLifecyclePayload.metricsPayload(
                            serviceName: options.serviceName, points: metrics))
            pendingMetrics.removeAll()
        }
    }

    public func export() throws {
        try flush()
    }

    public func tracesPayload() -> [String: Any] {
        let spans = pendingSpans.isEmpty ? completed : pendingSpans
        return OtelLifecyclePayload.tracesPayload(
            serviceName: options.serviceName, spans: spans)
    }

    public func metricsPayload() -> [String: Any] {
        let points = pendingMetrics.isEmpty ? recorded : pendingMetrics
        return OtelLifecyclePayload.metricsPayload(
            serviceName: options.serviceName, points: points)
    }

    private func postJson(_ endpoint: String, _ payload: [String: Any]) throws {
        let target = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            throw PraxoError("OTEL_URL", "otel: endpoint is required")
        }
        let body = try Json.stringify(payload)
        let request = OtelHTTPRequest(
            method: "POST", url: target,
            headers: ["content-type": "application/json"], body: body)
        let response = try options.transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let bounded = response.body.count > 512
                ? String(response.body.prefix(512)) : response.body
            throw PraxoError(
                "OTEL_HTTP",
                "otel: HTTP \(response.statusCode): \(bounded.trimmingCharacters(in: .whitespacesAndNewlines))"
            )
        }
    }
}

public typealias OtelLifecycle = Lifecycle
