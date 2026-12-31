use std::collections::{BTreeMap, BTreeSet};

use serde_json::Value;

use crate::errors::Result;

use super::json::{byte_len, canonical_json, envelope_from_value};
use super::types::{
    CausalLink, Envelope, Observation, Ref, Snapshot, TraceParent, TraceStateMember,
};
use super::validation::{link_key, valid_id, validate_ref, validate_snapshot_with};
use super::{
    has_control, invalid, MAX_CAUSAL_LINKS, MAX_ENVELOPE_BYTES, MAX_PROPAGATION_CAUSAL_LINKS,
    MAX_TRACESTATE_BYTES, MAX_TRACESTATE_MEMBERS, MAX_WORKER_ENVELOPE_DOMAIN_REFS,
    MCP_META_KEY, PROPAGATION_KIND, PROPAGATION_VERSION,
};

fn zero_hex(value: &str) -> bool {
    value.bytes().all(|byte| byte == b'0')
}

fn is_lower_hex(value: &str, length: usize) -> bool {
    value.len() == length
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

pub fn parse_trace_parent(value: &str) -> Result<TraceParent> {
    if value.len() > 55 {
        return Err(invalid(
            "traceparent must be a string of at most 55 characters",
        ));
    }
    let parts: Vec<&str> = value.split('-').collect();
    if parts.len() != 4 || parts[0] != "00" {
        return Err(invalid("traceparent must be strict lowercase version 00"));
    }
    let (trace_id, span_id, flags) = (parts[1], parts[2], parts[3]);
    if !is_lower_hex(trace_id, 32)
        || !is_lower_hex(span_id, 16)
        || !is_lower_hex(flags, 2)
    {
        return Err(invalid("traceparent must be strict lowercase version 00"));
    }
    if zero_hex(trace_id) {
        return Err(invalid("traceparent trace-id must not be all zero"));
    }
    if zero_hex(span_id) {
        return Err(invalid("traceparent parent-id must not be all zero"));
    }
    let sampled = (u8::from_str_radix(flags, 16).unwrap_or(0) & 1) == 1;
    Ok(TraceParent {
        version: "00".to_string(),
        trace_id: trace_id.to_string(),
        span_id: span_id.to_string(),
        flags: flags.to_string(),
        sampled,
    })
}

pub fn format_trace_parent(trace_id: &str, span_id: &str, flags: &str) -> Result<String> {
    if !is_lower_hex(trace_id, 32) || zero_hex(trace_id) {
        return Err(invalid(
            "trace-id must be 32 lowercase non-zero hex characters",
        ));
    }
    if !is_lower_hex(span_id, 16) || zero_hex(span_id) {
        return Err(invalid(
            "span-id must be 16 lowercase non-zero hex characters",
        ));
    }
    if !is_lower_hex(flags, 2) {
        return Err(invalid("trace flags must be 2 lowercase hex characters"));
    }
    let value = format!("00-{trace_id}-{span_id}-{flags}");
    parse_trace_parent(&value)?;
    Ok(value)
}

fn valid_trace_state_value(value: &str) -> bool {
    if value.is_empty() || value.starts_with(' ') || value.ends_with(' ') {
        return false;
    }
    value.chars().all(|character| {
        let code = character as u32;
        (0x20..=0x2b).contains(&code)
            || (0x2d..=0x3c).contains(&code)
            || (0x3e..=0x7e).contains(&code)
    })
}

fn valid_trace_state_key(key: &str) -> bool {
    if let Some((tenant, system)) = key.split_once('@') {
        let valid_tenant = !tenant.is_empty()
            && tenant
                .chars()
                .next()
                .is_some_and(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
            && tenant.chars().all(|c| {
                c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, '_' | '-')
            });
        let mut system_chars = system.chars();
        let valid_system = system.len() <= 256
            && system_chars.next().is_some_and(|c| c.is_ascii_lowercase())
            && system_chars.all(|c| {
                c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, '_' | '*' | '-')
            });
        return valid_tenant && valid_system;
    }
    let mut chars = key.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !first.is_ascii_lowercase() || key.len() > 256 {
        return false;
    }
    chars.all(|c| {
        c.is_ascii_lowercase()
            || c.is_ascii_digit()
            || matches!(c, '_' | '*' | '/' | ':' | '-')
    })
}

