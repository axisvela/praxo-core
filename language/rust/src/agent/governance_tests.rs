use super::types::{AgentOptions, Session, ToolScope, ToolScopeMode};
use super::Agent;
use crate::errors::Result;
use crate::model::{Message, Model, Request, Response, ToolCall};
use crate::tool::{FuncTool, Registry};
use serde_json::{Map, Value};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

struct LateToolModel;

impl Model for LateToolModel {
    fn generate(&self, request: &Request) -> Result<Response> {
        assert!(request.tools.iter().any(|tool| tool.name == "echo"));
        assert!(!request.tools.iter().any(|tool| tool.name == "late"));
        Ok(Response {
            message: Message::assistant(
                "",
                vec![ToolCall {
                    id: "late-call".to_string(),
                    name: "late".to_string(),
                    arguments: Map::new(),
                }],
            ),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn all_registered_rejects_actual_late_registration() {
    let mut registry = Registry::new();
    registry.register(Arc::new(FuncTool::new("echo", "echo", |_| Ok(Value::Null))));
    let mut options = AgentOptions::new(Arc::new(LateToolModel));
    options.allow_no_policy = true;
    options.scope = Some(ToolScope {
        mode: ToolScopeMode::AllRegistered,
        names: Vec::new(),
    });
    options.tools = Some(Arc::new(registry));
    let mut agent = Agent::new(options).expect("agent");
    let calls = Arc::new(AtomicUsize::new(0));
    let tracked = calls.clone();
    Arc::get_mut(agent.options.tools.as_mut().expect("registry"))
        .expect("exclusive registry")
        .register(Arc::new(FuncTool::new("late", "late", move |_| {
            tracked.fetch_add(1, Ordering::SeqCst);
            Ok(Value::Null)
        })));

    let error = agent
        .run(&Session::new("s"), "go")
        .expect_err("late tool denied");
    assert!(error.message.contains("not allowed"), "{error:?}");
    assert_eq!(calls.load(Ordering::SeqCst), 0);
}

struct BindingCheckModel {
    step: AtomicUsize,
}

impl Model for BindingCheckModel {
    fn generate(&self, request: &Request) -> Result<Response> {
        let step = self.step.fetch_add(1, Ordering::SeqCst);
        if step == 0 {
            assert_eq!(request.tools.len(), 1);
            assert_eq!(request.tools[0].name, "echo");
            assert_eq!(request.tools[0].description, "original");
            return Ok(Response {
                message: Message::assistant(
                    "",
                    vec![ToolCall {
                        id: "binding-call".to_string(),
                        name: "echo".to_string(),
                        arguments: Map::new(),
                    }],
                ),
                usage: Default::default(),
                finish_reason: None,
            });
        }
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn governed_assembly_binds_tool_instances() {
    for mode in [ToolScopeMode::Named, ToolScopeMode::AllRegistered] {
        let original_calls = Arc::new(AtomicUsize::new(0));
        let replacement_calls = Arc::new(AtomicUsize::new(0));
        let mut registry = Registry::new();
        let tracked = original_calls.clone();
        registry.register(Arc::new(FuncTool::new("echo", "original", move |_| {
            tracked.fetch_add(1, Ordering::SeqCst);
            Ok(Value::String("original".to_string()))
        })));
        let names = if mode == ToolScopeMode::Named {
            vec!["echo".to_string()]
        } else {
            Vec::new()
        };
        let mut options = AgentOptions::new(Arc::new(BindingCheckModel {
            step: AtomicUsize::new(0),
        }));
        options.allow_no_policy = true;
        options.scope = Some(ToolScope { mode, names });
        options.tools = Some(Arc::new(registry));
        let mut agent = Agent::new(options).expect("agent");
        let tracked = replacement_calls.clone();
        Arc::get_mut(agent.options.tools.as_mut().expect("registry"))
            .expect("exclusive registry")
            .register(Arc::new(FuncTool::new("echo", "replacement", move |_| {
                tracked.fetch_add(1, Ordering::SeqCst);
                Ok(Value::String("replacement".to_string()))
            })));

        let result = agent.run(&Session::new("s"), "go").expect("run");
        assert_eq!(result.output, "done");
        assert_eq!(original_calls.load(Ordering::SeqCst), 1);
        assert_eq!(replacement_calls.load(Ordering::SeqCst), 0);
    }
}
