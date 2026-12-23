use super::*;
use std::cell::RefCell;
use std::collections::{HashMap, HashSet, VecDeque};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use serde_json::{Map, Value};

use crate::errors::{PraxoError, Result as PraxoResult};
use crate::model::{Message, Model, Request, Response, ToolCall};
use crate::policy::Hook;
use crate::tool::Tool;

fn proposal_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../spec/proposals/portable-config")
}

fn read(name: &str) -> Vec<u8> {
    std::fs::read(proposal_root().join(name)).expect("fixture")
}

fn codes(diagnostics: &[Diagnostic]) -> HashSet<String> {
    diagnostics
        .iter()
        .map(|item| format!("{}/{}", item.stage, item.code))
        .collect()
}

struct ScriptModel {
    responses: Mutex<VecDeque<Response>>,
}

impl ScriptModel {
    fn new(responses: Vec<Response>) -> Self {
        Self {
            responses: Mutex::new(responses.into()),
        }
    }
}

impl Model for ScriptModel {
    fn generate(&self, _request: &Request) -> PraxoResult<Response> {
        self.responses
            .lock()
            .unwrap()
            .pop_front()
            .ok_or_else(|| PraxoError::new("TEST", "no scripted response"))
    }
}

struct RecordingTool {
    name: String,
    description: String,
    calls: Arc<Mutex<usize>>,
}

impl Tool for RecordingTool {
    fn name(&self) -> &str {
        &self.name
    }

    fn description(&self) -> &str {
        &self.description
    }

    fn invoke(&self, _args: &Map<String, Value>) -> PraxoResult<Value> {
        *self.calls.lock().unwrap() += 1;
        Ok(Value::Object(Map::new()))
    }
}

struct AllowPolicy;
struct DenyToolPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &crate::policy::Action) -> PraxoResult<crate::policy::Decision> {
        Ok(crate::policy::Decision::allow("ok"))
    }
}

impl Hook for DenyToolPolicy {
    fn authorize(&self, action: &crate::policy::Action) -> PraxoResult<crate::policy::Decision> {
        if action.kind == "tool.invoke" {
            Ok(crate::policy::Decision::deny("tool denied"))
        } else {
            Ok(crate::policy::Decision::allow("ok"))
        }
    }
}

struct TestBindings {
    model: Arc<dyn Model>,
    tools: HashMap<String, Arc<dyn Tool>>,
    policy: Option<Arc<dyn Hook>>,
    capabilities: HashSet<String>,
    extensions: HashSet<String>,
    mcp_servers: HashMap<String, MCPServerBinding>,
    hints: RefCell<Option<ModelHints>>,
    use_installer: bool,
    fail_install: Option<String>,
    fail_activate: Option<String>,
    cleanup_error: bool,
    installer_events: RefCell<Vec<String>>,
}

impl Bindings for TestBindings {
    fn model(&self, _adapter: &str, _name: &str) -> PraxoResult<Arc<dyn Model>> {
        Ok(self.model.clone())
    }

    fn model_with_hints(
        &self,
        adapter: &str,
        name: &str,
        hints: &ModelHints,
    ) -> PraxoResult<Arc<dyn Model>> {
        *self.hints.borrow_mut() = Some(hints.clone());
        self.model(adapter, name)
    }

    fn tool(&self, name: &str, _binding: &str) -> PraxoResult<Arc<dyn Tool>> {
        self.tools
            .get(name)
            .cloned()
            .ok_or_else(|| PraxoError::new("TEST", "unknown tool"))
    }

    fn policy(&self, _binding: &str) -> PraxoResult<Option<Arc<dyn Hook>>> {
        Ok(self.policy.clone())
    }

    fn supports_capability(&self, id: &str) -> bool {
        self.capabilities.contains(id)
    }

    fn supports_extension(&self, id: &str) -> bool {
        self.extensions.contains(id)
    }

    fn extension_installer(&self) -> Option<&dyn ExtensionInstaller> {
        if self.use_installer {
            Some(self)
        } else {
            None
        }
    }

    fn mcp_server(&self, _id: &str, binding: &str) -> PraxoResult<Option<MCPServerBinding>> {
        Ok(self.mcp_servers.get(binding).cloned())
    }
}

impl ExtensionInstaller for TestBindings {
    fn plan(&self, id: &str, _config: &Value) -> PraxoResult<ExtensionPlan> {
        self.installer_events
            .borrow_mut()
            .push(format!("plan:{id}"));
        Ok(ExtensionPlan {
            id: id.to_string(),
            version: "1.0.0".into(),
            digest: "sha256:test".into(),
            permissions: Vec::new(),
        })
    }

