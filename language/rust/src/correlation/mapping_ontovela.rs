use serde_json::{json, Map, Value};

use crate::errors::Result;

use super::json::decode_ref_value;
use super::mapping::{camel_first, first_truthy, obj, snake_camel, text};
use super::validation::{
    EFFECT_CERTAINTIES, REAL_BASIS_ALLOWED_KINDS, WORLD_BASIS_STATUSES,
    WORLD_STATE_KINDS,
};
use super::{invalid, map_ref};

fn validate_observed(map: &Map<String, Value>, label: &str) -> Result<()> {
    let source_verified = camel_first(map, "sourceVerified", "source_verified");
    if !matches!(source_verified, Some(Value::Bool(true))) {
        return Err(invalid(format!(
            "{label}: observed state requires sourceVerified"
        )));
    }
    let source_class = camel_first(map, "sourceClass", "source_class");
    if !matches!(source_class.and_then(Value::as_str), Some("independent-observer")) {
        return Err(invalid(format!(
            "{label}: observed state requires independent-observer"
        )));
    }
    let evidence = camel_first(map, "evidenceRef", "evidence_ref");
    let Some(evidence) = evidence else {
        return Err(invalid(format!(
            "{label}: observed state requires evidenceRef"
        )));
    };
    let Some(object) = evidence.as_object() else {
        return Err(invalid(format!(
            "{label}: observed state requires evidenceRef"
        )));
    };
    if object.is_empty() {
        return Err(invalid(format!(
            "{label}: observed state requires evidenceRef"
        )));
    }
    decode_ref_value(evidence, &[], false)?;
    Ok(())
}

pub fn map_ontovela_assertion(record: &Value) -> Result<Value> {
    let map = obj(record, "ONTOVELA StateAssertion")?;
    if !matches!(map.get("id"), Some(Value::String(_))) {
        return Err(invalid("ONTOVELA id required"));
    }
    let assertion_id = text(map, "id")?;
    text(map, "source")?;
    let (state_key, state_raw) = snake_camel(map, "state_kind", "stateKind")?;
    let Some(Value::String(_)) = state_raw else {
        return Err(invalid("ONTOVELA stateKind required"));
    };
    let state_kind = text(map, &state_key)?;
    if !WORLD_STATE_KINDS.contains(&state_kind.as_str()) {
        return Err(invalid("ONTOVELA stateKind not in frozen enum"));
    }
    let (_, basis_raw) = snake_camel(map, "basis_status", "basisStatus")?;
    let basis_status = match basis_raw {
        None | Some(Value::Null) => "ready".to_string(),
        Some(Value::String(text)) => text.clone(),
        Some(_) => {
            return Err(invalid("ONTOVELA basisStatus not in frozen enum"))
        }
    };
    if !WORLD_BASIS_STATUSES.contains(&basis_status.as_str()) {
        return Err(invalid("ONTOVELA basisStatus not in frozen enum"));
    }
    if basis_status == "ready"
        && !REAL_BASIS_ALLOWED_KINDS.contains(&state_kind.as_str())
    {
        return Err(invalid(
            "ONTOVELA ready basis requires observed, reported or derived state",
        ));
    }
    if state_kind == "observed" {
        validate_observed(map, "ONTOVELA assertion")?;
    }
    let mut ref_payload = Map::new();
    ref_payload.insert("id".to_string(), json!(assertion_id));
    let assertion_ref =
        map_ref("ontovela", "assertion", &Value::Object(ref_payload), false)?;
    let mut result = Map::new();
    result.insert("assertionRef".to_string(), assertion_ref.to_value());
    result.insert("stateKind".to_string(), json!(state_kind));
    result.insert("basisStatus".to_string(), json!(basis_status));
    let (_, evidence) = snake_camel(map, "evidence_ref", "evidenceRef")?;
    if let Some(evidence) = evidence.filter(|value| !value.is_null()) {
        result.insert(
            "evidenceRef".to_string(),
            decode_ref_value(evidence, &[], true)?.to_value(),
        );
    }
    for (snake, camel, output) in [
        ("event_time", "eventTime", "eventTime"),
        ("system_time", "systemTime", "systemTime"),
        ("as_of", "asOf", "asOf"),
        ("as_known", "asKnown", "asKnown"),
    ] {
        let (_, value) = snake_camel(map, snake, camel)?;
        if let Some(value) = value.filter(|value| !value.is_null()) {
            if !matches!(value, Value::String(_)) {
                return Err(invalid(format!(
                    "ONTOVELA {output} must be string"
                )));
            }
            result.insert(output.to_string(), value.clone());
        }
    }
    Ok(Value::Object(result))
}

