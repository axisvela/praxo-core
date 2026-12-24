use std::collections::{HashMap, HashSet, VecDeque};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use praxo_core::agent::Session;
use praxo_core::contract04::config::{
    self, AssemblyOptions, Bindings, Diagnostic, ExtensionInstance, ExtensionLifecycle,
    ExtensionPlan, InstallExtensionError, MCPServerBinding, McpResolveError,
};
use praxo_core::errors::{PraxoError, Result as PraxoResult};
use praxo_core::model::{Message, Model, Request, Response};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::portableconfig as legacy;
use praxo_core::tool::{FuncTool, Tool};
use serde_json::Value;

fn proposal_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../spec/proposals/portable-config")
}

fn spec04_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../spec/proposals/0.4.0")
}

struct StaticModel {
    responses: Mutex<VecDeque<Response>>,
    calls: Arc<std::sync::atomic::AtomicUsize>,
}

impl Model for StaticModel {
    fn generate(&self, _request: &Request) -> PraxoResult<Response> {
        self.calls.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        self.responses
            .lock()
            .unwrap()
            .pop_front()
            .or_else(|| {
                Some(Response {
                    message: Message::assistant("done", Vec::new()),
                    usage: Default::default(),
                    finish_reason: None,
                })
            })
            .ok_or_else(|| PraxoError::new("TEST", "no response"))
    }
}

struct AllowPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &Action) -> PraxoResult<Decision> {
        Ok(Decision::allow("ok"))
    }
}

struct FullInstaller;

impl ExtensionLifecycle for FullInstaller {
    fn plan(&self, id: &str, _config: &Value) -> PraxoResult<ExtensionPlan> {
        Ok(ExtensionPlan {
            id: id.to_string(),
            version: "1.0.0".into(),
            digest: "sha256:fixture".into(),
            permissions: Vec::new(),
        })
    }

    fn verify(&self, _plan: &ExtensionPlan) -> PraxoResult<()> {
        Ok(())
    }

    fn install(&self, plan: &ExtensionPlan) -> std::result::Result<ExtensionInstance, InstallExtensionError> {
        Ok(Arc::new(plan.id.clone()))
    }

    fn activate(&self, _instance: &ExtensionInstance) -> PraxoResult<()> {
        Ok(())
    }

    fn cleanup(&self, _instance: &ExtensionInstance) -> PraxoResult<()> {
        Ok(())
    }
}

struct FullBindings {
    model: Arc<dyn Model>,
    tools: HashMap<String, Arc<dyn Tool>>,
    policies: HashSet<String>,
    capabilities: HashSet<String>,
    extensions: HashSet<String>,
    servers: HashMap<String, MCPServerBinding>,
    factories: Arc<std::sync::atomic::AtomicUsize>,
}

impl Bindings for FullBindings {
    fn model(&self, _adapter: &str, _name: &str) -> PraxoResult<Arc<dyn Model>> {
        self.factories.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        Ok(self.model.clone())
    }

    fn tool(&self, name: &str, _binding: &str) -> PraxoResult<Arc<dyn Tool>> {
        self.tools
            .get(name)
            .cloned()
            .ok_or_else(|| PraxoError::new("TEST", "tool not bound"))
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

    fn mcp_server(&self, id: &str, binding: &str) -> std::result::Result<MCPServerBinding, McpResolveError> {
        match self.servers.get(binding) {
            Some(server) if server.id == id => Ok(server.clone()),
            Some(_) => Ok(MCPServerBinding {
                id: "wrong".into(),
                ..server_info(self.servers.get(binding))
            }),
            None => Err(McpResolveError::Absent),
        }
    }

    fn supports_extension(&self, id: &str) -> bool {
        self.extensions.contains(id)
    }

    fn extension_lifecycle(&self) -> Option<Arc<dyn ExtensionLifecycle>> {
        Some(Arc::new(FullInstaller))
    }
}

fn server_info(value: Option<&MCPServerBinding>) -> MCPServerBinding {
    value.cloned().unwrap_or_default()
}

struct LegacyFullBindings<'a>(&'a FullBindings);

impl legacy::Bindings for LegacyFullBindings<'_> {
    fn model(&self, adapter: &str, name: &str) -> PraxoResult<Arc<dyn Model>> {
        self.0.model(adapter, name)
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
            Err(_) => Ok(None),
        }
    }

    fn supports_extension(&self, id: &str) -> bool {
        self.0.supports_extension(id)
    }
}

