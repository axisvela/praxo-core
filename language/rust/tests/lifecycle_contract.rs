use std::sync::{Arc, Mutex};

use praxo_core::agent::{
    Agent, AgentOptions, CancellationToken, RunResult, Session,
};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::event::{Event, Sink};
use praxo_core::middleware::{Middleware, MiddlewareToolCall, ToolResult};
use praxo_core::model::{Message, Model, Request, Response, ToolCall, Usage};
use praxo_core::tool::{FuncTool, Registry};
use serde_json::{Map, Value};

struct ContentModel;

impl Model for ContentModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Usage::default(),
            finish_reason: None,
        })
    }
}

struct FailingModel(PraxoError);

impl Model for FailingModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        Err(self.0.clone())
    }
}

struct RecordingSink {
    types: Mutex<Vec<String>>,
    fail_terminal: bool,
}

impl Sink for RecordingSink {
    fn emit(&self, event: &Event) -> Result<()> {
        self.types.lock().expect("events").push(event.kind.clone());
        if self.fail_terminal && event.kind == "run.completed" {
            return Err(PraxoError::new("SINK", "sink unavailable"));
        }
        Ok(())
    }
}

struct CountingAfterRun {
    calls: Arc<Mutex<usize>>,
}

impl Middleware for CountingAfterRun {
    fn after_run(
        &self,
        _result: Option<&mut RunResult>,
        _error: Option<&PraxoError>,
    ) -> Result<()> {
        *self.calls.lock().expect("calls") += 1;
        Ok(())
    }
}

struct FailingAfterRun {
    calls: Arc<Mutex<usize>>,
}

impl Middleware for FailingAfterRun {
    fn after_run(
        &self,
        _result: Option<&mut RunResult>,
        _error: Option<&PraxoError>,
    ) -> Result<()> {
        *self.calls.lock().expect("calls") += 1;
        Err(PraxoError::new("CLEANUP", "cleanup failed"))
    }
}

struct TwoCallModel {
    step: Mutex<usize>,
}

impl Model for TwoCallModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        let mut step = self.step.lock().expect("step");
        *step += 1;
        if *step == 1 {
            return Ok(Response {
                message: Message::assistant(
                    "",
                    vec![
                        ToolCall {
                            id: "c1".to_string(),
                            name: "boom".to_string(),
                            arguments: serde_json::Map::new(),
                        },
                        ToolCall {
                            id: "c2".to_string(),
                            name: "ok".to_string(),
                            arguments: serde_json::Map::new(),
                        },
                    ],
                ),
                usage: Usage::default(),
                finish_reason: None,
            });
        }
        Ok(Response {
            message: Message::assistant("final", Vec::new()),
            usage: Usage::default(),
            finish_reason: None,
        })
    }
}

struct RecordingAfterTool {
    names: Arc<Mutex<Vec<String>>>,
}

impl Middleware for RecordingAfterTool {
    fn after_tool(&self, call: &MiddlewareToolCall, _result: &mut ToolResult) -> Result<()> {
        self.names
            .lock()
            .expect("after tool")
            .push(call.call.name.clone());
        Ok(())
    }
}

#[test]
fn later_batch_outcomes_are_observed_after_an_earlier_failure() {
    let names = Arc::new(Mutex::new(Vec::new()));
    let mut tools = Registry::new();
    let boom_calls = Arc::new(Mutex::new(0usize));
    let ok_calls = Arc::new(Mutex::new(0usize));
    let boom = boom_calls.clone();
    tools.register(Arc::new(FuncTool::new("boom", "boom", move |_args| {
        *boom.lock().expect("boom") += 1;
        Err(PraxoError::new("TOOL", "tool failed"))
    })));
    let ok = ok_calls.clone();
    tools.register(Arc::new(FuncTool::new("ok", "ok", move |args| {
        *ok.lock().expect("ok") += 1;
        Ok(Value::Object(args.clone()))
    })));
    let mut options = AgentOptions::legacy(Arc::new(TwoCallModel {
        step: Mutex::new(0),
    }));
    options.tools = Some(Arc::new(tools));
    options.max_parallel_tools = 2;
    options.middleware.push(Box::new(RecordingAfterTool {
        names: names.clone(),
    }));
    let agent = Agent::new(options).expect("agent");
    let error = match agent.run(&Session::new("s1"), "go") {
        Ok(_) => panic!("expected tool failure"),
        Err(error) => error,
    };
    assert_eq!(error.code, "TOOL");
    assert_eq!(*boom_calls.lock().expect("boom"), 1);
    assert_eq!(*ok_calls.lock().expect("ok"), 1);
    assert_eq!(
        *names.lock().expect("after tool"),
        vec!["boom".to_string(), "ok".to_string()]
    );
}

struct PatchMiddleware;

impl Middleware for PatchMiddleware {
    fn before_tool(&self, call: &mut MiddlewareToolCall) -> Result<()> {
        call.call.arguments = Map::from_iter([(
            "value".to_string(),
            Value::String("edited".to_string()),
        )]);
        Ok(())
    }
}

struct HistoryModel {
    step: Mutex<usize>,
    observed: Arc<Mutex<Option<Map<String, Value>>>>,
}