pub fn validate_trace_state(value: Option<&str>) -> Result<Vec<TraceStateMember>> {
    let Some(value) = value else {
        return Ok(Vec::new());
    };
    if has_control(value) {
        return Err(invalid("tracestate contains control characters"));
    }
    if value.len() > MAX_TRACESTATE_BYTES {
        return Err(invalid("tracestate exceeds byte limit"));
    }
    if value.trim().is_empty() {
        return Err(invalid("tracestate must not be empty when present"));
    }
    let parts: Vec<&str> = value.split(',').collect();
    if parts.len() > MAX_TRACESTATE_MEMBERS {
        return Err(invalid("tracestate exceeds member limit"));
    }
    let mut seen = BTreeSet::new();
    let mut parsed = Vec::new();
    for part in parts {
        let text = part.trim();
        let Some((key, member_value)) = text.split_once('=') else {
            return Err(invalid("tracestate member missing '='"));
        };
        if !valid_trace_state_key(key) {
            return Err(invalid("tracestate key invalid"));
        }
        if !seen.insert(key) {
            return Err(invalid("duplicate tracestate key"));
        }
        if !valid_trace_state_value(member_value) {
            return Err(invalid("tracestate value invalid"));
        }
        parsed.push(TraceStateMember {
            key: key.to_string(),
            value: member_value.to_string(),
        });
    }
    Ok(parsed)
}

pub fn parse_trace_state(value: &str) -> Result<Vec<TraceStateMember>> {
    validate_trace_state(Some(value))
}

fn format_members(members: &[TraceStateMember]) -> String {
    members
        .iter()
        .map(|member| format!("{}={}", member.key, member.value))
        .collect::<Vec<_>>()
        .join(",")
}

pub fn format_trace_state(members: &[TraceStateMember]) -> Result<String> {
    if members.is_empty() {
        return Ok(String::new());
    }
    let joined = format_members(members);
    let validated = validate_trace_state(Some(&joined))?;
    Ok(format_members(&validated))
}

pub fn encode_observation(
    trace_id: &str,
    span_id: &str,
    flags: &str,
    trace_state: Option<&str>,
) -> Result<BTreeMap<String, String>> {
    let trace_parent = format_trace_parent(trace_id, span_id, flags)?;
    let mut headers = BTreeMap::new();
    headers.insert("traceparent".to_string(), trace_parent);
    if let Some(state) = trace_state {
        let parsed = validate_trace_state(Some(state))?;
        if !parsed.is_empty() {
            headers.insert("tracestate".to_string(), format_members(&parsed));
        }
    }
    Ok(headers)
}

pub fn encode_observation_from_trace_parent(
    trace_parent: &str,
    trace_state: Option<&str>,
) -> Result<BTreeMap<String, String>> {
    let parsed = parse_trace_parent(trace_parent)?;
    encode_observation(
        &parsed.trace_id,
        &parsed.span_id,
        &parsed.flags,
        trace_state,
    )
}

pub fn decode_observation(headers: &BTreeMap<String, String>) -> Result<Observation> {
    let mut lowered = BTreeMap::new();
    for (key, value) in headers {
        if has_control(value) {
            return Err(invalid("header value contains control characters"));
        }
        lowered.insert(key.to_lowercase(), value);
    }
    let Some(raw_trace_parent) = lowered.get("traceparent") else {
        return Err(invalid("traceparent header is required"));
    };
    let parsed = parse_trace_parent(raw_trace_parent)?;
    let trace_state = match lowered.get("tracestate") {
        Some(state) => {
            let members = validate_trace_state(Some(state))?;
            Some(format_members(&members))
        }
        None => None,
    };
    Ok(Observation {
        trace_id: parsed.trace_id,
        span_id: parsed.span_id,
        flags: parsed.flags,
        sampled: parsed.sampled,
        trace_state,
    })
}

fn project_option(reference: &Option<Ref>) -> Option<Ref> {
    reference.as_ref().map(super::validation::project_ref)
}

