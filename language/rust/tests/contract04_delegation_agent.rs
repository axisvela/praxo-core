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
fn real_agent_shared_model_and_tool_budgets() {
    let source = HostModel::new(|_, _| text("done"));
    let tool_calls = Arc::new(AtomicUsize::new(0));
    let node = root(
        source.clone(),
        vec![Arc::new(CountingTool { calls: tool_calls.clone(), fail: false })],
        32,
        1,
        1,
        2,
        None,
    );
    let manager = DelegationManager::new(
        node.clone(),
        DelegationManagerOptions { workers: 8, capacity: 32, ..Default::default() },
    )
    .unwrap();
    let handles: Vec<Handle> = (0..32)
        .map(|_| manager.launch(&manager.root(), "read", &["read".to_string()], None).unwrap())
        .collect();
    let tasks: Vec<SubagentTask> = handles
        .iter()
        .map(|handle| manager.wait(handle, Some(Duration::from_secs(10))).unwrap())
        .collect();
    let completed = tasks.iter().filter(|task| task.status == SubagentStatus::Completed).count();
    let failed = tasks.iter().filter(|task| task.status == SubagentStatus::Failed).count();
    assert_eq!((completed, failed), (1, 31));
    assert_eq!(source.calls(), 1);
    assert_eq!(tool_calls.load(Ordering::SeqCst), 0);
    assert_eq!(node.usage(), [32, 1, 0]);
    close(&manager);

    let source2 = tool_model();
    let tool_calls2 = Arc::new(AtomicUsize::new(0));
    let node2 = root(
        source2.clone(),
        vec![Arc::new(CountingTool { calls: tool_calls2.clone(), fail: false })],
        64,
        128,
        1,
        1,
        None,
    );
    let manager2 = DelegationManager::new(
        node2.clone(),
        DelegationManagerOptions { workers: 16, capacity: 64, ..Default::default() },
    )
    .unwrap();
    let handles2: Vec<Handle> = (0..16)
        .map(|_| manager2.launch(&manager2.root(), "read", &["read".to_string()], None).unwrap())
        .collect();
    let completed2 = handles2
        .iter()
        .filter(|handle| {
            manager2.wait(handle, Some(Duration::from_secs(15))).unwrap().status
                == SubagentStatus::Completed
        })
        .count();
    assert_eq!(completed2, 1);
    assert_eq!(tool_calls2.load(Ordering::SeqCst), 1);
    assert_eq!(node2.usage(), [16, 17, 1]);
    close(&manager2);
}

#[test]
fn policy_inheritance_and_argument_isolation() {
    for denied_at in ["none", "root", "child", "grandchild"] {
        let model = tool_model();
        let counter = Arc::new(AtomicUsize::new(0));
        let deny: Arc<dyn Hook> = Arc::new(DelegatePolicy {
            handler: Box::new(|_| Ok(Decision::deny("fixture deny"))),
        });
        let node = root(
            model,
            vec![Arc::new(CountingTool { calls: counter.clone(), fail: false })],
            2,
            8,
            1,
            2,
            Some(if denied_at == "root" { deny.clone() } else { allow_policy() }),
        );
        let child = node
            .child(&["read".to_string()], if denied_at == "child" { Some(deny.clone()) } else { None })
            .unwrap();
        let grandchild = child
            .child(&["read".to_string()], if denied_at == "grandchild" { Some(deny) } else { None })
            .unwrap();
        let result = grandchild.run(&Session::new("gc"), "read");
        let expected = if denied_at == "none" { 1 } else { 0 };
        assert_eq!(counter.load(Ordering::SeqCst), expected, "{denied_at}");
        assert_eq!(node.usage()[2] as usize, expected, "{denied_at}");
        assert_eq!(result.is_ok(), denied_at == "none", "{denied_at}");
        node.cancel();
    }

    let parent: Arc<dyn Hook> = Arc::new(DelegatePolicy {
        handler: Box::new(|action| {
            let arguments = action.arguments.as_ref().unwrap();
            assert_eq!(arguments["nested"]["value"], Value::String("original".into()));
            Ok(Decision::allow("ok"))
        }),
    });
    let inspecting: Arc<dyn Hook> = Arc::new(DelegatePolicy {
        handler: Box::new(|action| {
            let arguments = action.arguments.as_ref().unwrap();
            let allowed = arguments["nested"]["value"] == Value::String("original".into())
                && arguments["number"].as_u64() == Some(9007199254740993);
            Ok(if allowed { Decision::allow("ok") } else { Decision::deny("mutated") })
        }),
    });
    let node = root(
        HostModel::new(|_, _| text("done")),
        vec![Arc::new(FuncTool::new("read", "read", |args: &Map<String, Value>| {
            Ok(Value::Object(args.clone()))
        }))],
        64,
        128,
        64,
        2,
        Some(parent),
    );
    let child = node.child(&["read".to_string()], Some(inspecting)).unwrap();
    let mut arguments = Map::new();
    arguments.insert("nested".into(), json!({"value": "original"}));
    arguments.insert("number".into(), json!(9007199254740993u64));
    let action = Action {
        kind: "tool.invoke".into(),
        session_id: "s".into(),
        tool_name: Some("read".into()),
        arguments: Some(arguments),
    };
    child.authorize(&action).expect("policy argument isolation");
    assert_eq!(action.arguments.as_ref().unwrap()["number"].as_u64(), Some(9007199254740993));
}

