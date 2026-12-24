use std::collections::{HashSet, VecDeque};
use std::sync::{Arc, Mutex};

use serde_json::{Map, Value};

use crate::agent::{Agent, AgentOptions, RunResult, Session};
use crate::errors::{PraxoError, Result};
use crate::event::{Event, Sink};
use crate::hitl::{Interrupt, InterruptAction, InterruptDecision};
use crate::middleware::{Middleware, MiddlewareToolCall};
use crate::model::{Message, Model, Request, Response, ToolCall};
use crate::policy::{Action, Decision, Hook};
use crate::tool::{Registry, Tool};

const SUPPORTED_SEAMS: &[&str] = &[];

struct GovTool {
    name: String,
    invocations: Arc<Mutex<Vec<(String, Map<String, Value>)>>>,
}

impl Tool for GovTool {
    fn name(&self) -> &str {
        &self.name
    }

    fn description(&self) -> &str {
        &self.name
    }

    fn invoke(&self, args: &Map<String, Value>) -> Result<Value> {
        self.invocations
            .lock()
            .expect("invocations")
            .push((self.name.clone(), args.clone()));
        Ok(Value::Object(args.clone()))
    }
}

struct ScriptedModel {
    responses: Mutex<VecDeque<Response>>,
}

impl Model for ScriptedModel {
    fn generate(&self, _request: &Request) -> Result<Response> {
        self.responses
            .lock()
            .expect("script")
            .pop_front()
            .ok_or_else(|| PraxoError::new("EXECUTION_INTERNAL", "governance vector script exhausted"))
    }
}

struct CandidatePolicy {
    allow_argument: Option<String>,
    allow_nested_path: Option<String>,
    allow_values: Vec<Value>,
    deny_tools: HashSet<String>,
    error_tool: Option<String>,
    actions: Arc<Mutex<Vec<Action>>>,
}

impl Hook for CandidatePolicy {
    fn authorize(&self, action: &Action) -> Result<Decision> {
        self.actions.lock().expect("actions").push(action.clone());
        if action.kind == "model.generate" {
            return Ok(Decision::allow("ok"));
        }
        if action.kind != "tool.invoke" {
            return Ok(Decision::deny("unsupported action"));
        }
        let name = action.tool_name.as_deref().unwrap_or_default();
        if self.error_tool.as_deref() == Some(name) {
            return Err(PraxoError::policy("policy backend unavailable"));
        }
        if self.deny_tools.contains(name) {
            return Ok(Decision::deny("candidate deny"));
        }
        if let Some(path) = &self.allow_nested_path {
            let found = nested_value(action.arguments.as_ref(), path);
            return Ok(if found.is_some_and(|value| self.allow_values.contains(value)) {
                Decision::allow("ok")
            } else {
                Decision::deny("candidate nested value denied")
            });
        }
        if let Some(argument) = &self.allow_argument {
            let value = action
                .arguments
                .as_ref()
                .and_then(|arguments| arguments.get(argument));
            return Ok(if value.is_some_and(|v| self.allow_values.contains(v)) {
                Decision::allow("ok")
            } else {
                Decision::deny("candidate value denied")
            });
        }
        Ok(Decision::allow("ok"))
    }
}

fn nested_value<'a>(args: Option<&'a Map<String, Value>>, path: &str) -> Option<&'a Value> {
    let mut parts = path.split('.');
    let first = parts.next()?;
    let mut current = args?.get(first)?;
    for part in parts {
        current = current.as_object()?.get(part)?;
    }
    Some(current)
}

struct PatchMiddleware {
    patch: Option<Map<String, Value>>,
    deep_patch: Option<Map<String, Value>>,
    rename: Option<String>,
}

fn deep_update(target: &mut Map<String, Value>, patch: &Map<String, Value>) {
    for (key, value) in patch {
        if let (Some(existing), Some(nested)) =
            (target.get_mut(key).and_then(Value::as_object_mut), value.as_object())
        {
            deep_update(existing, nested);
        } else {
            target.insert(key.clone(), value.clone());
        }
    }
}

impl Middleware for PatchMiddleware {
    fn before_tool(&self, call: &mut MiddlewareToolCall) -> Result<()> {
        if let Some(patch) = &self.patch {
            for (key, value) in patch {
                call.call.arguments.insert(key.clone(), value.clone());
            }
        }
        if let Some(deep) = &self.deep_patch {
            deep_update(&mut call.call.arguments, deep);
        }
        if let Some(rename) = &self.rename {
            call.call.name = rename.clone();
        }
        Ok(())
    }
}

struct RecordingSink {
    events: Arc<Mutex<Vec<String>>>,
}