fn make_bindings(raw: &[u8]) -> FullBindings {
    let doc: Value = serde_json::from_slice(raw).unwrap_or(Value::Null);
    let agent = doc.get("agent").and_then(Value::as_object);
    let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
    if let Some(items) = agent.and_then(|a| a.get("tools")).and_then(Value::as_array) {
        for item in items {
            if let Some(name) = item.get("name").and_then(Value::as_str) {
                let label = name.to_string();
                tools.entry(name.to_string()).or_insert_with(|| {
                    Arc::new(FuncTool::new(label.clone(), label.clone(), move |_| {
                        Ok(Value::String("ok".into()))
                    }))
                });
            }
        }
    }
    let mut policies = HashSet::new();
    if let Some(binding) = agent
        .and_then(|a| a.get("governance"))
        .and_then(|g| g.get("policy"))
        .and_then(|p| p.get("binding"))
        .and_then(Value::as_str)
    {
        policies.insert(binding.to_string());
    }
    policies.insert("policy.catalog-read.v1".to_string());
    policies.insert("policy.read.v1".to_string());
    let mut capabilities: HashSet<String> = agent
        .and_then(|a| a.get("requirements"))
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_string)
        .collect();
    capabilities.insert("final-tool-reauthorization".to_string());
    let extensions: HashSet<String> = doc
        .get("extensions")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|item| item.get("id").and_then(Value::as_str))
        .map(str::to_string)
        .collect();
    let mut servers = HashMap::new();
    if let Some(items) = doc.get("mcpServers").and_then(Value::as_array) {
        for item in items {
            if let (Some(id), Some(binding)) = (
                item.get("id").and_then(Value::as_str),
                item.get("binding").and_then(Value::as_str),
            ) {
                let capabilities = item
                    .get("capabilities")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect();
                servers.insert(
                    binding.to_string(),
                    MCPServerBinding {
                        id: id.to_string(),
                        binding: binding.to_string(),
                        capabilities,
                    },
                );
            }
        }
    }
    FullBindings {
        model: Arc::new(StaticModel {
            responses: Mutex::new(VecDeque::new()),
            calls: Arc::new(std::sync::atomic::AtomicUsize::new(0)),
        }),
        tools,
        policies,
        capabilities,
        extensions,
        servers,
        factories: Arc::new(std::sync::atomic::AtomicUsize::new(0)),
    }
}

fn contains_pair(diagnostics: &[Diagnostic], stage: &str, code: &str) -> bool {
    diagnostics.iter().any(|item| item.stage == stage && item.code == code)
}

fn upgrade_contract_bytes(raw: &[u8]) -> Vec<u8> {
    let from = br#""contractVersion": "0.3.0""#;
    let to = br#""contractVersion": "0.4.0""#;
    let mut out = Vec::with_capacity(raw.len());
    let mut index = 0;
    while index < raw.len() {
        if raw[index..].starts_with(from) {
            out.extend_from_slice(to);
            index += from.len();
        } else {
            out.push(raw[index]);
            index += 1;
        }
    }
    out
}

#[test]
fn spec_version_and_versions_are_0_4_0() {
    assert_eq!(praxo_core::SPEC_VERSION, "0.4.0");
    assert_eq!(praxo_core::SDK_VERSION, "0.26.0");
    assert_eq!(legacy::SUPPORTED_CONTRACT, "0.3.0");
    assert_eq!(config::CONTRACT_VERSION, "0.4.0");
}

#[test]
fn version_isolated_manifest_40_cases() {
    let manifest: Value = serde_json::from_slice(
        &std::fs::read(spec04_root().join("config-manifest.json")).expect("manifest"),
    )
    .expect("manifest json");
    assert_eq!(manifest["targetSpecVersion"].as_str(), Some("0.4.0"));
    let cases = manifest["cases"].as_array().expect("cases");
    assert_eq!(cases.len(), 40);
    let mut source_counts = HashMap::new();
    for case in cases {
        let file = case["file"].as_str().unwrap();
        *source_counts.entry(case["source"].as_str().unwrap().to_string()).or_insert(0usize) += 1;
        let original = std::fs::read(proposal_root().join(file)).expect("fixture");
        let raw: Vec<u8> = upgrade_contract_bytes(&original);
        let bindings = make_bindings(&raw);
        let allow = case["hostAllowNoPolicy"].as_bool().unwrap_or(false);
        let doc = config::load_document(&raw);
        let result = config::assemble(
            &raw,
            &bindings,
            &AssemblyOptions {
                host_allow_no_policy: allow,
                open_timeout: std::time::Duration::from_secs(2),
                cleanup_timeout: std::time::Duration::from_secs(2),
                ..AssemblyOptions::default()
            },
        );
        if case["valid"].as_bool().unwrap() {
            assert!(doc.is_ok(), "{file} load_document failed: {:?}", doc);
            assert!(config::validate(&raw, allow).is_empty(), "{file} validate failed");
            let (agent, report) = result.unwrap_or_else(|error| {
                panic!("{file} valid 0.4.0 rejected: {:?}", error.diagnostics)
            });
            let run = agent.run(&Session::new("manifest"), "go");
            assert!(run.is_ok(), "{file} run failed: {run:?}");
            assert!(report.release().is_empty());
        } else {
            assert!(doc.is_ok() || file.starts_with("parse/") || file.starts_with("strict-numeric/"), "{file}");
            let error = result.err().expect("invalid accepted");
            assert!(!error.diagnostics.is_empty(), "{file}");
            for expected in case["expect"].as_array().unwrap() {
                let stage = expected["stage"].as_str().unwrap();
                let code = expected["code"].as_str().unwrap();
                assert!(
                    contains_pair(&error.diagnostics, stage, code),
                    "{file}: missing {stage}/{code} in {:?}",
                    error.diagnostics
                );
            }
            let _ = error.report.release();
            assert!(bindings.factories.load(std::sync::atomic::Ordering::SeqCst) == 0
                || case["expect"][0]["stage"] == "semantics"
                || case["expect"][0]["stage"] == "binding");
        }
    }
    assert_eq!(source_counts.get("fixtures/manifest.json"), Some(&32));
    assert_eq!(source_counts.get("fixtures/mcp-manifest.json"), Some(&6));
    assert_eq!(source_counts.get("strict-numeric/manifest.json"), Some(&2));
}

