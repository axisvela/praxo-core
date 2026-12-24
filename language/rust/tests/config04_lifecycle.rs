use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use praxo_core::agent::Session;
use praxo_core::contract04::config::{
    self, AssemblyOptions, Bindings, ExtensionInstance, ExtensionLifecycle, ExtensionPlan,
    InstallExtensionError, MCPPlan, MCPServerBinding, MCPTransport, McpResolveError,
    OpenTransportError,
};
use praxo_core::errors::{PraxoError, Result as PraxoResult};
use praxo_core::model::{Message, Model, Request, Response, ToolCall};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::tool::{FuncTool, Tool};
use serde_json::{json, Map, Value};

fn fixture(relative: &str) -> Vec<u8> {
    let path = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../spec/proposals/portable-config")
        .join(relative);
    std::fs::read(path).unwrap()
}

fn upgrade(mut raw: Vec<u8>) -> Vec<u8> {
    let text = String::from_utf8(std::mem::take(&mut raw)).unwrap();
    text.replace("\"contractVersion\": \"0.3.0\"", "\"contractVersion\": \"0.4.0\"")
        .into_bytes()
}

fn lifecycle_document(extensions: bool) -> Value {
    let mut document: Value = serde_json::from_slice(&upgrade(fixture(
        "valid/with-mcp-servers.json",
    )))
    .unwrap();
    document["mcpServers"].as_array_mut().unwrap().push(json!({
        "id": "calendar.secondary.v1",
        "transport": "host-bound",
        "binding": "calendar.other.v1",
        "capabilities": ["tools.list"],
        "required": true
    }));
    if extensions {
        let ext: Value =
            serde_json::from_slice(&upgrade(fixture("valid/with-extensions.json"))).unwrap();
        let mut list = ext["extensions"].as_array().unwrap().clone();
        for item in &mut list {
            item["required"] = json!(true);
        }
        document["extensions"] = Value::Array(list);
    }
    document
}

struct AllowPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &Action) -> PraxoResult<Decision> {
        Ok(Decision::allow("ok"))
    }
}

struct OkModel;