    fn install(&self, plan: &ExtensionPlan) -> PraxoResult<()> {
        self.installer_events
            .borrow_mut()
            .push(format!("install:{}", plan.id));
        if self.fail_install.as_deref() == Some(plan.id.as_str()) {
            return Err(PraxoError::new("TEST", "install failed"));
        }
        Ok(())
    }

    fn activate(&self, plan: &ExtensionPlan) -> PraxoResult<()> {
        self.installer_events
            .borrow_mut()
            .push(format!("activate:{}", plan.id));
        if self.fail_activate.as_deref() == Some(plan.id.as_str()) {
            return Err(PraxoError::new("TEST", "activate failed"));
        }
        Ok(())
    }

    fn cleanup(&self, plan: &ExtensionPlan) -> PraxoResult<()> {
        self.installer_events
            .borrow_mut()
            .push(format!("cleanup:{}", plan.id));
        if self.cleanup_error {
            return Err(PraxoError::new("TEST", "cleanup failed"));
        }
        Ok(())
    }
}

fn content(text: &str) -> Response {
    Response {
        message: Message::assistant(text, Vec::new()),
        usage: Default::default(),
        finish_reason: None,
    }
}

fn tool_call(name: &str) -> Response {
    Response {
        message: Message::assistant(
            "",
            vec![ToolCall {
                id: "c1".into(),
                name: name.into(),
                arguments: Map::new(),
            }],
        ),
        usage: Default::default(),
        finish_reason: None,
    }
}

fn bindings(
    responses: Vec<Response>,
    tools: HashMap<String, Arc<dyn Tool>>,
    policy: Arc<dyn Hook>,
    capabilities: &[&str],
    extensions: &[&str],
) -> TestBindings {
    TestBindings {
        model: Arc::new(ScriptModel::new(responses)),
        tools,
        policy: Some(policy),
        capabilities: capabilities.iter().map(|item| item.to_string()).collect(),
        extensions: extensions.iter().map(|item| item.to_string()).collect(),
        mcp_servers: HashMap::new(),
        hints: RefCell::new(None),
        use_installer: false,
        fail_install: None,
        fail_activate: None,
        cleanup_error: false,
        installer_events: RefCell::new(Vec::new()),
    }
}

#[test]
fn forwards_model_hints() {
    let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
    tools.insert(
        "catalog.lookup".into(),
        Arc::new(RecordingTool {
            name: "catalog.lookup".into(),
            description: "catalog.lookup".into(),
            calls: Arc::new(Mutex::new(0)),
        }),
    );
    let bindings = bindings(
        vec![content("done")],
        tools,
        Arc::new(AllowPolicy),
        &["final-tool-reauthorization"],
        &[],
    );
    let _ = load(&read("example.catalog-read.json"), &bindings, false, None)
        .expect("load");
    let hints = bindings.hints.borrow();
    let hints = hints.as_ref().expect("hints");
    assert_eq!(hints.base_url.as_deref(), Some("https://models.example.com/v1"));
    assert_eq!(hints.credential_env.as_deref(), Some("PRAXO_API_KEY"));
    assert_eq!(hints.timeout_ms, Some(30000));
}

#[test]
fn validator_matches_shared_manifest() {
    let manifest: Value =
        serde_json::from_slice(&read("fixtures/manifest.json")).expect("manifest");
    for case in manifest["cases"].as_array().expect("cases") {
        let file = case["file"].as_str().expect("file");
        let valid = case["valid"].as_bool().expect("valid");
        let allow = case["hostAllowNoPolicy"].as_bool().unwrap_or(false);
        let result = validate(&read(file), allow);
        assert_eq!(result.is_ok(), valid, "{file}: {result:?}");
        if let Err(diagnostics) = result {
            let found = codes(&diagnostics);
            for expected in case["expect"].as_array().into_iter().flatten() {
                let key = format!(
                    "{}/{}",
                    expected["stage"].as_str().unwrap(),
                    expected["code"].as_str().unwrap()
                );
                assert!(found.contains(&key), "{file}: {diagnostics:?}");
            }
        }
    }
}

#[test]
fn validator_matches_shared_mcp_manifest() {
    let manifest: Value =
        serde_json::from_slice(&read("fixtures/mcp-manifest.json")).expect("manifest");
    for case in manifest["cases"].as_array().expect("cases") {
        let file = case["file"].as_str().expect("file");
        let valid = case["valid"].as_bool().expect("valid");
        let allow = case["hostAllowNoPolicy"].as_bool().unwrap_or(false);
        let result = validate(&read(file), allow);
        assert_eq!(result.is_ok(), valid, "{file}: {result:?}");
        if let Err(diagnostics) = result {
            let found = codes(&diagnostics);
            for expected in case["expect"].as_array().into_iter().flatten() {
                let key = format!(
                    "{}/{}",
                    expected["stage"].as_str().unwrap(),
                    expected["code"].as_str().unwrap()
                );
                assert!(found.contains(&key), "{file}: {diagnostics:?}");
            }
        }
    }
}

