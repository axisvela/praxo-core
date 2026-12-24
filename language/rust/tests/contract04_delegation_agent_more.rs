use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex, Weak};
use std::time::{Duration, Instant};

use praxo_core::agent::Session;
use praxo_core::contract04::delegation::{
    DelegationManager, DelegationManagerOptions, Handle, Limits, Node, RootOptions,
};
use praxo_core::delegation::{
    SubagentRequest, SubagentResult, SubagentRunner, SubagentStatus, SubagentTask,
};
use praxo_core::errors::{PraxoError, Result as PraxoResult};
use praxo_core::model::{Message, Model, Request, Response, ToolCall};
use praxo_core::policy::{Action, Decision, Hook};
use praxo_core::tool::{FuncTool, Tool};
use serde_json::{json, Map, Value};

struct HostModel {
    calls: AtomicUsize,
    handler: Box<dyn Fn(&Request, usize) -> PraxoResult<Response> + Send + Sync>,
}

impl HostModel {
    fn new(handler: impl Fn(&Request, usize) -> PraxoResult<Response> + Send + Sync + 'static) -> Arc<Self> {
        Arc::new(Self {
            calls: AtomicUsize::new(0),
            handler: Box::new(handler),
        })
    }

    fn calls(&self) -> usize {
        self.calls.load(Ordering::SeqCst)
    }
}

impl Model for HostModel {
    fn generate(&self, request: &Request) -> PraxoResult<Response> {
        let index = self.calls.fetch_add(1, Ordering::SeqCst) + 1;
        (self.handler)(request, index)
    }
}

fn text(content: &str) -> PraxoResult<Response> {
    Ok(Response {
        message: Message::assistant(content, Vec::new()),
        usage: Default::default(),
        finish_reason: None,
    })
}

fn tool_response(name: &str) -> PraxoResult<Response> {
    Ok(Response {
        message: Message::assistant(
            "",
            vec![ToolCall {
                id: "c1".into(),
                name: name.into(),
                arguments: Map::new(),
            }],
        ),
        usage: Default::default(),
        finish_reason: None,
    })
}

fn tool_model() -> Arc<HostModel> {
    HostModel::new(|request, _| {
        if request.messages.iter().any(|message| message.role == "tool") {
            text("done")
        } else {
            tool_response("read")
        }
    })
}

struct CountingTool {
    calls: Arc<AtomicUsize>,
    fail: bool,
}

impl Tool for CountingTool {
    fn name(&self) -> &str {
        "read"
    }

    fn description(&self) -> &str {
        "read"
    }

    fn invoke(&self, args: &Map<String, Value>) -> PraxoResult<Value> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        if self.fail {
            return Err(PraxoError::new("TEST", "effect unknown"));
        }
        Ok(Value::Object(args.clone()))
    }
}

struct AllowPolicy;

impl Hook for AllowPolicy {
    fn authorize(&self, _action: &Action) -> PraxoResult<Decision> {
        Ok(Decision::allow("ok"))
    }
}

struct DelegatePolicy {
    handler: Box<dyn Fn(&Action) -> PraxoResult<Decision> + Send + Sync>,
}

impl Hook for DelegatePolicy {
    fn authorize(&self, action: &Action) -> PraxoResult<Decision> {
        (self.handler)(action)
    }
}

fn allow_policy() -> Arc<dyn Hook> {
    Arc::new(AllowPolicy)
}

fn root(
    model: Arc<dyn Model>,
    tools: Vec<Arc<dyn Tool>>,
    child_runs: u64,
    model_calls: u64,
    tool_calls: u64,
    depth: u64,
    policy: Option<Arc<dyn Hook>>,
) -> Node {
    let limits = Limits::new(child_runs, model_calls, tool_calls, depth).unwrap();
    let names: Vec<String> = tools.iter().map(|tool| tool.name().to_string()).collect();
    Node::new_root(
        model,
        tools,
        RootOptions {
            limits,
            delegable: names.clone(),
            ceiling: names,
            ..RootOptions::new(limits)
        },
        policy,
    )
    .unwrap()
}

fn close(manager: &DelegationManager) {
    assert!(manager.close(Duration::from_secs(3)), "manager close timed out");
}

fn expect_reason<T>(reason: &str, result: std::result::Result<T, praxo_core::contract04::delegation::DelegationError>) {
    let error = result.err().expect("expected delegation error");
    assert_eq!(error.reason(), reason);
}


