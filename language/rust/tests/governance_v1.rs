use std::path::PathBuf;

use praxo_core::contract04::governance::{run_common_vectors, run_vector};
use serde_json::Value;

fn governance_doc() -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../spec/contract-0.4.0/governance.json");
    serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap()
}

#[test]
fn all_eleven_common_vectors_pass_on_real_agent() {
    let doc = governance_doc();
    assert_eq!(doc["status"].as_str(), Some("active"));
    assert_eq!(doc["targetSpecVersion"].as_str(), Some("0.4.0"));
    let vectors = doc["vectors"].as_array().unwrap();
    let common: Vec<&Value> = vectors
        .iter()
        .filter(|v| v.get("scope").and_then(Value::as_str) == Some("common"))
        .collect();
    assert_eq!(common.len(), 11);
    let non_common: Vec<&Value> = vectors
        .iter()
        .filter(|v| v.get("scope").and_then(Value::as_str) != Some("common"))
        .collect();
    assert!(!non_common.is_empty());
    for vector in &non_common {
        assert!(vector.get("requiresSeam").is_some());
    }
    assert_eq!(run_common_vectors(&doc).unwrap(), 11);
    for vector in &common {
        assert!(vector.get("requiresSeam").is_none());
        run_vector(vector).unwrap_or_else(|problem| panic!("{}: {problem}", vector["id"]));
    }
}

#[test]
fn governance_runner_rejects_false_green_mutations() {
    let doc = governance_doc();
    let vectors = doc["vectors"].as_array().unwrap();
    let mut mutated = vectors
        .iter()
        .find(|v| v["id"] == "governance.final-reauthorization-denied")
        .unwrap()
        .clone();
    mutated["beforeToolPatch"] = serde_json::json!({"value": "original"});
    assert!(run_vector(&mutated).is_err());

    let mut mutated_nested = vectors
        .iter()
        .find(|v| v["id"] == "governance.nested-argument-mutation-denied")
        .unwrap()
        .clone();
    mutated_nested["beforeToolDeepPatch"] = serde_json::json!({"outer": {"inner": "original"}});
    assert!(run_vector(&mutated_nested).is_err());

    let mut undeclared_seam = doc.clone();
    undeclared_seam["vectors"][0]["requiresSeam"] = Value::String("undeclared".into());
    assert!(run_common_vectors(&undeclared_seam).is_err());
}
