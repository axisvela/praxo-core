use serde_json::{json, Map, Value};

use crate::errors::Result;

use super::mapping::{
    bool_field, camel_first, first_truthy, obj, ref_value, text, text_label,
};
use super::invalid;

pub fn map_rheovela_record(record: &Value) -> Result<Value> {
    let map = obj(record, "RHEOVELA record")?;
    let kind = map.get("kind").and_then(Value::as_str).unwrap_or("");
    let mut result = Map::new();
    if matches!(kind, "process" | "workItem" | "work_item") {
        let identifier = first_truthy(&[
            map.get("stream_id"),
            map.get("work_item_id"),
            map.get("id"),
        ])
        .cloned()
        .unwrap_or(Value::Null);
        let mut payload = Map::new();
        payload.insert("id".to_string(), identifier);
        let reference = super::map_ref(
            "rheovela",
            "process",
            &Value::Object(payload),
            false,
        )?;
        if map.contains_key("wal_time") {
            return Err(invalid("RHEOVELA wall_time typo"));
        }
        if let Some(lamport) = camel_first(map, "lamport", "lamport_clock")
            .filter(|value| !value.is_null())
        {
            if lamport.as_i64().is_none_or(|value| value < 0) {
                return Err(invalid(
                    "RHEOVELA lamport must be a non-negative integer",
                ));
            }
        }
        if let (Some(lamport), Some(lamport_clock)) = (
            map.get("lamport").filter(|value| !value.is_null()),
            map.get("lamport_clock").filter(|value| !value.is_null()),
        ) {
            if lamport.as_i64() != lamport_clock.as_i64() {
                return Err(invalid("RHEOVELA conflicting lamport fields"));
            }
        }
        if let Some(lease_value) = map.get("lease").filter(|value| !value.is_null()) {
            let lease = obj(lease_value, "RHEOVELA lease")?;
            for key in ["token", "fencingToken", "fencing_token"] {
                if lease.contains_key(key)
                    && !matches!(lease.get(key), Some(Value::String(_)))
                {
                    return Err(invalid(format!(
                        "RHEOVELA {key} must be string"
                    )));
                }
            }
            if let (Some(left), Some(right)) = (
                lease.get("fencingToken").filter(|value| !value.is_null()),
                lease.get("fencing_token").filter(|value| !value.is_null()),
            ) {
                if left != right {
                    return Err(invalid(
                        "RHEOVELA conflicting fencing token fields",
                    ));
                }
            }
        }
        result.insert("ref".to_string(), reference.to_value());
        result.insert(
            "orderingAuthority".to_string(),
            json!("rheovela"),
        );
        if kind != "process" {
            let work_item_id = if map.contains_key("work_item_id") {
                text_label(map, "work_item_id", "RHEOVELA work_item_id")?
            } else {
                text_label(map, "id", "RHEOVELA id")?
            };
            result.insert("workItemId".to_string(), json!(work_item_id));
        }
        return Ok(Value::Object(result));
    }
    if kind == "event" {
        let mut payload = Map::new();
        payload.insert("id".to_string(), json!(text(map, "id")?));
        let reference = super::map_ref(
            "rheovela",
            "event",
            &Value::Object(payload),
            false,
        )?;
        result.insert("ref".to_string(), reference.to_value());
        result.insert(
            "orderingAuthority".to_string(),
            json!("rheovela"),
        );
        if map.contains_key("stream_id") {
            result.insert(
                "streamId".to_string(),
                json!(text_label(map, "stream_id", "RHEOVELA stream_id")?),
            );
        }
        if map.contains_key("lamport_clock") || map.contains_key("lamport") {
            let lamport = camel_first(map, "lamport_clock", "lamport");
            let Some(value) = lamport.and_then(Value::as_i64) else {
                return Err(invalid(
                    "RHEOVELA lamport_clock must be a non-negative integer",
                ));
            };
            if value < 0 {
                return Err(invalid(
                    "RHEOVELA lamport_clock must be a non-negative integer",
                ));
            }
            result.insert("lamportClock".to_string(), json!(value));
        }
        if map.contains_key("wall_time") {
            result.insert(
                "wallTime".to_string(),
                json!(text_label(map, "wall_time", "RHEOVELA wall_time")?),
            );
        }
        return Ok(Value::Object(result));
    }
    Err(invalid("unknown RHEOVELA mapping kind"))
}