#[test]
fn legacy_and_0_4_0_contracts_are_isolated() {
    let legacy_raw = std::fs::read(proposal_root().join("example.catalog-read.json")).unwrap();
    let legacy_bindings = make_bindings(&legacy_raw);
    let legacy_loader = LegacyFullBindings(&legacy_bindings);
    let (agent, _) = legacy::load_with_report(&legacy_raw, &legacy_loader, false, None)
        .expect("legacy 0.3.0 accepts 0.3.0");
    assert_eq!(agent.run(&Session::new("old"), "go").unwrap().output, "done");

    let new_error = config::load_with_report(&legacy_raw, &legacy_bindings, false, None)
        .err().expect("0.4.0 loader must reject 0.3.0");
    assert!(new_error.has("semantics", "CONFIG_CONTRACT_UNSUPPORTED"));

    let upgraded: Vec<u8> = String::from_utf8(legacy_raw.clone())
        .unwrap()
        .replace("\"contractVersion\": \"0.3.0\"", "\"contractVersion\": \"0.4.0\"")
        .into_bytes();
    let upgraded_bindings = make_bindings(&upgraded);
    let upgraded_legacy_loader = LegacyFullBindings(&upgraded_bindings);
    let legacy_error = legacy::load_with_report(&upgraded, &upgraded_legacy_loader, false, None)
        .err().expect("legacy loader must reject 0.4.0");
    assert!(legacy_error
        .iter()
        .any(|d| d.stage == "semantics" && d.code == "CONFIG_CONTRACT_UNSUPPORTED"));
    let (agent2, report2) = config::load_with_report(&upgraded, &upgraded_bindings, false, None)
        .expect("0.4.0 loader accepts 0.4.0");
    assert_eq!(agent2.run(&Session::new("new"), "go").unwrap().output, "done");
    assert_eq!(report2.revision.len(), 64);
    report2.release();
}

#[test]
fn strict_parse_and_schema_edge_controls() {
    assert_eq!(
        config::load_document(b"{\"a\":1,\"a\":2}").unwrap_err().code,
        "CONFIG_JSON_DUPLICATE_KEY"
    );
    assert_eq!(
        config::load_document(b"{\"outer\":[{\"\\u0061\":1,\"a\":2}]}").unwrap_err().code,
        "CONFIG_JSON_DUPLICATE_KEY"
    );
    assert_eq!(
        config::load_document(br#"{"a":"}\"":"#).unwrap_err().code,
        "CONFIG_JSON_INVALID"
    );
    assert_eq!(
        config::load_document(b"{\"a\":1} {\"b\":2}").unwrap_err().code,
        "CONFIG_JSON_TRAILING"
    );
    assert_eq!(
        config::load_document(b"[1,2]").unwrap_err().code,
        "CONFIG_JSON_NOT_OBJECT"
    );
    for bad in [b"{\"a\":NaN}".as_slice(), b"{\"a\":Infinity}", b"{\"a\":1e999}", b"{\"x\":{\"y\":-1e999}}"] {
        assert_eq!(
            config::load_document(bad).unwrap_err().code,
            "CONFIG_JSON_INVALID",
            "{bad:?}"
        );
    }
    let oversized = format!("{{\"pad\":\"{}\"}}", "a".repeat(1 << 20));
    assert_eq!(
        config::load_document(oversized.as_bytes()).unwrap_err().code,
        "CONFIG_JSON_TOO_LARGE"
    );

    let raw = String::from_utf8(
        std::fs::read(proposal_root().join("valid/with-mcp-servers.json")).unwrap(),
    )
    .unwrap()
    .replace("0.3.0", "0.4.0");
    let mut doc: Value = serde_json::from_str(&raw).unwrap();
    doc["mcpServers"][0]["id"] = Value::String("catalog.v1".into());
    assert!(config::validate(&serde_json::to_vec(&doc).unwrap(), false).is_empty());
    doc["extensions"] = serde_json::json!([{"id": "catalog.v1"}]);
    let diags = config::validate(&serde_json::to_vec(&doc).unwrap(), false);
    assert!(contains_pair(&diags, "schema", "CONFIG_SCHEMA_INVALID"));
}
