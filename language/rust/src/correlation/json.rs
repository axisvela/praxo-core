use serde_json::{Map, Value};

use crate::errors::Result;

use super::types::{CausalLink, Envelope, HostContext, Ref, Snapshot};
use super::validation::{
    validate_causal_link, validate_ref, validate_snapshot_with,
};
use super::{
    invalid, MAX_ENVELOPE_BYTES, MAX_SNAPSHOT_BYTES,
};

const REF_KEYS: &[&str] = &["source", "type", "id", "version", "verified"];
const SNAPSHOT_KEYS: &[&str] = &[
    "runId",
    "rootRunId",
    "parentRunId",
    "actionId",
    "attemptId",
    "sessionId",
    "scopeRef",
    "correlationRef",
    "sessionRef",
    "processRef",
    "checkpointRef",
    "domainRefs",
    "causalLinks",
];
const ENVELOPE_KEYS: &[&str] = &[
    "kind",
    "version",
    "runId",
    "rootRunId",
    "sessionId",
    "correlationRef",
    "sessionRef",
    "processRef",
    "checkpointRef",
    "domainRefs",
    "causalLinks",
];

pub fn canonical_json(value: &Value) -> String {
    match value {
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort();
            let mut out = String::from("{");
            for (index, key) in keys.into_iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                out.push_str(&serde_json::to_string(key).unwrap_or_default());
                out.push(':');
                out.push_str(&canonical_json(&map[key]));
            }
            out.push('}');
            out
        }
        Value::Array(items) => {
            let mut out = String::from("[");
            for (index, item) in items.iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                out.push_str(&canonical_json(item));
            }
            out.push(']');
            out
        }
        other => serde_json::to_string(other).unwrap_or_default(),
    }
}

pub(crate) fn byte_len(value: &Value) -> usize {
    canonical_json(value).len()
}

fn as_object<'a>(value: &'a Value, message: &str) -> Result<&'a Map<String, Value>> {
    value
        .as_object()
        .ok_or_else(|| invalid(message))
}

pub fn decode_ref_value(
    value: &Value,
    allowed_types: &[&str],
    untrusted: bool,
) -> Result<Ref> {
    let map = as_object(value, "ref must be an object")?;
    for key in map.keys() {
        if !REF_KEYS.contains(&key.as_str()) {
            return Err(invalid("ref contains unknown fields"));
        }
    }
    let source = map.get("source").and_then(Value::as_str).unwrap_or("");
    let kind = map.get("type").and_then(Value::as_str).unwrap_or("");
    let id = map.get("id").and_then(Value::as_str).unwrap_or("");
    let mut reference = Ref::new(source, kind, id);
    if let Some(version) = map.get("version") {
        let Some(version) = version.as_str() else {
            return Err(invalid("ref version invalid"));
        };
        if version.is_empty() {
            return Err(invalid("ref version invalid"));
        }
        reference.version = version.to_string();
    }
    if let Some(verified) = map.get("verified") {
        let Some(verified) = verified.as_bool() else {
            return Err(invalid("ref verified must be a boolean"));
        };
        reference.verified = verified;
    }
    validate_ref(&reference, allowed_types, untrusted)
}

pub fn decode_causal_link_value(value: &Value, untrusted: bool) -> Result<CausalLink> {
    let map = as_object(value, "causal link must have exactly type and target")?;
    if map.len() != 2 || !map.contains_key("type") || !map.contains_key("target") {
        return Err(invalid("causal link must have exactly type and target"));
    }
    let kind = map.get("type").and_then(Value::as_str).unwrap_or("");
    let target = decode_ref_value(&map["target"], &[], untrusted)?;
    validate_causal_link(&CausalLink::new(kind, target), untrusted)
}

fn decode_string_field(map: &Map<String, Value>, key: &str) -> Result<String> {
    if !map.contains_key(key) {
        return Ok(String::new());
    }
    let Some(value) = map[key].as_str() else {
        return Err(invalid(format!("{key} invalid")));
    };
    if value.is_empty() {
        return Err(invalid(format!("{key} invalid")));
    }
    Ok(value.to_string())
}

pub fn decode_snapshot_value(value: &Value, untrusted: bool) -> Result<Snapshot> {
    let map = as_object(value, "snapshot must be an object")?;
    for key in map.keys() {
        if !SNAPSHOT_KEYS.contains(&key.as_str()) {
            return Err(invalid("snapshot contains unknown fields"));
        }
    }
    let mut snapshot = Snapshot::default();
    snapshot.run_id = decode_string_field(map, "runId")?;
    snapshot.root_run_id = decode_string_field(map, "rootRunId")?;
    snapshot.parent_run_id = decode_string_field(map, "parentRunId")?;
    snapshot.action_id = decode_string_field(map, "actionId")?;
    snapshot.attempt_id = decode_string_field(map, "attemptId")?;
    snapshot.session_id = decode_string_field(map, "sessionId")?;
    snapshot.scope_ref = decode_ref_field(map, "scopeRef", &["scope"], untrusted)?;
    snapshot.correlation_ref = decode_ref_field(
        map,
        "correlationRef",
        &["correlation"],
        untrusted,
    )?;
    snapshot.session_ref =
        decode_ref_field(map, "sessionRef", &["session"], untrusted)?;
    snapshot.process_ref =
        decode_ref_field(map, "processRef", &["process"], untrusted)?;
    snapshot.checkpoint_ref = decode_ref_field(
        map,
        "checkpointRef",
        &["checkpoint"],
        untrusted,
    )?;
    if let Some(raw) = map.get("domainRefs") {
        let items = raw
            .as_array()
            .ok_or_else(|| invalid("domainRefs exceeds limit"))?;
        for item in items {
            snapshot
                .domain_refs
                .push(decode_ref_value(item, &[], untrusted)?);
        }
    }
    if let Some(raw) = map.get("causalLinks") {
        let items = raw
            .as_array()
            .ok_or_else(|| invalid("causalLinks exceeds limit"))?;
        for item in items {
            snapshot
                .causal_links
                .push(decode_causal_link_value(item, untrusted)?);
        }
    }
    validate_snapshot_with(&snapshot, untrusted)
}

