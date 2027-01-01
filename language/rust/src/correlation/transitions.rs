use crate::errors::Result;

use super::types::{
    CausalLink, HostContext, Ref, RetryDecision, RetryInput, Snapshot,
};
use super::validation::{
    check_conflict_ref, check_conflict_text, link_key, ref_key, valid_id,
    validate_causal_link, validate_ref, validate_snapshot_with, EFFECT_CERTAINTIES,
};
use super::{invalid, MAX_CAUSAL_LINKS, MAX_DOMAIN_REFS};

fn host_ref(reference: &Option<Ref>, allowed: &[&str]) -> Result<Option<Ref>> {
    match reference {
        Some(reference) => Ok(Some(validate_ref(reference, allowed, false)?)),
        None => Ok(None),
    }
}

fn copy_ref(reference: &Option<Ref>) -> Option<Ref> {
    reference.clone()
}

pub fn start_run(
    parent: Option<&Snapshot>,
    run_id: &str,
    session_id: Option<&str>,
    host: &HostContext,
) -> Result<Snapshot> {
    let validated_run_id = valid_id(run_id)?;
    let scope_ref = host_ref(&host.scope_ref, &["scope"])?;
    let correlation_ref = host_ref(&host.correlation_ref, &["correlation"])?;
    let session_ref = host_ref(&host.session_ref, &["session"])?;
    let process_ref = host_ref(&host.process_ref, &["process"])?;
    let mut result = Snapshot {
        run_id: validated_run_id.clone(),
        root_run_id: validated_run_id.clone(),
        session_id: session_id.unwrap_or("").to_string(),
        ..Snapshot::default()
    };
    if let Some(parent) = parent {
        let validated_parent = validate_snapshot_with(parent, false)?;
        if validated_parent.run_id.is_empty() {
            return Err(invalid("parent run has no runId"));
        }
        if validated_parent.run_id == validated_run_id {
            return Err(invalid("spawn runId must differ from parent runId"));
        }
        result = Snapshot {
            run_id: validated_run_id,
            root_run_id: if validated_parent.root_run_id.is_empty() {
                validated_parent.run_id.clone()
            } else {
                validated_parent.root_run_id.clone()
            },
            parent_run_id: validated_parent.run_id.clone(),
            session_id: match session_id {
                Some(session) => session.to_string(),
                None => validated_parent.session_id.clone(),
            },
            scope_ref: copy_ref(&validated_parent.scope_ref),
            correlation_ref: copy_ref(&validated_parent.correlation_ref),
            session_ref: copy_ref(&validated_parent.session_ref),
            process_ref: copy_ref(&validated_parent.process_ref),
            ..Snapshot::default()
        };
    }
    if let Some(value) = scope_ref {
        result.scope_ref = Some(value);
    }
    if let Some(value) = correlation_ref {
        result.correlation_ref = Some(value);
    }
    if let Some(value) = session_ref {
        result.session_ref = Some(value);
    }
    if let Some(value) = process_ref {
        result.process_ref = Some(value);
    }
    validate_snapshot_with(&result, false)
}

pub fn start_action(snapshot: &Snapshot, action_id: &str) -> Result<Snapshot> {
    let mut result = validate_snapshot_with(snapshot, false)?;
    result.action_id = valid_id(action_id)?;
    result.attempt_id.clear();
    validate_snapshot_with(&result, false)
}

pub fn start_attempt(snapshot: &Snapshot, attempt_id: &str) -> Result<Snapshot> {
    let mut result = validate_snapshot_with(snapshot, false)?;
    if result.action_id.is_empty() {
        return Err(invalid("attempt requires actionId"));
    }
    let validated_attempt = valid_id(attempt_id)?;
    if validated_attempt == result.attempt_id {
        return Err(invalid("attemptId must be fresh per dispatch"));
    }
    result.attempt_id = validated_attempt;
    validate_snapshot_with(&result, false)
}

