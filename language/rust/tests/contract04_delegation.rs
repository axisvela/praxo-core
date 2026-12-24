use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

use praxo_core::contract04::delegation::{
    parse_launch, parse_limits, DelegationError, DelegationManager, DelegationManagerOptions,
    Handle, Limits, Node, PreparedCall, RootBudgetSpec, RootOptions,
};
use praxo_core::errors::{PraxoError, Result as PraxoResult};
use praxo_core::model::{Message, Model, Request, Response};
use praxo_core::policy::{Decision, Hook};
use praxo_core::tool::{FuncTool, Tool};
use serde_json::{json, Map, Value};

fn spec04_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../spec/proposals/0.4.0")
}

struct QuietModel;

impl Model for QuietModel {
    fn generate(&self, _request: &Request) -> PraxoResult<Response> {
        Ok(Response {
            message: Message::assistant("done", Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        })
    }
}

struct AllowPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &praxo_core::policy::Action) -> PraxoResult<Decision> {
        Ok(Decision::allow("ok"))
    }
}

enum Prepared {
    Model(PreparedCall<Response>),
    Tool(PreparedCall<Value>),
}

impl Prepared {
    fn dispatch(&self) -> std::result::Result<(), DelegationError> {
        match self {
            Prepared::Model(call) => call.dispatch().map(|_| ()),
            Prepared::Tool(call) => call.dispatch().map(|_| ()),
        }
    }

    fn release(&self) -> std::result::Result<(), DelegationError> {
        match self {
            Prepared::Model(call) => call.release(),
            Prepared::Tool(call) => call.release(),
        }
    }
}

struct Gate {
    open: Mutex<bool>,
    cv: Condvar,
}

impl Gate {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            open: Mutex::new(false),
            cv: Condvar::new(),
        })
    }

    fn release(&self) {
        let mut open = self.open.lock().unwrap();
        *open = true;
        self.cv.notify_all();
    }

    fn wait(&self) {
        let mut open = self.open.lock().unwrap();
        while !*open {
            open = self.cv.wait(open).unwrap();
        }
    }
}

fn reason<T>(result: std::result::Result<T, DelegationError>) -> String {
    result.err().map(|error| error.reason().to_string()).unwrap_or_else(|| "ok".into())
}

fn root_node(spec: &RootBudgetSpec, effects: Arc<AtomicUsize>) -> Node {
    let tools = spec
        .tools
        .iter()
        .map(|name| {
            let tool_name = name.clone();
            let counter = effects.clone();
            Arc::new(FuncTool::new(name.clone(), name.clone(), move |_args: &Map<String, Value>| {
                counter.fetch_add(1, Ordering::SeqCst);
                Ok(Value::String(format!("done:{tool_name}")))
            })) as Arc<dyn Tool>
        })
        .collect::<Vec<_>>();
    let options = RootOptions {
        limits: spec.limits,
        delegable: spec.delegable.clone(),
        ceiling: spec.ceiling.clone(),
        denied_tools: spec.denied_tools.clone(),
        policy_error: spec.policy_error,
        max_steps: 8,
    };
    Node::new_root(Arc::new(QuietModel), tools, options, None).expect("root node")
}