#[test]
fn policy_backend_error_classified_and_zero_effects() {
    let tool_calls = Arc::new(AtomicUsize::new(0));
    let failing: Arc<dyn Hook> = Arc::new(DelegatePolicy {
        handler: Box::new(|_| Err(PraxoError::new("TEST", "policy backend unavailable"))),
    });
    let node = root(
        tool_model(),
        vec![Arc::new(CountingTool { calls: tool_calls.clone(), fail: false })],
        4,
        8,
        4,
        2,
        Some(failing),
    );
    let error = node.run(&Session::new("policy-error"), "read").expect_err("policy error");
    assert_eq!(error.code, "POLICY_ERROR");
    assert_eq!(tool_calls.load(Ordering::SeqCst), 0);
    assert_eq!(node.usage(), [0, 0, 0]);

    let inherited_calls = Arc::new(AtomicUsize::new(0));
    let root_node = root(
        tool_model(),
        vec![Arc::new(CountingTool { calls: inherited_calls.clone(), fail: false })],
        4,
        8,
        4,
        2,
        Some(allow_policy()),
    );
    let child_failing: Arc<dyn Hook> = Arc::new(DelegatePolicy {
        handler: Box::new(|action| {
            if action.kind == "tool.invoke" {
                Err(PraxoError::new("TEST", "policy backend unavailable"))
            } else {
                Ok(Decision::allow("ok"))
            }
        }),
    });
    let child = root_node
        .child(&["read".to_string()], Some(child_failing))
        .expect("child");
    let error = child.run(&Session::new("inherited-policy-error"), "read").expect_err("policy error");
    assert_eq!(error.code, "POLICY_ERROR");
    assert_eq!(inherited_calls.load(Ordering::SeqCst), 0);
    assert_eq!(root_node.usage()[2], 0);
}

#[test]
fn policy_final_reauthorization_error_zero_effects() {
    let tool_calls = Arc::new(AtomicUsize::new(0));
    let allowed = Arc::new(AtomicUsize::new(0));
    let allowed_clone = allowed.clone();
    let policy: Arc<dyn Hook> = Arc::new(DelegatePolicy {
        handler: Box::new(move |action| {
            if action.kind == "tool.invoke" {
                if allowed_clone.fetch_add(1, Ordering::SeqCst) == 0 {
                    return Ok(Decision::allow("ok"));
                }
                return Err(PraxoError::new("TEST", "policy backend unavailable"));
            }
            Ok(Decision::allow("ok"))
        }),
    });
    let node = root(
        tool_model(),
        vec![Arc::new(CountingTool { calls: tool_calls.clone(), fail: false })],
        4,
        8,
        4,
        2,
        Some(policy),
    );
    let prepared = node
        .prepare_tool("read", Some(Map::new()), "final")
        .expect("prepared");
    expect_reason("policy-error", prepared.dispatch());
    assert_eq!(tool_calls.load(Ordering::SeqCst), 0);
    assert_eq!(node.usage()[2], 0);
}