pub fn authorize_retry(input: &RetryInput) -> Result<RetryDecision> {
    if !EFFECT_CERTAINTIES.contains(&input.effect_certainty.as_str()) {
        return Err(invalid("unknown effectCertainty"));
    }
    if input.effect_certainty == "committed" {
        return Ok(RetryDecision {
            allow_retry: false,
            reason: "committed-effect".to_string(),
        });
    }
    if input.effect_certainty == "not-started"
        || input.effect_certainty == "proven-no-effect"
    {
        return Ok(RetryDecision {
            allow_retry: true,
            reason: "no-effect-evidence".to_string(),
        });
    }
    if input.reconciled && input.effect_confirmed_absent {
        return Ok(RetryDecision {
            allow_retry: true,
            reason: "reconciled-absent".to_string(),
        });
    }
    if input.idempotent && input.has_idempotency_key {
        return Ok(RetryDecision {
            allow_retry: true,
            reason: "idempotency-key".to_string(),
        });
    }
    Ok(RetryDecision {
        allow_retry: false,
        reason: "unknown-effect-no-idempotency".to_string(),
    })
}

pub fn resume_run(
    previous: &Snapshot,
    new_run_id: &str,
    checkpoint_ref: Option<&Ref>,
    relation: &str,
    host_scope_ref: Option<&Ref>,
) -> Result<Snapshot> {
    let previous = validate_snapshot_with(previous, false)?;
    if previous.run_id.is_empty() {
        return Err(invalid("previous run has no runId"));
    }
    let new_run_id = valid_id(new_run_id)?;
    if new_run_id == previous.run_id {
        return Err(invalid("resume must mint a new runId"));
    }
    let relation = if relation.is_empty() {
        "resume-of"
    } else {
        relation
    };
    if relation != "resume-of" && relation != "retry-of" {
        return Err(invalid("resume relation must be resume-of or retry-of"));
    }
    let mut result = Snapshot {
        run_id: new_run_id.clone(),
        root_run_id: new_run_id,
        session_id: previous.session_id.clone(),
        correlation_ref: copy_ref(&previous.correlation_ref),
        process_ref: copy_ref(&previous.process_ref),
        ..Snapshot::default()
    };
    result.causal_links.push(CausalLink::new(
        relation,
        Ref::new("praxo-core", "run", previous.run_id.clone())
            .with_verified(true),
    ));
    if let Some(checkpoint) = checkpoint_ref {
        let validated = validate_ref(checkpoint, &["checkpoint"], false)?;
        result.checkpoint_ref = Some(validated.clone());
        result
            .causal_links
            .push(CausalLink::new(relation, validated));
    }
    if let Some(scope) = host_scope_ref {
        result.scope_ref = Some(validate_ref(scope, &["scope"], false)?);
    }
    validate_snapshot_with(&result, false)
}

pub fn add_causal_link(
    snapshot: &Snapshot,
    link: &CausalLink,
    untrusted: bool,
) -> Result<Snapshot> {
    let mut result = validate_snapshot_with(snapshot, false)?;
    let item = validate_causal_link(link, untrusted)?;
    let key = link_key(&item);
    if result
        .causal_links
        .iter()
        .any(|existing| link_key(existing) == key)
    {
        return validate_snapshot_with(&result, false);
    }
    if result.causal_links.len() >= MAX_CAUSAL_LINKS {
        return Err(invalid("causalLinks limit reached"));
    }
    result.causal_links.push(item);
    validate_snapshot_with(&result, false)
}

pub fn add_domain_ref(
    snapshot: &Snapshot,
    reference: &Ref,
    untrusted: bool,
) -> Result<Snapshot> {
    let mut result = validate_snapshot_with(snapshot, false)?;
    let item = validate_ref(reference, &[], untrusted)?;
    let key = ref_key(&item);
    if let Some(existing) = result
        .domain_refs
        .iter_mut()
        .find(|existing| ref_key(existing) == key)
    {
        existing.verified = existing.verified && item.verified;
        return validate_snapshot_with(&result, false);
    }
    if result.domain_refs.len() >= MAX_DOMAIN_REFS {
        return Err(invalid("domainRefs limit reached"));
    }
    result.domain_refs.push(item);
    validate_snapshot_with(&result, false)
}

fn merge_ref_pair(ambient: &Option<Ref>, explicit: &Option<Ref>) -> Option<Ref> {
    match (ambient, explicit) {
        (Some(ambient), Some(explicit)) => Some(Ref {
            verified: ambient.verified && explicit.verified,
            ..explicit.clone()
        }),
        (None, Some(explicit)) => Some(explicit.clone()),
        (Some(ambient), None) => Some(ambient.clone()),
        (None, None) => None,
    }
}