impl Sink for RecordingSink {
    fn emit(&self, event: &Event) -> Result<()> {
        self.events.lock().expect("events").push(event.kind.clone());
        Ok(())
    }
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
                usage: Default::default(),
                finish_reason: None,
            }
        })
        .collect()
}

fn string_array(value: Option<&Value>) -> Vec<String> {
    value
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(Value::as_str)
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

struct RunObservation {
    error: Option<PraxoError>,
    result: Option<RunResult>,
    invocations: Vec<(String, Map<String, Value>)>,
    events: Vec<String>,
    last_tool: Option<String>,
}

fn outcome_problem(outcome: &Map<String, Value>, obs: &RunObservation) -> std::result::Result<(), String> {
    if outcome.get("error").and_then(Value::as_bool).unwrap_or(false) {
        let Some(error) = &obs.error else {
            return Err("expected an error".to_string());
        };
        if let Some(contains) = outcome.get("errorContains").and_then(Value::as_str) {
            if !error.message.contains(contains) && !error.to_string().contains(contains) {
                return Err(format!("error {} lacks {contains}", error.message));
            }
        }
        if let Some(code) = outcome.get("errorCode").and_then(Value::as_str) {
            if error.code != code {
                return Err(format!("error code {} != {code}", error.code));
            }
        }
    } else if let Some(error) = &obs.error {
        return Err(format!("unexpected error {error}"));
    }
    if let Some(output) = outcome.get("output").and_then(Value::as_str) {
        match &obs.result {
            Some(result) if result.output == output => {}
            other => return Err(format!("output mismatch: {other:?}")),
        }
    }
    let want_calls = outcome
        .get("toolInvocations")
        .and_then(Value::as_u64)
        .unwrap_or(0) as usize;
    if obs.invocations.len() != want_calls {
        return Err(format!(
            "invocations {} != {want_calls}",
            obs.invocations.len()
        ));
    }
    if let Some(expected) = outcome.get("invokedArguments").filter(|v| !v.is_null()) {
        let actual: Vec<Value> = obs
            .invocations
            .iter()
            .map(|(_, args)| Value::Object(args.clone()))
            .collect();
        if Value::Array(actual) != *expected {
            return Err("invoked arguments mismatch".to_string());
        }
    }
    if let Some(expected) = outcome.get("events").filter(|v| !v.is_null()) {
        let actual: Vec<Value> = obs.events.iter().map(|e| Value::String(e.clone())).collect();
        if Value::Array(actual) != *expected {
            return Err("events mismatch".to_string());
        }
    }
    if let Some(expected) = outcome.get("invokedToolNames").filter(|v| !v.is_null()) {
        let actual: Vec<String> = obs.invocations.iter().map(|(name, _)| name.clone()).collect();
        if actual != string_array(Some(expected)) {
            return Err("invoked tool names mismatch".to_string());
        }
    }
    if let Some(expected) = outcome.get("lastAuthorizedToolName") {
        let expected_name = expected.as_str().map(str::to_string);
        if obs.last_tool != expected_name {
            return Err(format!("last authorized tool {:?} != {expected_name:?}", obs.last_tool));
        }
    }
    Ok(())
}

fn run_observed(vector: &Value) -> RunObservation {
    let invocations = Arc::new(Mutex::new(Vec::<(String, Map<String, Value>)>::new()));
    let mut registry = Registry::new();
    for name in string_array(vector.get("tools")) {
        registry.register(Arc::new(GovTool {
            name: name.clone(),
            invocations: invocations.clone(),
        }));
    }
    let policy_spec = vector.get("policy").and_then(Value::as_object);
    let actions = Arc::new(Mutex::new(Vec::<Action>::new()));
    let policy = CandidatePolicy {
        allow_argument: policy_spec
            .and_then(|spec| spec.get("allowArgument"))
            .and_then(Value::as_str)
            .map(str::to_string),
        allow_nested_path: policy_spec
            .and_then(|spec| spec.get("allowNestedPath"))
            .and_then(Value::as_str)
            .map(str::to_string),
        allow_values: policy_spec
            .and_then(|spec| spec.get("allowValues"))
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default(),
        deny_tools: string_array(policy_spec.and_then(|spec| spec.get("denyTools")))
            .into_iter()
            .collect(),
        error_tool: vector
            .get("policyErrorOnTool")
            .and_then(Value::as_str)
            .map(str::to_string),
        actions: actions.clone(),
    };
    let events = Arc::new(Mutex::new(Vec::<String>::new()));
    let mut options = AgentOptions::legacy(Arc::new(ScriptedModel {
        responses: Mutex::new(script_responses(
            vector.get("script").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]),
        ).into()),
    }));
    options.tools = Some(Arc::new(registry));
    options.events = Some(Arc::new(RecordingSink { events: events.clone() }));
    options.policy = Some(Arc::new(policy));
    options.max_steps = vector["maxSteps"].as_u64().unwrap_or(8) as usize;

    let patch = vector.get("beforeToolPatch").and_then(Value::as_object).cloned();
    let deep_patch = vector
        .get("beforeToolDeepPatch")
        .and_then(Value::as_object)
        .cloned();
    let rename = vector
        .get("beforeToolRename")
        .and_then(Value::as_str)
        .map(str::to_string);
    if patch.is_some() || deep_patch.is_some() || rename.is_some() {
        options.middleware.push(Box::new(PatchMiddleware {
            patch,
            deep_patch,
            rename,
        }));
    }
    if let Some(action) = vector.get("interrupt").and_then(Value::as_str) {
        let tool_name = vector
            .get("interruptTool")
            .and_then(Value::as_str)
            .map(str::to_string)
            .unwrap_or_else(|| string_array(vector.get("tools")).first().cloned().unwrap_or_default());
        options.interrupt_on = vec![tool_name];
        let edit_args = vector.get("interruptArguments").and_then(Value::as_object).cloned();
        let action = action.to_string();
        options.on_interrupt_decision = Some(Arc::new(
            move |_interrupt: &Interrupt| -> Result<InterruptDecision> {
                Ok(match action.as_str() {
                    "approve" => InterruptDecision {
                        action: InterruptAction::Approve,
                        arguments: None,
                        response: String::new(),
                        reason: String::new(),
                    },
                    "edit" => InterruptDecision {
                        action: InterruptAction::Edit,
                        arguments: Some(edit_args.clone().unwrap_or_default()),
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
                    other => return Err(PraxoError::interrupt_decision_invalid(format!("unknown interrupt {other}"))),
                })
            },
        ));
    }
    let outcome = Agent::new(options).and_then(|agent| agent.run(&Session::new("s1"), "go"));
    let last_tool = actions
        .lock()
        .expect("actions")
        .iter()
        .filter(|action| action.kind == "tool.invoke")
        .filter_map(|action| action.tool_name.clone())
        .last();
    let (error, result) = match outcome {
        Ok(result) => (None, Some(result)),
        Err(error) => (Some(error), None),
    };
    let inv_list = invocations.lock().expect("invocations").clone();
    let ev_list = events.lock().expect("events").clone();
    RunObservation {
        error,
        result,
        invocations: inv_list,
        events: ev_list,
        last_tool,
    }
}