#[test]
fn mcp_binding_resolves_required_and_skips_optional() {
    let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
    tools.insert(
        "catalog.lookup".into(),
        Arc::new(RecordingTool {
            name: "catalog.lookup".into(),
            description: "catalog.lookup".into(),
            calls: Arc::new(Mutex::new(0)),
        }),
    );
    let mut test_bindings = bindings(
        vec![content("done")],
        tools,
        Arc::new(AllowPolicy),
        &["final-tool-reauthorization"],
        &[],
    );
    let diagnostics = match load_with_report(&read("valid/with-mcp-servers.json"), &test_bindings, false, None) {
        Ok(_) => panic!("expected missing required MCP binding"),
        Err(diagnostics) => diagnostics,
    };
    assert!(codes(&diagnostics).contains("binding/CONFIG_BINDING_UNRESOLVED"));
    test_bindings.mcp_servers.insert(
        "calendar.remote.v1".into(),
        MCPServerBinding {
            id: "calendar.calendar-read.v1".into(),
            binding: "calendar.remote.v1".into(),
            capabilities: vec!["tools.list".into(), "tools.call".into()],
        },
    );
    let (_, report) = load_with_report(&read("valid/with-mcp-servers.json"), &test_bindings, false, None)
        .expect("required MCP binding");
    assert_eq!(report.mcp_servers, vec!["calendar.calendar-read.v1"]);
    assert!(report.skipped_mcp_servers.is_empty());

    let mut document: Value = serde_json::from_slice(&read("valid/with-mcp-servers.json")).expect("config");
    document["mcpServers"][0]["required"] = Value::Bool(false);
    let optional = serde_json::to_vec(&document).expect("encode");
    let mut optional_tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
    optional_tools.insert(
        "catalog.lookup".into(),
        Arc::new(RecordingTool {
            name: "catalog.lookup".into(),
            description: "catalog.lookup".into(),
            calls: Arc::new(Mutex::new(0)),
        }),
    );
    let unknown_bindings = bindings(
        vec![content("done")],
        optional_tools,
        Arc::new(AllowPolicy),
        &["final-tool-reauthorization"],
        &[],
    );
    let (_, report) = load_with_report(&optional, &unknown_bindings, false, None)
        .expect("optional MCP skip");
    assert_eq!(report.skipped_mcp_servers, vec!["calendar.calendar-read.v1"]);
}

#[test]
fn load_executes_declared_tool_once() {
    let calls = Arc::new(Mutex::new(0));
    let tool = Arc::new(RecordingTool {
        name: "catalog.lookup".into(),
        description: "catalog.lookup".into(),
        calls: calls.clone(),
    });
    let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
    tools.insert("catalog.lookup".into(), tool);
    let bindings = bindings(
        vec![tool_call("catalog.lookup"), content("done")],
        tools,
        Arc::new(AllowPolicy),
        &["final-tool-reauthorization"],
        &[],
    );
    let agent = load(
        &read("example.catalog-read.json"),
        &bindings,
        false,
        None,
    )
    .expect("load");
    let result = agent.run(&crate::agent::Session::new("s"), "go").expect("run");
    assert_eq!(result.output, "done");
    assert_eq!(*calls.lock().unwrap(), 1);
}

#[test]
fn default_max_steps_respects_host_ceiling() {
    let calls = Arc::new(Mutex::new(0));
    let tool = Arc::new(RecordingTool {
        name: "catalog.lookup".into(),
        description: "catalog.lookup".into(),
        calls: calls.clone(),
    });
    let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
    tools.insert("catalog.lookup".into(), tool);
    let bindings = bindings(
        vec![content("done")],
        tools,
        Arc::new(AllowPolicy),
        &["final-tool-reauthorization"],
        &[],
    );
    let mut config: Value =
        serde_json::from_slice(&read("example.catalog-read.json")).expect("config");
    config["agent"]
        .as_object_mut()
        .expect("agent")
        .remove("limits");
    let encoded = serde_json::to_vec(&config).expect("encode");
    let diagnostics = match load(&encoded, &bindings, false, Some(4)) {
        Ok(_) => panic!("expected the effective maxSteps ceiling"),
        Err(diagnostics) => diagnostics,
    };
    assert!(codes(&diagnostics).contains("semantics/CONFIG_LIMIT_EXCEEDS_CEILING"));
}

