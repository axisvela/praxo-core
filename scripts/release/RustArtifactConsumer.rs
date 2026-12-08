use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

use serde_json::{json, Map, Value};

use praxo_core::agent::{Agent, AgentOptions, Session, ToolScope, ToolScopeMode};
use praxo_core::errors::Result;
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

    println!(
        "rust artifact consumer passed; SDK_VERSION={} SPEC_VERSION={}",
        praxo_core::SDK_VERSION,
        praxo_core::SPEC_VERSION
    );
}