pub fn encode_envelope(snapshot: &Snapshot) -> Result<Envelope> {
    let validated = validate_snapshot_with(snapshot, false)?;
    if validated.run_id.is_empty() || validated.root_run_id.is_empty() {
        return Err(invalid(
            "propagated snapshot requires runId and rootRunId",
        ));
    }
    if validated.domain_refs.len() > MAX_WORKER_ENVELOPE_DOMAIN_REFS {
        return Err(invalid("domainRefs exceeds propagation limit"));
    }
    if validated.causal_links.len() > MAX_PROPAGATION_CAUSAL_LINKS {
        return Err(invalid("causalLinks exceeds propagation limit"));
    }
    let envelope = Envelope {
        kind: PROPAGATION_KIND.to_string(),
        version: PROPAGATION_VERSION.to_string(),
        run_id: validated.run_id,
        root_run_id: validated.root_run_id,
        session_id: validated.session_id,
        correlation_ref: project_option(&validated.correlation_ref),
        session_ref: project_option(&validated.session_ref),
        process_ref: project_option(&validated.process_ref),
        checkpoint_ref: project_option(&validated.checkpoint_ref),
        domain_refs: validated.domain_refs.iter().map(super::validation::project_ref).collect(),
        causal_links: validated
            .causal_links
            .iter()
            .map(|link| CausalLink {
                kind: link.kind.clone(),
                target: super::validation::project_ref(&link.target),
            })
            .collect(),
    };
    if byte_len(&envelope.to_value()) > MAX_ENVELOPE_BYTES {
        return Err(invalid("envelope exceeds byte budget"));
    }
    Ok(envelope)
}

pub fn encode_envelope_value(snapshot: &Snapshot) -> Result<Value> {
    Ok(encode_envelope(snapshot)?.to_value())
}

pub fn decode_envelope(envelope: &Envelope) -> Result<Snapshot> {
    if envelope.kind != PROPAGATION_KIND || envelope.version != PROPAGATION_VERSION {
        return Err(invalid("envelope kind or version mismatch"));
    }
    if byte_len(&envelope.to_value()) > MAX_ENVELOPE_BYTES {
        return Err(invalid("envelope exceeds byte budget"));
    }
    if envelope.run_id.is_empty() || envelope.root_run_id.is_empty() {
        return Err(invalid("envelope requires runId and rootRunId"));
    }
    if envelope.domain_refs.len() > MAX_WORKER_ENVELOPE_DOMAIN_REFS {
        return Err(invalid(
            "envelope domainRefs exceeds propagation limit",
        ));
    }
    if envelope.causal_links.len() > MAX_PROPAGATION_CAUSAL_LINKS {
        return Err(invalid(
            "envelope causalLinks exceeds propagation limit",
        ));
    }
    let snapshot = Snapshot {
        run_id: envelope.run_id.clone(),
        root_run_id: envelope.root_run_id.clone(),
        session_id: envelope.session_id.clone(),
        correlation_ref: envelope.correlation_ref.clone(),
        session_ref: envelope.session_ref.clone(),
        process_ref: envelope.process_ref.clone(),
        checkpoint_ref: envelope.checkpoint_ref.clone(),
        domain_refs: envelope.domain_refs.clone(),
        causal_links: envelope.causal_links.clone(),
        ..Snapshot::default()
    };
    let mut validated = validate_snapshot_with(&snapshot, true)?;
    for reference in [
        &mut validated.correlation_ref,
        &mut validated.session_ref,
        &mut validated.process_ref,
        &mut validated.checkpoint_ref,
    ] {
        if let Some(reference) = reference {
            reference.verified = false;
        }
    }
    for reference in &mut validated.domain_refs {
        reference.verified = false;
    }
    for link in &mut validated.causal_links {
        link.target.verified = false;
    }
    Ok(validated)
}

pub fn decode_envelope_value(value: &Value) -> Result<Snapshot> {
    decode_envelope(&envelope_from_value(value)?)
}

pub fn encode_worker(snapshot: &Snapshot) -> Result<String> {
    let envelope = encode_envelope(snapshot)?;
    let encoded = canonical_json(&envelope.to_value());
    if encoded.len() > MAX_ENVELOPE_BYTES {
        return Err(invalid("worker envelope exceeds byte budget"));
    }
    Ok(encoded)
}

