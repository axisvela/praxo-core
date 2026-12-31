use crate::errors::Result;

use super::json::byte_len;
use super::types::{CausalLink, Projection, ProjectionOptions, Ref, Snapshot};
use super::{conflict, has_control, invalid, MAX_REF_ID_LENGTH, MAX_REF_VERSION_LENGTH};

pub(crate) const REF_TYPES: &[&str] = &[
    "scope",
    "correlation",
    "session",
    "process",
    "checkpoint",
    "run",
    "event",
    "namespace",
    "registryAgent",
    "principal",
    "instance",
    "policyEvaluation",
    "policyDecision",
    "approval",
    "grant",
    "humanDecision",
    "effect",
    "receipt",
    "operation",
    "twin",
    "assertion",
    "snapshot",
    "sandbox",
    "external",
];

pub(crate) fn causal_edge_targets(kind: &str) -> Option<&'static [&'static str]> {
    match kind {
        "triggered-by" => Some(&["event", "operation", "process"]),
        "retry-of" => Some(&["run", "operation"]),
        "resume-of" => Some(&["run", "checkpoint"]),
        "compensates" => Some(&["effect", "operation"]),
        "authorized-by" => Some(&["policyDecision"]),
        "approved-by" => Some(&["approval"]),
        "human-decided-by" => Some(&["humanDecision"]),
        "evaluated-by" => Some(&["policyEvaluation"]),
        "observes" => Some(&["effect", "receipt", "assertion"]),
        "links-run" => Some(&["run"]),
        _ => None,
    }
}

pub(crate) const EFFECT_CERTAINTIES: &[&str] = &[
    "not-started",
    "proven-no-effect",
    "committed",
    "unknown",
];

pub(crate) const WORLD_STATE_KINDS: &[&str] = &[
    "observed",
    "reported",
    "derived",
    "inferred",
    "predicted",
    "simulated",
];

pub(crate) const WORLD_BASIS_STATUSES: &[&str] =
    &["ready", "stale", "unknown", "conflicted"];

pub(crate) const REAL_BASIS_ALLOWED_KINDS: &[&str] =
    &["observed", "reported", "derived"];

pub(crate) fn valid_id(value: &str) -> Result<String> {
    if value.is_empty() || value != value.trim() {
        return Err(invalid("id must be a non-empty trimmed string"));
    }
    if value.len() > 128
        || has_control(value)
        || !value.bytes().all(|byte| {
            byte.is_ascii_alphanumeric()
                || matches!(byte, b'.' | b'_' | b':' | b'-')
        })
    {
        return Err(invalid("id format rejected"));
    }
    Ok(value.to_string())
}

pub fn validate_id(value: &str) -> Result<String> {
    valid_id(value)
}

pub(crate) fn valid_session_id(value: &str) -> Result<String> {
    if value.is_empty()
        || value.len() > 128
        || value != value.trim()
        || has_control(value)
    {
        return Err(invalid("sessionId invalid"));
    }
    Ok(value.to_string())
}

fn valid_source(value: &str) -> bool {
    if value.is_empty() || value.len() > 64 {
        return false;
    }
    let mut bytes = value.bytes();
    let Some(first) = bytes.next() else {
        return false;
    };
    if !first.is_ascii_lowercase() && !first.is_ascii_digit() {
        return false;
    }
    bytes.all(|byte| {
        byte.is_ascii_lowercase()
            || byte.is_ascii_digit()
            || matches!(byte, b'.' | b'_' | b'-')
    })
}

fn valid_ref_type(value: &str) -> bool {
    if value.is_empty() || value.len() > 64 {
        return false;
    }
    let mut chars = value.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    first.is_ascii_lowercase()
        && chars.all(|character| character.is_ascii_alphanumeric())
        && REF_TYPES.contains(&value)
}

pub fn validate_ref(
    reference: &Ref,
    allowed_types: &[&str],
    untrusted: bool,
) -> Result<Ref> {
    if !valid_source(&reference.source) {
        return Err(invalid("ref source invalid"));
    }
    if !valid_ref_type(&reference.kind) {
        return Err(invalid("ref type not in frozen enum"));
    }
    if !allowed_types.is_empty() && !allowed_types.contains(&reference.kind.as_str()) {
        return Err(invalid("ref type not allowed for this field or edge"));
    }
    if reference.id.is_empty()
        || reference.id != reference.id.trim()
        || reference.id.len() > MAX_REF_ID_LENGTH
        || has_control(&reference.id)
    {
        return Err(invalid("ref id invalid"));
    }
    if !reference.version.is_empty()
        && (reference.version.len() > MAX_REF_VERSION_LENGTH
            || has_control(&reference.version))
    {
        return Err(invalid("ref version invalid"));
    }
    Ok(Ref {
        source: reference.source.clone(),
        kind: reference.kind.clone(),
        id: reference.id.clone(),
        version: reference.version.clone(),
        verified: if untrusted { false } else { reference.verified },
    })
}

pub fn project_ref(reference: &Ref) -> Ref {
    Ref {
        source: reference.source.clone(),
        kind: reference.kind.clone(),
        id: reference.id.clone(),
        version: reference.version.clone(),
        verified: false,
    }
}

pub(crate) fn validate_link(link: &CausalLink, untrusted: bool) -> Result<CausalLink> {
    let Some(allowed) = causal_edge_targets(&link.kind) else {
        return Err(invalid("causal edge type not in frozen enum"));
    };
    let target = validate_ref(&link.target, allowed, untrusted)?;
    Ok(CausalLink {
        kind: link.kind.clone(),
        target,
    })
}

