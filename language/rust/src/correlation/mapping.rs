use serde_json::{json, Map, Value};

use crate::errors::Result;

use super::types::Ref;
use super::validation::validate_ref;
use super::{has_control, invalid};

pub(super) fn obj<'a>(value: &'a Value, label: &str) -> Result<&'a Map<String, Value>> {
    value
        .as_object()
        .ok_or_else(|| invalid(format!("{label} must be an object")))
}

pub(super) fn text(map: &Map<String, Value>, key: &str) -> Result<String> {
    text_label(map, key, key)
}

pub(super) fn text_label(
    map: &Map<String, Value>,
    key: &str,
    label: &str,
) -> Result<String> {
    match map.get(key) {
        Some(Value::String(value))
            if !value.is_empty() && value == value.trim() && !has_control(value) =>
        {
            Ok(value.clone())
        }
        _ => Err(invalid(format!(
            "{label} must be a non-empty trimmed string"
        ))),
    }
}

pub(super) fn int_value(
    map: &Map<String, Value>,
    key: &str,
    label: &str,
) -> Result<i64> {
    let Some(value) = map.get(key) else {
        return Err(invalid(format!("{label} must be an integer")));
    };
    let Some(number) = value.as_i64() else {
        return Err(invalid(format!("{label} must be an integer")));
    };
    if number < 1 {
        return Err(invalid(format!("{label} must be an integer >= 1")));
    }
    Ok(number)
}

pub(super) fn bool_field(map: &Map<String, Value>, key: &str) -> Result<bool> {
    map.get(key)
        .and_then(Value::as_bool)
        .ok_or_else(|| invalid(format!("{key} must be boolean")))
}

pub(super) fn camel_first<'a>(
    map: &'a Map<String, Value>,
    camel: &str,
    snake: &str,
) -> Option<&'a Value> {
    if map.contains_key(camel) {
        map.get(camel)
    } else {
        map.get(snake)
    }
}

pub(super) fn snake_camel<'a>(
    map: &'a Map<String, Value>,
    snake: &str,
    camel: &str,
) -> Result<(String, Option<&'a Value>)> {
    if let (Some(snake_value), Some(camel_value)) =
        (map.get(snake), map.get(camel))
    {
        if snake_value != camel_value {
            return Err(invalid(format!(
                "conflicting {snake}/{camel} fields"
            )));
        }
    }
    if map.contains_key(snake) {
        return Ok((snake.to_string(), map.get(snake)));
    }
    if map.contains_key(camel) {
        return Ok((camel.to_string(), map.get(camel)));
    }
    Ok((String::new(), None))
}

pub(super) fn truthy(value: &Value) -> bool {
    match value {
        Value::Null => false,
        Value::Bool(flag) => *flag,
        Value::String(text) => !text.is_empty(),
        Value::Number(number) => number.as_f64().is_some_and(|value| value != 0.0),
        Value::Array(items) => !items.is_empty(),
        Value::Object(map) => !map.is_empty(),
    }
}

pub(super) fn first_truthy<'a>(
    values: &[Option<&'a Value>],
) -> Option<&'a Value> {
    values
        .iter()
        .flatten()
        .copied()
        .find(|value| truthy(value))
}

pub(super) fn ref_value(
    source: &str,
    kind: &str,
    id: &str,
    verified: bool,
) -> Value {
    json!({
        "source": source,
        "type": kind,
        "id": id,
        "verified": verified,
    })
}

fn product_type(product: &str, kind: &str) -> Option<&'static str> {
    match (product, kind) {
        ("nomivela", "registryAgent") => Some("registryAgent"),
        ("nomivela", "namespace") => Some("namespace"),
        ("nomivela", "instance") => Some("instance"),
        ("nomivela", "evidence") => Some("external"),
        ("eidovela", "verifiedContext") => Some("principal"),
        ("symbivela", "approval") => Some("approval"),
        ("symbivela", "humanDecision") => Some("humanDecision"),
        ("rheovela", "process") => Some("process"),
        ("rheovela", "event") => Some("event"),
        ("aegivela", "policyEvaluation") => Some("policyEvaluation"),
        ("aegivela", "policyDecision") => Some("policyDecision"),
        ("aegivela", "approval") => Some("approval"),
        ("aegivela", "grant") => Some("grant"),
        ("aegivela", "evidence") => Some("external"),
        ("harmovela", "envelope") => Some("correlation"),
        ("harmovela", "event") => Some("event"),
        ("kelivela", "sandbox") => Some("sandbox"),
        ("kelivela", "operation") => Some("operation"),
        ("ontovela", "twin") => Some("twin"),
        ("ontovela", "assertion") => Some("assertion"),
        ("ontovela", "snapshot") => Some("snapshot"),
        ("ontovela", "effect") => Some("effect"),
        ("ontovela", "receipt") => Some("receipt"),
        _ => None,
    }
}