pub fn map_ontovela_effect(record: &Value) -> Result<Value> {
    let map = obj(record, "ONTOVELA effect")?;
    let effect_key = if map.contains_key("effectId") {
        "effectId"
    } else {
        "effect_id"
    };
    let raw_id = map.get(effect_key);
    let Some(Value::String(_)) = raw_id else {
        return Err(invalid("ONTOVELA effectId must be string"));
    };
    let effect_id = text(map, effect_key)?;
    let (state_key, state_raw) = snake_camel(map, "state_kind", "stateKind")?;
    let Some(Value::String(_)) = state_raw else {
        return Err(invalid(
            "ONTOVELA effect stateKind is required and must be in frozen enum",
        ));
    };
    let state_kind = text(map, &state_key)?;
    if !WORLD_STATE_KINDS.contains(&state_kind.as_str()) {
        return Err(invalid(
            "ONTOVELA effect stateKind is required and must be in frozen enum",
        ));
    }
    if state_kind == "observed" {
        validate_observed(map, "ONTOVELA effect")?;
    }
    let (evidence_key, evidence) = snake_camel(map, "evidence_ref", "evidenceRef")?;
    if !matches!(evidence, Some(Value::Object(_))) {
        return Err(invalid("ONTOVELA effect requires evidenceRef"));
    }
    let mut effect_payload = Map::new();
    effect_payload.insert("id".to_string(), json!(effect_id));
    let effect_ref =
        map_ref("ontovela", "effect", &Value::Object(effect_payload), false)?;
    let assertion_id = first_truthy(&[
        map.get("assertionId"),
        map.get("assertion_id"),
    ])
    .cloned()
    .unwrap_or_else(|| json!(format!("effect:{effect_id}")));
    let Value::String(assertion_id) = assertion_id else {
        return Err(invalid("ONTOVELA assertionId must be a string"));
    };
    let mut assertion_payload = Map::new();
    assertion_payload.insert("id".to_string(), json!(assertion_id));
    let assertion_ref = map_ref(
        "ontovela",
        "assertion",
        &Value::Object(assertion_payload),
        false,
    )?;
    let mut result = Map::new();
    result.insert("effectRef".to_string(), effect_ref.to_value());
    result.insert("assertionRef".to_string(), assertion_ref.to_value());
    result.insert("stateKind".to_string(), json!(state_kind));
    result.insert(
        "evidenceRef".to_string(),
        decode_ref_value(map.get(&evidence_key).expect("evidence"), &[], true)?
            .to_value(),
    );
    for (snake, camel, output) in [
        ("event_time", "eventTime", "eventTime"),
        ("system_time", "systemTime", "systemTime"),
    ] {
        let (_, value) = snake_camel(map, snake, camel)?;
        if let Some(value) = value.filter(|value| !value.is_null()) {
            if !matches!(value, Value::String(_)) {
                return Err(invalid(format!(
                    "ONTOVELA {output} must be string"
                )));
            }
            result.insert(output.to_string(), value.clone());
        }
    }
    Ok(Value::Object(result))
}

