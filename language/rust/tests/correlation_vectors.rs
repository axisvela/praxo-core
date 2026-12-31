use std::collections::BTreeMap;
use std::path::PathBuf;

use praxo_core::correlation::{
    adopt_mcp_meta, adopt_worker, authorize_retry, decode_causal_link_value,
    decode_envelope_value, decode_host_context_value, decode_mcp_meta, decode_observation,
    decode_ref_value, decode_snapshot_value, decode_worker, encode_mcp_meta, encode_observation,
    encode_observation_from_trace_parent, encode_worker, format_trace_parent,
    map_aegivela_record, map_eidovela_context, map_harmovela_envelope, map_kelivela_record,
    map_nomivela_evidence, map_ontovela_assertion, map_ontovela_effect, map_ref,
    map_rheovela_record, map_symbivela_record, parse_trace_parent, project,
    validate_trace_state, ProjectionOptions, RetryInput,
};
use praxo_core::errors::PraxoError;
use serde_json::{json, Map, Value};

fn contract_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../spec/contract-0.5.0")
}

fn string_or_empty(value: Option<&Value>) -> String {
    value
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string()
}

fn optional_string(data: &Map<String, Value>, key: &str) -> praxo_core::errors::Result<Option<String>> {
    match data.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(text)) => Ok(Some(text.clone())),
        Some(_) => Err(PraxoError::new(
            "AGENT_CORRELATION_INVALID",
            format!("{key} must be a string"),
        )),
    }
}

fn boolean(
    data: &Map<String, Value>,
    key: &str,
    fallback: bool,
) -> praxo_core::errors::Result<bool> {
    match data.get(key) {
        None => Ok(fallback),
        Some(Value::Bool(flag)) => Ok(*flag),
        Some(_) => Err(PraxoError::new(
            "AGENT_CORRELATION_INVALID",
            format!("{key} must be boolean"),
        )),
    }
}

fn record(value: Option<&Value>) -> praxo_core::errors::Result<&Value> {
    match value {
        Some(value) if value.is_object() => Ok(value),
        _ => Err(PraxoError::new(
            "AGENT_CORRELATION_INVALID",
            "product record must be an object",
        )),
    }
}

fn retry_input(data: &Map<String, Value>) -> praxo_core::errors::Result<RetryInput> {
    let Some(Value::String(certainty)) = data.get("effectCertainty") else {
        return Err(PraxoError::new(
            "AGENT_CORRELATION_INVALID",
            "unknown effectCertainty",
        ));
    };
    Ok(RetryInput {
        effect_certainty: certainty.clone(),
        idempotent: boolean(data, "idempotent", false)?,
        has_idempotency_key: boolean(data, "hasIdempotencyKey", false)?,
        reconciled: boolean(data, "reconciled", false)?,
        effect_confirmed_absent: boolean(data, "effectConfirmedAbsent", false)?,
    })
}

fn encode_observation_case(data: &Map<String, Value>) -> praxo_core::errors::Result<Value> {
    let trace_state = optional_string(data, "tracestate")?;
    if let Some(trace_parent) = data.get("traceparent").filter(|value| !value.is_null()) {
        let Some(trace_parent) = trace_parent.as_str() else {
            return Err(PraxoError::new(
                "AGENT_CORRELATION_INVALID",
                "traceparent invalid",
            ));
        };
        if data.get("trace_id").is_some_and(|value| !value.is_null())
            || data.get("span_id").is_some_and(|value| !value.is_null())
        {
            return Err(PraxoError::new(
                "AGENT_CORRELATION_INVALID",
                "provide traceparent or trace_id/span_id, not both",
            ));
        }
        let headers = encode_observation_from_trace_parent(
            trace_parent,
            trace_state.as_deref(),
        )?;
        return Ok(Value::Object(
            headers.into_iter().map(|(k, v)| (k, Value::String(v))).collect(),
        ));
    }
    let flags = match data.get("flags") {
        None => "01".to_string(),
        Some(Value::String(flags)) => flags.clone(),
        Some(_) => {
            return Err(PraxoError::new(
                "AGENT_CORRELATION_INVALID",
                "trace flags invalid",
            ))
        }
    };
    let trace_id = optional_string(data, "trace_id")?;
    let span_id = optional_string(data, "span_id")?;
    let headers = encode_observation(
        trace_id.as_deref().unwrap_or(""),
        span_id.as_deref().unwrap_or(""),
        &flags,
        trace_state.as_deref(),
    )?;
    Ok(Value::Object(
        headers.into_iter().map(|(k, v)| (k, Value::String(v))).collect(),
    ))
}

