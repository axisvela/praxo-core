use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

use praxo_core::agent::Session;
use praxo_core::contract04::config::{
    self, Bindings, MCPServerBinding, McpResolveError,
};
use praxo_core::errors::{PraxoError, Result as PraxoResult};
use praxo_core::model::{Message, Model, Request, Response};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::portableconfig as legacy;
use praxo_core::tool::Tool;
use serde_json::Value;

fn spec04_fixture() -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../spec/proposals/0.4.0/configuration.json");
    serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap()
}

struct ContentModel {
    calls: Arc<AtomicUsize>,
}

impl Model for ContentModel {
    fn generate(&self, _request: &Request) -> PraxoResult<Response> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

struct AllowPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &Action) -> PraxoResult<Decision> {
        Ok(Decision::allow("ok"))
    }
}

struct CaseBinder {
    model: Arc<dyn Model>,
    policies: HashSet<String>,
    capabilities: HashSet<String>,
    mcp: std::result::Result<MCPServerBinding, McpResolveError>,
    model_factories: Arc<AtomicUsize>,
}

impl Bindings for CaseBinder {
    fn model(&self, _adapter: &str, _name: &str) -> PraxoResult<Arc<dyn Model>> {
        self.model_factories.fetch_add(1, Ordering::SeqCst);
        Ok(self.model.clone())
    }

    fn tool(&self, _name: &str, _binding: &str) -> PraxoResult<Arc<dyn Tool>> {
        Err(PraxoError::new("TEST", "no tool"))
    }

    fn policy(&self, binding: &str) -> PraxoResult<Option<Arc<dyn Hook>>> {
        Ok(if self.policies.contains(binding) {
            Some(Arc::new(AllowPolicy))
        } else {
            None
        })
    }

    fn supports_capability(&self, id: &str) -> bool {
        self.capabilities.contains(id)
    }

    fn mcp_server(&self, _id: &str, _binding: &str) -> std::result::Result<MCPServerBinding, McpResolveError> {
        self.mcp.clone()
    }
}

struct LegacyCaseBinder<'a>(&'a CaseBinder);

impl legacy::Bindings for LegacyCaseBinder<'_> {
    fn model(&self, _adapter: &str, _name: &str) -> PraxoResult<Arc<dyn Model>> {
        self.0.model("", "")
    }

    fn tool(&self, name: &str, binding: &str) -> PraxoResult<Arc<dyn Tool>> {
        self.0.tool(name, binding)
    }

    fn policy(&self, binding: &str) -> PraxoResult<Option<Arc<dyn Hook>>> {
        self.0.policy(binding)
    }

    fn supports_capability(&self, id: &str) -> bool {
        self.0.supports_capability(id)
    }

    fn mcp_server(&self, id: &str, binding: &str) -> PraxoResult<Option<legacy::MCPServerBinding>> {
        match self.0.mcp_server(id, binding) {
            Ok(server) => Ok(Some(legacy::MCPServerBinding {
                id: server.id,
                binding: server.binding,
                capabilities: server.capabilities,
            })),
            Err(McpResolveError::Absent) => Ok(None),
            Err(McpResolveError::Failed) => Err(PraxoError::new("TEST", "mcp resolver error")),
        }
    }
}