pub fn map_kelivela_record(record: &Value) -> Result<Value> {
    let map = obj(record, "Kelivela record")?;
    let kind = map.get("kind").and_then(Value::as_str).unwrap_or("");
    let mut payload = Map::new();
    let reference = if kind == "sandbox" {
        payload.insert("id".to_string(), json!(text(map, "id")?));
        map_ref("kelivela", "sandbox", &Value::Object(payload), false)?
    } else if kind == "operation" {
        payload.insert("id".to_string(), json!(text(map, "id")?));
        map_ref("kelivela", "operation", &Value::Object(payload), false)?
    } else {
        return Err(invalid("unknown Kelivela mapping kind"));
    };
    let mut result = Map::new();
    result.insert("ref".to_string(), reference.to_value());
    if kind != "operation" {
        return Ok(Value::Object(result));
    }
    let state_raw = map.get("state");
    let state = match state_raw {
        None | Some(Value::Null) => None,
        Some(Value::String(text)) => Some(text.as_str()),
        Some(_) => {
            return Err(invalid(
                "Kelivela operation state not in frozen enum",
            ))
        }
    };
    if let Some(state) = state {
        if ![
            "queued",
            "running",
            "cancel_requested",
            "outcome_unknown",
            "succeeded",
            "failed",
            "canceled",
        ]
        .contains(&state)
        {
            return Err(invalid(
                "Kelivela operation state not in frozen enum",
            ));
        }
        result.insert("state".to_string(), json!(state));
    }
    let stop_evidence = camel_first(map, "stopEvidence", "stop_evidence");
    if let Some(stop_evidence) = stop_evidence.filter(|value| !value.is_null()) {
        let Some(text) = stop_evidence.as_str() else {
            return Err(invalid(
                "Kelivela stopEvidence must be non-empty string",
            ));
        };
        if text.is_empty() {
            return Err(invalid(
                "Kelivela stopEvidence must be non-empty string",
            ));
        }
        result.insert("stopEvidence".to_string(), json!(text));
    }
    let effect = camel_first(map, "effectCertainty", "effect_certainty");
    if let Some(effect) = effect.filter(|value| !value.is_null()) {
        let Some(effect) = effect.as_str() else {
            return Err(invalid(
                "Kelivela effectCertainty not in frozen enum",
            ));
        };
        if !EFFECT_CERTAINTIES.contains(&effect) {
            return Err(invalid(
                "Kelivela effectCertainty not in frozen enum",
            ));
        }
        result.insert("effectCertainty".to_string(), json!(effect));
    }
    let state_present = state_raw.is_some_and(|value| !value.is_null());
    let stop_present = stop_evidence.is_some_and(|value| !value.is_null());
    let effect_present = effect.is_some_and(|value| !value.is_null());
    if state_present || stop_present || effect_present {
        if !result.contains_key("effectCertainty") {
            let exit_code = camel_first(map, "exitCode", "exit_code");
            let zero_exit = exit_code.is_some_and(|value| {
                value.as_i64() == Some(0) || matches!(value, Value::Bool(false))
            });
            let stop_text = result
                .get("stopEvidence")
                .and_then(Value::as_str)
                .unwrap_or("");
            let derived = if state == Some("queued")
                || (state == Some("canceled") && stop_text == "not_started")
            {
                "not-started"
            } else if state == Some("outcome_unknown") {
                "unknown"
            } else if state == Some("succeeded") && zero_exit {
                "committed"
            } else {
                "unknown"
            };
            result.insert(
                "effectCertainty".to_string(),
                json!(derived),
            );
        }
        if state == Some("outcome_unknown") {
            if result.get("effectCertainty").and_then(Value::as_str)
                != Some("unknown")
            {
                return Err(invalid(
                    "Kelivela outcome_unknown requires unknown effect certainty",
                ));
            }
            result.insert("outcomeUnknown".to_string(), json!(true));
            result.insert("retryAuthorized".to_string(), json!(false));
        }
        if result.get("effectCertainty").and_then(Value::as_str)
            == Some("unknown")
        {
            result.insert("retryAuthorized".to_string(), json!(false));
        }
    }
    Ok(Value::Object(result))
}
