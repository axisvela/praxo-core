use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

use serde_json::{json, Map, Value};

use praxo_core::agent::{Agent, AgentOptions, Session, ToolScope, ToolScopeMode};
use praxo_core::contract04::config::{
    self, AssemblyOptions, Bindings, MCPServerBinding, McpResolveError,
};
use praxo_core::contract04::delegation::{
    DelegationManager, DelegationManagerOptions, Limits, Node, RootOptions,
};
use praxo_core::delegation::SubagentStatus;
use praxo_core::errors::{PraxoError, Result};
use praxo_core::model::{Message, Model, Request, Response, ToolCall};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::tool::{Registry, Tool};

struct FixtureModel {
    target: String,
    expect_no_tools: bool,
    saw_no_tools: Arc<AtomicBool>,
}

impl Model for FixtureModel {
    fn generate(&self, request: &Request) -> Result<Response> {
        if self.expect_no_tools {
            self.saw_no_tools
                .store(request.tools.is_empty(), Ordering::SeqCst);
        }
        let last_is_tool = request
            .messages
            .last()
            .map(|message| message.role == "tool")
            .unwrap_or(false);
        if last_is_tool {
            return Ok(Response {
                message: Message::assistant("recorded", Vec::new()),
                ..Response::default()
            });
        }
        let mut arguments = Map::new();
        arguments.insert("target".to_string(), json!(self.target));
        Ok(Response {
            message: Message {
                role: "assistant".to_string(),
                content: Some(String::new()),
                content_blocks: Vec::new(),
                tool_calls: vec![ToolCall {
                    id: "record-1".to_string(),
                    name: "record".to_string(),
                    arguments,
                }],
                tool_id: None,
            },
            ..Response::default()
        })
    }
}

struct RecordTool {
    calls: Arc<AtomicUsize>,
}

impl Tool for RecordTool {
    fn name(&self) -> &str {
        "record"
    }

    fn description(&self) -> &str {
        "Record a target in an in-memory counter."
    }

    fn invoke(&self, _args: &Map<String, Value>) -> Result<Value> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        Ok(json!("recorded"))
    }
}

struct AllowPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &Action) -> Result<Decision> {
        Ok(Decision::allow("consumer allows the call"))
    }
}

struct DenyRecordPolicy;

impl Hook for DenyRecordPolicy {
    fn authorize(&self, action: &Action) -> Result<Decision> {
        if action.kind == "tool.invoke" {
            Ok(Decision::deny("consumer denies tool execution"))
        } else {
            Ok(Decision::allow("consumer allows the model call"))
        }
    }
}

fn registry(calls: Arc<AtomicUsize>) -> Arc<Registry> {
    let mut registry = Registry::new();
    registry.register(Arc::new(RecordTool { calls }));
    Arc::new(registry)
}

fn named_scope() -> ToolScope {
    ToolScope {
        mode: ToolScopeMode::Named,
        names: vec!["record".to_string()],
    }
}

fn allow_scenario() -> (Result<String>, usize) {
    let calls = Arc::new(AtomicUsize::new(0));
    let mut options = AgentOptions::new(Arc::new(FixtureModel {
        target: "public".to_string(),
        expect_no_tools: false,
        saw_no_tools: Arc::new(AtomicBool::new(false)),
    }));
    options.tools = Some(registry(calls.clone()));
    options.max_steps = 3;
    options.policy = Some(Arc::new(AllowPolicy));
    options.scope = Some(named_scope());
    let agent = Agent::new(options).expect("governed allow construction");
    let result = agent
        .run(
            &Session::new("rust-artifact-allow"),
            "Record the public target.",
        )
        .map(|result| result.output);
    (result, calls.load(Ordering::SeqCst))
}

fn deny_scenario() -> (Result<String>, usize) {
    let calls = Arc::new(AtomicUsize::new(0));
    let mut options = AgentOptions::new(Arc::new(FixtureModel {
        target: "public".to_string(),
        expect_no_tools: false,
        saw_no_tools: Arc::new(AtomicBool::new(false)),
    }));
    options.tools = Some(registry(calls.clone()));
    options.max_steps = 3;
    options.policy = Some(Arc::new(DenyRecordPolicy));
    options.scope = Some(named_scope());
    let agent = Agent::new(options).expect("governed deny construction");
    let result = agent
        .run(
            &Session::new("rust-artifact-deny"),
            "Record the public target.",
        )
        .map(|result| result.output);
    (result, calls.load(Ordering::SeqCst))
}

