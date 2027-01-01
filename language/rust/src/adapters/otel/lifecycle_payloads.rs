use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

use crate::agent::{LifecycleEvent, LifecycleOutcome};

use super::w3c::SpanLink;

pub(super) const LIFECYCLE_MODE: &str = "lifecycle-v1";

pub(super) fn nanos(time: SystemTime) -> String {
    let duration = time.duration_since(UNIX_EPOCH).unwrap_or_default();
    duration.as_nanos().to_string()
}

pub(super) fn attribute(key: &str, value: &str) -> Value {
    json!({"key": key, "value": {"stringValue": value}})
}

fn add_if_present(attributes: &mut Vec<Value>, key: &str, value: &str) {
    if !value.is_empty() {
        attributes.push(attribute(key, value));
    }
}

fn lifecycle_attributes(
    event: &LifecycleEvent,
    include_correlation_ids: bool,
) -> Vec<Value> {
    let mut attributes = vec![
        attribute("praxo.lifecycle.kind", event.kind.as_str()),
        attribute("praxo.lifecycle.mode", LIFECYCLE_MODE),
    ];
    if include_correlation_ids {
        add_if_present(&mut attributes, "praxo.session.id", &event.session_id);
        add_if_present(&mut attributes, "praxo.run.id", &event.run_id);
        add_if_present(&mut attributes, "praxo.root_run.id", &event.root_run_id);
        add_if_present(&mut attributes, "praxo.parent_run.id", &event.parent_run_id);
        add_if_present(&mut attributes, "praxo.action.id", &event.action_id);
        add_if_present(&mut attributes, "praxo.attempt.id", &event.attempt_id);
    }
    attributes.push(attribute("praxo.outcome", event.outcome.as_str()));
    if let Some(error) = &event.error {
        add_if_present(&mut attributes, "praxo.error.code", &error.code);
        add_if_present(&mut attributes, "praxo.error.category", &error.category);
        add_if_present(&mut attributes, "praxo.error.operation", &error.operation);
    }
    attributes
}

fn status(event: &LifecycleEvent) -> Value {
    match event.outcome {
        LifecycleOutcome::Completed => json!({"code": 1}),
        LifecycleOutcome::Failed | LifecycleOutcome::Timeout | LifecycleOutcome::Cancelled => {
            json!({"code": 2, "message": bounded_error_code(event)})
        }
        LifecycleOutcome::PolicyDenied | LifecycleOutcome::Unknown => json!({"code": 0}),
    }
}

fn bounded_error_code(event: &LifecycleEvent) -> String {
    if event.outcome == LifecycleOutcome::Cancelled {
        return "AGENT_CANCELLED".to_string();
    }
    if let Some(error) = &event.error {
        if !error.code.is_empty() {
            return error.code.clone();
        }
    }
    if event.outcome == LifecycleOutcome::Timeout {
        return "AGENT_DEADLINE_EXCEEDED".to_string();
    }
    "EXECUTION_FAILED".to_string()
}

fn links_value(links: &[SpanLink]) -> Vec<Value> {
    let mut out = Vec::new();
    for link in links {
        let context = &link.context;
        if !valid_context(context) {
            continue;
        }
        let mut item = json!({
            "traceId": context.trace_id,
            "spanId": context.span_id,
        });
        if !context.trace_state.is_empty() {
            item["traceState"] = json!(context.trace_state);
        }
        out.push(item);
    }
    out
}

pub(super) fn valid_context(context: &super::w3c::SpanContext) -> bool {
    lower_hex(&context.trace_id, 32)
        && lower_hex(&context.span_id, 16)
        && !zero_hex(&context.trace_id)
        && !zero_hex(&context.span_id)
}

