use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use praxo_core::agent::{Agent, AgentOptions, Session, ToolScope, ToolScopeMode};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::model::{Message, Model, Request, Response, StreamingModel, ToolCall};
use praxo_core::stream::{
    StreamPart, STREAM_CHECKPOINT, STREAM_MESSAGES, STREAM_TASKS, STREAM_UPDATES, STREAM_VALUES,
};
use praxo_core::tool::{FuncTool, Registry};
use serde_json::{json, Map, Value};

struct TwoStepModel {
    step: Mutex<usize>,
}

impl Model for TwoStepModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        let mut step = self.step.lock().expect("step");
        *step += 1;
        if *step == 1 {
            return Ok(Response {
                message: Message::assistant(
                    "",
                    vec![ToolCall {
                        id: "c1".to_string(),
                        name: "echo".to_string(),
                        arguments: Map::from_iter([(
                            "value".to_string(),
                            Value::String("hi".to_string()),
                        )]),
                    }],
                ),
                usage: Default::default(),
                finish_reason: None,
            });
        }
        Ok(Response {
            message: Message::assistant("final", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn emits_typed_stream_projections_and_data() {
    let parts = Arc::new(Mutex::new(Vec::<StreamPart>::new()));
    let collected = parts.clone();
    let mut tools = Registry::new();
    tools.register(Arc::new(FuncTool::new(
        "echo",
        "echo",
        |arguments: &Map<String, Value>| Ok(Value::Object(arguments.clone())),
    )));
    let mut options = AgentOptions::legacy(Arc::new(TwoStepModel {
        step: Mutex::new(0),
    }));
    options.tools = Some(Arc::new(tools));
    options.on_stream = Some(Arc::new(move |part: &StreamPart| {
        collected.lock().expect("parts").push(part.clone());
        Ok(())
    }));
    let result = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    assert_eq!(result.output, "final");
    assert_eq!(result.steps, 2);

    let parts = parts.lock().expect("parts");
    let kinds: Vec<&str> = parts.iter().map(|part| part.kind.as_str()).collect();
    assert_eq!(
        kinds,
        vec![
            STREAM_VALUES,
            STREAM_MESSAGES,
            STREAM_TASKS,
            STREAM_TASKS,
            STREAM_UPDATES,
            STREAM_MESSAGES,
            STREAM_CHECKPOINT,
        ]
    );
    for part in parts.iter() {
        assert_eq!(part.session_id, "s1");
        assert!(!part.run_id.is_empty());
        assert!(part.at.as_deref().is_some_and(|value| !value.is_empty()));
    }
    assert_eq!(parts[0].step, 0);
    assert_eq!(
        parts[0].data,
        Some(json!({"prompt": "go", "messages": 1}))
    );
    assert_eq!(parts[1].step, 1);
    let message = parts[1].data.as_ref().expect("message data");
    assert_eq!(message["role"], "assistant");
    assert_eq!(message["toolCalls"][0]["name"], "echo");
    assert_eq!(parts[2].step, 1);
    assert_eq!(
        parts[2].data,
        Some(json!({
            "status": "start",
            "name": "echo",
            "arguments": {"value": "hi"},
        }))
    );
    assert_eq!(
        parts[3].data,
        Some(json!({
            "status": "end",
            "name": "echo",
            "result": {"value": "hi"},
        }))
    );
    assert_eq!(
        parts[4].data,
        Some(json!({"messages": 3, "tool": "echo"}))
    );
    assert_eq!(parts[5].step, 2);
    assert_eq!(parts[5].data.as_ref().expect("message data")["content"], "final");
    assert_eq!(parts[6].step, 2);
    let checkpoint = parts[6].data.as_ref().expect("checkpoint data");
    assert_eq!(checkpoint["runId"], parts[6].run_id.as_str());
    assert_eq!(checkpoint["output"], "final");
    assert_eq!(checkpoint["steps"], 2);
    assert!(checkpoint["usage"].is_object());
}

struct ContentModel(Arc<AtomicUsize>);

impl Model for ContentModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        self.0.fetch_add(1, Ordering::SeqCst);
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn callback_failure_aborts_and_classifies_by_mode() {
    for legacy in [true, false] {
        let calls = Arc::new(AtomicUsize::new(0));
        let mut options = if legacy {
            AgentOptions::legacy(Arc::new(ContentModel(calls.clone())))
        } else {
            let mut options = AgentOptions::new(Arc::new(ContentModel(calls.clone())));
            options.allow_no_policy = true;
            options.scope = Some(ToolScope {
                mode: ToolScopeMode::None,
                names: Vec::new(),
            });
            options
        };
        options.on_stream = Some(Arc::new(|_: &StreamPart| {
            Err(PraxoError::new("DOWN", "stream down"))
        }));
        let error = Agent::new(options)
            .expect("agent")
            .run(&Session::new("s1"), "go")
            .expect_err("stream failure");
        if legacy {
            assert_eq!(error.code, "DOWN");
            assert_eq!(error.message, "stream down");
        } else {
            assert_eq!(error.code, "STREAM_DELIVERY_FAILED");
            assert_eq!(error.message, "stream down");
            let classified =
                praxo_core::classify::classify_error(&error, "stream.deliver");
            assert_eq!(classified.code, "STREAM_DELIVERY_FAILED");
            assert_eq!(classified.category, "transport");
            assert_eq!(classified.operation, "stream.deliver");
        }
        assert_eq!(calls.load(Ordering::SeqCst), 0);
    }
}

struct DeltaModel;

impl Model for DeltaModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        panic!("unexpected non-stream call")
    }
}

impl StreamingModel for DeltaModel {
    fn generate_stream(
        &self,
        _request: &Request,
        on_delta: &mut dyn FnMut(&str) -> Result<()>,
    ) -> Result<Response> {
        on_delta("x")?;
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn governed_delta_callback_failure_is_classified_and_legacy_preserves_it() {
    for legacy in [true, false] {
        let model = Arc::new(DeltaModel);
        let mut options = if legacy {
            AgentOptions::legacy(model.clone())
        } else {
            let mut options = AgentOptions::new(model.clone());
            options.allow_no_policy = true;
            options.scope = Some(ToolScope {
                mode: ToolScopeMode::None,
                names: Vec::new(),
            });
            options
        };
        options.streaming_model = Some(model);
        let error = Agent::new(options)
            .expect("agent")
            .run_stream(&Session::new("s1"), "go", &mut |_| {
                Err(PraxoError::new("DOWN", "stream down"))
            })
            .expect_err("delta failure");
        assert_eq!(
            error.code,
            if legacy {
                "DOWN"
            } else {
                "STREAM_DELIVERY_FAILED"
            }
        );
        assert_eq!(error.message, "stream down");
    }
}

struct BatchModel {
    step: Mutex<usize>,
}

impl Model for BatchModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        let mut step = self.step.lock().expect("step");
        *step += 1;
        if *step == 1 {
            return Ok(Response {
                message: Message::assistant(
                    "",
                    ["boom", "ok"]
                        .into_iter()
                        .map(|name| ToolCall {
                            id: name.to_string(),
                            name: name.to_string(),
                            arguments: Map::new(),
                        })
                        .collect(),
                ),
                usage: Default::default(),
                finish_reason: None,
            });
        }
        Ok(Response {
            message: Message::assistant("final", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn earlier_tool_failure_stays_primary_over_later_stream_failure() {
    for legacy in [true, false] {
        let mut tools = Registry::new();
        tools.register(Arc::new(FuncTool::new("boom", "boom", |_| {
            Err(PraxoError::new("TOOL_PRIMARY", "tool primary"))
        })));
        let ok_calls = Arc::new(AtomicUsize::new(0));
        let seen = ok_calls.clone();
        tools.register(Arc::new(FuncTool::new("ok", "ok", move |_| {
            seen.fetch_add(1, Ordering::SeqCst);
            Ok(json!("ok-result"))
        })));
        let mut options = if legacy {
            AgentOptions::legacy(Arc::new(BatchModel {
                step: Mutex::new(0),
            }))
        } else {
            let mut options = AgentOptions::new(Arc::new(BatchModel {
                step: Mutex::new(0),
            }));
            options.allow_no_policy = true;
            options.scope = Some(ToolScope {
                mode: ToolScopeMode::AllRegistered,
                names: Vec::new(),
            });
            options
        };
        options.tools = Some(Arc::new(tools));
        options.on_stream = Some(Arc::new(|part: &StreamPart| {
            if part.kind == STREAM_TASKS
                && part.data.as_ref().is_some_and(|data| {
                    data["status"] == "end" && data["name"] == "ok"
                })
            {
                return Err(PraxoError::new("STREAM_DOWN", "stream failed"));
            }
            Ok(())
        }));
        let error = Agent::new(options)
            .expect("agent")
            .run(&Session::new("s1"), "go")
            .expect_err("tool failure");
        assert_eq!(error.code, "TOOL_PRIMARY");
        assert_eq!(error.message, "tool primary");
        assert_eq!(ok_calls.load(Ordering::SeqCst), 1);
    }
}