#[test]
fn seventeen_delegation_traces_match_specification() {
    let root_doc: Value =
        serde_json::from_slice(&std::fs::read(spec04_root().join("delegation.json")).unwrap())
            .unwrap();
    assert_eq!(root_doc["cases"].as_array().unwrap().len(), 17);
    for case in root_doc["cases"].as_array().unwrap() {
        let mut merged = root_doc["root"].clone();
        if let Some(overrides) = case.get("root").and_then(Value::as_object) {
            for (key, value) in overrides {
                merged[key] = value.clone();
            }
        }
        let spec = RootBudgetSpec::from_value(&merged).expect("root spec");
        let effects = Arc::new(AtomicUsize::new(0));
        let root = root_node(&spec, effects.clone());
        let gate = Gate::new();
        let before_gate = gate.clone();
        let manager = DelegationManager::new(
            root.clone(),
            DelegationManagerOptions {
                workers: 1,
                capacity: 32,
                runner: None,
                before_claim: Some(Arc::new(move || before_gate.wait())),
            },
        )
        .expect("manager");
        let foreign_root = root.clone();
        let foreign_gate = Gate::new();
        let before_foreign = foreign_gate.clone();
        let foreign_manager = DelegationManager::new(
            foreign_root,
            DelegationManagerOptions {
                workers: 1,
                capacity: 1,
                runner: None,
                before_claim: Some(Arc::new(move || before_foreign.wait())),
            },
        )
        .expect("foreign manager");
        let mut handles: HashMap<String, Handle> = HashMap::new();
        handles.insert("root".to_string(), manager.root());
        let mut prepared: HashMap<String, Prepared> = HashMap::new();
        let mut outcomes = Vec::new();
        let mut foreign_needed = false;
        for step in case["steps"].as_array().unwrap() {
            let op = step["op"].as_str().unwrap();
            let outcome = match op {
                "launch" => {
                    let mut payload = Map::new();
                    payload.insert("prompt".into(), json!("fixture"));
                    payload.insert("tools".into(), step.get("tools").cloned().unwrap_or(json!([])));
                    for key in ["depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy", "registry"] {
                        if let Some(value) = step.get(key) {
                            payload.insert(key.to_string(), value.clone());
                        }
                    }
                    let bytes = serde_json::to_vec(&Value::Object(payload)).unwrap();
                    let parent_id = step["parent"].as_str().unwrap_or("");
                    let parent = match handles.get(parent_id).cloned() {
                        Some(handle) => handle,
                        None => {
                            foreign_needed = true;
                            foreign_manager.root()
                        }
                    };
                    let denied: Vec<String> = step
                        .get("deniedTools")
                        .and_then(Value::as_array)
                        .map(|items| items.iter().filter_map(Value::as_str).map(str::to_string).collect())
                        .unwrap_or_default();
                    let result = if denied.is_empty() {
                        manager.launch_json(&parent, &bytes)
                    } else {
                        match parse_launch(&bytes) {
                            Ok((prompt, scope)) => {
                                manager.launch_with_denied(&parent, &prompt, &scope, &denied, None)
                            }
                            Err(error) => Err(error),
                        }
                    };
                    match result {
                        Ok(handle) => {
                            handles.insert(step["id"].as_str().unwrap().to_string(), handle);
                            "admitted".to_string()
                        }
                        Err(error) => error.reason().to_string(),
                    }
                }
                "cancel" => {
                    let handle = handles.get(step["id"].as_str().unwrap()).unwrap();
                    reason(manager.cancel(handle)).replace("ok", "cancelled")
                }
                "reserve" | "call" => {
                    let id = step["id"].as_str().unwrap();
                    let node = if id == "root" {
                        Ok(root.clone())
                    } else {
                        handles.get(id).map(|handle| manager.node_for(handle))
                            .unwrap_or_else(|| Err(DelegationError::parent()))
                    };
                    let outcome: std::result::Result<Prepared, DelegationError> = match node {
                        Ok(node) => match step["unit"].as_str().unwrap() {
                            "modelCalls" => node.prepare_model(Request::default()).map(Prepared::Model),
                            "toolCalls" => node
                                .prepare_tool(
                                    step["tool"].as_str().unwrap_or(""),
                                    None,
                                    id,
                                )
                                .map(Prepared::Tool),
                            _ => Err(DelegationError::input()),
                        },
                        Err(error) => Err(error),
                    };
                    match outcome {
                        Ok(call) => {
                            if op == "reserve" {
                                prepared.insert(step["reservation"].as_str().unwrap().to_string(), call);
                                "reserved".to_string()
                            } else {
                                match call.dispatch() {
                                    Ok(()) => "dispatched".to_string(),
                                    Err(error) => error.reason().to_string(),
                                }
                            }
                        }
                        Err(error) => error.reason().to_string(),
                    }
                }
                "dispatch" => {
                    let key = step["reservation"].as_str().unwrap();
                    match prepared.get(key) {
                        Some(call) => match call.dispatch() {
                            Ok(()) => "dispatched".to_string(),
                            Err(error) => error.reason().to_string(),
                        },
                        None => "reservation-denied".to_string(),
                    }
                }
                "release" => {
                    let key = step["reservation"].as_str().unwrap();
                    match prepared.get(key) {
                        Some(call) => match call.release() {
                            Ok(()) => "released".to_string(),
                            Err(error) => error.reason().to_string(),
                        },
                        None => "reservation-denied".to_string(),
                    }
                }
                other => panic!("unknown operation {other}"),
            };
            outcomes.push(outcome);
        }
        let expected_outcomes: Vec<String> = case["steps"]
            .as_array()
            .unwrap()
            .iter()
            .map(|step| step["expect"].as_str().unwrap().to_string())
            .collect();
        assert_eq!(outcomes, expected_outcomes, "case {}", case["id"]);
        let usage = root.usage();
        let expected_consumed = case["expect"]["consumed"].as_object().unwrap();
        let expected_usage = [
            expected_consumed["childRuns"].as_u64().unwrap(),
            expected_consumed["modelCalls"].as_u64().unwrap(),
            expected_consumed["toolCalls"].as_u64().unwrap(),
        ];
        assert_eq!(usage, expected_usage, "case {} consumed", case["id"]);
        assert_eq!(
            effects.load(Ordering::SeqCst) as u64,
            case["expect"]["effects"].as_u64().unwrap(),
            "case {} effects",
            case["id"]
        );
        gate.release();
        root.cancel();
        assert!(manager.close(Duration::from_secs(2)));
        if foreign_needed {
            foreign_gate.release();
        }
        foreign_manager.shutdown();
    }
}