fn decode_ref_field(
    map: &Map<String, Value>,
    key: &str,
    allowed: &[&str],
    untrusted: bool,
) -> Result<Option<Ref>> {
    let Some(value) = map.get(key) else {
        return Ok(None);
    };
    if value.is_null() {
        return Err(invalid(format!(
            "{key} must be omitted when absent, not null"
        )));
    }
    Ok(Some(decode_ref_value(value, allowed, untrusted)?))
}

pub fn decode_host_context_value(value: &Value) -> Result<HostContext> {
    if value.is_null() {
        return Ok(HostContext::default());
    }
    let map = as_object(value, "host context must be an object")?;
    for key in map.keys() {
        if !["scopeRef", "correlationRef", "sessionRef", "processRef"]
            .contains(&key.as_str())
        {
            return Err(invalid("host context contains non-host keys"));
        }
    }
    Ok(HostContext {
        scope_ref: decode_ref_field(map, "scopeRef", &["scope"], false)?,
        correlation_ref: decode_ref_field(
            map,
            "correlationRef",
            &["correlation"],
            false,
        )?,
        session_ref: decode_ref_field(map, "sessionRef", &["session"], false)?,
        process_ref: decode_ref_field(map, "processRef", &["process"], false)?,
    })
}

pub fn decode_snapshot(data: &[u8], untrusted: bool) -> Result<Snapshot> {
    if data.len() > MAX_SNAPSHOT_BYTES * 2 {
        return Err(invalid("snapshot exceeds byte budget"));
    }
    let value: Value = serde_json::from_slice(data)
        .map_err(|_| invalid("snapshot is not valid JSON"))?;
    decode_snapshot_value(&value, untrusted)
}

pub fn encode_snapshot(snapshot: &Snapshot) -> Result<Vec<u8>> {
    let validated = validate_snapshot_with(snapshot, false)?;
    Ok(canonical_json(&validated.to_value()).into_bytes())
}

pub fn envelope_from_value(value: &Value) -> Result<Envelope> {
    let map = as_object(value, "envelope must be an object")?;
    for key in map.keys() {
        if !ENVELOPE_KEYS.contains(&key.as_str()) {
            return Err(invalid("envelope contains unknown fields"));
        }
    }
    if byte_len(value) > MAX_ENVELOPE_BYTES {
        return Err(invalid("envelope exceeds byte budget"));
    }
    let string_field = |key: &str| -> Result<String> {
        match map.get(key) {
            None => Ok(String::new()),
            Some(Value::String(text)) => Ok(text.clone()),
            Some(_) => Err(invalid("json field must be a string")),
        }
    };
    let mut envelope = Envelope {
        kind: string_field("kind")?,
        version: string_field("version")?,
        run_id: string_field("runId")?,
        root_run_id: string_field("rootRunId")?,
        session_id: String::new(),
        ..Envelope::default()
    };
    if map.contains_key("sessionId") {
        envelope.session_id = string_field("sessionId")?;
        if envelope.session_id.is_empty() {
            return Err(invalid("sessionId invalid"));
        }
    }
    envelope.correlation_ref =
        decode_ref_field(map, "correlationRef", &["correlation"], true)?;
    envelope.session_ref = decode_ref_field(map, "sessionRef", &["session"], true)?;
    envelope.process_ref = decode_ref_field(map, "processRef", &["process"], true)?;
    envelope.checkpoint_ref =
        decode_ref_field(map, "checkpointRef", &["checkpoint"], true)?;
    if let Some(raw) = map.get("domainRefs") {
        let items = raw
            .as_array()
            .ok_or_else(|| invalid("domainRefs must be an array"))?;
        if items.len() > super::MAX_WORKER_ENVELOPE_DOMAIN_REFS {
            return Err(invalid(
                "envelope domainRefs exceeds propagation limit",
            ));
        }
        for item in items {
            envelope.domain_refs.push(decode_ref_value(item, &[], true)?);
        }
    }
    if let Some(raw) = map.get("causalLinks") {
        let items = raw
            .as_array()
            .ok_or_else(|| invalid("causalLinks must be an array"))?;
        if items.len() > super::MAX_PROPAGATION_CAUSAL_LINKS {
            return Err(invalid("envelope causalLinks exceeds propagation limit"));
        }
        for item in items {
            envelope
                .causal_links
                .push(decode_causal_link_value(item, true)?);
        }
    }
    Ok(envelope)
}