pub fn decode_worker(payload: &str) -> Result<Snapshot> {
    if payload.len() > MAX_ENVELOPE_BYTES {
        return Err(invalid("worker envelope exceeds byte budget"));
    }
    let value: Value =
        serde_json::from_str(payload).map_err(|_| invalid("worker payload is not valid JSON"))?;
    decode_envelope_value(&value)
}

pub fn encode_mcp_meta(snapshot: &Snapshot) -> Result<Value> {
    let envelope = encode_envelope(snapshot)?;
    let mut meta = serde_json::Map::new();
    meta.insert(MCP_META_KEY.to_string(), envelope.to_value());
    Ok(Value::Object(meta))
}

pub fn decode_mcp_meta(meta: &Value) -> Result<Snapshot> {
    let Some(map) = meta.as_object() else {
        return Err(invalid("MCP _meta must be an object"));
    };
    let Some(value) = map.get(MCP_META_KEY) else {
        return Err(invalid("MCP _meta missing correlation entry"));
    };
    decode_envelope_value(value)
}

fn adopt_ref(reference: &Option<Ref>) -> Option<Ref> {
    reference.as_ref().map(|reference| {
        let mut projected = super::validation::project_ref(reference);
        projected.verified = false;
        projected
    })
}

pub fn adopt_context(
    incoming: &Snapshot,
    local_run_id: &str,
    session_id: Option<&str>,
    host_scope_ref: Option<&Ref>,
) -> Result<Snapshot> {
    let incoming = validate_snapshot_with(incoming, true)?;
    if incoming.run_id.is_empty() {
        return Err(invalid("propagated context has no runId"));
    }
    let run_id = valid_id(local_run_id)?;
    if run_id == incoming.run_id {
        return Err(invalid("adopted runId must differ from propagated runId"));
    }
    let mut result = Snapshot {
        run_id: run_id.clone(),
        root_run_id: run_id,
        session_id: match session_id {
            Some(session) if !session.is_empty() => session.to_string(),
            _ => incoming.session_id.clone(),
        },
        correlation_ref: adopt_ref(&incoming.correlation_ref),
        session_ref: adopt_ref(&incoming.session_ref),
        process_ref: adopt_ref(&incoming.process_ref),
        checkpoint_ref: adopt_ref(&incoming.checkpoint_ref),
        ..Snapshot::default()
    };
    if let Some(scope) = host_scope_ref {
        result.scope_ref = Some(validate_ref(scope, &["scope"], false)?);
    }
    for reference in incoming
        .domain_refs
        .iter()
        .take(MAX_WORKER_ENVELOPE_DOMAIN_REFS)
    {
        let mut projected = super::validation::project_ref(reference);
        projected.verified = false;
        result.domain_refs.push(projected);
    }
    for link in &incoming.causal_links {
        let mut target = super::validation::project_ref(&link.target);
        target.verified = false;
        result
            .causal_links
            .push(CausalLink::new(link.kind.clone(), target));
    }
    let new_link = CausalLink::new(
        "links-run",
        Ref::new("praxo-core", "run", incoming.run_id.clone()).with_verified(false),
    );
    let duplicate = result
        .causal_links
        .iter()
        .any(|link| link_key(link) == link_key(&new_link));
    if !duplicate {
        result.causal_links.push(new_link);
    }
    if result.causal_links.len() > MAX_CAUSAL_LINKS {
        return Err(invalid("adopted causalLinks exceed snapshot limit"));
    }
    validate_snapshot_with(&result, false)
}

pub fn adopt_worker(
    payload: &str,
    local_run_id: &str,
    session_id: Option<&str>,
    host_scope_ref: Option<&Ref>,
) -> Result<Snapshot> {
    let incoming = decode_worker(payload)?;
    adopt_context(&incoming, local_run_id, session_id, host_scope_ref)
}

pub fn adopt_mcp_meta(
    meta: &Value,
    local_run_id: &str,
    session_id: Option<&str>,
    host_scope_ref: Option<&Ref>,
) -> Result<Snapshot> {
    let incoming = decode_mcp_meta(meta)?;
    adopt_context(&incoming, local_run_id, session_id, host_scope_ref)
}