pub fn validate_causal_link(link: &CausalLink, untrusted: bool) -> Result<CausalLink> {
    validate_link(link, untrusted)
}

fn optional_id(value: &str) -> Result<String> {
    if value.is_empty() {
        Ok(String::new())
    } else {
        valid_id(value)
    }
}

pub(crate) fn validate_snapshot_with(snapshot: &Snapshot, untrusted: bool) -> Result<Snapshot> {
    let mut out = Snapshot::default();
    out.run_id = optional_id(&snapshot.run_id)?;
    out.root_run_id = optional_id(&snapshot.root_run_id)?;
    out.parent_run_id = optional_id(&snapshot.parent_run_id)?;
    out.action_id = optional_id(&snapshot.action_id)?;
    out.attempt_id = optional_id(&snapshot.attempt_id)?;
    out.session_id = if snapshot.session_id.is_empty() {
        String::new()
    } else {
        valid_session_id(&snapshot.session_id)?
    };
    if !out.run_id.is_empty() && out.run_id == out.parent_run_id {
        return Err(invalid("run cannot be its own parent"));
    }
    out.scope_ref = match &snapshot.scope_ref {
        Some(value) => Some(validate_ref(value, &["scope"], untrusted)?),
        None => None,
    };
    out.correlation_ref = match &snapshot.correlation_ref {
        Some(value) => Some(validate_ref(value, &["correlation"], untrusted)?),
        None => None,
    };
    out.session_ref = match &snapshot.session_ref {
        Some(value) => Some(validate_ref(value, &["session"], untrusted)?),
        None => None,
    };
    out.process_ref = match &snapshot.process_ref {
        Some(value) => Some(validate_ref(value, &["process"], untrusted)?),
        None => None,
    };
    out.checkpoint_ref = match &snapshot.checkpoint_ref {
        Some(value) => Some(validate_ref(value, &["checkpoint"], untrusted)?),
        None => None,
    };
    if snapshot.domain_refs.len() > super::MAX_DOMAIN_REFS {
        return Err(invalid("domainRefs exceeds limit"));
    }
    let mut merged_refs: Vec<Ref> = Vec::new();
    for item in &snapshot.domain_refs {
        let validated = validate_ref(item, &[], untrusted)?;
        let key = ref_key(&validated);
        if !merged_refs.iter().any(|existing| ref_key(existing) == key) {
            merged_refs.push(validated);
        }
    }
    out.domain_refs = merged_refs;
    if snapshot.causal_links.len() > super::MAX_CAUSAL_LINKS {
        return Err(invalid("causalLinks exceeds limit"));
    }
    let mut merged_links: Vec<CausalLink> = Vec::new();
    for item in &snapshot.causal_links {
        let validated = validate_link(item, untrusted)?;
        let key = link_key(&validated);
        if !merged_links.iter().any(|existing| link_key(existing) == key) {
            merged_links.push(validated);
        }
    }
    out.causal_links = merged_links;
    if byte_len(&out.to_value()) > super::MAX_SNAPSHOT_BYTES {
        return Err(invalid("snapshot exceeds byte budget"));
    }
    Ok(out)
}

pub fn validate_snapshot(snapshot: &Snapshot) -> Result<Snapshot> {
    validate_snapshot_with(snapshot, false)
}

pub fn validate_snapshot_untrusted(snapshot: &Snapshot) -> Result<Snapshot> {
    validate_snapshot_with(snapshot, true)
}

pub(crate) fn ref_key(reference: &Ref) -> String {
    format!(
        "{}\0{}\0{}\0{}",
        reference.source, reference.kind, reference.id, reference.version
    )
}

pub(crate) fn link_key(link: &CausalLink) -> String {
    format!("{}\0{}", link.kind, ref_key(&link.target))
}

pub(crate) fn check_conflict_text(left: &str, right: &str, field: &str) -> Result<()> {
    if !left.is_empty() && !right.is_empty() && left != right {
        return Err(conflict(format!(
            "explicit and ambient disagree on {field}"
        )));
    }
    Ok(())
}

pub(crate) fn check_conflict_ref(
    left: &Option<Ref>,
    right: &Option<Ref>,
    field: &str,
) -> Result<()> {
    if let (Some(left), Some(right)) = (left, right) {
        if ref_key(left) != ref_key(right) {
            return Err(conflict(format!(
                "explicit and ambient disagree on {field}"
            )));
        }
    }
    Ok(())
}

pub fn project(snapshot: &Snapshot, options: &ProjectionOptions) -> Result<Projection> {
    let validated = validate_snapshot_with(snapshot, false)?;
    Ok(Projection {
        spec_version: super::SPEC_VERSION.to_string(),
        run_id: validated.run_id,
        root_run_id: validated.root_run_id,
        parent_run_id: validated.parent_run_id,
        action_id: validated.action_id,
        attempt_id: validated.attempt_id,
        session_id: validated.session_id,
        scope_ref: if options.include_scope_ref {
            validated.scope_ref.as_ref().map(project_ref)
        } else {
            None
        },
        correlation_ref: validated.correlation_ref.as_ref().map(project_ref),
        session_ref: validated.session_ref.as_ref().map(project_ref),
        process_ref: validated.process_ref.as_ref().map(project_ref),
        checkpoint_ref: validated.checkpoint_ref.as_ref().map(project_ref),
        domain_refs: if options.include_domain_refs {
            validated.domain_refs.iter().map(project_ref).collect()
        } else {
            Vec::new()
        },
        causal_links: validated
            .causal_links
            .iter()
            .map(|link| CausalLink {
                kind: link.kind.clone(),
                target: project_ref(&link.target),
            })
            .collect(),
    })
}