fn none_scope_scenario() -> (Result<String>, usize, bool) {
    let calls = Arc::new(AtomicUsize::new(0));
    let saw_no_tools = Arc::new(AtomicBool::new(false));
    let mut options = AgentOptions::new(Arc::new(FixtureModel {
        target: "public".to_string(),
        expect_no_tools: true,
        saw_no_tools: saw_no_tools.clone(),
    }));
    options.tools = Some(registry(calls.clone()));
    options.max_steps = 3;
    options.policy = Some(Arc::new(AllowPolicy));
    options.scope = Some(ToolScope {
        mode: ToolScopeMode::None,
        names: Vec::new(),
    });
    let agent = Agent::new(options).expect("governed none-scope construction");
    let result = agent
        .run(&Session::new("rust-artifact-none"), "Call the hidden tool.")
        .map(|result| result.output);
    (
        result,
        calls.load(Ordering::SeqCst),
        saw_no_tools.load(Ordering::SeqCst),
    )
}

fn missing_policy_rejection() -> String {
    let calls = Arc::new(AtomicUsize::new(0));
    let mut options = AgentOptions::new(Arc::new(FixtureModel {
        target: "public".to_string(),
        expect_no_tools: false,
        saw_no_tools: Arc::new(AtomicBool::new(false)),
    }));
    options.tools = Some(registry(calls));
    options.scope = Some(named_scope());
    match Agent::new(options) {
        Ok(_) => panic!("governed construction without a policy must fail"),
        Err(error) => error.to_string(),
    }
}

fn missing_scope_rejection() -> String {
    let mut options = AgentOptions::new(Arc::new(FixtureModel {
        target: "public".to_string(),
        expect_no_tools: false,
        saw_no_tools: Arc::new(AtomicBool::new(false)),
    }));
    options.policy = Some(Arc::new(AllowPolicy));
    match Agent::new(options) {
        Ok(_) => panic!("governed construction without a tool scope must fail"),
        Err(error) => error.to_string(),
    }
}

struct DoneModel;

impl Model for DoneModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            ..Response::default()
        })
    }
}

struct ConsumerBindings;

impl Bindings for ConsumerBindings {
    fn model(&self, _adapter: &str, _name: &str) -> Result<Arc<dyn Model>> {
        Ok(Arc::new(DoneModel))
    }

    fn tool(&self, _name: &str, _binding: &str) -> Result<Arc<dyn Tool>> {
        Err(PraxoError::new("CONSUMER_UNBOUND", "tool is not bound"))
    }

    fn policy(&self, binding: &str) -> Result<Option<Arc<dyn Hook>>> {
        Ok((binding == "policy.read.v1").then(|| Arc::new(AllowPolicy) as Arc<dyn Hook>))
    }

    fn supports_capability(&self, id: &str) -> bool {
        id == "final-tool-reauthorization"
    }

    fn mcp_server(
        &self,
        id: &str,
        binding: &str,
    ) -> std::result::Result<MCPServerBinding, McpResolveError> {
        if id == "catalog.v1" && binding == "mcp.catalog.v1" {
            Ok(MCPServerBinding {
                id: id.to_string(),
                binding: binding.to_string(),
                capabilities: vec!["tools.list".to_string(), "tools.call".to_string()],
            })
        } else {
            Err(McpResolveError::Absent)
        }
    }
}

fn config_scenario() {
    let document = serde_json::json!({
        "apiVersion": "praxo.config/v1",
        "contractVersion": "0.4.0",
        "agent": {
            "model": {"adapter": "fixture", "model": "fixture"},
            "governance": {
                "policy": {"mode": "required", "binding": "policy.read.v1"},
                "toolScope": {"mode": "none"}
            },
            "requirements": ["final-tool-reauthorization"]
        },
        "mcpServers": [{
            "id": "catalog.v1",
            "transport": "host-bound",
            "binding": "mcp.catalog.v1",
            "capabilities": ["tools.list", "tools.call"]
        }]
    });
    let raw = serde_json::to_vec(&document).expect("config document");
    let options = AssemblyOptions::default();
    let (agent, report) =
        config::assemble(&raw, &ConsumerBindings, &options).expect("consumer config assembly");
    assert_eq!(report.revision.len(), 64, "config revision digest length");
    assert!(report.release().is_empty(), "config release diagnostics");
    assert_eq!(
        agent
            .run(&Session::new("rust-artifact-config"), "go")
            .expect("config agent run")
            .output,
        "done"
    );
    let legacy = String::from_utf8(raw)
        .expect("utf8 config")
        .replace("\"0.4.0\"", "\"0.3.0\"");
    let error = config::assemble(legacy.as_bytes(), &ConsumerBindings, &options)
        .err()
        .expect("0.3.0 config must be rejected by the 0.4.0 loader");
    assert_eq!(error.decision(), "contract-denied", "legacy config decision");
}

