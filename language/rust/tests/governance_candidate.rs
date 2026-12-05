use std::collections::HashSet;
use std::path::Path;
use std::sync::{Arc, Mutex};

use praxo_core::agent::{Agent, AgentOptions, RunResult, Session};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::event::{Event, Sink};
use praxo_core::hitl::{Interrupt, InterruptAction, InterruptDecision};
use praxo_core::middleware::{Middleware, MiddlewareToolCall};
use praxo_core::model::{Message, Model, Request, Response, ToolCall, Usage};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::tool::{FuncTool, Registry};
use serde_json::{Map, Value};

const SUPPORTED_SEAMS: &[&str] = &[];

fn seam_reason(seam: &str) -> Option<&'static str> {
    match seam {
        "on-tool-call" => Some(
            "rust has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization",
        ),
        _ => None,
    }
}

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

struct CandidatePolicy {
    allow_argument: Option<String>,
    allow_values: HashSet<String>,
    deny_tools: HashSet<String>,
}

impl CandidatePolicy {
    fn new(spec: Option<&Map<String, Value>>) -> Self {
        let allow_argument = spec
            .and_then(|spec| spec.get("allowArgument"))
            .and_then(Value::as_str)
            .map(str::to_string);
        let allow_values = spec
            .and_then(|spec| spec.get("allowValues"))
            .and_then(Value::as_array)
            .map(|values| {
                values
                    .iter()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default();
        let deny_tools = spec
            .and_then(|spec| spec.get("denyTools"))
            .and_then(Value::as_array)
            .map(|tools| {
                tools
                    .iter()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default();
        Self {
            allow_argument,
            allow_values,
            deny_tools,
        }
    }
}

impl Hook for CandidatePolicy {
    fn authorize(&self, action: &Action) -> Result<Decision> {
        if action.kind == "model.generate" {
            return Ok(Decision::allow("ok"));
        }
        if action.kind != "tool.invoke" {
            return Ok(Decision::deny("unsupported action"));
        }
        let name = action.tool_name.clone().unwrap_or_default();
        if self.deny_tools.contains(&name) {
            return Ok(Decision::deny("candidate deny"));
        }
        if let Some(argument) = &self.allow_argument {
            let value = action
                .arguments
                .as_ref()
                .and_then(|arguments| arguments.get(argument))
                .and_then(Value::as_str)
                .unwrap_or_default();
            return Ok(if self.allow_values.contains(value) {
                Decision::allow("ok")
            } else {
                Decision::deny("candidate value denied")
            });
        }
        Ok(Decision::allow("ok"))
    }
}

struct PatchMiddleware {
    patch: Map<String, Value>,
}

impl Middleware for PatchMiddleware {
    fn before_tool(&self, call: &mut MiddlewareToolCall) -> Result<()> {
        for (key, value) in &self.patch {
            call.call.arguments.insert(key.clone(), value.clone());
        }
        Ok(())
    }
}

struct RecordingSink {
    events: Mutex<Vec<Event>>,
}

impl Sink for RecordingSink {
    fn emit(&self, event: &Event) -> Result<()> {
        self.events.lock().expect("sink").push(event.clone());
        Ok(())
    }
}

fn fixture() -> Value {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let text = std::fs::read_to_string(
        root.join("internal/spec/testdata/governance-candidate.json"),
    )
    .expect("governance fixture");
    serde_json::from_str(&text).expect("governance fixture json")
}

fn script_responses(steps: &[Value]) -> Vec<Response> {
    steps
        .iter()
        .map(|step| {
            let calls = step["toolCalls"]
                .as_array()
                .map(|calls| {
                    calls
                        .iter()
                        .map(|call| ToolCall {
                            id: call["id"].as_str().unwrap_or_default().to_string(),
                            name: call["name"].as_str().unwrap_or_default().to_string(),
                            arguments: call["arguments"].as_object().cloned().unwrap_or_default(),
                        })
                        .collect()
                })
                .unwrap_or_default();
            Response {
                message: Message::assistant(step["content"].as_str().unwrap_or_default(), calls),
                usage: Usage::default(),
                finish_reason: None,
            }
        })
        .collect()
}

fn interrupt_decision(action: &str, arguments: Option<Map<String, Value>>) -> InterruptDecision {
    match action {
        "approve" => InterruptDecision {
            action: InterruptAction::Approve,
            arguments: None,
            response: String::new(),
            reason: String::new(),
        },
        "edit" => InterruptDecision {
            action: InterruptAction::Edit,
            arguments: Some(arguments.unwrap_or_default()),
            response: String::new(),
            reason: String::new(),
        },
        "reject" => InterruptDecision {
            action: InterruptAction::Reject,
            arguments: None,
            response: String::new(),
            reason: "candidate reject".to_string(),
        },
        "respond" => InterruptDecision {
            action: InterruptAction::Respond,
            arguments: None,
            response: "human answer".to_string(),
            reason: String::new(),
        },
        other => panic!("unknown interrupt {other}"),
    }
}

fn run_vector(vector: &Value) {
    let id = vector["id"].as_str().expect("vector id");
    let invoked = Arc::new(Mutex::new(Vec::<Map<String, Value>>::new()));
    let mut registry = Registry::new();
    for name in vector["tools"].as_array().expect("tools") {
        let name = name.as_str().expect("tool name").to_string();
        let invoked = invoked.clone();
        registry.register(Arc::new(FuncTool::new(
            name.clone(),
            name,
            move |arguments: &Map<String, Value>| {
                invoked.lock().expect("invoked").push(arguments.clone());
                Ok(Value::Object(arguments.clone()))
            },
        )));
    }

    let responses = script_responses(vector["script"].as_array().expect("script"));
    let mut options = AgentOptions::legacy(Arc::new(ScriptedModel {
        responses: Mutex::new(responses),
    }));
    options.tools = Some(Arc::new(registry));
    let sink = Arc::new(RecordingSink {
        events: Mutex::new(Vec::new()),
    });
    options.events = Some(sink.clone());
    options.policy = Some(Arc::new(CandidatePolicy::new(vector["policy"].as_object())));
    options.max_steps = vector["maxSteps"].as_u64().unwrap_or(8) as usize;
    if let Some(patch) = vector["beforeToolPatch"].as_object() {
        options.middleware.push(Box::new(PatchMiddleware {
            patch: patch.clone(),
        }));
    }
    if let Some(action) = vector["interrupt"].as_str() {
        let action = action.to_string();
        let tool_name = vector["interruptTool"]
            .as_str()
            .map(str::to_string)
            .unwrap_or_else(|| vector["tools"][0].as_str().expect("tool").to_string());
        options.interrupt_on = vec![tool_name];
        let arguments = vector["interruptArguments"].as_object().cloned();
        options.on_interrupt_decision = Some(Arc::new(move |_: &Interrupt| {
            Ok(interrupt_decision(&action, arguments.clone()))
        }));
    }

    let outcome: Result<RunResult> =
        Agent::new(options).and_then(|agent| agent.run(&Session::new("s1"), "go"));
    let expect = vector["expect"].as_object().expect("expect");
    if expect.get("error").and_then(Value::as_bool).unwrap_or(false) {
        let error = outcome
            .as_ref()
            .err()
            .unwrap_or_else(|| panic!("{id}: expected an error"));
        if let Some(contains) = expect.get("errorContains").and_then(Value::as_str) {
            assert!(
                error.message.contains(contains),
                "{id}: error {:?} lacks {:?}",
                error.message,
                contains
            );
        }
    } else if let Err(error) = &outcome {
        panic!("{id}: unexpected error {}", error.message);
    }
    if let Some(output) = expect.get("output").and_then(Value::as_str) {
        let result = outcome.as_ref().expect("output requires success");
        assert_eq!(result.output, output, "{id}: output");
    }
    let want_calls = expect
        .get("toolInvocations")
        .and_then(Value::as_u64)
        .unwrap_or(0) as usize;
    assert_eq!(
        invoked.lock().expect("invoked").len(),
        want_calls,
        "{id}: invocations"
    );
    if let Some(events) = expect.get("events").and_then(Value::as_array) {
        let actual: Vec<String> = sink
            .events
            .lock()
            .expect("sink")
            .iter()
            .map(|event| event.kind.clone())
            .collect();
        let wanted: Vec<String> = events
            .iter()
            .map(|event| event.as_str().expect("event").to_string())
            .collect();
        assert_eq!(actual, wanted, "{id}: events");
    }
}

#[test]
fn governance_candidate_vectors() {
    let fixture = fixture();
    let declared: HashSet<String> = fixture["seams"]
        .as_object()
        .map(|seams| seams.keys().cloned().collect())
        .unwrap_or_default();
    let vectors = fixture["vectors"].as_array().expect("vectors");
    let required: HashSet<String> = vectors
        .iter()
        .filter_map(|vector| vector["requiresSeam"].as_str())
        .map(str::to_string)
        .collect();
    for seam in &required {
        assert!(declared.contains(seam), "undeclared seam {seam}");
        if !SUPPORTED_SEAMS.contains(&seam.as_str()) {
            assert!(seam_reason(seam).is_some(), "no reason for seam {seam}");
        }
    }

    let mut passed = 0;
    for vector in vectors {
        if let Some(seam) = vector["requiresSeam"].as_str() {
            if !SUPPORTED_SEAMS.contains(&seam) {
                eprintln!(
                    "skip {}: {}",
                    vector["id"].as_str().unwrap_or_default(),
                    seam_reason(seam).unwrap_or_default()
                );
                continue;
            }
        }
        run_vector(vector);
        passed += 1;
    }
    assert!(passed > 0);
}