pub fn map_aegivela_record(record: &Value) -> Result<Value> {
    let map = obj(record, "AEGIVELA record")?;
    let kind = text(map, "kind")?;
    if ![
        "policyEvaluation",
        "policyDecision",
        "approval",
        "grant",
        "evidence",
    ]
    .contains(&kind.as_str())
    {
        return Err(invalid("unknown AEGIVELA mapping kind"));
    }
    for (snake, camel) in [
        ("trace_id", "traceId"),
        ("evaluation_id", "evaluationId"),
    ] {
        if let (Some(snake_value), Some(camel_value)) =
            (map.get(snake), map.get(camel))
        {
            if snake_value != camel_value {
                return Err(invalid(format!(
                    "conflicting AEGIVELA {snake}/{camel}"
                )));
            }
        }
    }
    if map.contains_key("trace_id") {
        text_label(map, "trace_id", "AEGIVELA trace_id")?;
    }
    if map.contains_key("traceId") {
        text_label(map, "traceId", "AEGIVELA traceId")?;
    }
    let identifier = if kind == "policyEvaluation" {
        first_truthy(&[
            map.get("evaluationId"),
            map.get("evaluation_id"),
            map.get("id"),
        ])
    } else {
        first_truthy(&[map.get("decisionId"), map.get("id")])
    }
    .cloned()
    .unwrap_or(Value::Null);
    let mut payload = Map::new();
    payload.insert("id".to_string(), identifier);
    if let Some(version) = map.get("version") {
        payload.insert("version".to_string(), version.clone());
    }
    let reference = super::map_ref(
        "aegivela",
        &kind,
        &Value::Object(payload),
        false,
    )?;
    let mut result = Map::new();
    result.insert("ref".to_string(), reference.to_value());
    let evaluation_id = first_truthy(&[
        map.get("policyEvaluationId"),
        map.get("evaluationId"),
        map.get("evaluation_id"),
    ])
    .cloned();
    if kind == "policyDecision" {
        if let Some(evaluation_id) = evaluation_id {
            let mut eval_payload = Map::new();
            eval_payload.insert("id".to_string(), evaluation_id);
            let evaluation = super::map_ref(
                "aegivela",
                "policyEvaluation",
                &Value::Object(eval_payload),
                false,
            )?;
            result.insert(
                "evaluationRef".to_string(),
                evaluation.to_value(),
            );
        }
    }
    Ok(Value::Object(result))
}

pub fn map_harmovela_envelope(record: &Value) -> Result<Value> {
    let map = obj(record, "Harmovela envelope")?;
    let envelope_id = text(map, "id")?;
    text(map, "source")?;
    let mut payload = Map::new();
    payload.insert("id".to_string(), json!(envelope_id));
    let event_ref = super::map_ref(
        "harmovela",
        "event",
        &Value::Object(payload),
        false,
    )?;
    let mut result = Map::new();
    result.insert("eventRef".to_string(), event_ref.to_value());
    let mut causal_links = Vec::new();
    if map.contains_key("correlation_id") {
        result.insert(
            "correlationRef".to_string(),
            ref_value(
                "harmovela",
                "correlation",
                &text(map, "correlation_id")?,
                false,
            ),
        );
    }
    if map.contains_key("causation_id") {
        causal_links.push(json!({
            "type": "triggered-by",
            "target": ref_value(
                "harmovela",
                "event",
                &text(map, "causation_id")?,
                false,
            ),
        }));
    }
    result.insert(
        "causalLinks".to_string(),
        Value::Array(causal_links),
    );
    for key in [
        "target",
        "topic",
        "session_id",
        "conversation_id",
        "task_id",
        "parent_task_id",
    ] {
        if map.contains_key(key) {
            result.insert(
                key.to_string(),
                json!(text_label(map, key, &format!("Harmovela {key}"))?),
            );
        }
    }
    if map.contains_key("delivery") {
        let delivery_value = map.get("delivery").expect("delivery key");
        let delivery = obj(delivery_value, "Harmovela delivery")?;
        if let Some(mode) = delivery.get("mode") {
            let valid = matches!(
                mode.as_str(),
                Some("best_effort" | "at_least_once" | "replayable")
            );
            if !valid {
                return Err(invalid(
                    "Harmovela delivery.mode not in frozen enum",
                ));
            }
        }
        if let Some(sequence) = delivery.get("sequence") {
            if sequence.as_i64().is_none_or(|value| value < 0) {
                return Err(invalid(
                    "Harmovela delivery.sequence must be non-negative integer",
                ));
            }
        }
        if delivery.contains_key("cursor") {
            text_label(delivery, "cursor", "Harmovela delivery.cursor")?;
        }
        if delivery.contains_key("ack") {
            bool_field(delivery, "ack")?;
        }
    }
    if map.contains_key("source_trust") {
        let valid = matches!(
            map.get("source_trust").and_then(Value::as_str),
            Some("verified" | "attested" | "unverified" | "signed")
        );
        if !valid {
            return Err(invalid(
                "Harmovela source_trust not in frozen enum",
            ));
        }
        result.insert(
            "sourceTrust".to_string(),
            map.get("source_trust").cloned().unwrap_or(Value::Null),
        );
    }
    if map.contains_key("evidence_chain") {
        let Some(chain) = map.get("evidence_chain").and_then(Value::as_array)
        else {
            return Err(invalid(
                "Harmovela evidence_chain must be array",
            ));
        };
        let mut normalized = Vec::new();
        for item in chain {
            let entry = obj(item, "Harmovela evidence_chain item")?;
            normalized.push(json!({
                "source": text_label(entry, "source", "Harmovela evidence source")?,
                "id": text_label(entry, "id", "Harmovela evidence id")?,
            }));
        }
        result.insert(
            "evidenceChain".to_string(),
            Value::Array(normalized),
        );
    }
    Ok(Value::Object(result))
}