fn delegation_scenario() {
    let calls = Arc::new(AtomicUsize::new(0));
    let limits = Limits::new(1, 4, 1, 1).expect("delegation limits");
    let names = vec!["record".to_string()];
    let root = Node::new_root(
        Arc::new(FixtureModel {
            target: "public".to_string(),
            expect_no_tools: false,
            saw_no_tools: Arc::new(AtomicBool::new(false)),
        }),
        vec![Arc::new(RecordTool {
            calls: calls.clone(),
        })],
        RootOptions {
            limits,
            delegable: names.clone(),
            ceiling: names,
            ..RootOptions::new(limits)
        },
        Some(Arc::new(AllowPolicy)),
    )
    .expect("delegation root");
    let manager = DelegationManager::new(
        root,
        DelegationManagerOptions {
            workers: 1,
            capacity: 4,
            ..Default::default()
        },
    )
    .expect("delegation manager");
    match manager.launch(&manager.root(), "deny", &["other".to_string()], None) {
        Ok(_) => panic!("scope narrowing must reject unlisted tools"),
        Err(error) => assert_eq!(error.reason(), "scope-denied"),
    }
    let handle = manager
        .launch(&manager.root(), "record", &["record".to_string()], None)
        .expect("delegation launch");
    let task = manager
        .wait(&handle, Some(std::time::Duration::from_secs(10)))
        .expect("delegation wait");
    assert_eq!(task.status, SubagentStatus::Completed, "delegation status");
    assert_eq!(task.output, "recorded", "delegation output");
    assert_eq!(calls.load(Ordering::SeqCst), 1, "delegation tool calls");
    assert_eq!(
        manager
            .node_for(&manager.root())
            .expect("root node")
            .usage(),
        [1, 2, 1],
        "delegation shared usage"
    );
    assert!(manager.close(std::time::Duration::from_secs(3)), "delegation close");
}

fn main() {
    if let Ok(expected) = std::env::var("PRAXO_EXPECTED_VERSION") {
        assert_eq!(
            praxo_core::SDK_VERSION,
            expected.as_str(),
            "unexpected SDK version"
        );
    }
    if let Ok(expected) = std::env::var("PRAXO_EXPECTED_SPEC") {
        assert_eq!(
            praxo_core::SPEC_VERSION,
            expected.as_str(),
            "unexpected SPEC_VERSION"
        );
    }

    let missing_policy = missing_policy_rejection();
    assert!(
        missing_policy.contains("policy required"),
        "unexpected missing-policy error: {missing_policy}"
    );
    println!("missing-policy: rejected");

    let missing_scope = missing_scope_rejection();
    assert!(
        missing_scope.contains("explicit tool scope required"),
        "unexpected missing-scope error: {missing_scope}"
    );
    println!("missing-scope: rejected");

    let (none_scope, none_effects, saw_no_tools) = none_scope_scenario();
    let none_error = none_scope.expect_err("a None scope must reject the hidden tool");
    assert_eq!(none_error.code, "AGENT_TOOL_NOT_ALLOWED");
    assert_eq!(none_effects, 0);
    assert!(saw_no_tools, "None scope must expose no tools to the model");
    println!("none-scope: tool rejected; effects=0");

    let (denied, denied_effects) = deny_scenario();
    let denied_error = denied.expect_err("the deny policy must reject the tool");
    assert_eq!(denied_error.code, "AGENT_POLICY_DENIED");
    assert_eq!(denied_effects, 0);
    println!("deny: policy rejected; effects=0");

    let (allowed, allowed_effects) = allow_scenario();
    assert_eq!(allowed.expect("allow path"), "recorded");
    assert_eq!(allowed_effects, 1);
    println!("allow: recorded; effects=1");

    config_scenario();
    println!("config: assembled; legacy rejected");

    delegation_scenario();
    println!("delegation: scope-denied; child completed; usage=1/2/1");

    println!(
        "rust artifact consumer passed; SDK_VERSION={} SPEC_VERSION={}",
        praxo_core::SDK_VERSION,
        praxo_core::SPEC_VERSION
    );
}
