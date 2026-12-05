use std::sync::{Arc, Mutex};

use praxo_core::agent::{Agent, AgentOptions, RunResult, Session};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::event::{Event, Sink};
use praxo_core::middleware::Middleware;
use praxo_core::model::{Message, Model, Request, Response, Usage};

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