fn lower_hex(value: &str, length: usize) -> bool {
    value.len() == length
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

fn zero_hex(value: &str) -> bool {
    value.bytes().all(|byte| byte == b'0')
}

pub(super) fn trace_payload(
    service_name: &str,
    trace_id: &str,
    span_id: &str,
    parent_span_id: &str,
    span_name: &str,
    event: &LifecycleEvent,
    started_at: SystemTime,
    ended_at: SystemTime,
    links: &[SpanLink],
    include_correlation_ids: bool,
) -> Value {
    let mut span = json!({
        "traceId": trace_id,
        "spanId": span_id,
        "name": span_name,
        "kind": 1,
        "startTimeUnixNano": nanos(started_at),
        "endTimeUnixNano": nanos(ended_at),
        "attributes": lifecycle_attributes(event, include_correlation_ids),
        "status": status(event),
    });
    if !parent_span_id.is_empty() {
        span["parentSpanId"] = json!(parent_span_id);
    }
    let links = links_value(links);
    if !links.is_empty() {
        span["links"] = Value::Array(links);
    }
    json!({
        "resourceSpans": [{
            "resource": {
                "attributes": [attribute("service.name", service_name)]
            },
            "scopeSpans": [{
                "scope": {"name": "praxo-core"},
                "spans": [span]
            }]
        }]
    })
}

fn metric_labels(event: &LifecycleEvent) -> Vec<Value> {
    let mut labels = vec![attribute("outcome", event.outcome.as_str())];
    if let Some(error) = &event.error {
        add_if_present(&mut labels, "code", &error.code);
        add_if_present(&mut labels, "category", &error.category);
        add_if_present(&mut labels, "operation", &error.operation);
    }
    labels
}

fn metrics_payload(service_name: &str, metrics: Vec<Value>) -> Value {
    json!({
        "resourceMetrics": [{
            "resource": {
                "attributes": [attribute("service.name", service_name)]
            },
            "scopeMetrics": [{
                "scope": {"name": "praxo-core"},
                "metrics": metrics
            }]
        }]
    })
}

pub(super) fn run_metrics_payload(
    service_name: &str,
    started_at: SystemTime,
    ended_at: SystemTime,
    event: &LifecycleEvent,
) -> Value {
    let labels = metric_labels(event);
    let end_stamp = nanos(ended_at);
    let start_stamp = nanos(started_at);
    let seconds = ended_at
        .duration_since(started_at)
        .unwrap_or_default()
        .as_secs_f64();
    let runs = json!({
        "name": "praxo.execution.runs",
        "description": "Execution runs with bounded lifecycle outcome labels",
        "unit": "{run}",
        "sum": {
            "dataPoints": [{
                "attributes": labels,
                "startTimeUnixNano": end_stamp,
                "timeUnixNano": end_stamp,
                "asInt": "1"
            }],
            "aggregationTemporality": 2,
            "isMonotonic": true
        }
    });
    let duration = json!({
        "name": "praxo.execution.run.duration",
        "description": "Execution run duration with bounded lifecycle outcome labels",
        "unit": "s",
        "histogram": {
            "dataPoints": [{
                "attributes": labels,
                "startTimeUnixNano": start_stamp,
                "timeUnixNano": end_stamp,
                "count": "1",
                "sum": seconds,
                "min": seconds,
                "max": seconds,
                "bucketCounts": ["1"],
                "explicitBounds": []
            }],
            "aggregationTemporality": 2
        }
    });
    metrics_payload(service_name, vec![runs, duration])
}

pub(super) fn attempt_metrics_payload(
    service_name: &str,
    event: &LifecycleEvent,
) -> Value {
    let stamp = nanos(if event.at == SystemTime::UNIX_EPOCH {
        SystemTime::now()
    } else {
        event.at
    });
    let metric = json!({
        "name": "praxo.execution.attempts",
        "description": "Execution model and tool attempts with bounded labels",
        "unit": "{attempt}",
        "sum": {
            "dataPoints": [{
                "attributes": [
                    attribute("kind", event.kind.as_str()),
                    attribute("outcome", event.outcome.as_str())
                ],
                "startTimeUnixNano": stamp,
                "timeUnixNano": stamp,
                "asInt": "1"
            }],
            "aggregationTemporality": 2,
            "isMonotonic": true
        }
    });
    metrics_payload(service_name, vec![metric])
}
