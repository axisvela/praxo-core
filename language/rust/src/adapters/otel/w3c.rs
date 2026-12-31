use std::collections::{BTreeMap, BTreeSet};

use crate::errors::{PraxoError, Result};

const MAX_TRACE_STATE_BYTES: usize = 512;
const MAX_TRACE_STATE_MEMBERS: usize = 32;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpanContext {
    pub trace_id: String,
    pub span_id: String,
    pub flags: String,
    pub trace_state: String,
}

impl SpanContext {
    pub fn new(trace_id: impl Into<String>, span_id: impl Into<String>) -> Self {
        Self {
            trace_id: trace_id.into(),
            span_id: span_id.into(),
            flags: "01".to_string(),
            trace_state: String::new(),
        }
    }

    pub fn with_flags(mut self, flags: impl Into<String>) -> Self {
        self.flags = flags.into();
        self
    }

    pub fn with_trace_state(mut self, trace_state: impl Into<String>) -> Self {
        self.trace_state = trace_state.into();
        self
    }

    pub fn sampled(&self) -> bool {
        let flags = if self.flags.is_empty() {
            "00"
        } else {
            &self.flags
        };
        flags
            .as_bytes()
            .last()
            .is_some_and(|value| {
                let digit = match value {
                    b'0'..=b'9' => value - b'0',
                    b'a'..=b'f' => value - b'a' + 10,
                    _ => return false,
                };
                digit & 1 == 1
            })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpanLink {
    pub context: SpanContext,
}

impl SpanLink {
    pub fn new(context: SpanContext) -> Self {
        Self { context }
    }

    pub fn from_ids(trace_id: impl Into<String>, span_id: impl Into<String>) -> Self {
        Self::new(SpanContext::new(trace_id, span_id))
    }
}

#[derive(Debug, Clone, Default)]
pub struct W3cPropagator;

impl W3cPropagator {
    pub fn new() -> Self {
        Self
    }

    pub fn inject(&self, context: &SpanContext) -> Result<BTreeMap<String, String>> {
        let trace_parent = format_trace_parent(
            &context.trace_id,
            &context.span_id,
            &context.flags,
        )?;
        let mut headers = BTreeMap::new();
        headers.insert("traceparent".to_string(), trace_parent);
        if !context.trace_state.is_empty() {
            headers.insert(
                "tracestate".to_string(),
                format_trace_state(&context.trace_state)?,
            );
        }
        Ok(headers)
    }

    pub fn extract(
        &self,
        headers: &BTreeMap<String, String>,
    ) -> Result<Option<SpanContext>> {
        let mut lowered = BTreeMap::new();
        for (key, value) in headers {
            if has_control(value) {
                return Err(invalid("header value contains control characters"));
            }
            lowered.insert(key.to_lowercase(), value.as_str());
        }
        let Some(raw_trace_parent) = lowered.get("traceparent") else {
            return Ok(None);
        };
        let (trace_id, span_id, flags) = parse_trace_parent(raw_trace_parent)?;
        let mut trace_state = String::new();
        if let Some(raw_state) = lowered.get("tracestate") {
            if !raw_state.is_empty() {
                trace_state = format_trace_state(raw_state)?;
            }
        }
        Ok(Some(SpanContext {
            trace_id: trace_id.to_string(),
            span_id: span_id.to_string(),
            flags: flags.to_string(),
            trace_state,
        }))
    }
}

fn parse_trace_parent(value: &str) -> Result<(&str, &str, &str)> {
    if value.len() > 55 {
        return Err(invalid("traceparent must be strict lowercase version 00"));
    }
    let parts: Vec<&str> = value.split('-').collect();
    if parts.len() != 4 || parts[0] != "00" {
        return Err(invalid("traceparent must be strict lowercase version 00"));
    }
    let trace_id = parts[1];
    let span_id = parts[2];
    let flags = parts[3];
    if !lower_hex(trace_id, 32)
        || !lower_hex(span_id, 16)
        || !lower_hex(flags, 2)
        || zero_hex(trace_id)
        || zero_hex(span_id)
    {
        return Err(invalid("traceparent must be strict lowercase version 00"));
    }
    Ok((trace_id, span_id, flags))
}

fn format_trace_parent(
    trace_id: &str,
    span_id: &str,
    flags: &str,
) -> Result<String> {
    if !lower_hex(trace_id, 32) || zero_hex(trace_id) {
        return Err(invalid(
            "trace-id must be 32 lowercase non-zero hex characters",
        ));
    }
    if !lower_hex(span_id, 16) || zero_hex(span_id) {
        return Err(invalid(
            "span-id must be 16 lowercase non-zero hex characters",
        ));
    }
    let flags = if flags.is_empty() { "01" } else { flags };
    if !lower_hex(flags, 2) {
        return Err(invalid("trace flags must be 2 lowercase hex characters"));
    }
    let value = format!("00-{trace_id}-{span_id}-{flags}");
    parse_trace_parent(&value)?;
    Ok(value)
}

fn format_trace_state(value: &str) -> Result<String> {
    if value.trim().is_empty() {
        return Err(invalid("tracestate must not be empty when present"));
    }
    if has_control(value) {
        return Err(invalid("tracestate contains control characters"));
    }
    if value.len() > MAX_TRACE_STATE_BYTES {
        return Err(invalid("tracestate exceeds byte limit"));
    }
    let parts: Vec<&str> = value.split(',').collect();
    if parts.len() > MAX_TRACE_STATE_MEMBERS {
        return Err(invalid("tracestate exceeds member limit"));
    }
    let mut seen = BTreeSet::new();
    let mut normalized = Vec::with_capacity(parts.len());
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
        normalized.push(format!("{key}={member_value}"));
    }
    Ok(normalized.join(","))
}

fn valid_trace_state_key(key: &str) -> bool {
    if let Some((tenant, system)) = key.split_once('@') {
        return valid_tenant(tenant) && valid_system(system);
    }
    let mut chars = key.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !first.is_ascii_lowercase() {
        return false;
    }
    if key.len() > 256 {
        return false;
    }
    chars.all(|character| {
        character.is_ascii_lowercase()
            || character.is_ascii_digit()
            || matches!(character, '_' | '*' | '/' | ':' | '-')
    })
}

fn valid_tenant(tenant: &str) -> bool {
    let mut chars = tenant.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !(first.is_ascii_lowercase() || first.is_ascii_digit()) {
        return false;
    }
    chars.all(|character| {
        character.is_ascii_lowercase()
            || character.is_ascii_digit()
            || matches!(character, '_' | '-')
    })
}

fn valid_system(system: &str) -> bool {
    let mut chars = system.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !first.is_ascii_lowercase() || system.len() > 256 {
        return false;
    }
    chars.all(|character| {
        character.is_ascii_lowercase()
            || character.is_ascii_digit()
            || matches!(character, '_' | '*' | '-')
    })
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

fn lower_hex(value: &str, length: usize) -> bool {
    value.len() == length
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

fn zero_hex(value: &str) -> bool {
    value.bytes().all(|byte| byte == b'0')
}

fn has_control(value: &str) -> bool {
    value
        .chars()
        .any(|character| (character as u32) < 32 || character == '\u{7f}')
}

fn invalid(detail: &str) -> PraxoError {
    PraxoError::new(
        "AGENT_CORRELATION_INVALID",
        format!("correlation: {detail}"),
    )
}