#[test]
fn governed_queue_cancel_releases_capacity_and_waits_for_inflight_exit() {
    let started = Arc::new((Mutex::new(false), Condvar::new()));
    let release = Arc::new((Mutex::new(false), Condvar::new()));
    let started_model = started.clone();
    let release_model = release.clone();
    let model = HostModel::new(move |_, index| {
        if index == 1 {
            *started_model.0.lock().unwrap() = true;
            started_model.1.notify_all();
            let mut open = release_model.0.lock().unwrap();
            while !*open {
                open = release_model.1.wait(open).unwrap();
            }
        }
        text("done")
    });
    let node = root(model, Vec::new(), 4, 4, 0, 1, None);
    let manager = DelegationManager::new(
        node.clone(),
        DelegationManagerOptions { workers: 1, capacity: 1, ..Default::default() },
    )
    .unwrap();
    let first = manager.launch(&manager.root(), "first", &[], None).unwrap();
    {
        let mut flag = started.0.lock().unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        while !*flag {
            let now = Instant::now();
            assert!(now < deadline, "first task did not start");
            let (next, _) = started.1.wait_timeout(flag, deadline - now).unwrap();
            flag = next;
        }
    }
    let second = manager.launch(&manager.root(), "second", &[], None).unwrap();
    manager.cancel(&second).unwrap();
    assert_eq!(
        manager.wait(&second, Some(Duration::from_secs(2))).unwrap().status,
        SubagentStatus::Canceled
    );
    let third = manager.launch(&manager.root(), "third", &[], None).unwrap();
    *release.0.lock().unwrap() = true;
    release.1.notify_all();
    assert_eq!(
        manager.wait(&first, Some(Duration::from_secs(3))).unwrap().status,
        SubagentStatus::Completed
    );
    assert_eq!(
        manager.wait(&third, Some(Duration::from_secs(3))).unwrap().status,
        SubagentStatus::Completed
    );
    assert_eq!(node.usage(), [3, 2, 0]);
    close(&manager);

    struct BlockingRunner {
        started: Arc<(Mutex<bool>, Condvar)>,
        release: Arc<(Mutex<bool>, Condvar)>,
    }
    impl SubagentRunner for BlockingRunner {
        fn run(&self, _request: &SubagentRequest) -> PraxoResult<SubagentResult> {
            *self.started.0.lock().unwrap() = true;
            self.started.1.notify_all();
            let mut open = self.release.0.lock().unwrap();
            while !*open {
                open = self.release.1.wait(open).unwrap();
            }
            Ok(SubagentResult::output("late"))
        }
    }
    let runner_started = Arc::new((Mutex::new(false), Condvar::new()));
    let runner_release = Arc::new((Mutex::new(false), Condvar::new()));
    let runner = Arc::new(BlockingRunner {
        started: runner_started.clone(),
        release: runner_release.clone(),
    });
    let runner_root = root(HostModel::new(|_, _| text("done")), Vec::new(), 2, 2, 0, 1, None);
    let runner_manager = DelegationManager::new(
        runner_root,
        DelegationManagerOptions {
            workers: 1,
            capacity: 2,
            runner: Some(runner),
            ..Default::default()
        },
    )
    .unwrap();
    let inflight = runner_manager.launch(&runner_manager.root(), "hold", &[], None).unwrap();
    {
        let mut flag = runner_started.0.lock().unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        while !*flag {
            let now = Instant::now();
            assert!(now < deadline, "runner did not start");
            let (next, _) = runner_started.1.wait_timeout(flag, deadline - now).unwrap();
            flag = next;
        }
    }
    runner_manager.cancel(&inflight).unwrap();
    assert!(
        runner_manager.wait(&inflight, Some(Duration::from_millis(100))).is_err(),
        "running task completed before runner exit"
    );
    *runner_release.0.lock().unwrap() = true;
    runner_release.1.notify_all();
    let finished = runner_manager.wait(&inflight, Some(Duration::from_secs(2))).unwrap();
    assert_eq!(finished.status, SubagentStatus::Canceled);
    assert!(finished.output.is_empty(), "late output published");
    close(&runner_manager);
}