fn execute_mapping(op: &str, data: &Map<String, Value>) -> praxo_core::errors::Result<Value> {
    match op {
        "map_ref" => Ok(map_ref(
            &string_or_empty(data.get("product")),
            &string_or_empty(data.get("kind")),
            record(data.get("record"))?,
            boolean(data, "trusted", false)?,
        )?
        .to_value()),
        "map_nomivela_evidence" => {
            Ok(map_nomivela_evidence(record(data.get("record"))?)?.to_value())
        }
        "map_eidovela_context" => map_eidovela_context(
            record(data.get("record"))?,
            &string_or_empty(data.get("profile")),
        ),
        "map_symbivela_record" => map_symbivela_record(record(data.get("record"))?),
        "map_rheovela_record" => map_rheovela_record(record(data.get("record"))?),
        "map_aegivela_record" => map_aegivela_record(record(data.get("record"))?),
        "map_harmovela_envelope" => map_harmovela_envelope(record(data.get("record"))?),
        "map_ontovela_assertion" => map_ontovela_assertion(record(data.get("record"))?),
        "map_ontovela_effect" => map_ontovela_effect(record(data.get("record"))?),
        "map_kelivela_record" => map_kelivela_record(record(data.get("record"))?),
        _ => Err(PraxoError::new(
            "AGENT_CORRELATION_INVALID",
            format!("unknown vector op: {op}"),
        )),
    }
}