fn known_product(product: &str) -> bool {
    matches!(
        product,
        "nomivela" | "eidovela" | "symbivela" | "rheovela" | "aegivela"
            | "harmovela" | "kelivela" | "ontovela"
    )
}

pub fn map_ref(
    product: &str,
    kind: &str,
    record: &Value,
    trusted: bool,
) -> Result<Ref> {
    if !known_product(product) {
        return Err(invalid(format!("unknown product: {product}")));
    }
    if product_type(product, kind).is_none() {
        return Err(invalid(format!(
            "unknown {product} mapping kind: {kind}"
        )));
    }
    let map = obj(record, "product record")?;
    let id = text(map, "id")?;
    let version = if map.contains_key("version") {
        text(map, "version")?
    } else {
        String::new()
    };
    let verified = if map.contains_key("verified") {
        bool_field(map, "verified")?
    } else {
        false
    };
    map_ref_fields(
        product,
        kind,
        &id,
        &version,
        trusted && verified,
        trusted,
    )
}

pub fn map_ref_fields(
    product: &str,
    kind: &str,
    id: &str,
    version: &str,
    verified: bool,
    trusted: bool,
) -> Result<Ref> {
    if !known_product(product) {
        return Err(invalid(format!("unknown product: {product}")));
    }
    let Some(core_type) = product_type(product, kind) else {
        return Err(invalid(format!(
            "unknown {product} mapping kind: {kind}"
        )));
    };
    let reference = Ref {
        source: product.to_string(),
        kind: core_type.to_string(),
        id: id.to_string(),
        version: version.to_string(),
        verified: trusted && verified,
    };
    validate_ref(&reference, &[core_type], !trusted)
}

pub fn map_nomivela_evidence(record: &Value) -> Result<Ref> {
    let map = obj(record, "NOMIVELA evidence")?;
    let source = text_label(map, "source", "evidence source")?;
    let correlation_id =
        text_label(map, "correlationId", "evidence correlationId")?;
    let raw_id = map.get("id");
    let evidence_id = match raw_id.filter(|value| truthy(value)) {
        Some(Value::String(text)) => text.clone(),
        Some(_) => {
            return Err(invalid(
                "NOMIVELA evidence id must be a string",
            ))
        }
        None => format!("{source}:{correlation_id}"),
    };
    let mut payload = Map::new();
    payload.insert("id".to_string(), json!(evidence_id));
    if let Some(version) = map.get("version") {
        payload.insert("version".to_string(), version.clone());
    }
    map_ref("nomivela", "evidence", &Value::Object(payload), false)
}

pub fn map_symbivela_record(record: &Value) -> Result<Value> {
    let map = obj(record, "SYMBIVELA record")?;
    let kind = map.get("kind").and_then(Value::as_str).unwrap_or("");
    let source_system = match map.get("source_system") {
        None | Some(Value::Null) => None,
        Some(Value::String(text)) if text == "aegivela" || text == "symbivela" => {
            Some(text.as_str())
        }
        Some(_) => return Err(invalid("unknown SYMBIVELA source_system")),
    };
    if kind == "approval" {
        let source = source_system.unwrap_or("symbivela");
        let mut identifier = first_truthy(&[
            map.get("approval_id"),
            map.get("id"),
        ])
        .cloned();
        if source == "aegivela" {
            if let Some(source_ref) = map.get("source_ref") {
                if truthy(source_ref) {
                    identifier = Some(source_ref.clone());
                }
            }
        } else if map.get("source_ref").is_some_and(|value| !value.is_null()) {
            identifier = Some(json!(text_label(
                map,
                "source_ref",
                "SYMBIVELA source_ref"
            )?));
        }
        let mut payload = Map::new();
        payload.insert(
            "id".to_string(),
            identifier.unwrap_or(Value::Null),
        );
        if let Some(version) = map.get("version") {
            payload.insert("version".to_string(), version.clone());
        }
        return Ok(map_ref(
            source,
            "approval",
            &Value::Object(payload),
            false,
        )?
        .to_value());
    }
    if kind == "humanDecision" {
        let identifier = first_truthy(&[
            map.get("decision_id"),
            map.get("id"),
        ])
        .cloned()
        .unwrap_or(Value::Null);
        let mut payload = Map::new();
        payload.insert("id".to_string(), identifier);
        if let Some(version) = map.get("version") {
            payload.insert("version".to_string(), version.clone());
        }
        let reference = map_ref(
            "symbivela",
            "humanDecision",
            &Value::Object(payload),
            false,
        )?;
        if map.contains_key("context_digest") {
            return Ok(json!({
                "ref": reference.to_value(),
                "contextDigest": text_label(
                    map, "context_digest", "SYMBIVELA context_digest"
                )?,
            }));
        }
        return Ok(reference.to_value());
    }
    Err(invalid("unknown SYMBIVELA mapping kind"))
}