fn expect_reason<T>(reason_name: &str, result: std::result::Result<T, DelegationError>) {
    let error = result.err().expect("expected delegation error");
    assert_eq!(error.reason(), reason_name);
}

#[test]
fn strict_limits_and_launch_input() {
    let valid = br#"{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3}"#;
    let parsed = parse_limits(valid).unwrap();
    assert_eq!((parsed.child_runs, parsed.model_calls, parsed.tool_calls, parsed.max_depth), (0, 1, 2, 3));
    for field in ["childRuns", "modelCalls", "toolCalls", "maxDepth"] {
        for bad in [
            "true", "false", "-1", "1.5", "1.0", "1e0", "2147483648", "999999999999999999999999",
            "null", "\"1\"", "[]", "{}",
        ] {
            let mut fields = Map::new();
            fields.insert("childRuns".into(), json!(0));
            fields.insert("modelCalls".into(), json!(1));
            fields.insert("toolCalls".into(), json!(2));
            fields.insert("maxDepth".into(), json!(3));
            let raw = format!(
                "{{\"childRuns\":{},\"modelCalls\":{},\"toolCalls\":{},\"maxDepth\":{}}}",
                if field == "childRuns" { bad } else { "0" },
                if field == "modelCalls" { bad } else { "1" },
                if field == "toolCalls" { bad } else { "2" },
                if field == "maxDepth" { bad } else { "3" },
            );
            expect_reason("input-denied", parse_limits(raw.as_bytes()));
            fields.remove(field);
            let missing = serde_json::to_vec(&Value::Object(fields)).unwrap();
            expect_reason("input-denied", parse_limits(&missing));
        }
    }
    for raw in [
        r#"{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}"#,
        r#"{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3} {}"#,
        r#"{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3,"extra":0}"#,
    ] {
        expect_reason("input-denied", parse_limits(raw.as_bytes()));
    }
    let root_ok = json!({
        "limits": {"childRuns": 2, "modelCalls": 3, "toolCalls": 4},
        "maxDepth": 1,
        "tools": [],
        "delegable": [],
        "ceiling": []
    });
    assert_eq!(RootBudgetSpec::from_value(&root_ok).unwrap().limits.max_depth, 1);
    for bad in [json!(true), json!(1.0), json!(-1), json!(2147483648u64), json!("2")] {
        let mut root = root_ok.clone();
        root["limits"]["toolCalls"] = bad;
        assert!(RootBudgetSpec::from_value(&root).is_err());
    }
    for field in ["depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry"] {
        let payload = json!({"prompt": "x", "tools": [], field: 0});
        let bytes = serde_json::to_vec(&payload).unwrap();
        expect_reason("reset-denied", parse_launch(&bytes));
    }
    assert_eq!(
        parse_launch(br#"{"prompt":"read","tools":[]}"#).unwrap(),
        ("read".to_string(), Vec::<String>::new())
    );
    for raw in [
        br#"{"prompt":"x","tools":null}"#.as_slice(),
        br#"{"prompt":"x","tools":[],"extra":1}"#,
        b"[1,2]",
    ] {
        expect_reason("input-denied", parse_launch(raw));
    }
}

#[test]
fn concurrent_admissions_depth_and_foreign_handles() {
    let limits = Limits::new(32, 0, 0, 1).unwrap();
    let root = Node::new_root(
        Arc::new(QuietModel),
        Vec::new(),
        RootOptions::new(limits),
        None,
    )
    .unwrap();
    let manager = Arc::new(
        DelegationManager::new(
            root.clone(),
            DelegationManagerOptions { workers: 8, capacity: 64, ..Default::default() },
        )
        .unwrap(),
    );
    let admitted = Arc::new(Mutex::new(Vec::<Handle>::new()));
    let denied = Arc::new(AtomicUsize::new(0));
    let mut threads = Vec::new();
    for _ in 0..64 {
        let manager = manager.clone();
        let admitted = admitted.clone();
        let denied = denied.clone();
        threads.push(std::thread::spawn(move || {
            match manager.launch(&manager.root(), "run", &[], None) {
                Ok(handle) => admitted.lock().unwrap().push(handle),
                Err(error) if error.reason() == "budget-denied" => {
                    denied.fetch_add(1, Ordering::SeqCst);
                }
                Err(error) => panic!("unexpected admission error {}", error.reason()),
            }
        }));
    }
    for thread in threads {
        thread.join().unwrap();
    }
    let handles = admitted.lock().unwrap().clone();
    assert_eq!(handles.len(), 32);
    assert_eq!(denied.load(Ordering::SeqCst), 32);
    for handle in &handles {
        expect_reason("depth-denied", manager.launch(handle, "nested", &[], None));
    }
    assert_eq!(root.usage(), [32, 0, 0]);
    manager.cancel(&handles[0]).unwrap();
    expect_reason("budget-denied", manager.launch(&manager.root(), "after", &[], None));
    assert_eq!(root.usage(), [32, 0, 0]);

    let foreign_root = Node::new_root(
        Arc::new(QuietModel),
        Vec::new(),
        RootOptions::new(Limits::new(1, 1, 1, 1).unwrap()),
        None,
    )
    .unwrap();
    let foreign_manager = DelegationManager::new(
        foreign_root,
        DelegationManagerOptions { workers: 1, capacity: 1, ..Default::default() },
    )
    .unwrap();
    expect_reason("parent-denied", manager.launch(&foreign_manager.root(), "x", &[], None));
    expect_reason("parent-denied", manager.cancel(&foreign_manager.root()));
    assert!(manager.close(Duration::from_secs(3)));
    foreign_manager.shutdown();

    let fresh_root = Node::new_root(
        Arc::new(QuietModel),
        Vec::new(),
        RootOptions::new(Limits::new(2, 2, 2, 1).unwrap()),
        None,
    )
    .unwrap();
    for (workers, capacity) in [(0, 1), (1, 0), (1025, 1), (1, 65537)] {
        expect_reason(
            "input-denied",
            DelegationManager::new(
                fresh_root.clone(),
                DelegationManagerOptions { workers, capacity, ..Default::default() },
            ),
        );
    }
    let child = fresh_root.child(&[], None).unwrap();
    expect_reason(
        "input-denied",
        DelegationManager::new(child, DelegationManagerOptions::default()),
    );
    fresh_root.cancel();
    let _ = AllowPolicy;
    let _ = PraxoError::new("TEST", "unused");
}