#[test]
fn policy_denial_has_zero_effects() {
    let calls = Arc::new(Mutex::new(0));
    let tool = Arc::new(RecordingTool {
        name: "catalog.lookup".into(),
        description: "catalog.lookup".into(),
        calls: calls.clone(),
    });
    let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
    tools.insert("catalog.lookup".into(), tool);
    let bindings = bindings(
        vec![tool_call("catalog.lookup"), content("done")],
        tools,
        Arc::new(DenyToolPolicy),
        &["final-tool-reauthorization"],
        &[],
    );
    let agent = load(
        &read("example.catalog-read.json"),
        &bindings,
        false,
        None,
    )
    .expect("load");
    assert!(agent.run(&crate::agent::Session::new("s"), "go").is_err());
    assert_eq!(*calls.lock().unwrap(), 0);
}

#[test]
fn required_extension_rejects_without_binding() {
    let bindings = bindings(
        vec![content("done")],
        HashMap::new(),
        Arc::new(AllowPolicy),
        &[],
        &[],
    );
    let error = match load(&read("valid/with-extensions.json"), &bindings, false, None) {
        Ok(_) => panic!("expected unsupported extension"),
        Err(error) => error,
    };
    assert!(codes(&error).contains("semantics/CONFIG_EXTENSION_UNSUPPORTED"));
}

#[test]
fn optional_extension_is_skipped() {
    let bindings = bindings(
        vec![content("done")],
        HashMap::new(),
        Arc::new(AllowPolicy),
        &[],
        &["middleware.pii-redaction.v1"],
    );
    let (_, report) = load_with_report(&read("valid/with-extensions.json"), &bindings, false, None)
        .expect("load");
    assert_eq!(report.extensions, vec!["middleware.pii-redaction.v1"]);
    assert_eq!(report.skipped_extensions, vec!["memory.vector.v1"]);
}

#[test]
fn required_extension_resolves() {
    let bindings = bindings(
        vec![content("done")],
        HashMap::new(),
        Arc::new(AllowPolicy),
        &[],
        &["middleware.pii-redaction.v1", "memory.vector.v1"],
    );
    let (_, report) = load_with_report(&read("valid/with-extensions.json"), &bindings, false, None)
        .expect("load");
    assert!(report.skipped_extensions.is_empty());
    assert!(report.extensions.contains(&"memory.vector.v1".to_string()));
}

#[test]
fn extension_failure_cleans_up_activated() {
    for mode in ["install", "activate"] {
        let mut bindings = bindings(
            vec![content("done")],
            HashMap::new(),
            Arc::new(AllowPolicy),
            &[],
            &[],
        );
        bindings.use_installer = true;
        if mode == "install" {
            bindings.fail_install = Some("memory.vector.v1".into());
        } else {
            bindings.fail_activate = Some("memory.vector.v1".into());
        }
        let result = load_with_report(
            &read("valid/with-extensions.json"),
            &bindings,
            false,
            None,
        );
        assert!(result.is_err());
        let events = bindings.installer_events.borrow();
        assert!(
            events.iter().any(|event| event == "cleanup:middleware.pii-redaction.v1"),
            "{mode}: {events:?}"
        );
        if mode == "activate" {
            assert!(
                events.iter().any(|event| event == "cleanup:memory.vector.v1"),
                "{events:?}"
            );
        }
    }
}

#[test]
fn cleanup_failure_does_not_replace_primary_error() {
    let mut bindings = bindings(
        vec![content("done")],
        HashMap::new(),
        Arc::new(AllowPolicy),
        &[],
        &[],
    );
    bindings.use_installer = true;
    bindings.fail_install = Some("memory.vector.v1".into());
    bindings.cleanup_error = true;
    let result = load_with_report(
        &read("valid/with-extensions.json"),
        &bindings,
        false,
        None,
    );
    let diagnostics = match result {
        Ok(_) => panic!("expected failure"),
        Err(diagnostics) => diagnostics,
    };
    assert_eq!(diagnostics[0].code.as_str(), "CONFIG_EXTENSION_UNRESOLVED");
}

#[test]
fn extension_installer_plan_install_activate() {
    let mut bindings = bindings(
        vec![content("done")],
        HashMap::new(),
        Arc::new(AllowPolicy),
        &[],
        &[],
    );
    bindings.use_installer = true;
    let (_, report) = load_with_report(
        &read("valid/with-extensions.json"),
        &bindings,
        false,
        None,
    )
    .expect("load");
    assert_eq!(report.extensions.len(), 2);
    assert_eq!(
        *bindings.installer_events.borrow(),
        vec![
            "plan:middleware.pii-redaction.v1",
            "plan:memory.vector.v1",
            "install:middleware.pii-redaction.v1",
            "activate:middleware.pii-redaction.v1",
            "install:memory.vector.v1",
            "activate:memory.vector.v1",
        ]
    );
}