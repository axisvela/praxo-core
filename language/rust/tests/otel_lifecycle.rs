use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use praxo_core::agent::{
    Agent, AgentOptions, LifecycleError, LifecycleEvent, LifecycleKind, LifecycleObserver,
    LifecycleOutcome, LifecyclePhase, Session,
};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::harmovela::{HttpRequest, HttpResponse, Transport};
use praxo_core::model::{Message, Model, Request, Response, ToolCall, Usage};
use praxo_core::otel::{Lifecycle, LifecycleOptions};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::tool::{FuncTool, Registry};
use serde_json::{json, Map, Value};

struct RecordingObserver {
    events: Mutex<Vec<LifecycleEvent>>,
}

impl RecordingObserver {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            events: Mutex::new(Vec::new()),
        })
    }

    fn snapshot(&self) -> Vec<LifecycleEvent> {
        self.events.lock().expect("events").clone()
    }
}

impl LifecycleObserver for RecordingObserver {
    fn observe_lifecycle(&self, event: &LifecycleEvent) {
        self.events.lock().expect("events").push(event.clone());
    }
}

struct ScriptedModel {
    responses: Mutex<Vec<Response>>,
}

impl ScriptedModel {
    fn new(responses: Vec<Response>) -> Arc<dyn Model> {
        Arc::new(Self {
            responses: Mutex::new(responses),
        })
    }
}

impl Model for ScriptedModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        let mut responses = self.responses.lock().expect("script");
        if responses.is_empty() {
            return Err(PraxoError::new("SCRIPT", "script exhausted"));
        }
        Ok(responses.remove(0))
    }
}

struct FixedPolicy {
    allow: bool,
}

impl Hook for FixedPolicy {
    fn authorize(&self, _action: &Action) -> Result<Decision> {
        Ok(if self.allow {
            Decision::allow("test")
        } else {
            Decision::deny("blocked")
        })
    }
}

fn content(text: &str) -> Response {
    Response {
        message: Message::assistant(text, Vec::new()),
        usage: Usage::default(),
        finish_reason: None,
    }
}

fn tool_call() -> Response {
    Response {
        message: Message::assistant(
            "",
            vec![ToolCall {
                id: "call-1".to_string(),
                name: "echo".to_string(),
                arguments: Map::from_iter([(
                    "value".to_string(),
                    Value::String("x".to_string()),
                )]),
            }],
        ),
        usage: Usage::default(),
        finish_reason: None,
    }
}

fn options(lifecycle: Option<Arc<dyn LifecycleObserver>>, allow: bool) -> AgentOptions {
    let mut tools = Registry::new();
    tools.register(Arc::new(FuncTool::new("echo", "echo", |_args| {
        Ok(Value::String("ok".to_string()))
    })));
    let mut options = AgentOptions::legacy(ScriptedModel::new(vec![tool_call(), content("done")]));
    options.policy = Some(Arc::new(FixedPolicy { allow }));
    options.tools = Some(Arc::new(tools));
    options.lifecycle = lifecycle;
    options
}

#[derive(Clone)]
struct Capture {
    requests: Arc<Mutex<Vec<HttpRequest>>>,
}

impl Capture {
    fn ok() -> Self {
        Self {
            requests: Arc::new(Mutex::new(Vec::new())),
        }
    }

    fn requests(&self) -> Vec<HttpRequest> {
        self.requests.lock().expect("requests").clone()
    }
}

impl Transport for Capture {
    fn send(&self, request: &HttpRequest) -> Result<HttpResponse> {
        self.requests
            .lock()
            .expect("requests")
            .push(request.clone());
        Ok(HttpResponse {
            status: 200,
            body: String::new(),
        })
    }
}

fn span_key(event: &LifecycleEvent) -> String {
    format!(
        "{}:{}:{}",
        event.kind.as_str(),
        event.phase.as_str(),
        event.outcome.as_str()
    )
}