pub fn resolve_context(
    explicit: Option<&Snapshot>,
    ambient: Option<&Snapshot>,
    untrusted_explicit: bool,
) -> Result<Snapshot> {
    if explicit.is_none() && ambient.is_none() {
        return Err(invalid("no context provided"));
    }
    let ambient = match ambient {
        Some(value) => Some(validate_snapshot_with(value, false)?),
        None => None,
    };
    let explicit = match explicit {
        Some(value) => Some(validate_snapshot_with(value, untrusted_explicit)?),
        None => None,
    };
    let Some(explicit) = explicit else {
        return Ok(ambient.expect("ambient exists"));
    };
    let Some(ambient) = ambient else {
        return Ok(explicit);
    };
    check_conflict_text(&ambient.run_id, &explicit.run_id, "runId")?;
    check_conflict_text(&ambient.root_run_id, &explicit.root_run_id, "rootRunId")?;
    check_conflict_text(&ambient.session_id, &explicit.session_id, "sessionId")?;
    check_conflict_text(
        &ambient.parent_run_id,
        &explicit.parent_run_id,
        "parentRunId",
    )?;
    check_conflict_ref(&ambient.scope_ref, &explicit.scope_ref, "scopeRef")?;
    check_conflict_ref(
        &ambient.correlation_ref,
        &explicit.correlation_ref,
        "correlationRef",
    )?;
    check_conflict_ref(&ambient.session_ref, &explicit.session_ref, "sessionRef")?;
    check_conflict_ref(&ambient.process_ref, &explicit.process_ref, "processRef")?;
    check_conflict_ref(
        &ambient.checkpoint_ref,
        &explicit.checkpoint_ref,
        "checkpointRef",
    )?;
    let mut merged = ambient.clone();
    if merged.run_id.is_empty() {
        merged.run_id = explicit.run_id.clone();
    }
    if merged.root_run_id.is_empty() {
        merged.root_run_id = explicit.root_run_id.clone();
    }
    if merged.session_id.is_empty() {
        merged.session_id = explicit.session_id.clone();
    }
    if merged.parent_run_id.is_empty() {
        merged.parent_run_id = explicit.parent_run_id.clone();
    }
    if !explicit.action_id.is_empty() {
        merged.action_id = explicit.action_id.clone();
    }
    if !explicit.attempt_id.is_empty() {
        merged.attempt_id = explicit.attempt_id.clone();
    }
    merged.scope_ref = merge_ref_pair(&ambient.scope_ref, &explicit.scope_ref);
    merged.correlation_ref =
        merge_ref_pair(&ambient.correlation_ref, &explicit.correlation_ref);
    merged.session_ref = merge_ref_pair(&ambient.session_ref, &explicit.session_ref);
    merged.process_ref = merge_ref_pair(&ambient.process_ref, &explicit.process_ref);
    merged.checkpoint_ref =
        merge_ref_pair(&ambient.checkpoint_ref, &explicit.checkpoint_ref);
    let mut domain_refs: Vec<Ref> = Vec::new();
    for reference in &ambient.domain_refs {
        if !domain_refs
            .iter()
            .any(|existing| ref_key(existing) == ref_key(reference))
        {
            domain_refs.push(reference.clone());
        }
    }
    for reference in &explicit.domain_refs {
        let key = ref_key(reference);
        if let Some(existing) = domain_refs
            .iter_mut()
            .find(|existing| ref_key(existing) == key)
        {
            existing.verified = existing.verified || reference.verified;
        } else {
            domain_refs.push(reference.clone());
        }
    }
    if !domain_refs.is_empty() {
        merged.domain_refs = domain_refs;
    }
    let mut links: Vec<CausalLink> = Vec::new();
    for link in ambient
        .causal_links
        .iter()
        .chain(explicit.causal_links.iter())
    {
        let key = link_key(link);
        if let Some(existing) = links.iter_mut().find(|existing| link_key(existing) == key) {
            *existing = link.clone();
        } else {
            links.push(link.clone());
        }
    }
    if !links.is_empty() {
        merged.causal_links = links;
    }
    validate_snapshot_with(&merged, false)
}
