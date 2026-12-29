use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use praxo_core::agent::{Agent, AgentOptions, Session, ToolScope, ToolScopeMode};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::model::{Message, Model, Request, Response, ToolCall, Usage};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::tool::{FuncTool, Registry};
use serde_json::{Map, Value};

struct ScriptedModel {
    responses: Mutex<Vec<Response>>,
}

impl Model for ScriptedModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        let mut responses = self.responses.lock().expect("script");
        if responses.is_empty() {
            return Err(PraxoError::new("EXECUTION_INTERNAL", "script exhausted"));
        }
        Ok(responses.remove(0))
    }
}

struct AllowPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &Action) -> Result<Decision> {
        Ok(Decision::allow("ok"))
    }
}

fn model(responses: Vec<Response>) -> Arc<dyn Model> {
    Arc::new(ScriptedModel {
        responses: Mutex::new(responses),
    })
}

fn content(text: &str) -> Response {
    Response {
        message: Message::assistant(text, Vec::new()),
        usage: Usage::default(),
        finish_reason: None,
    }
}

fn tool_call(name: &str) -> Response {
    Response {
        message: Message::assistant(
            "",
            vec![ToolCall {
                id: "c1".to_string(),
                name: name.to_string(),
                arguments: Map::new(),
            }],
        ),
        usage: Usage::default(),
        finish_reason: None,
    }
}

fn registry(names: &[&str]) -> (Registry, HashMap<String, Arc<Mutex<usize>>>) {
    let mut registry = Registry::new();
    let mut tracked = HashMap::new();
    for name in names {
        let calls = Arc::new(Mutex::new(0usize));
        tracked.insert(name.to_string(), calls.clone());
        registry.register(Arc::new(FuncTool::new(*name, *name, move |args| {
            *calls.lock().expect("calls") += 1;
            Ok(Value::Object(args.clone()))
        })));
    }
    (registry, tracked)
}

fn governed_options(model: Arc<dyn Model>, scope: ToolScope) -> AgentOptions {
    let mut options = AgentOptions::new(model);
    options.policy = Some(Arc::new(AllowPolicy));
    options.scope = Some(scope);
    options
}

fn none_scope() -> ToolScope {
    ToolScope {
        mode: ToolScopeMode::None,
        names: Vec::new(),
    }
}

#[test]
fn governed_requires_policy() {
    let mut options = AgentOptions::new(model(vec![content("ok")]));
    options.scope = Some(none_scope());
    assert!(Agent::new(options).is_err());
}

#[test]
fn governed_requires_scope() {
    let mut options = AgentOptions::new(model(vec![content("ok")]));
    options.policy = Some(Arc::new(AllowPolicy));
    assert!(Agent::new(options).is_err());
}

#[test]
fn policy_opt_out_is_independent() {
    let mut options = AgentOptions::new(model(vec![content("ok")]));
    options.allow_no_policy = true;
    assert!(Agent::new(options).is_err());

    let mut options = AgentOptions::new(model(vec![content("ok")]));
    options.allow_no_policy = true;
    options.scope = Some(none_scope());
    let agent = Agent::new(options).expect("agent");
    let result = agent.run(&Session::new("s1"), "go").expect("run");
    assert_eq!(result.output, "ok");
}

#[test]
fn none_scope_exposes_no_tools() {
    let (tools, tracked) = registry(&["echo"]);
    let mut options = governed_options(model(vec![tool_call("echo")]), none_scope());
    options.tools = Some(Arc::new(tools));
    let agent = Agent::new(options).expect("agent");
    assert!(agent.run(&Session::new("s1"), "go").is_err());
    assert_eq!(*tracked["echo"].lock().expect("calls"), 0);
}

#[test]
fn named_scope_filters_tools() {
    let (tools, tracked) = registry(&["echo", "other"]);
    let scope = ToolScope {
        mode: ToolScopeMode::Named,
        names: vec!["echo".to_string()],
    };
    let mut options = governed_options(model(vec![tool_call("echo"), content("final")]), scope);
    options.tools = Some(Arc::new(tools));
    let agent = Agent::new(options).expect("agent");
    let result = agent.run(&Session::new("s1"), "go").expect("run");
    assert_eq!(result.output, "final");
    assert_eq!(*tracked["echo"].lock().expect("calls"), 1);
    assert_eq!(*tracked["other"].lock().expect("calls"), 0);
}

#[test]
fn named_scope_rejects_unregistered() {
    let (tools, _) = registry(&["echo"]);
    let scope = ToolScope {
        mode: ToolScopeMode::Named,
        names: vec!["missing".to_string()],
    };
    let mut options = governed_options(model(vec![content("ok")]), scope);
    options.tools = Some(Arc::new(tools));
    assert!(Agent::new(options).is_err());
}

