import Foundation

enum OtelLifecyclePayload {
    static let allowedMetricLabels: Set<String> = [
        "outcome", "code", "category", "operation", "kind",
    ]

    static func unixNanos(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970 * 1_000_000_000)
    }

    static func newTraceID() -> String {
        while true {
            let value = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            if value.contains(where: { $0 != "0" }) { return value }
        }
    }

    static func newSpanID() -> String {
        while true {
            let value = String(UUID().uuidString
                .replacingOccurrences(of: "-", with: "")
                .lowercased().prefix(16))
            if value.contains(where: { $0 != "0" }) { return value }
        }
    }

    static func validSpanContext(_ traceID: String, _ spanID: String) -> Bool {
        let trace = traceID.utf8.count == 32 &&
            traceID.unicodeScalars.allSatisfy {
                ($0.value >= 48 && $0.value <= 57) ||
                ($0.value >= 97 && $0.value <= 102)
            } && traceID.contains(where: { $0 != "0" })
        let span = spanID.utf8.count == 16 &&
            spanID.unicodeScalars.allSatisfy {
                ($0.value >= 48 && $0.value <= 57) ||
                ($0.value >= 97 && $0.value <= 102)
            } && spanID.contains(where: { $0 != "0" })
        return trace && span
    }

    static func attribute(_ key: String, _ value: String) -> [String: Any] {
        ["key": key, "value": ["stringValue": value]]
    }

    static func lifecycleAttributes(_ event: LifecycleEvent,
                                    _ includeCorrelation: Bool) -> [[String: Any]] {
        var attributes: [[String: Any]] = [
            attribute("praxo.lifecycle.kind", event.kind.rawValue),
            attribute("praxo.lifecycle.mode", LifecycleProfile.lifecycleV1),
        ]
        if includeCorrelation {
            let fields: [(String, String)] = [
                ("praxo.session.id", event.sessionID),
                ("praxo.run.id", event.runID),
                ("praxo.root_run.id", event.rootRunID),
                ("praxo.parent_run.id", event.parentRunID),
                ("praxo.action.id", event.actionID),
                ("praxo.attempt.id", event.attemptID),
            ]
            for (key, value) in fields where !value.isEmpty {
                attributes.append(attribute(key, value))
            }
        }
        return attributes
    }

    static func status(_ event: LifecycleEvent) -> [String: Any] {
        switch event.outcome {
        case .completed:
            return ["code": 1]
        case .failed, .timeout:
            let code: String
            if let error = event.error, !error.code.isEmpty {
                code = error.code
            } else if event.outcome == .timeout {
                code = "AGENT_DEADLINE_EXCEEDED"
            } else {
                code = "EXECUTION_FAILED"
            }
            return ["code": 2, "message": code]
        case .cancelled:
            return ["code": 2, "message": "AGENT_CANCELLED"]
        default:
            return ["code": 0]
        }
    }

    static func normalizeLinks(_ links: [TraceContext]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for link in links {
            if !validSpanContext(link.traceID, link.spanID) { continue }
            var item: [String: Any] = [
                "traceId": link.traceID, "spanId": link.spanID,
            ]
            if !link.tracestate.isEmpty {
                item["traceState"] = link.tracestate
            }
            out.append(item)
        }
        return out
    }

    static func boundedLabels(_ labels: [String: String]) throws -> [String: String] {
        for (key, value) in labels {
            guard allowedMetricLabels.contains(key) else {
                throw PraxoError("OTEL_LABEL", "otel: unbounded lifecycle metric label: \(key)")
            }
            guard !value.isEmpty else {
                throw PraxoError("OTEL_LABEL", "otel: invalid lifecycle metric label: \(key)")
            }
        }
        return labels
    }

    static func tracesPayload(serviceName: String,
                              spans: [[String: Any]]) -> [String: Any] {
        [
            "resourceSpans": [
                [
                    "resource": [
                        "attributes": [attribute("service.name", serviceName)],
                    ],
                    "scopeSpans": [
                        [
                            "scope": ["name": "praxo-core"],
                            "spans": spans,
                        ],
                    ],
                ],
            ],
        ]
    }

    static func labelAttributes(_ labels: [String: String]) -> [[String: Any]] {
        labels.keys.sorted().map { attribute($0, labels[$0]!) }
    }

    static func metricsPayload(serviceName: String,
                               points: [[String: Any]]) -> [String: Any] {
        var order: [String] = []
        var grouped: [String: [[String: Any]]] = [:]
        for point in points {
            guard let name = point["name"] as? String else { continue }
            if grouped[name] == nil {
                grouped[name] = []
                order.append(name)
            }
            grouped[name]!.append(point)
        }
        var metrics: [[String: Any]] = []
        for name in order {
            let items = grouped[name] ?? []
            guard let first = items.first else { continue }
            let labels = (first["labels"] as? [String: String]) ?? [:]
            let unit = (first["unit"] as? String) ?? ""
            let kind = (first["kind"] as? String) ?? "sum"
            if kind == "histogram" {
                let dataPoints: [[String: Any]] = items.map { item in
                    let itemLabels = (item["labels"] as? [String: String]) ?? [:]
                    let stamp = (item["timeUnixNano"] as? String) ?? "0"
                    let value = (item["value"] as? Double) ?? 0
                    return [
                        "attributes": labelAttributes(itemLabels),
                        "startTimeUnixNano": stamp,
                        "timeUnixNano": stamp,
                        "count": "1",
                        "sum": value,
                        "min": value,
                        "max": value,
                        "bucketCounts": ["1"],
                        "explicitBounds": [Any](),
                    ]
                }
                metrics.append([
                    "name": name,
                    "description": "Lifecycle run duration",
                    "unit": unit,
                    "histogram": [
                        "dataPoints": dataPoints,
                        "aggregationTemporality": 2,
                    ],
                ])
            } else {
                let dataPoints: [[String: Any]] = items.map { item in
                    let itemLabels = (item["labels"] as? [String: String]) ?? [:]
                    let stamp = (item["timeUnixNano"] as? String) ?? "0"
                    let value = item["value"] ?? 0
                    return [
                        "attributes": labelAttributes(itemLabels),
                        "startTimeUnixNano": stamp,
                        "timeUnixNano": stamp,
                        "asInt": "\(value)",
                    ]
                }
                metrics.append([
                    "name": name,
                    "description": "Lifecycle execution count",
                    "unit": unit,
                    "sum": [
                        "dataPoints": dataPoints,
                        "aggregationTemporality": 2,
                        "isMonotonic": true,
                    ],
                ])
            }
            _ = labels
        }
        return [
            "resourceMetrics": [
                [
                    "resource": [
                        "attributes": [attribute("service.name", serviceName)],
                    ],
                    "scopeMetrics": [
                        [
                            "scope": ["name": "praxo-core"],
                            "metrics": metrics,
                        ],
                    ],
                ],
            ],
        ]
    }

    static func extractLegacySpan(_ body: String) -> [String: Any]? {
        guard let parsed = try? Json.parse(body) as? [String: Any],
              let resources = parsed["resourceSpans"] as? [Any],
              let resource = resources.first as? [String: Any],
              let scopes = resource["scopeSpans"] as? [Any],
              let scope = scopes.first as? [String: Any],
              let spans = scope["spans"] as? [Any],
              let span = spans.first as? [String: Any] else {
            return nil
        }
        return span
    }
}