#[test]
fn frozen_and_empty_scope_queued_and_inflight_cancellation() {
    let tool_calls = Arc::new(AtomicUsize::new(0));
    let node = root(
        tool_model(),
        vec![Arc::new(CountingTool { calls: tool_calls.clone(), fail: false })],
        4,
        8,
        4,
        2,
        Some(allow_policy()),
    );
    let manager = DelegationManager::new(
        node.clone(),
        DelegationManagerOptions { workers: 2, capacity: 8, ..Default::default() },
    )
    .unwrap();
    expect_reason("scope-denied", manager.launch(&manager.root(), "write", &["write".to_string()], None));
    let mut names = vec!["read".to_string()];
    let handle = manager.launch(&manager.root(), "read", &names, None).unwrap();
    names[0] = "write".to_string();
    assert_eq!(
        manager.node_for(&handle).unwrap().tool_names(),
        vec!["read".to_string()]
    );
    let task = manager.wait(&handle, Some(Duration::from_secs(5))).unwrap();
    assert_eq!(task.status, SubagentStatus::Completed);
    assert_eq!(tool_calls.load(Ordering::SeqCst), 1);
    close(&manager);

    let empty_tool_calls = Arc::new(AtomicUsize::new(0));
    let empty_root = root(
        HostModel::new(|_, _| text("done")),
        vec![Arc::new(CountingTool { calls: empty_tool_calls.clone(), fail: false })],
        2,
        2,
        2,
        2,
        Some(allow_policy()),
    );
    let empty_child = empty_root.child(&[], None).unwrap();
    assert_eq!(empty_child.run(&Session::new("empty"), "read").unwrap().output, "done");
    assert_eq!(empty_root.usage()[2], 0);
    let locked_root = root(
        tool_model(),
        vec![Arc::new(CountingTool { calls: empty_tool_calls.clone(), fail: false })],
        2,
        2,
        2,
        2,
        Some(allow_policy()),
    );
    let empty_locked = locked_root.child(&[], None).unwrap();
    assert!(empty_locked.run(&Session::new("empty2"), "read").is_err());
    assert_eq!(empty_tool_calls.load(Ordering::SeqCst), 0);

    struct RecordingRunner {
        entered: Arc<Mutex<Vec<String>>>,
    }
    impl SubagentRunner for RecordingRunner {
        fn run(&self, request: &SubagentRequest) -> PraxoResult<SubagentResult> {
            self.entered.lock().unwrap().push(request.parent_session_id.clone());
            Ok(SubagentResult::output("ok"))
        }
    }
    let entered = Arc::new(Mutex::new(Vec::new()));
    let queued_root = root(
        HostModel::new(|_, _| text("done")),
        Vec::new(),
        1,
        1,
        1,
        1,
        None,
    );
    let gate = Arc::new((Mutex::new(false), Condvar::new()));
    let claimed = Arc::new((Mutex::new(false), Condvar::new()));
    let before_gate = gate.clone();
    let before_claimed = claimed.clone();
    let queued_manager = DelegationManager::new(
        queued_root.clone(),
        DelegationManagerOptions {
            workers: 1,
            capacity: 4,
            runner: Some(Arc::new(RecordingRunner { entered: entered.clone() })),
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
    let queued_handle = queued_manager.launch(&queued_manager.root(), "run", &[], None).unwrap();
    {
        let mut flag = claimed.0.lock().unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        while !*flag {
            let now = Instant::now();
            assert!(now < deadline, "worker did not claim");
            let (next, _) = claimed.1.wait_timeout(flag, deadline - now).unwrap();
            flag = next;
        }
    }
    queued_manager.cancel(&queued_handle).unwrap();
    assert_eq!(
        queued_manager.wait(&queued_handle, Some(Duration::from_secs(2))).unwrap().status,
        SubagentStatus::Canceled
    );
    expect_reason("budget-denied", queued_manager.launch(&queued_manager.root(), "again", &[], None));
    *gate.0.lock().unwrap() = true;
    gate.1.notify_all();
    close(&queued_manager);
    assert!(entered.lock().unwrap().is_empty());
    assert_eq!(queued_root.usage(), [1, 0, 0]);

    let inflight_slot: Arc<Mutex<Option<(Weak<DelegationManager>, Handle)>>> =
        Arc::new(Mutex::new(None));
    let inflight_model_slot = inflight_slot.clone();
    let inflight_model = HostModel::new(move |_, _| {
        loop {
            if let Some((manager, handle)) = inflight_model_slot.lock().unwrap().clone() {
                if let Some(manager) = manager.upgrade() {
                    manager.cancel(&handle).unwrap();
                }
                break;
            }
            std::thread::sleep(Duration::from_millis(2));
        }
        text("done")
    });
    let inflight_root = root(inflight_model, Vec::new(), 3, 3, 1, 2, Some(allow_policy()));
    let inflight_manager = Arc::new(
        DelegationManager::new(
            inflight_root.clone(),
            DelegationManagerOptions { workers: 2, capacity: 8, ..Default::default() },
        )
        .unwrap(),
    );
    let inflight_handle = inflight_manager.launch(&inflight_manager.root(), "hold", &[], None).unwrap();
    *inflight_slot.lock().unwrap() =
        Some((Arc::downgrade(&inflight_manager), inflight_handle.clone()));
    let inflight_task = inflight_manager.wait(&inflight_handle, Some(Duration::from_secs(5))).unwrap();
    assert_eq!(inflight_task.status, SubagentStatus::Canceled);
    assert_eq!(inflight_root.usage(), [1, 1, 0]);
    close(&inflight_manager);
}