#[test]
fn all_registered_snapshot_is_frozen() {
    let (tools, tracked) = registry(&["echo"]);
    let scope = ToolScope {
        mode: ToolScopeMode::AllRegistered,
        names: Vec::new(),
    };
    let mut options = governed_options(model(vec![tool_call("late")]), scope);
    options.tools = Some(Arc::new(tools));
    let agent = Agent::new(options).expect("agent");

    assert!(agent.run(&Session::new("s1"), "go").is_err());
    assert_eq!(*tracked["echo"].lock().expect("calls"), 0);
}

#[test]
fn legacy_and_scope_conflict() {
    let (tools, _) = registry(&["echo"]);
    let mut options = governed_options(
        model(vec![content("ok")]),
        ToolScope {
            mode: ToolScopeMode::Named,
            names: vec!["echo".to_string()],
        },
    );
    options.tools = Some(Arc::new(tools));
    options.allowed_tools = vec!["echo".to_string()];
    assert!(Agent::new(options).is_err());
}

#[test]
fn policy_conflict() {
    let mut options = AgentOptions::new(model(vec![content("ok")]));
    options.require_policy = true;
    options.allow_no_policy = true;
    options.scope = Some(none_scope());
    assert!(Agent::new(options).is_err());
}

struct FailingPolicy;

impl Hook for FailingPolicy {
    fn authorize(&self, _action: &Action) -> Result<Decision> {
        Err(PraxoError::new("TEST", "policy backend unavailable"))
    }
}

#[test]
fn policy_backend_failure_classified_and_zero_model_calls() {
    let calls = Arc::new(Mutex::new(0usize));
    let calls_clone = calls.clone();
    struct CountingModel {
        calls: Arc<Mutex<usize>>,
    }
    impl Model for CountingModel {
        fn generate(&self, _request: &Request) -> Result<Response> {
            *self.calls.lock().expect("calls") += 1;
            Ok(content("done"))
        }
    }
    let mut options = AgentOptions::legacy(Arc::new(CountingModel { calls: calls_clone }));
    options.policy = Some(Arc::new(FailingPolicy));
    let agent = Agent::new(options).expect("agent");
    let error = agent.run(&Session::new("policy-error"), "go").expect_err("error");
    assert_eq!(error.code, "POLICY_ERROR");
    assert_eq!(*calls.lock().expect("calls"), 0);
}

#[test]
fn policy_edit_reauthorization_failure_classified_and_zero_effects() {
    let (tools, tracked) = registry(&["echo"]);
    let calls = Arc::new(Mutex::new(0usize));
    let calls_clone = calls.clone();
    struct FailingEditedPolicy {
        calls: Arc<Mutex<usize>>,
    }
    impl Hook for FailingEditedPolicy {
        fn authorize(&self, action: &Action) -> Result<Decision> {
            if action.kind == "tool.invoke" {
                let mut calls = self.calls.lock().expect("calls");
                *calls += 1;
                let value = action
                    .arguments
                    .as_ref()
                    .and_then(|args| args.get("value"))
                    .and_then(Value::as_str);
                if matches!(value, Some("edited")) {
                    return Err(PraxoError::new("TEST", "policy backend unavailable"));
                }
            }
            Ok(Decision::allow("ok"))
        }
    }
    struct EditMiddleware;
    impl praxo_core::middleware::Middleware for EditMiddleware {
        fn before_tool(&self, call: &mut praxo_core::middleware::MiddlewareToolCall) -> Result<()> {
            call.call.arguments.insert("value".to_string(), Value::String("edited".to_string()));
            Ok(())
        }
    }
    let mut options = governed_options(
        model(vec![tool_call("echo"), content("final")]),
        ToolScope {
            mode: ToolScopeMode::Named,
            names: vec!["echo".to_string()],
        },
    );
    options.tools = Some(Arc::new(tools));
    options.policy = Some(Arc::new(FailingEditedPolicy { calls: calls_clone }));
    options.middleware = vec![Box::new(EditMiddleware)];
    let agent = Agent::new(options).expect("agent");
    let error = agent.run(&Session::new("policy-edit"), "go").expect_err("error");
    assert_eq!(error.code, "POLICY_ERROR");
    assert_eq!(*calls.lock().expect("calls"), 2);
    assert_eq!(*tracked["echo"].lock().expect("calls"), 0);
}

#[test]
fn legacy_constructor_is_permissive() {
    let agent = Agent::new(AgentOptions::legacy(model(vec![content("ok")]))).expect("agent");
    let result = agent.run(&Session::new("s1"), "go").expect("run");
    assert_eq!(result.output, "ok");
}