impl Model for HistoryModel {
    fn generate(&self, request: &Request) -> Result<Response> {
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
                            Value::String("original".to_string()),
                        )]),
                    }],
                ),
                usage: Usage::default(),
                finish_reason: None,
            });
        }
        for message in request.messages.iter().rev() {
            if !message.tool_calls.is_empty() {
                *self.observed.lock().expect("observed") =
                    Some(message.tool_calls[0].arguments.clone());
                break;
            }
        }
        Ok(Response {
            message: Message::assistant("final", Vec::new()),
            usage: Usage::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn history_records_final_effective_arguments() {
    let invoked = Arc::new(Mutex::new(Vec::<Map<String, Value>>::new()));
    let observed = Arc::new(Mutex::new(None));
    let mut tools = Registry::new();
    let recorded = invoked.clone();
    tools.register(Arc::new(FuncTool::new("echo", "echo", move |args| {
        recorded.lock().expect("invoked").push(args.clone());
        Ok(Value::Object(args.clone()))
    })));
    let mut options = AgentOptions::legacy(Arc::new(HistoryModel {
        step: Mutex::new(0),
        observed: observed.clone(),
    }));
    options.tools = Some(Arc::new(tools));
    options.middleware.push(Box::new(PatchMiddleware));
    let agent = Agent::new(options).expect("agent");
    let result = agent.run(&Session::new("s1"), "go").expect("run");
    assert_eq!(result.output, "final");
    let invoked = invoked.lock().expect("invoked");
    assert_eq!(invoked.len(), 1);
    assert_eq!(
        invoked[0].get("value"),
        Some(&Value::String("edited".to_string()))
    );
    assert_eq!(
        observed.lock().expect("observed").clone(),
        Some(Map::from_iter([(
            "value".to_string(),
            Value::String("edited".to_string())
        )]))
    );
}

struct CancelMiddleware {
    token: CancellationToken,
}

impl Middleware for CancelMiddleware {
    fn after_run(
        &self,
        _result: Option<&mut RunResult>,
        _error: Option<&PraxoError>,
    ) -> Result<()> {
        self.token.cancel();
        Ok(())
    }
}

#[test]
fn cancellation_during_after_run_stops_completion() {
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
        fail_terminal: false,
    });
    let token = CancellationToken::new();
    let mut options = AgentOptions::legacy(Arc::new(ContentModel));
    options.events = Some(sink.clone());
    options.cancellation = Some(token.clone());
    options.middleware.push(Box::new(CancelMiddleware { token }));
    let agent = Agent::new(options).expect("agent");
    let error = match agent.run(&Session::new("s1"), "go") {
        Ok(_) => panic!("expected cancellation"),
        Err(error) => error,
    };
    assert_eq!(error.code, "AGENT_CANCELLED");
    assert_eq!(
        *sink.types.lock().expect("events"),
        vec!["run.started".to_string(), "run.failed".to_string()]
    );
}

struct CancelToolModel {
    step: Mutex<usize>,
}

impl Model for CancelToolModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        let mut step = self.step.lock().expect("step");
        *step += 1;
        if *step == 1 {
            return Ok(Response {
                message: Message::assistant(
                    "",
                    vec![ToolCall {
                        id: "c1".to_string(),
                        name: "cancel".to_string(),
                        arguments: Map::new(),
                    }],
                ),
                usage: Usage::default(),
                finish_reason: None,
            });
        }
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Usage::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn cancellation_during_tool_execution_has_single_terminal_event() {
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
        fail_terminal: false,
    });
    let token = CancellationToken::new();
    let invoked = Arc::new(Mutex::new(0usize));
    let mut tools = Registry::new();
    let cancel = token.clone();
    let count = invoked.clone();
    tools.register(Arc::new(FuncTool::new("cancel", "cancel", move |_args| {
        *count.lock().expect("invoked") += 1;
        cancel.cancel();
        Ok(Value::Null)
    })));
    let model = Arc::new(CancelToolModel {
        step: Mutex::new(0),
    });
    let mut options = AgentOptions::legacy(model);
    options.tools = Some(Arc::new(tools));
    options.events = Some(sink.clone());
    options.cancellation = Some(token);
    let agent = Agent::new(options).expect("agent");
    let error = match agent.run(&Session::new("s1"), "go") {
        Ok(_) => panic!("expected cancellation"),
        Err(error) => error,
    };
    assert_eq!(error.code, "AGENT_CANCELLED");
    assert_eq!(*invoked.lock().expect("invoked"), 1);
    assert_eq!(
        *sink.types.lock().expect("events"),
        vec![
            "run.started".to_string(),
            "tool.call".to_string(),
            "run.failed".to_string()
        ]
    );
}

#[test]
fn completion_delivery_failure_has_single_terminal_event() {
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
        fail_terminal: true,
    });
    let calls = Arc::new(Mutex::new(0usize));
    let mut options = AgentOptions::legacy(Arc::new(ContentModel));
    options.events = Some(sink.clone());
    options.middleware.push(Box::new(CountingAfterRun {
        calls: calls.clone(),
    }));
    let agent = Agent::new(options).expect("agent");
    let error = match agent.run(&Session::new("s1"), "go") {
        Ok(_) => panic!("expected sink failure"),
        Err(error) => error,
    };
    assert_eq!(error.code, "SINK");
    assert_eq!(
        *sink.types.lock().expect("events"),
        vec!["run.started".to_string(), "run.completed".to_string()]
    );
    assert_eq!(*calls.lock().expect("calls"), 1);
}

#[test]
fn primary_error_survives_cleanup_failure() {
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
        fail_terminal: false,
    });
    let calls = Arc::new(Mutex::new(0usize));
    let mut options = AgentOptions::legacy(Arc::new(FailingModel(PraxoError::new(
        "PRIMARY",
        "primary failed",
    ))));
    options.events = Some(sink.clone());
    options.middleware.push(Box::new(FailingAfterRun {
        calls: calls.clone(),
    }));
    let agent = Agent::new(options).expect("agent");
    let error = match agent.run(&Session::new("s1"), "go") {
        Ok(_) => panic!("expected primary error"),
        Err(error) => error,
    };
    assert_eq!(error.code, "PRIMARY");
    assert_eq!(
        *sink.types.lock().expect("events"),
        vec!["run.started".to_string(), "run.failed".to_string()]
    );
}