pub fn run_vector(vector: &Value) -> std::result::Result<(), String> {
    let id = vector["id"].as_str().unwrap_or_default();
    let obs = run_observed(vector);
    let empty = Map::new();
    let expect = vector.get("expect").and_then(Value::as_object).unwrap_or(&empty);
    if let Some(accepted) = expect.get("acceptedOutcomes").and_then(Value::as_array) {
        let mut problems = Vec::new();
        for outcome in accepted {
            let Some(object) = outcome.as_object() else {
                problems.push("non-object accepted outcome".to_string());
                continue;
            };
            match outcome_problem(object, &obs) {
                Ok(()) => return Ok(()),
                Err(problem) => problems.push(format!(
                    "{}: {problem}",
                    object.get("name").and_then(Value::as_str).unwrap_or("unnamed")
                )),
            }
        }
        return Err(format!("{id}: no accepted outcome matched: {}", problems.join("; ")));
    }
    outcome_problem(expect, &obs).map_err(|problem| format!("{id}: {problem}"))
}

pub fn run_common_vectors(document: &Value) -> std::result::Result<usize, String> {
    let declared: HashSet<String> = document
        .get("seams")
        .and_then(Value::as_object)
        .map(|map| map.keys().cloned().collect())
        .unwrap_or_default();
    let vectors = document
        .get("vectors")
        .and_then(Value::as_array)
        .ok_or_else(|| "governance document lacks vectors array".to_string())?;
    for vector in vectors {
        if let Some(seam) = vector.get("requiresSeam").and_then(Value::as_str) {
            if !declared.contains(seam) {
                return Err(format!("undeclared seam {seam}"));
            }
        }
    }
    let mut passed = 0usize;
    for vector in vectors {
        if vector.get("scope").and_then(Value::as_str) != Some("common") {
            continue;
        }
        if let Some(seam) = vector.get("requiresSeam").and_then(Value::as_str) {
            if !SUPPORTED_SEAMS.contains(&seam) {
                continue;
            }
        }
        run_vector(vector)?;
        passed += 1;
    }
    Ok(passed)
}