fn execute_op(op: &str, input: &Value) -> praxo_core::errors::Result<Value> {
    if op == "validate_traceparent" {
        let Some(value) = input.as_str() else {
            return Err(PraxoError::new(
                "AGENT_CORRELATION_INVALID",
                "traceparent invalid",
            ));
        };
        return Ok(parse_trace_parent(value)?.to_value());
    }
    if op == "validate_tracestate" {
        let members = match input {
            Value::String(value) => validate_trace_state(Some(value))?,
            Value::Null => validate_trace_state(None)?,
            _ => {
                return Err(PraxoError::new(
                    "AGENT_CORRELATION_INVALID",
                    "tracestate must be a string",
                ))
            }
        };
        return Ok(Value::Array(
            members.into_iter().map(|member| member.to_value()).collect(),
        ));
    }
    let data = input
        .as_object()
        .ok_or_else(|| PraxoError::new("AGENT_CORRELATION_INVALID", "input must be object"))?;
    if op == "format_traceparent" {
        let flags = match data.get("flags") {
            None => "01".to_string(),
            Some(Value::String(flags)) => flags.clone(),
            Some(_) => {
                return Err(PraxoError::new(
                    "AGENT_CORRELATION_INVALID",
                    "trace flags invalid",
                ))
            }
        };
        return Ok(Value::String(format_trace_parent(
            &string_or_empty(data.get("trace_id")),
            &string_or_empty(data.get("span_id")),
            &flags,
        )?));
    }
    match op {
        "validate" => Ok(decode_snapshot_value(
            data.get("snapshot").unwrap_or(&Value::Null),
            boolean(data, "untrusted", false)?,
        )?
        .to_value()),
        "start_run" => {
            let parent = match data.get("parent") {
                None | Some(Value::Null) => None,
                Some(value) => Some(decode_snapshot_value(value, false)?),
            };
            let session = optional_string(data, "session_id")?;
            let host = decode_host_context_value(
                data.get("host").unwrap_or(&Value::Null),
            )?;
            Ok(praxo_core::correlation::start_run(
                parent.as_ref(),
                &string_or_empty(data.get("run_id")),
                session.as_deref(),
                &host,
            )?
            .to_value())
        }
        "start_action" => Ok(praxo_core::correlation::start_action(
            &decode_snapshot_value(data.get("snapshot").unwrap_or(&Value::Null), false)?,
            &string_or_empty(data.get("action_id")),
        )?
        .to_value()),
        "start_attempt" => Ok(praxo_core::correlation::start_attempt(
            &decode_snapshot_value(data.get("snapshot").unwrap_or(&Value::Null), false)?,
            &string_or_empty(data.get("attempt_id")),
        )?
        .to_value()),
        "authorize_retry" => Ok(authorize_retry(&retry_input(data)?)?.to_value()),
        "resume_run" => {
            let previous = decode_snapshot_value(
                data.get("previous").unwrap_or(&Value::Null),
                false,
            )?;
            let checkpoint = match data.get("checkpoint_ref") {
                None | Some(Value::Null) => None,
                Some(value) => Some(decode_ref_value(value, &["checkpoint"], false)?),
            };
            let host_scope = match data.get("host_scope_ref") {
                None | Some(Value::Null) => None,
                Some(value) => Some(decode_ref_value(value, &["scope"], false)?),
            };
            let relation = match data.get("relation") {
                None => "resume-of".to_string(),
                Some(Value::String(value)) => value.clone(),
                Some(_) => {
                    return Err(PraxoError::new(
                        "AGENT_CORRELATION_INVALID",
                        "resume relation invalid",
                    ))
                }
            };
            Ok(praxo_core::correlation::resume_run(
                &previous,
                &string_or_empty(data.get("new_run_id")),
                checkpoint.as_ref(),
                &relation,
                host_scope.as_ref(),
            )?
            .to_value())
        }
        "add_causal_link" => {
            let untrusted = boolean(data, "untrusted", false)?;
            let snapshot = decode_snapshot_value(
                data.get("snapshot").unwrap_or(&Value::Null),
                false,
            )?;
            let link = decode_causal_link_value(
                data.get("link").unwrap_or(&Value::Null),
                untrusted,
            )?;
            Ok(praxo_core::correlation::add_causal_link(&snapshot, &link, untrusted)?.to_value())
        }
        "add_domain_ref" => {
            let untrusted = boolean(data, "untrusted", false)?;
            let snapshot = decode_snapshot_value(
                data.get("snapshot").unwrap_or(&Value::Null),
                false,
            )?;
            let reference = decode_ref_value(
                data.get("ref").unwrap_or(&Value::Null),
                &[],
                untrusted,
            )?;
            Ok(praxo_core::correlation::add_domain_ref(
                &snapshot, &reference, untrusted,
            )?
            .to_value())
        }
        "resolve_context" => {
            let untrusted = boolean(data, "untrusted_explicit", false)?;
            let explicit = match data.get("explicit") {
                None | Some(Value::Null) => None,
                Some(value) => Some(decode_snapshot_value(value, untrusted)?),
            };
            let ambient = match data.get("ambient") {
                None | Some(Value::Null) => None,
                Some(value) => Some(decode_snapshot_value(value, false)?),
            };
            Ok(praxo_core::correlation::resolve_context(
                explicit.as_ref(),
                ambient.as_ref(),
                untrusted,
            )?
            .to_value())
        }
        "project" => {
            let snapshot = decode_snapshot_value(
                data.get("snapshot").unwrap_or(&Value::Null),
                false,
            )?;
            let options = ProjectionOptions {
                include_scope_ref: boolean(data, "include_scope_ref", false)?,
                include_domain_refs: boolean(data, "include_domain_refs", false)?,
            };
            Ok(project(&snapshot, &options)?.to_value())
        }
        "encode_observation" => encode_observation_case(data),
        "decode_observation" => {
            let mut headers = BTreeMap::new();
            for (key, value) in data {
                let Some(value) = value.as_str() else {
                    return Err(PraxoError::new(
                        "AGENT_CORRELATION_INVALID",
                        "header names and values must be strings",
                    ));
                };
                headers.insert(key.clone(), value.to_string());
            }
            Ok(decode_observation(&headers)?.to_value())
        }
        "encode_envelope" => Ok(praxo_core::correlation::encode_envelope(
            &decode_snapshot_value(data.get("snapshot").unwrap_or(&Value::Null), false)?,
        )?
        .to_value()),
        "decode_envelope" => Ok(decode_envelope_value(input)?.to_value()),
        "encode_worker" => Ok(Value::String(encode_worker(
            &decode_snapshot_value(data.get("snapshot").unwrap_or(&Value::Null), false)?,
        )?)),
        "decode_worker" => match data.get("payload") {
            Some(Value::String(payload)) => Ok(decode_worker(payload)?.to_value()),
            _ => Err(PraxoError::new(
                "AGENT_CORRELATION_INVALID",
                "worker payload must be a JSON string",
            )),
        },
        "encode_mcp_meta" => encode_mcp_meta(
            &decode_snapshot_value(data.get("snapshot").unwrap_or(&Value::Null), false)?,
        ),
        "decode_mcp_meta" => Ok(decode_mcp_meta(input)?.to_value()),
        "adopt_worker_context" => {
            let Some(Value::String(payload)) = data.get("payload") else {
                return Err(PraxoError::new(
                    "AGENT_CORRELATION_INVALID",
                    "worker payload must be a JSON string",
                ));
            };
            let session = optional_string(data, "session_id")?;
            let scope = match data.get("host_scope_ref") {
                None | Some(Value::Null) => None,
                Some(value) => Some(decode_ref_value(value, &["scope"], false)?),
            };
            Ok(adopt_worker(
                payload,
                &string_or_empty(data.get("local_run_id")),
                session.as_deref(),
                scope.as_ref(),
            )?
            .to_value())
        }
        "adopt_mcp_context" => {
            let meta = data.get("meta").unwrap_or(&Value::Null);
            if !meta.is_object() {
                return Err(PraxoError::new(
                    "AGENT_CORRELATION_INVALID",
                    "MCP _meta must be an object",
                ));
            }
            let session = optional_string(data, "session_id")?;
            let scope = match data.get("host_scope_ref") {
                None | Some(Value::Null) => None,
                Some(value) => Some(decode_ref_value(value, &["scope"], false)?),
            };
            Ok(adopt_mcp_meta(
                meta,
                &string_or_empty(data.get("local_run_id")),
                session.as_deref(),
                scope.as_ref(),
            )?
            .to_value())
        }
        _ => execute_mapping(op, data),
    }
}

