use std::sync::{Arc, Mutex};

use praxo_core::agent::{Agent, AgentOptions, Session};
use praxo_core::checkpoint::Allowlist;
use praxo_core::errors::{PraxoError, Result};
use praxo_core::middleware::{Middleware, MiddlewareToolCall, ToolResult};
use praxo_core::model::{Message, Model, Request, Response, ToolCall};
use praxo_core::tool::{FuncTool, Registry};
use serde_json::{json, Map, Value};

#[test]
fn checkpoint_requires_data_but_accepts_explicit_null() {
    let allowlist = Allowlist::new();
    allowlist
        .register("state", || json!({"default": true}))
        .unwrap();
    let error = allowlist.unmarshal(r#"{"type":"state"}"#).unwrap_err();
    assert_eq!(error.code, "CHECKPOINT_ERROR");
    assert_eq!(
        allowlist
            .unmarshal(r#"{"type":"state","data":null}"#)
            .unwrap(),
        Value::Null
    );
    assert_eq!(
        allowlist
            .unmarshal(r#"{"type":"state","data":{}}"#)
            .unwrap(),
        json!({"default": true})
    );
}

struct ToolModel;

impl Model for ToolModel {
    fn generate(&self, _: &Request) -> Result<Response> {
        Ok(Response {
            message: Message::assistant(
                "",
                ["a", "b"]
                    .into_iter()
                    .map(|name| ToolCall {
                        id: name.to_string(),
                        name: name.to_string(),
                        arguments: Map::new(),
                    })
                    .collect(),
            ),
            ..Response::default()
        })
    }
}

struct Outcomes {
    seen: Arc<Mutex<Vec<(String, Option<String>)>>>,
    fail_hook: bool,
}

impl Middleware for Outcomes {
    fn after_tool(&self, call: &MiddlewareToolCall, result: &mut ToolResult) -> Result<()> {
        self.seen.lock().unwrap().push((
            call.call.name.clone(),
            result.error.as_ref().map(|e| e.code.to_string()),
        ));
        if self.fail_hook {
            return Err(PraxoError::new(
                if call.call.name == "a" {
                    "HOOK_a"
                } else {
                    "HOOK_b"
                },
                "hook failed",
            ));
        }
        Ok(())
    }
}

#[test]
fn parallel_tool_outcomes_are_all_reported_after_execution_failure() {
    check_parallel_outcomes(false);
}

#[test]
fn parallel_tool_outcomes_are_all_reported_after_hook_failure() {
    check_parallel_outcomes(true);
}

fn check_parallel_outcomes(fail_hook: bool) {
    let seen = Arc::new(Mutex::new(Vec::new()));
    let mut tools = Registry::new();
    for name in ["a", "b"] {
        tools.register(Arc::new(FuncTool::new(name, "test", move |_| {
            if name == "a" || fail_hook {
                Err(PraxoError::new(
                    if name == "a" { "TOOL_a" } else { "TOOL_b" },
                    "tool failed",
                ))
            } else {
                Ok(json!("completed"))
            }
        })));
    }
    let mut options = AgentOptions::legacy(Arc::new(ToolModel));
    options.tools = Some(Arc::new(tools));
    options.max_parallel_tools = 2;
    options.middleware.push(Box::new(Outcomes {
        seen: seen.clone(),
        fail_hook,
    }));
    let error = Agent::new(options)
        .unwrap()
        .run(&Session::new("test"), "go")
        .unwrap_err();
    assert_eq!(error.code, "TOOL_a");
    if fail_hook {
        assert!(error.message.contains("HOOK_a"), "{error:?}");
        assert!(error.message.contains("after_tool observer failed"));
    }
    assert_eq!(
        *seen.lock().unwrap(),
        vec![
            ("a".to_string(), Some("TOOL_a".to_string())),
            (
                "b".to_string(),
                if fail_hook {
                    Some("TOOL_b".to_string())
                } else {
                    None
                }
            ),
        ]
    );
}

struct OneToolModel {
    step: Mutex<usize>,
}

impl Model for OneToolModel {
    fn generate(&self, _: &Request) -> Result<Response> {
        let mut step = self.step.lock().unwrap();
        if *step == 0 {
            *step = 1;
            return Ok(Response {
                message: Message::assistant(
                    "",
                    vec![ToolCall {
                        id: "c1".to_string(),
                        name: "a".to_string(),
                        arguments: Map::new(),
                    }],
                ),
                ..Response::default()
            });
        }
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            ..Response::default()
        })
    }
}

struct SingleObserver {
    count: std::sync::atomic::AtomicUsize,
    raise: bool,
    convert: bool,
}

impl Middleware for SingleObserver {
    fn after_tool(&self, _: &MiddlewareToolCall, result: &mut ToolResult) -> Result<()> {
        self.count
            .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        if self.raise {
            return Err(PraxoError::new("HOOK", "observer raised"));
        }
        if self.convert {
            result.error = None;
            result.value = json!({"converted": true});
        }
        Ok(())
    }
}

fn failing_tool_registry() -> Registry {
    let mut tools = Registry::new();
    tools.register(Arc::new(FuncTool::new("a", "test", |_| {
        Err(PraxoError::new("TOOL", "tool failed"))
    })));
    tools
}

#[test]
fn observer_raising_is_distinct_from_intentional_conversion() {
    let observer = Arc::new(SingleObserver {
        count: std::sync::atomic::AtomicUsize::new(0),
        raise: false,
        convert: true,
    });
    struct SharedObserver(Arc<SingleObserver>);
    impl Middleware for SharedObserver {
        fn after_tool(
            &self,
            call: &MiddlewareToolCall,
            result: &mut ToolResult,
        ) -> Result<()> {
            self.0.after_tool(call, result)
        }
    }
    let mut options = AgentOptions::legacy(Arc::new(OneToolModel {
        step: Mutex::new(0),
    }));
    options.tools = Some(Arc::new(failing_tool_registry()));
    options.middleware.push(Box::new(SharedObserver(observer.clone())));
    let result = Agent::new(options)
        .unwrap()
        .run(&Session::new("test"), "go")
        .expect("converted result");
    assert_eq!(result.output, "done");
    assert_eq!(observer.count.load(std::sync::atomic::Ordering::SeqCst), 1);

    let observer = Arc::new(SingleObserver {
        count: std::sync::atomic::AtomicUsize::new(0),
        raise: true,
        convert: false,
    });
    let mut options = AgentOptions::legacy(Arc::new(OneToolModel {
        step: Mutex::new(0),
    }));
    options.tools = Some(Arc::new(failing_tool_registry()));
    options.middleware.push(Box::new(SharedObserver(observer.clone())));
    let error = Agent::new(options)
        .unwrap()
        .run(&Session::new("test"), "go")
        .unwrap_err();
    assert_eq!(error.code, "TOOL");
    assert!(error.message.contains("observer raised"), "{error:?}");
    assert_eq!(observer.count.load(std::sync::atomic::Ordering::SeqCst), 1);
}
