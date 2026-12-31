mod json;
mod mapping;
mod mapping_eidovela;
mod mapping_ontovela;
mod mapping_world;
mod propagation;
mod transitions;
mod types;
mod validation;

pub use json::{
    canonical_json, decode_causal_link_value, decode_host_context_value, decode_ref_value,
    decode_snapshot, decode_snapshot_value, encode_snapshot, envelope_from_value,
};
pub use mapping::{
    map_nomivela_evidence, map_ref, map_ref_fields, map_symbivela_record,
};
pub use mapping_eidovela::map_eidovela_context;
pub use mapping_ontovela::{
    map_kelivela_record, map_ontovela_assertion, map_ontovela_effect,
};
pub use mapping_world::{
    map_aegivela_record, map_harmovela_envelope, map_rheovela_record,
};
pub use propagation::{
    adopt_context, adopt_mcp_meta, adopt_worker, decode_envelope, decode_envelope_value,
    decode_mcp_meta, decode_observation, decode_worker, encode_envelope, encode_envelope_value,
    encode_mcp_meta, encode_observation, encode_observation_from_trace_parent, encode_worker,
    format_trace_parent, format_trace_state, parse_trace_parent, parse_trace_state,
    validate_trace_state,
};
pub use transitions::{
    add_causal_link, add_domain_ref, authorize_retry, resolve_context, resume_run, start_action,
    start_attempt, start_run,
};
pub use types::{
    CausalLink, Envelope, HostContext, Observation, Projection, ProjectionOptions, Ref,
    RetryDecision, RetryInput, Snapshot, TraceParent, TraceStateMember,
};
pub use validation::{
    project, project_ref, validate_causal_link, validate_id, validate_ref, validate_snapshot,
    validate_snapshot_untrusted,
};

use crate::errors::PraxoError;

pub const SPEC_VERSION: &str = "0.5.0";
pub const PROFILE_NAME: &str = "execution-correlation";
pub const PROPAGATION_VERSION: &str = "0.5.0";
pub const PROPAGATION_KIND: &str = "praxo/correlation";
pub const MCP_META_KEY: &str = "praxo.correlation/0.5.0";
pub const ERROR_INVALID: &str = "AGENT_CORRELATION_INVALID";
pub const ERROR_CONFLICT: &str = "AGENT_CORRELATION_CONFLICT";
pub const MAX_SNAPSHOT_BYTES: usize = 4096;
pub const MAX_ENVELOPE_BYTES: usize = 4096;
pub const MAX_DOMAIN_REFS: usize = 32;
pub const MAX_CAUSAL_LINKS: usize = 16;
pub const MAX_WORKER_ENVELOPE_DOMAIN_REFS: usize = 8;
pub const MAX_PROPAGATION_CAUSAL_LINKS: usize = 8;
pub const MAX_ID_LENGTH: usize = 128;
pub const MAX_SESSION_ID_LENGTH: usize = 128;
pub const MAX_REF_ID_LENGTH: usize = 256;
pub const MAX_REF_VERSION_LENGTH: usize = 64;
pub const MAX_TRACESTATE_BYTES: usize = 512;
pub const MAX_TRACESTATE_MEMBERS: usize = 32;

pub(crate) fn invalid(detail: impl AsRef<str>) -> PraxoError {
    let detail = detail.as_ref();
    if detail.is_empty() {
        PraxoError::new(ERROR_INVALID, ERROR_INVALID)
    } else {
        PraxoError::new(ERROR_INVALID, format!("{ERROR_INVALID}: {detail}"))
    }
}

pub(crate) fn conflict(detail: impl AsRef<str>) -> PraxoError {
    let detail = detail.as_ref();
    if detail.is_empty() {
        PraxoError::new(ERROR_CONFLICT, ERROR_CONFLICT)
    } else {
        PraxoError::new(ERROR_CONFLICT, format!("{ERROR_CONFLICT}: {detail}"))
    }
}

pub(crate) fn has_control(value: &str) -> bool {
    value
        .chars()
        .any(|character| (character as u32) < 32 || character == '\u{7f}')
}

pub fn new_id() -> String {
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::time::{SystemTime, UNIX_EPOCH};
    static SEQUENCE: AtomicU64 = AtomicU64::new(0);
    let sequence = SEQUENCE.fetch_add(1, Ordering::Relaxed) + 1;
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos() as u64;
    let mut state = sequence
        .wrapping_mul(0x9e3779b97f4a7c15)
        ^ nanos.rotate_left(17)
        ^ 0xbf58476d1ce4e5b9;
    let mut bytes = [0u8; 16];
    for byte in &mut bytes {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        *byte = (state & 0xff) as u8;
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let mut out = String::with_capacity(36);
    for (index, byte) in bytes.iter().enumerate() {
        if matches!(index, 4 | 6 | 8 | 10) {
            out.push('-');
        }
        out.push_str(&format!("{byte:02x}"));
    }
    out
}
