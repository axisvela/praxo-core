use std::sync::{Arc, Mutex};
use std::time::Duration;

use praxo_core::agent::{Agent, AgentOptions, CancellationToken, Session};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::execution::{
    deadline_owned, deadline_expired, remaining_time, MemoryOutcomeLedger,
};
use praxo_core::middleware::{Middleware, RunState};
use praxo_core::model::{Message, Model, Request, Response};

struct ContentModel {
    remaining: Arc<Mutex<Option<Duration>>>,
    owned: Arc<Mutex<bool>>,
    delay: Duration,
}

impl Model for ContentModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        *self.remaining.lock().expect("remaining") = remaining_time();
        *self.owned.lock().expect("owned") = deadline_owned();
        if !self.delay.is_zero() {
            std::thread::sleep(self.delay);
        }
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn deadline_propagates_and_records_success() {
    let remaining = Arc::new(Mutex::new(None));
    let owned = Arc::new(Mutex::new(false));
    let ledger = Arc::new(MemoryOutcomeLedger::new());
    let mut options = AgentOptions::legacy(Arc::new(ContentModel {
        remaining: remaining.clone(),
        owned: owned.clone(),
        delay: Duration::ZERO,
    }));
    options.deadline_ms = 1000;
    options.outcome_ledger = Some(ledger.clone());
    let result = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    assert_eq!(result.output, "done");
    assert!(remaining.lock().expect("remaining").unwrap() > Duration::ZERO);
    assert!(*owned.lock().expect("owned"));
    let records = ledger.all_records();
    assert_eq!(records.len(), 1);
    assert_eq!(records[0].state, "succeeded");
    assert_eq!(records[0].reason, "OK");
    assert_eq!(records[0].effect_certainty, praxo_core::execution::EffectCertainty::Unknown);
}

#[test]
fn expired_deadline_is_owned_and_recorded() {
    let ledger = Arc::new(MemoryOutcomeLedger::new());
    let mut options = AgentOptions::legacy(Arc::new(ContentModel {
        remaining: Arc::new(Mutex::new(None)),
        owned: Arc::new(Mutex::new(false)),
        delay: Duration::from_millis(80),
    }));
    options.deadline_ms = 15;
    options.outcome_ledger = Some(ledger.clone());
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("deadline");
    assert_eq!(error.code, "AGENT_DEADLINE_EXCEEDED");
    assert!(!deadline_expired());
    let classified = praxo_core::classify_error(&error, "run.execute");
    assert_eq!(classified.code, "AGENT_DEADLINE_EXCEEDED");
    assert_eq!(classified.category, "lifecycle");
    let records = ledger.all_records();
    assert_eq!(records[0].state, "failed");
    assert_eq!(records[0].reason, "AGENT_DEADLINE_EXCEEDED");
}

struct CancelModel(CancellationToken);

impl Model for CancelModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        self.0.cancel();
        Ok(Response {
            message: Message::assistant("cancelled", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

#[test]
fn cancellation_emits_typed_status_and_ledger() {
    let token = CancellationToken::new();
    let ledger = Arc::new(MemoryOutcomeLedger::new());
    let parts = Arc::new(Mutex::new(Vec::new()));
    let collected = parts.clone();
    let mut options = AgentOptions::legacy(Arc::new(CancelModel(token.clone())));
    options.cancellation = Some(token);
    options.outcome_ledger = Some(ledger.clone());
    options.on_stream = Some(Arc::new(move |part| {
        collected.lock().expect("parts").push(part.clone());
        Ok(())
    }));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("cancelled");
    assert_eq!(error.code, "AGENT_CANCELLED");
    let parts = parts.lock().expect("parts");
    assert!(parts.iter().any(|part| {
        part.kind == praxo_core::stream::STREAM_VALUES
            && part.data.as_ref().is_some_and(|data| {
                data["status"] == "cancelled" && data["reason"] == "AGENT_CANCELLED"
            })
    }));
    let records = ledger.all_records();
    assert_eq!(records[0].state, "cancelled");
    assert_eq!(records[0].reason, "AGENT_CANCELLED");
}

struct FailingModel;
impl Model for FailingModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        Err(PraxoError::new("PRIMARY", "model failed"))
    }
}

struct FailingAfterRun;
impl Middleware for FailingAfterRun {
    fn name(&self) -> &str {
        ""
    }
    fn before_run(&self, _state: &RunState) -> Result<()> {
        Ok(())
    }
    fn before_model(&self, _call: &mut praxo_core::middleware::ModelCall) -> Result<()> {
        Ok(())
    }
    fn after_model(
        &self,
        _call: &praxo_core::middleware::ModelCall,
        _response: &Response,
    ) -> Result<()> {
        Ok(())
    }
    fn before_tool(
        &self,
        _call: &mut praxo_core::middleware::MiddlewareToolCall,
    ) -> Result<()> {
        Ok(())
    }
    fn after_tool(
        &self,
        _call: &praxo_core::middleware::MiddlewareToolCall,
        _result: &mut praxo_core::middleware::ToolResult,
    ) -> Result<()> {
        Ok(())
    }
    fn after_run(
        &self,
        _result: Option<&mut praxo_core::agent::RunResult>,
        _error: Option<&PraxoError>,
    ) -> Result<()> {
        Err(PraxoError::new("CLEANUP", "cleanup failed"))
    }
}

#[test]
fn secondary_error_is_retained() {
    let mut options = AgentOptions::legacy(Arc::new(FailingModel));
    options.middleware.push(Box::new(FailingAfterRun));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("failed");
    assert_eq!(error.code, "PRIMARY");
    assert_eq!(error.secondary_errors().len(), 1);
    assert_eq!(error.secondary_errors()[0].code, "CLEANUP");
}