#[test]
fn core_observer_records_governed_execution() {
    let observer = RecordingObserver::new();
    let agent = Agent::new(options(Some(observer.clone()), true)).expect("agent");
    agent.run(&Session::new("session-1"), "go").expect("run");
    let events = observer.snapshot();
    let mut counts: HashMap<String, usize> = HashMap::new();
    for event in &events {
        *counts.entry(span_key(event)).or_default() += 1;
        assert!(!event.run_id.is_empty());
        assert!(!event.root_run_id.is_empty());
        assert_eq!(event.session_id, "session-1");
    }
    for key in [
        "run:start:unknown",
        "run:end:completed",
        "modelAction:start:unknown",
        "modelAction:end:completed",
        "modelAttempt:start:unknown",
        "modelAttempt:end:completed",
        "toolAction:start:unknown",
        "toolAction:end:completed",
        "toolAttempt:start:unknown",
        "toolAttempt:end:completed",
        "policy:start:unknown",
        "policy:end:completed",
    ] {
        assert!(counts.get(key).copied().unwrap_or(0) > 0, "missing {key}");
    }
    let mut model_action = String::new();
    let mut tool_action = String::new();
    let mut policy_action = String::new();
    for event in &events {
        if event.kind == LifecycleKind::ModelAction && !event.action_id.is_empty() {
            model_action = event.action_id.clone();
        }
        if event.kind == LifecycleKind::ToolAction && !event.action_id.is_empty() {
            tool_action = event.action_id.clone();
        }
        if event.kind == LifecycleKind::Policy && !event.action_id.is_empty() {
            policy_action = event.action_id.clone();
        }
    }
    assert!(!model_action.is_empty());
    assert!(!tool_action.is_empty());
    assert!(!policy_action.is_empty());
    assert!(policy_action == model_action || policy_action == tool_action);
}

#[test]
fn core_observer_classifies_policy_denial() {
    let observer = RecordingObserver::new();
    let agent = Agent::new(options(Some(observer.clone()), false)).expect("agent");
    let error = agent
        .run(&Session::new("session-1"), "go")
        .expect_err("denied");
    assert_eq!(error.code, "AGENT_POLICY_DENIED");
    let events = observer.snapshot();
    let mut run_denied = 0;
    let mut policy_denied = 0;
    let mut classified: Option<LifecycleError> = None;
    for event in &events {
        if event.kind == LifecycleKind::Run
            && event.phase == LifecyclePhase::End
            && event.outcome == LifecycleOutcome::PolicyDenied
        {
            run_denied += 1;
        }
        if event.kind == LifecycleKind::Policy
            && event.phase == LifecyclePhase::End
            && event.outcome == LifecycleOutcome::PolicyDenied
        {
            policy_denied += 1;
            classified = event.error.clone();
        }
    }
    assert_eq!(run_denied, 1);
    assert!(policy_denied > 0);
    let classified = classified.expect("policy error");
    assert_eq!(classified.code, "AGENT_POLICY_DENIED");
    assert_eq!(classified.category, "governance");
}

#[test]
fn otel_lifecycle_records_topology_durations_metrics_and_privacy() {
    let capture = Capture::ok();
    let mut options = LifecycleOptions::default();
    options.endpoint = "http://otel.test/v1/traces".to_string();
    options.metrics_endpoint = "http://otel.test/v1/metrics".to_string();
    options.service_name = "praxo-test".to_string();
    let lifecycle = Arc::new(
        Lifecycle::from_options(options, Arc::new(capture.clone())).expect("lifecycle"),
    );
    let agent = Agent::new(options_with(Some(lifecycle), true)).expect("agent");
    agent.run(&Session::new("session-1"), "go").expect("run");
    let requests = capture.requests();

    let spans = trace_spans(&requests);
    let mut by_name: HashMap<String, Vec<Value>> = HashMap::new();
    for span in &spans {
        by_name
            .entry(span["name"].as_str().expect("name").to_string())
            .or_default()
            .push(span.clone());
    }
    for name in [
        "agent.run",
        "policy.evaluate",
        "model.generate",
        "model.attempt",
        "tool.invoke",
        "tool.attempt",
    ] {
        assert!(by_name.contains_key(name), "missing span {name}");
    }
    let run = &by_name["agent.run"][0];
    let model_action = &by_name["model.generate"][0];
    let model_attempt = &by_name["model.attempt"][0];
    let tool_action = &by_name["tool.invoke"][0];
    let tool_attempt = &by_name["tool.attempt"][0];
    assert!(run.get("parentSpanId").is_none());
    assert_eq!(model_action["parentSpanId"], run["spanId"]);
    assert_eq!(model_attempt["parentSpanId"], model_action["spanId"]);
    assert_eq!(tool_action["parentSpanId"], run["spanId"]);
    assert_eq!(tool_attempt["parentSpanId"], tool_action["spanId"]);
    for span in &spans {
        let start: u64 = span["startTimeUnixNano"]
            .as_str()
            .expect("start")
            .parse()
            .expect("start number");
        let end: u64 = span["endTimeUnixNano"]
            .as_str()
            .expect("end")
            .parse()
            .expect("end number");
        assert!(end >= start);
        assert_eq!(span["traceId"].as_str().expect("trace").len(), 32);
        assert_eq!(span["spanId"].as_str().expect("span").len(), 16);
        let attrs = attributes(span);
        for key in [
            "praxo.session.id",
            "praxo.run.id",
            "praxo.root_run.id",
            "praxo.action.id",
            "praxo.attempt.id",
        ] {
            assert!(!attrs.contains_key(key), "privacy leaked {key}");
        }
    }
    let run_attrs = attributes(run);
    assert_eq!(
        run_attrs.get("praxo.outcome").map(String::as_str),
        Some("completed")
    );
    assert_eq!(
        run_attrs.get("praxo.lifecycle.mode").map(String::as_str),
        Some("lifecycle-v1")
    );
    assert_eq!(run["status"]["code"], json!(1));
    for request in &requests {
        assert!(!request.body.contains("session-1"), "session id leaked");
    }

    let metrics = metrics_by_name(&requests);
    for name in [
        "praxo.execution.runs",
        "praxo.execution.run.duration",
        "praxo.execution.attempts",
    ] {
        assert!(metrics.contains_key(name), "missing metric {name}");
    }
    assert!(!metrics.contains_key("praxo.execution.failures"));
    let run_labels = metric_labels(&metrics["praxo.execution.runs"]);
    assert_eq!(
        run_labels.get("outcome").map(String::as_str),
        Some("completed")
    );
    assert!(!run_labels.contains_key("run_id"));
    let attempt_labels = metric_labels(&metrics["praxo.execution.attempts"]);
    assert!(attempt_labels.contains_key("kind"));
    assert!(attempt_labels.contains_key("outcome"));
}

