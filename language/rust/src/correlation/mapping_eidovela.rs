use serde_json::{json, Map, Value};

use crate::errors::Result;

use super::mapping::{
    bool_field, int_value, obj, text_label,
};
use super::{invalid, map_ref};

fn eidovela_instance(value: &Value) -> Result<Value> {
    let instance = obj(value, "EIDOVELA instance")?;
    let mut result = Map::new();
    result.insert(
        "instanceId".to_string(),
        json!(text_label(
            instance,
            "instanceId",
            "EIDOVELA instance instanceId"
        )?),
    );
    result.insert(
        "agentId".to_string(),
        json!(text_label(
            instance,
            "agentId",
            "EIDOVELA instance agentId"
        )?),
    );
    let state = text_label(instance, "state", "EIDOVELA instance state")?;
    if !["pending", "active", "quarantined", "terminated", "expired"]
        .contains(&state.as_str())
    {
        return Err(invalid(
            "EIDOVELA instance state not in frozen enum",
        ));
    }
    result.insert("state".to_string(), json!(state));
    result.insert(
        "generation".to_string(),
        json!(int_value(
            instance,
            "generation",
            "EIDOVELA instance generation"
        )?),
    );
    result.insert(
        "tokenable".to_string(),
        json!(bool_field(instance, "tokenable")?),
    );
    for key in [
        "namespace",
        "workloadRegistrationId",
        "workloadId",
        "artifactDigest",
        "attestationRef",
        "leaseExpiresAt",
    ] {
        if instance.contains_key(key) {
            result.insert(
                key.to_string(),
                json!(text_label(instance, key, &format!("EIDOVELA instance {key}"))?),
            );
        }
    }
    Ok(Value::Object(result))
}

pub fn map_eidovela_context(record: &Value, profile: &str) -> Result<Value> {
    let map = obj(record, "EIDOVELA verified context")?;
    if profile != "v2" && profile != "v3" {
        return Err(invalid("EIDOVELA profile must be v2 or v3"));
    }
    let issuer = text_label(map, "issuer", "EIDOVELA issuer")?;
    let identity_type = match map.get("identityType") {
        None => "",
        Some(Value::String(text)) => text.as_str(),
        Some(_) => {
            return Err(invalid(
                "EIDOVELA identityType not in frozen enum",
            ))
        }
    };
    if !["interactive", "autonomous", "digitalEmployee", ""]
        .contains(&identity_type)
    {
        return Err(invalid(
            "EIDOVELA identityType not in frozen enum",
        ));
    }
    let subject = match map.get("subjectRef") {
        Some(Value::Object(subject)) => Some(text_label(
            subject,
            "id",
            "EIDOVELA subjectRef.id",
        )?),
        Some(Value::String(_)) => {
            Some(text_label(map, "subjectRef", "EIDOVELA subjectRef")?)
        }
        Some(Value::Null) | None => None,
        Some(_) => {
            return Err(invalid(
                "EIDOVELA subjectRef must be a string or object",
            ))
        }
    };
    let namespace = if profile == "v3" {
        if map.contains_key("tenant_id") {
            return Err(invalid(
                "EIDOVELA v3 uses namespace, not legacy tenant_id",
            ));
        }
        Some(text_label(map, "namespace", "EIDOVELA v3 namespace")?)
    } else {
        None
    };
    if subject.is_none() {
        if profile != "v3"
            || identity_type != "autonomous"
            || !matches!(map.get("agentId"), Some(Value::String(_)))
        {
            return Err(invalid(
                "EIDOVELA verified context requires subjectRef unless autonomous v3",
            ));
        }
    }
    let mut result = Map::new();
    result.insert("profile".to_string(), json!(profile));
    result.insert("issuer".to_string(), json!(issuer));
    if let Some(subject_id) = &subject {
        let namespace_or_dash = namespace
            .as_deref()
            .filter(|value| !value.is_empty())
            .unwrap_or("-");
        let composite = format!("{issuer}:{namespace_or_dash}:{subject_id}");
        let mut payload = Map::new();
        payload.insert("id".to_string(), json!(composite));
        payload.insert("version".to_string(), json!(profile));
        payload.insert(
            "verified".to_string(),
            json!(if map.contains_key("verified") {
                bool_field(map, "verified")?
            } else {
                false
            }),
        );
        let principal = map_ref(
            "eidovela",
            "verifiedContext",
            &Value::Object(payload),
            false,
        )?;
        result.insert("principalRef".to_string(), principal.to_value());
    }
    result.insert(
        "namespace".to_string(),
        match &namespace {
            Some(value) => json!(value),
            None => Value::Null,
        },
    );
    for key in [
        "agentRef",
        "agentId",
        "registryClass",
        "authorityRootRef",
        "sponsorRef",
    ] {
        if map.contains_key(key) {
            result.insert(
                key.to_string(),
                json!(text_label(map, key, &format!("EIDOVELA {key}"))?),
            );
        }
    }
    if map.contains_key("agentClass") {
        let agent_class =
            text_label(map, "agentClass", "EIDOVELA agentClass")?;
        if !["twin", "service", "ephemeral"].contains(&agent_class.as_str()) {
            return Err(invalid(
                "EIDOVELA agentClass not in frozen enum",
            ));
        }
        result.insert("agentClass".to_string(), json!(agent_class));
    }
    if map.contains_key("identityType") {
        result.insert("identityType".to_string(), json!(identity_type));
        if identity_type == "autonomous" && map.contains_key("subjectRef") {
            return Err(invalid(
                "EIDOVELA autonomous identity must not carry subjectRef",
            ));
        }
    }
    if map.contains_key("agentState") {
        let state =
            text_label(map, "agentState", "EIDOVELA agentState")?;
        if ![
            "draft",
            "registered",
            "approved",
            "active",
            "suspended",
            "retired",
        ]
        .contains(&state.as_str())
        {
            return Err(invalid("EIDOVELA agentState not in frozen enum"));
        }
        result.insert("agentState".to_string(), json!(state));
    }
    if map.contains_key("identityState") {
        let state =
            text_label(map, "identityState", "EIDOVELA identityState")?;
        if !["allocated", "bound", "active", "suspended", "revoked"]
            .contains(&state.as_str())
        {
            return Err(invalid(
                "EIDOVELA identityState not in frozen enum",
            ));
        }
        result.insert("identityState".to_string(), json!(state));
    }
    for key in ["agentEpoch", "identityEpoch"] {
        if map.contains_key(key) {
            result.insert(
                key.to_string(),
                json!(int_value(map, key, key)?),
            );
        }
    }
    if map.contains_key("tokenable") {
        result.insert(
            "tokenable".to_string(),
            json!(bool_field(map, "tokenable")?),
        );
    }
    if let Some(instance) = map.get("instance") {
        result.insert("instance".to_string(), eidovela_instance(instance)?);
    }
    if profile == "v2" && map.contains_key("tenant_id") {
        let raw = map
            .get("tenant_id")
            .and_then(Value::as_str)
            .filter(|text| !text.trim().is_empty())
            .ok_or_else(|| invalid("EIDOVELA raw tenant_id invalid"))?;
        result.insert("rawTenantClaim".to_string(), json!(raw));
    }
    Ok(Value::Object(result))
}