impl Model for OkModel {
    fn generate(&self, _request: &Request) -> PraxoResult<Response> {
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

struct ScriptedModel {
    calls: AtomicUsize,
}

impl Model for ScriptedModel {
    fn generate(&self, _request: &Request) -> PraxoResult<Response> {
        let index = self.calls.fetch_add(1, Ordering::SeqCst);
        let calls = if index == 0 {
            vec![ToolCall {
                id: "c1".to_string(),
                name: "catalog.lookup".to_string(),
                arguments: Map::new(),
            }]
        } else {
            Vec::new()
        };
        Ok(Response {
            message: Message::assistant("done", calls),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

struct LifecycleTransport {
    close: Box<dyn Fn() -> std::result::Result<(), String> + Send + Sync>,
}

impl MCPTransport for LifecycleTransport {
    fn close(&self) -> std::result::Result<(), String> {
        (self.close)()
    }
}

struct LifecycleExtension {
    events: Arc<Mutex<Vec<String>>>,
    fail_plan: Arc<AtomicBool>,
    fail_verify: Arc<AtomicBool>,
}

impl ExtensionLifecycle for LifecycleExtension {
    fn plan(&self, id: &str, _config: &Value) -> PraxoResult<ExtensionPlan> {
        if self.fail_plan.load(Ordering::SeqCst) {
            return Err(PraxoError::new("TEST", "plan failed"));
        }
        Ok(ExtensionPlan {
            id: id.to_string(),
            version: "1.0.0".into(),
            digest: "sha256:fixture".into(),
            permissions: Vec::new(),
        })
    }

    fn verify(&self, _plan: &ExtensionPlan) -> PraxoResult<()> {
        if self.fail_verify.load(Ordering::SeqCst) {
            return Err(PraxoError::new("TEST", "verify failed"));
        }
        Ok(())
    }

    fn install(
        &self,
        plan: &ExtensionPlan,
    ) -> std::result::Result<ExtensionInstance, InstallExtensionError> {
        self.events.lock().unwrap().push(format!("install:{}", plan.id));
        Ok(Arc::new(plan.id.clone()))
    }

    fn activate(&self, instance: &ExtensionInstance) -> PraxoResult<()> {
        let id = instance.downcast_ref::<String>().unwrap();
        self.events.lock().unwrap().push(format!("activate:{id}"));
        Ok(())
    }

    fn cleanup(&self, instance: &ExtensionInstance) -> PraxoResult<()> {
        let id = instance.downcast_ref::<String>().unwrap();
        self.events.lock().unwrap().push(format!("cleanup:{id}"));
        Ok(())
    }
}

#[derive(Default)]
struct Flags {
    absent_remote: bool,
    absent_other: bool,
    wrong_id_other: bool,
    empty_caps_other: bool,
    model_fail: bool,
    tool_fail: bool,
    policy_fail: bool,
    fail_plan: bool,
    fail_verify: bool,
    no_lifecycle: bool,
    borrowed_remote: bool,
    partial_other: bool,
    remote_close_fail: bool,
    remote_close_sleep: bool,
}

struct LifecycleBindings {
    events: Arc<Mutex<Vec<String>>>,
    opens: Arc<AtomicUsize>,
    closes: Arc<AtomicUsize>,
    remote_close_calls: Arc<AtomicUsize>,
    tool_calls: Arc<AtomicUsize>,
    flags: Flags,
    model: Option<Arc<dyn Model>>,
    extension: Arc<LifecycleExtension>,
}

impl LifecycleBindings {
    fn new(flags: Flags) -> Self {
        let events = Arc::new(Mutex::new(Vec::new()));
        let extension = Arc::new(LifecycleExtension {
            events: events.clone(),
            fail_plan: Arc::new(AtomicBool::new(flags.fail_plan)),
            fail_verify: Arc::new(AtomicBool::new(flags.fail_verify)),
        });
        Self {
            events,
            opens: Arc::new(AtomicUsize::new(0)),
            closes: Arc::new(AtomicUsize::new(0)),
            remote_close_calls: Arc::new(AtomicUsize::new(0)),
            tool_calls: Arc::new(AtomicUsize::new(0)),
            flags,
            model: None,
            extension,
        }
    }

    fn transport(&self, binding: &str) -> Arc<dyn MCPTransport> {
        let events = self.events.clone();
        let closes = self.closes.clone();
        let remote_close_calls = self.remote_close_calls.clone();
        let name = binding.to_string();
        let fail = self.flags.remote_close_fail && binding == "calendar.remote.v1";
        let sleep = self.flags.remote_close_sleep && binding == "calendar.remote.v1";
        Arc::new(LifecycleTransport {
            close: Box::new(move || {
                closes.fetch_add(1, Ordering::SeqCst);
                if name == "calendar.remote.v1" {
                    remote_close_calls.fetch_add(1, Ordering::SeqCst);
                }
                events.lock().unwrap().push(format!("close:{name}"));
                if sleep {
                    std::thread::sleep(Duration::from_millis(150));
                }
                if fail {
                    return Err("close failed".to_string());
                }
                Ok(())
            }),
        })
    }
}

impl Bindings for LifecycleBindings {
    fn model(&self, _adapter: &str, _name: &str) -> PraxoResult<Arc<dyn Model>> {
        if self.flags.model_fail {
            return Err(PraxoError::new("TEST", "model unavailable"));
        }
        Ok(self.model.clone().unwrap_or_else(|| Arc::new(OkModel)))
    }

    fn tool(&self, name: &str, _binding: &str) -> PraxoResult<Arc<dyn Tool>> {
        if self.flags.tool_fail {
            return Err(PraxoError::new("TEST", "tool unavailable"));
        }
        let calls = self.tool_calls.clone();
        Ok(Arc::new(FuncTool::new(
            name.to_string(),
            name.to_string(),
            move |_args| {
                calls.fetch_add(1, Ordering::SeqCst);
                Ok(Value::String("ok".into()))
            },
        )))
    }

    fn policy(&self, _binding: &str) -> PraxoResult<Option<Arc<dyn Hook>>> {
        if self.flags.policy_fail {
            return Ok(None);
        }
        Ok(Some(Arc::new(AllowPolicy)))
    }

    fn supports_capability(&self, _id: &str) -> bool {
        true
    }

    fn plan_mcp_server(
        &self,
        id: &str,
        binding: &str,
    ) -> std::result::Result<MCPPlan, McpResolveError> {
        if (self.flags.absent_remote && binding == "calendar.remote.v1")
            || (self.flags.absent_other && binding == "calendar.other.v1")
        {
            return Err(McpResolveError::Absent);
        }
        let mut bound_id = id.to_string();
        let mut caps = if binding == "calendar.other.v1" {
            vec!["tools.list".to_string()]
        } else {
            vec!["tools.list".to_string(), "tools.call".to_string()]
        };
        if self.flags.wrong_id_other && binding == "calendar.other.v1" {
            bound_id = "wrong.v1".to_string();
        }
        if self.flags.empty_caps_other && binding == "calendar.other.v1" {
            caps.clear();
        }
        let borrowed = self.flags.borrowed_remote && binding == "calendar.remote.v1";
        let partial = self.flags.partial_other && binding == "calendar.other.v1";
        let opens = self.opens.clone();
        let events = self.events.clone();
        let binding_name = binding.to_string();
        let open = if borrowed {
            None
        } else {
            let bindings_clone = LifecycleBindingsHandle {
                events: self.events.clone(),
                closes: self.closes.clone(),
                remote_close_calls: self.remote_close_calls.clone(),
                fail: self.flags.remote_close_fail,
                sleep: self.flags.remote_close_sleep,
            };
            Some(Arc::new(move || {
                opens.fetch_add(1, Ordering::SeqCst);
                events
                    .lock()
                    .unwrap()
                    .push(format!("open:{binding_name}"));
                if partial {
                    let transport = bindings_clone.transport("calendar.other.v1");
                    return Err(OpenTransportError::partial(transport, "partial open"));
                }
                Ok(bindings_clone.transport(&binding_name))
            }) as Arc<praxo_core::contract04::config::OpenTransport>)
        };
        Ok(MCPPlan {
            binding: MCPServerBinding {
                id: bound_id,
                binding: binding.to_string(),
                capabilities: caps,
            },
            open,
        })
    }

    fn supports_extension(&self, _id: &str) -> bool {
        true
    }

    fn extension_lifecycle(&self) -> Option<Arc<dyn ExtensionLifecycle>> {
        if self.flags.no_lifecycle {
            None
        } else {
            Some(self.extension.clone())
        }
    }
}

struct LifecycleBindingsHandle {
    events: Arc<Mutex<Vec<String>>>,
    closes: Arc<AtomicUsize>,
    remote_close_calls: Arc<AtomicUsize>,
    fail: bool,
    sleep: bool,
}

impl LifecycleBindingsHandle {
    fn transport(&self, binding: &str) -> Arc<dyn MCPTransport> {
        let events = self.events.clone();
        let closes = self.closes.clone();
        let remote_close_calls = self.remote_close_calls.clone();
        let name = binding.to_string();
        let fail = self.fail && binding == "calendar.remote.v1";
        let sleep = self.sleep && binding == "calendar.remote.v1";
        Arc::new(LifecycleTransport {
            close: Box::new(move || {
                closes.fetch_add(1, Ordering::SeqCst);
                if name == "calendar.remote.v1" {
                    remote_close_calls.fetch_add(1, Ordering::SeqCst);
                }
                events.lock().unwrap().push(format!("close:{name}"));
                if sleep {
                    std::thread::sleep(Duration::from_millis(150));
                }
                if fail {
                    return Err("close failed".to_string());
                }
                Ok(())
            }),
        })
    }
}

fn options() -> AssemblyOptions {
    AssemblyOptions {
        open_timeout: Duration::from_secs(2),
        cleanup_timeout: Duration::from_secs(2),
        ..AssemblyOptions::default()
    }
}

fn has_code(diagnostics: &[config::Diagnostic], code: &str) -> bool {
    diagnostics.iter().any(|item| item.code == code)
}

#[test]
fn preflight_lifecycle_cleanup_and_borrowed_resources() {
    let document = lifecycle_document(true);
    let raw = serde_json::to_vec(&document).unwrap();
    let bindings = LifecycleBindings::new(Flags::default());
    let (_, report) = config::assemble(&raw, &bindings, &options()).expect("lifecycle assembly");
    assert_eq!(bindings.opens.load(Ordering::SeqCst), 2);
    assert_eq!(bindings.closes.load(Ordering::SeqCst), 0);
    for _ in 0..4 {
        assert!(report.release().is_empty());
    }
    assert_eq!(bindings.closes.load(Ordering::SeqCst), 2);
    let events = bindings.events.lock().unwrap().clone();
    let tail = &events[events.len() - 4..];
    assert_eq!(
        tail,
        &[
            "cleanup:memory.vector.v1".to_string(),
            "cleanup:middleware.pii-redaction.v1".to_string(),
            "close:calendar.other.v1".to_string(),
            "close:calendar.remote.v1".to_string(),
        ]
    );

    let borrowed_doc = lifecycle_document(false);
    let borrowed_raw = serde_json::to_vec(&borrowed_doc).unwrap();
    let mut flags = Flags::default();
    flags.borrowed_remote = true;
    let borrowed = LifecycleBindings::new(flags);
    let (_, borrowed_report) =
        config::assemble(&borrowed_raw, &borrowed, &options()).expect("borrowed assembly");
    assert!(borrowed_report.release().is_empty());
    assert_eq!(borrowed.opens.load(Ordering::SeqCst), 1);
    assert_eq!(borrowed.closes.load(Ordering::SeqCst), 1);
    assert!(!borrowed
        .events
        .lock()
        .unwrap()
        .iter()
        .any(|event| event == "close:calendar.remote.v1"));

    for failure in [
        "server", "identity", "capability", "model", "tool", "policy",
        "extension-plan", "extension-verify", "extension-lifecycle", "ceiling",
    ] {
        let mut doc = lifecycle_document(true);
        let mut flags = Flags::default();
        let mut assembled_options = options();
        match failure {
            "server" => flags.absent_other = true,
            "identity" => flags.wrong_id_other = true,
            "capability" => flags.empty_caps_other = true,
            "model" => flags.model_fail = true,
            "tool" => flags.tool_fail = true,
            "policy" => flags.policy_fail = true,
            "extension-plan" => flags.fail_plan = true,
            "extension-verify" => flags.fail_verify = true,
            "extension-lifecycle" => flags.no_lifecycle = true,
            "ceiling" => {
                doc["agent"]["limits"] = json!({"maxSteps": 20});
                assembled_options.max_steps_ceiling = Some(4);
            }
            _ => unreachable!(),
        }
        let raw = serde_json::to_vec(&doc).unwrap();
        let bindings = LifecycleBindings::new(flags);
        let result = config::assemble(&raw, &bindings, &assembled_options);
        assert!(result.is_err(), "preflight failure accepted: {failure}");
        assert_eq!(bindings.opens.load(Ordering::SeqCst), 0, "{failure}");
        assert_eq!(bindings.closes.load(Ordering::SeqCst), 0, "{failure}");
        assert!(bindings.events.lock().unwrap().is_empty(), "{failure} side effects");
    }
}

#[test]
fn partial_open_cleanup_failure_and_timeout_are_bounded_and_idempotent() {
    let doc = lifecycle_document(false);
    let raw = serde_json::to_vec(&doc).unwrap();

    let mut flags = Flags::default();
    flags.partial_other = true;
    let partial = LifecycleBindings::new(flags);
    let error = config::assemble(&raw, &partial, &options()).err().expect("partial open must fail");
    assert_eq!(error.diagnostics[0].code, "CONFIG_BINDING_UNRESOLVED");
    assert_eq!(partial.opens.load(Ordering::SeqCst), 2);
    assert_eq!(partial.closes.load(Ordering::SeqCst), 2);

    let mut flags = Flags::default();
    flags.remote_close_fail = true;
    let cleanup = LifecycleBindings::new(flags);
    let (_, report) = config::assemble(&raw, &cleanup, &options()).expect("cleanup failure assembly");
    let first = report.release();
    assert!(has_code(&first, "CONFIG_CLEANUP_FAILED"));
    let second = report.release();
    assert!(has_code(&second, "CONFIG_CLEANUP_FAILED"));
    assert_eq!(cleanup.remote_close_calls.load(Ordering::SeqCst), 1);

    let mut flags = Flags::default();
    flags.remote_close_sleep = true;
    let timeout = LifecycleBindings::new(flags);
    let (_, timeout_report) =
        config::assemble(&raw, &timeout, &options()).expect("timeout assembly");
    let diagnostics = timeout_report.release_with_timeout(Duration::from_millis(20));
    assert!(has_code(&diagnostics, "CONFIG_CLEANUP_INCOMPLETE"));
    assert_eq!(timeout.remote_close_calls.load(Ordering::SeqCst), 1);
}

#[test]
fn revision_and_frozen_tool_identity_survive_assembly() {
    let doc = lifecycle_document(false);
    let raw = serde_json::to_vec(&doc).unwrap();
    let mut flags = Flags::default();
    flags.model_fail = false;
    let bindings = LifecycleBindings::new(flags);
    let bindings = LifecycleBindings {
        model: Some(Arc::new(ScriptedModel {
            calls: AtomicUsize::new(0),
        })),
        ..bindings
    };
    let (agent, report) = config::assemble(&raw, &bindings, &options()).expect("frozen assembly");
    assert_eq!(report.revision.len(), 64);
    let run = agent.run(&Session::new("frozen"), "go").expect("frozen run");
    assert_eq!(run.output, "done");
    assert_eq!(bindings.tool_calls.load(Ordering::SeqCst), 1);
    assert!(report.release().is_empty());
    let other = LifecycleBindings::new(Flags::default());
    let (_, again) = config::assemble(&raw, &other, &options()).expect("stable revision");
    assert_eq!(again.revision, report.revision);
    let modified = String::from_utf8(raw).unwrap().replace("example-model", "other-model");
    let (_, changed) =
        config::assemble(modified.as_bytes(), &other, &options()).expect("changed revision");
    assert_ne!(changed.revision, report.revision);
    assert!(changed.release().is_empty());
}