fn options_with(
    lifecycle: Option<Arc<dyn LifecycleObserver>>,
    allow: bool,
) -> AgentOptions {
    options(lifecycle, allow)
}

#[test]
fn correlation_opt_in_and_policy_denial_status() {
    let capture = Capture::ok();
    let mut options = LifecycleOptions::default();
    options.endpoint = "http://otel.test/v1/traces".to_string();
    options.metrics_endpoint = "http://otel.test/v1/metrics".to_string();
    options.include_correlation_ids = true;
    let lifecycle = Arc::new(
        Lifecycle::from_options(options, Arc::new(capture.clone())).expect("lifecycle"),
    );
    let agent = Agent::new(options_with(Some(lifecycle), false)).expect("agent");
    let error = agent
        .run(&Session::new("session-1"), "go")
        .expect_err("denied");
    assert_eq!(error.code, "AGENT_POLICY_DENIED");
    let requests = capture.requests();
    let spans = trace_spans(&requests);
    let run = spans
        .iter()
        .find(|span| span["name"] == json!("agent.run"))
        .expect("run span");
    let attrs = attributes(run);
    assert_eq!(
        attrs.get("praxo.outcome").map(String::as_str),
        Some("policy-denied")
    );
    assert!(!attrs.get("praxo.run.id").expect("run id").is_empty());
    assert_eq!(
        attrs.get("praxo.session.id").map(String::as_str),
        Some("session-1")
    );
    assert_eq!(run["status"]["code"], json!(0));
    assert!(spans.iter().any(|span| {
        span["name"] == json!("policy.evaluate")
            && attributes(span).get("praxo.error.code").map(String::as_str)
                == Some("AGENT_POLICY_DENIED")
    }));
    assert!(!metrics_by_name(&requests).contains_key("praxo.execution.failures"));
}

fn trace_spans(requests: &[HttpRequest]) -> Vec<Value> {
    let mut spans = Vec::new();
    for request in requests {
        if !request.url.ends_with("/v1/traces") {
            continue;
        }
        let payload: Value = serde_json::from_str(&request.body).expect("payload");
        spans.push(payload["resourceSpans"][0]["scopeSpans"][0]["spans"][0].clone());
    }
    spans
}

fn metrics_by_name(requests: &[HttpRequest]) -> HashMap<String, Value> {
    let mut out = HashMap::new();
    for request in requests {
        if !request.url.ends_with("/v1/metrics") {
            continue;
        }
        let payload: Value = serde_json::from_str(&request.body).expect("payload");
        for metric in payload["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]
            .as_array()
            .expect("metrics")
        {
            out.insert(
                metric["name"].as_str().expect("name").to_string(),
                metric.clone(),
            );
        }
    }
    out
}

fn metric_labels(metric: &Value) -> HashMap<String, String> {
    let data = if !metric["sum"].is_null() {
        &metric["sum"]
    } else {
        &metric["histogram"]
    };
    let point = &data["dataPoints"][0];
    attributes(&point["attributes"])
}

fn attributes(container: &Value) -> HashMap<String, String> {
    let attributes_value = if container.is_array() {
        container.clone()
    } else {
        container["attributes"].clone()
    };
    let mut out = HashMap::new();
    for item in attributes_value.as_array().expect("attributes") {
        out.insert(
            item["key"].as_str().expect("key").to_string(),
            item["value"]["stringValue"]
                .as_str()
                .expect("value")
                .to_string(),
        );
    }
    out
}