fn run_case(fixture: &Value, case: &Value) -> (Value, Value, bool, bool, usize, usize) {
    let mut document = fixture["document"].clone();
    let server = document["mcpServers"][0].as_object_mut().unwrap();
    if let Some(required) = case.get("required") {
        server.insert("required".to_string(), required.clone());
    }
    if let Some(command) = case.get("inlineCommand") {
        server.insert("command".to_string(), command.clone());
    }
    let raw = serde_json::to_vec(&document).unwrap();

    let mut base_binding = MCPServerBinding {
        id: fixture["binding"]["id"].as_str().unwrap().to_string(),
        binding: fixture["binding"]["binding"].as_str().unwrap().to_string(),
        capabilities: fixture["binding"]["capabilities"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap().to_string())
            .collect(),
    };
    let mode = case["bindings"].as_str().unwrap();
    let mcp = match mode {
        "absent" => Err(McpResolveError::Absent),
        "matching" => Ok(base_binding.clone()),
        "mismatched" => {
            base_binding.binding = "mcp.other.v1".to_string();
            Ok(base_binding)
        }
        "missing-capability" => {
            base_binding.capabilities = vec!["tools.list".to_string()];
            Ok(base_binding)
        }
        other => panic!("unknown binding mode {other}"),
    };

    let capabilities: HashSet<String> = match case.get("hostCapabilities").and_then(Value::as_array) {
        Some(items) => items.iter().filter_map(Value::as_str).map(str::to_string).collect(),
        None => ["final-tool-reauthorization".to_string()].into_iter().collect(),
    };
    let model_calls = Arc::new(AtomicUsize::new(0));
    let model_factories = Arc::new(AtomicUsize::new(0));
    let binder = CaseBinder {
        model: Arc::new(ContentModel {
            calls: model_calls.clone(),
        }),
        policies: ["policy.read.v1".to_string()].into_iter().collect(),
        capabilities,
        mcp,
        model_factories: model_factories.clone(),
    };

    let installed = case.get("installedContract").and_then(Value::as_str);
    if installed == Some("0.3.0") {
        let legacy_binder = LegacyCaseBinder(&binder);
        match legacy::load_with_report(&raw, &legacy_binder, false, None) {
            Ok((agent, _)) => {
                let before_calls = model_calls.load(Ordering::SeqCst);
                let output = agent.run(&Session::new("c"), "run").map(|r| r.output).unwrap_or_default();
                let after_calls = model_calls.load(Ordering::SeqCst);
                assert_eq!((before_calls, after_calls), (0, 1));
                (Value::String("accepted".into()), serde_json::json!([]), true, output == "done", model_factories.load(Ordering::SeqCst), before_calls)
            }
            Err(diags) => {
                let code = diags.first().map(|d| d.code.as_str()).unwrap_or("");
                let decision = config::decision_for_code(code).unwrap_or("other");
                (Value::String(decision.into()), serde_json::json!([]), false, true, model_factories.load(Ordering::SeqCst), model_calls.load(Ordering::SeqCst))
            }
        }
    } else {
        match config::load_with_report(&raw, &binder, false, None) {
            Ok((agent, report)) => {
                let skipped = report.skipped_mcp_servers.clone();
                let before_calls = model_calls.load(Ordering::SeqCst);
                let output = agent.run(&Session::new("c"), "run").map(|r| r.output).unwrap_or_default();
                let after_calls = model_calls.load(Ordering::SeqCst);
                assert_eq!((before_calls, after_calls), (0, 1));
                report.release();
                (Value::String("accepted".into()), serde_json::json!(skipped), true, output == "done", model_factories.load(Ordering::SeqCst), before_calls)
            }
            Err(error) => {
                let decision = error.decision();
                assert_ne!(decision, "denied", "unmapped diagnostic: {:?}", error.diagnostics);
                (Value::String(decision.into()), serde_json::json!([]), false, true, model_factories.load(Ordering::SeqCst), model_calls.load(Ordering::SeqCst))
            }
        }
    }
}

#[test]
fn eight_configuration_cases_match_spec() {
    let fixture = spec04_fixture();
    assert_eq!(fixture["targetSpecVersion"].as_str(), Some("0.4.0"));
    let cases = fixture["cases"].as_array().unwrap();
    assert_eq!(cases.len(), 8);
    for case in cases {
        let (decision, skipped, created, ran_ok, factories, calls) = run_case(&fixture, case);
        let want = &case["expect"];
        assert_eq!(
            decision,
            want["decision"],
            "case {} decision",
            case["id"].as_str().unwrap()
        );
        assert_eq!(
            skipped,
            want["skipped"],
            "case {} skipped",
            case["id"].as_str().unwrap()
        );
        assert_eq!(calls, 0);
        assert_eq!(created, decision == "accepted");
        assert!(ran_ok);
        if decision != "accepted" {
            assert_eq!(factories, 0, "rejected case resolved a model");
        }
    }
}

#[test]
fn optional_present_mismatch_and_capability_never_skipped() {
    let fixture = spec04_fixture();
    for (mode, extra) in [
        ("mismatched", serde_json::json!({"required": false})),
        ("missing-capability", serde_json::json!({"required": false})),
        ("mismatched", serde_json::json!({})),
    ] {
        let mut case = serde_json::json!({"bindings": mode});
        for (k, v) in extra.as_object().unwrap() {
            case[k] = v.clone();
        }
        case["expect"] = serde_json::json!({"decision": "binding-denied", "skipped": []});
        let (decision, skipped, created, _, factories, _) = run_case(&fixture, &case);
        assert_eq!(decision, "binding-denied");
        assert_eq!(skipped, serde_json::json!([]));
        assert!(!created);
        assert_eq!(factories, 0);
    }
}

#[test]
fn contract_version_downgrade_rejected_on_candidate() {
    let fixture = spec04_fixture();
    let mut doc = fixture["document"].clone();
    doc["contractVersion"] = Value::String("0.3.0".to_string());
    let case = serde_json::json!({"bindings": "matching"});
    let mut fixture2 = fixture.clone();
    fixture2["document"] = doc;
    let (decision, _, created, _, factories, _) = run_case(&fixture2, &case);
    assert_eq!(decision, "contract-denied");
    assert!(!created);
    assert_eq!(factories, 0);
}