fn normalize(value: &Value) -> Value {
    match value {
        Value::Object(map) => {
            let mut out = Map::new();
            for (key, item) in map {
                let item = normalize(item);
                if key == "verified" && item == json!(false) {
                    continue;
                }
                if key == "rawTenantClaim" && item == json!("") {
                    continue;
                }
                out.insert(key.clone(), item);
            }
            Value::Object(out)
        }
        Value::Array(items) => Value::Array(items.iter().map(normalize).collect()),
        other => other.clone(),
    }
}

fn execute_case(case: &Value) -> Value {
    let op = case["op"].as_str().unwrap_or("");
    let input = &case["input"];
    match execute_op(op, input) {
        Ok(result) => json!({"ok": true, "result": result}),
        Err(error) if error.code.starts_with("AGENT_CORRELATION_") => {
            json!({"ok": false, "code": error.code})
        }
        Err(error) => panic!("unexpected error for {op}: {error}"),
    }
}

#[test]
fn execution_correlation_vectors_pass() {
    let directory = contract_dir();
    let mut total = 0;
    for name in ["correlation.json", "propagation.json", "mapping.json"] {
        let raw = std::fs::read_to_string(directory.join(name)).expect("fixture");
        let fixture: Value = serde_json::from_str(&raw).expect("json");
        assert_eq!(fixture["specVersion"], json!("0.5.0"));
        let cases = fixture["cases"].as_array().expect("cases");
        for case in cases {
            let id = case["id"].as_str().unwrap_or("");
            let actual = normalize(&execute_case(case));
            let expected = normalize(&case["expect"]);
            assert_eq!(actual, expected, "{name}/{id}");
            total += 1;
        }
    }
    assert_eq!(total, 56);
}
