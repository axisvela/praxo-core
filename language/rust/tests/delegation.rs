use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};

use praxo_core::contract04::delegation::{
    DelegationManager, DelegationManagerOptions, Limits, Node, RootOptions,
};
use praxo_core::delegation::{
    SubagentMode, SubagentRequest, SubagentResult, SubagentRunner, SubagentStatus, SubagentTask,
};
use praxo_core::errors::{PraxoError, Result as PraxoResult};
use praxo_core::model::{Message, Model, Request, Response};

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

struct RecordingRunner {
    requests: Mutex<Vec<SubagentRequest>>,
}

impl SubagentRunner for RecordingRunner {
    fn run(&self, request: &SubagentRequest) -> PraxoResult<SubagentResult> {
        self.requests
            .lock()
            .expect("requests")
            .push(request.clone());
        if request.prompt == "fail" {
            return Err(PraxoError::new("TEST_FAILURE", "boom"));
        }
        Ok(SubagentResult::output(format!(
            "{}:{}",
            request.parent_session_id, request.prompt
        )))
    }
}

fn root() -> Node {
    let limits = Limits::new(4, 4, 0, 1).expect("limits");
    Node::new_root(
        Arc::new(QuietModel),
        Vec::new(),
        RootOptions::new(limits),
        None,
    )
    .expect("root")
}

#[test]
fn mode_and_status_wire_contract() {
    assert_eq!(SubagentMode::Isolated.wire(), "isolated");
    assert_eq!(SubagentMode::Fork.wire(), "fork");
    for (status, wire, terminal) in [
        (SubagentStatus::Queued, "queued", false),
        (SubagentStatus::Running, "running", false),
        (SubagentStatus::Completed, "completed", true),
        (SubagentStatus::Failed, "failed", true),
        (SubagentStatus::Canceled, "canceled", true),
    ] {
        assert_eq!(status.wire(), wire);
        assert_eq!(status.terminal(), terminal);
    }
}

#[test]
fn request_result_and_task_shared_dtos() {
    let request = SubagentRequest::new("parent", "child", "do work");
    assert_eq!(request.parent_session_id, "parent");
    assert_eq!(request.agent_id, "child");
    assert_eq!(request.prompt, "do work");
    assert!(request.context.is_empty());
    assert_eq!(request.mode, SubagentMode::Isolated);
    assert!(request.history.is_empty());

    let history = vec![Message::text("user", "earlier")];
    let request = request.mode(SubagentMode::Fork).history(history.clone());
    assert_eq!(request.mode, SubagentMode::Fork);
    assert_eq!(request.history, history);

    let result = SubagentResult::output("done");
    assert_eq!(result.output, "done");
    assert!(result.task_id.is_empty());
    assert!(result.agent_id.is_empty());
    assert!(result.usage.is_none());

    let now = SystemTime::now();
    let task = SubagentTask {
        id: "child-1".into(),
        parent_session_id: "root".into(),
        agent_id: "candidate".into(),
        mode: SubagentMode::Isolated,
        status: SubagentStatus::Queued,
        output: String::new(),
        error: String::new(),
        created_at: now,
        updated_at: now,
    };
    assert_eq!(task.id, "child-1");
    assert_eq!(task.status, SubagentStatus::Queued);
}

#[test]
fn runner_default_update_unsupported() {
    struct Echo;

    impl SubagentRunner for Echo {
        fn run(&self, request: &SubagentRequest) -> PraxoResult<SubagentResult> {
            Ok(SubagentResult::output(format!("seen:{}", request.prompt)))
        }
    }

    let runner = Echo;
    let request = SubagentRequest::new("parent", "child", "hello");
    assert_eq!(runner.run(&request).expect("run").output, "seen:hello");
    let error = runner.update("child-1", "steer").expect_err("update");
    assert_eq!(error.code, "AGENT_SUBAGENT_UPDATE_UNSUPPORTED");
    assert_eq!(error.message, "agent: subagent update unsupported");
}

#[test]
fn governed_manager_uses_shared_dtos_and_runner() {
    let runner = Arc::new(RecordingRunner {
        requests: Mutex::new(Vec::new()),
    });
    let manager = DelegationManager::new(
        root(),
        DelegationManagerOptions {
            workers: 1,
            capacity: 2,
            runner: Some(runner.clone()),
            ..Default::default()
        },
    )
    .expect("manager");

    let denied = match manager.launch(&manager.root(), "read", &["read".to_string()], None) {
        Err(error) => error,
        Ok(_) => panic!("scope widening accepted"),
    };
    assert_eq!(denied.reason(), "scope-denied");

    let completed = manager
        .launch(&manager.root(), "hello", &[], None)
        .expect("launch");
    let task = manager
        .wait(&completed, Some(Duration::from_secs(3)))
        .expect("wait");
    assert_eq!(task.status, SubagentStatus::Completed);
    assert_eq!(task.output, "root:hello");
    assert_eq!(task.parent_session_id, "root");
    assert_eq!(task.agent_id, "candidate");
    assert_eq!(task.mode, SubagentMode::Isolated);
    assert!(task.error.is_empty());

    let failed = manager
        .launch(&manager.root(), "fail", &[], None)
        .expect("launch failure");
    let task = manager
        .wait(&failed, Some(Duration::from_secs(3)))
        .expect("wait failure");
    assert_eq!(task.status, SubagentStatus::Failed);
    assert!(task.error.contains("boom"));
    assert!(task.output.is_empty());

    let requests = runner.requests.lock().expect("requests");
    assert_eq!(requests.len(), 2);
    assert_eq!(requests[0].parent_session_id, "root");
    assert_eq!(requests[0].agent_id, "candidate");
    assert_eq!(requests[0].prompt, "hello");
    assert_eq!(requests[0].mode, SubagentMode::Isolated);
    assert_eq!(requests[1].prompt, "fail");
    drop(requests);
    assert!(manager.close(Duration::from_secs(3)));
}