#[test]
fn descendant_cancellation_failed_calls_and_queue_capacity() {
    let parent_slot: Arc<Mutex<Option<(Weak<DelegationManager>, Handle)>>> =
        Arc::new(Mutex::new(None));
    let model_slot = parent_slot.clone();
    let descendant_model = HostModel::new(move |_, index| {
        if index == 2 {
            if let Some((manager, handle)) = model_slot.lock().unwrap().clone() {
                if let Some(manager) = manager.upgrade() {
                    manager.cancel(&handle).unwrap();
                }
            }
        }
        text("done")
    });
    let descendant_root = root(descendant_model, Vec::new(), 3, 3, 1, 2, Some(allow_policy()));
    let descendant_manager = Arc::new(
        DelegationManager::new(
            descendant_root.clone(),
            DelegationManagerOptions { workers: 2, capacity: 8, ..Default::default() },
        )
        .unwrap(),
    );
    let parent = descendant_manager
        .launch(&descendant_manager.root(), "parent", &[], None)
        .unwrap();
    assert_eq!(
        descendant_manager.wait(&parent, Some(Duration::from_secs(5))).unwrap().status,
        SubagentStatus::Completed
    );
    *parent_slot.lock().unwrap() = Some((Arc::downgrade(&descendant_manager), parent.clone()));
    let child = descendant_manager.launch(&parent, "child", &[], None).unwrap();
    assert_eq!(
        descendant_manager.wait(&child, Some(Duration::from_secs(5))).unwrap().status,
        SubagentStatus::Canceled
    );
    assert_eq!(descendant_root.usage(), [2, 2, 0]);
    close(&descendant_manager);

    let bad_model = HostModel::new(|_, _| Err(PraxoError::new("TEST", "model unavailable")));
    let bad_root = root(bad_model, Vec::new(), 4, 1, 1, 1, None);
    let bad_manager = DelegationManager::new(
        bad_root.clone(),
        DelegationManagerOptions { workers: 1, capacity: 4, ..Default::default() },
    )
    .unwrap();
    let handle = bad_manager.launch(&bad_manager.root(), "fail", &[], None).unwrap();
    assert_eq!(
        bad_manager.wait(&handle, Some(Duration::from_secs(5))).unwrap().status,
        SubagentStatus::Failed
    );
    assert_eq!(bad_root.usage(), [1, 1, 0]);
    close(&bad_manager);

    let bad_tool_calls = Arc::new(AtomicUsize::new(0));
    let bad_tool_root = root(
        tool_model(),
        vec![Arc::new(CountingTool { calls: bad_tool_calls.clone(), fail: true })],
        4,
        4,
        1,
        1,
        Some(allow_policy()),
    );
    let bad_tool_manager = DelegationManager::new(
        bad_tool_root.clone(),
        DelegationManagerOptions { workers: 1, capacity: 4, ..Default::default() },
    )
    .unwrap();
    let handle = bad_tool_manager
        .launch(&bad_tool_manager.root(), "fail", &["read".to_string()], None)
        .unwrap();
    assert_eq!(
        bad_tool_manager.wait(&handle, Some(Duration::from_secs(5))).unwrap().status,
        SubagentStatus::Failed
    );
    assert_eq!(bad_tool_calls.load(Ordering::SeqCst), 1);
    assert_eq!(bad_tool_root.usage()[2], 1);
    close(&bad_tool_manager);

    let capacity_root = root(
        HostModel::new(|_, _| text("done")),
        Vec::new(),
        3,
        3,
        3,
        1,
        None,
    );
    let gate = Arc::new((Mutex::new(false), Condvar::new()));
    let claimed = Arc::new((Mutex::new(false), Condvar::new()));
    let before_gate = gate.clone();
    let before_claimed = claimed.clone();
    let capacity_manager = DelegationManager::new(
        capacity_root.clone(),
        DelegationManagerOptions {
            workers: 1,
            capacity: 1,
            runner: None,
            before_claim: Some(Arc::new(move || {
                *before_claimed.0.lock().unwrap() = true;
                before_claimed.1.notify_all();
                let mut open = before_gate.0.lock().unwrap();
                while !*open {
                    open = before_gate.1.wait(open).unwrap();
                }
            })),
        },
    )
    .unwrap();
    capacity_manager.launch(&capacity_manager.root(), "first", &[], None).unwrap();
    {
        let mut flag = claimed.0.lock().unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        while !*flag {
            let now = Instant::now();
            assert!(now < deadline, "capacity worker did not claim");
            let (next, _) = claimed.1.wait_timeout(flag, deadline - now).unwrap();
            flag = next;
        }
    }
    capacity_manager.launch(&capacity_manager.root(), "second", &[], None).unwrap();
    expect_reason("queue-full", capacity_manager.launch(&capacity_manager.root(), "third", &[], None));
    assert_eq!(capacity_root.usage(), [2, 0, 0]);
    *gate.0.lock().unwrap() = true;
    gate.1.notify_all();
    close(&capacity_manager);
}
