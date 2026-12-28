use std::collections::{HashMap, VecDeque};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime};

use crate::agent::Session;
use crate::delegation::{SubagentMode, SubagentRequest, SubagentResult, SubagentRunner, SubagentStatus, SubagentTask};
use crate::errors::{PraxoError, Result as PraxoResult};
use crate::policy::Hook;

use super::error::{DelegationError, DelegationErrorKind};
use super::input::parse_launch;
use super::node::{Node, NodeInner};

static NEXT_MANAGER_ID: AtomicU64 = AtomicU64::new(1);

struct HandleInner {
    id: String,
    node: Node,
    manager_id: u64,
}

#[derive(Clone)]
pub struct Handle {
    inner: Arc<HandleInner>,
}

impl Handle {
    pub fn id(&self) -> &str {
        &self.inner.id
    }
}

struct TaskRecord {
    handle: Handle,
    node: Node,
    parent_id: String,
    prompt: String,
    state: Mutex<SubagentTask>,
    ready: Condvar,
}

fn lock<'a, T>(mutex: &'a Mutex<T>) -> MutexGuard<'a, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

impl TaskRecord {
    fn finish(&self, status: SubagentStatus, output: &str, error: &str) -> bool {
        let mut task = lock(&self.state);
        if task.status.terminal() {
            return false;
        }
        task.status = status;
        task.output = output.to_string();
        task.error = error.to_string();
        task.updated_at = SystemTime::now();
        drop(task);
        self.ready.notify_all();
        true
    }

    fn snapshot(&self) -> SubagentTask {
        lock(&self.state).clone()
    }
}

struct ManagerState {
    queue: VecDeque<Arc<TaskRecord>>,
    tasks: HashMap<String, Arc<TaskRecord>>,
    sequence: u64,
    closed: bool,
    active_workers: usize,
}

struct ManagerShared {
    state: Mutex<ManagerState>,
    cv: Condvar,
    runner: Option<Arc<dyn SubagentRunner>>,
    before_claim: Option<Arc<dyn Fn() + Send + Sync>>,
}

pub struct DelegationManagerOptions {
    pub workers: usize,
    pub capacity: usize,
    pub runner: Option<Arc<dyn SubagentRunner>>,
    pub before_claim: Option<Arc<dyn Fn() + Send + Sync>>,
}

impl Default for DelegationManagerOptions {
    fn default() -> Self {
        Self {
            workers: 4,
            capacity: 64,
            runner: None,
            before_claim: None,
        }
    }
}

pub struct DelegationManager {
    manager_id: u64,
    capacity: usize,
    shared: Arc<ManagerShared>,
    root: Handle,
}

fn is_descendant_of(node: &Arc<NodeInner>, ancestor: &Arc<NodeInner>) -> bool {
    let mut current = node.parent.clone();
    while let Some(item) = current {
        if Arc::ptr_eq(&item, ancestor) {
            return true;
        }
        current = item.parent.clone();
    }
    false
}

impl DelegationManager {
    pub fn new(
        root: Node,
        options: DelegationManagerOptions,
    ) -> Result<Self, DelegationError> {
        if root.depth() != 0 || root.inner.parent.is_some() {
            return Err(DelegationError::input());
        }
        if !(1..=1024).contains(&options.workers) || !(1..=65536).contains(&options.capacity) {
            return Err(DelegationError::input());
        }
        if root.is_canceled() {
            return Err(DelegationError::cancelled());
        }
        let manager_id = NEXT_MANAGER_ID.fetch_add(1, Ordering::SeqCst);
        let worker_count = options.workers;
        let shared = Arc::new(ManagerShared {
            state: Mutex::new(ManagerState {
                queue: VecDeque::new(),
                tasks: HashMap::new(),
                sequence: 0,
                closed: false,
                active_workers: worker_count,
            }),
            cv: Condvar::new(),
            runner: options.runner,
            before_claim: options.before_claim,
        });
        let root_handle = Handle {
            inner: Arc::new(HandleInner {
                id: "root".to_string(),
                node: root,
                manager_id,
            }),
        };
        let manager = Self {
            manager_id,
            capacity: options.capacity,
            shared,
            root: root_handle,
        };
        for _ in 0..worker_count {
            let worker_shared = manager.shared.clone();
            std::thread::spawn(move || worker_loop(worker_shared));
        }
        Ok(manager)
    }

    pub fn root(&self) -> Handle {
        self.root.clone()
    }

    fn owns_locked(&self, state: &ManagerState, handle: &Handle) -> bool {
        if handle.inner.manager_id != self.manager_id {
            return false;
        }
        if handle.id() == "root" {
            return Arc::ptr_eq(&self.root.inner, &handle.inner);
        }
        state
            .tasks
            .get(handle.id())
            .map(|record| Arc::ptr_eq(&record.handle.inner, &handle.inner))
            .unwrap_or(false)
    }

    fn owns(&self, handle: &Handle) -> bool {
        self.owns_locked(&lock(&self.shared.state), handle)
    }

    pub fn launch(
        &self,
        parent: &Handle,
        prompt: &str,
        scope: &[String],
        additional_policy: Option<Arc<dyn Hook>>,
    ) -> Result<Handle, DelegationError> {
        self.launch_with_denied(parent, prompt, scope, &[], additional_policy)
    }

    pub fn launch_with_denied(
        &self,
        parent: &Handle,
        prompt: &str,
        scope: &[String],
        additional_denied: &[String],
        additional_policy: Option<Arc<dyn Hook>>,
    ) -> Result<Handle, DelegationError> {
        let mut state = lock(&self.shared.state);
        if !self.owns_locked(&state, parent) {
            return Err(DelegationError::parent());
        }
        if state.closed {
            return Err(DelegationError::cancelled());
        }
        if state.queue.len() >= self.capacity {
            return Err(DelegationError::queue_full());
        }
        let node = parent
            .inner
            .node
            .child_with_denied(scope, additional_denied, additional_policy)?;
        state.sequence += 1;
        let id = format!("child-{}", state.sequence);
        let handle = Handle {
            inner: Arc::new(HandleInner {
                id: id.clone(),
                node: node.clone(),
                manager_id: self.manager_id,
            }),
        };
        let now = SystemTime::now();
        let task = SubagentTask {
            id: id.clone(),
            parent_session_id: parent.id().to_string(),
            agent_id: "candidate".to_string(),
            mode: SubagentMode::Isolated,
            status: SubagentStatus::Queued,
            output: String::new(),
            error: String::new(),
            created_at: now,
            updated_at: now,
        };
        let record = Arc::new(TaskRecord {
            handle: handle.clone(),
            node,
            parent_id: parent.id().to_string(),
            prompt: prompt.to_string(),
            state: Mutex::new(task),
            ready: Condvar::new(),
        });
        state.tasks.insert(id, record.clone());
        state.queue.push_back(record);
        self.shared.cv.notify_one();
        Ok(handle)
    }

    pub fn launch_json(&self, parent: &Handle, data: &[u8]) -> Result<Handle, DelegationError> {
        let (prompt, scope) = parse_launch(data)?;
        self.launch(parent, &prompt, &scope, None)
    }

    pub fn cancel(&self, handle: &Handle) -> Result<(), DelegationError> {
        let records = {
            let state = lock(&self.shared.state);
            if !self.owns_locked(&state, handle) {
                return Err(DelegationError::parent());
            }
            state.tasks.values().cloned().collect::<Vec<_>>()
        };
        handle.inner.node.cancel();
        for record in &records {
            if record.node.id() != handle.id()
                && is_descendant_of(&record.node.inner, &handle.inner.node.inner)
            {
                record.node.cancel();
            }
        }
        handle.inner.node.inner.ledger.release_canceled();
        {
            let mut state = lock(&self.shared.state);
            state.queue.retain(|record| !record.node.is_canceled());
        }
        for record in &records {
            if record.node.is_canceled()
                && lock(&record.state).status == SubagentStatus::Queued
            {
                record.finish(SubagentStatus::Canceled, "", "");
            }
        }
        Ok(())
    }

    pub fn wait(
        &self,
        handle: &Handle,
        timeout: Option<Duration>,
    ) -> Result<SubagentTask, DelegationError> {
        let record = {
            let state = lock(&self.shared.state);
            if !self.owns_locked(&state, handle) || handle.id() == "root" {
                return Err(DelegationError::parent());
            }
            state.tasks.get(handle.id()).cloned().unwrap()
        };
        let deadline = timeout.map(|value| Instant::now() + value);
        let mut task = lock(&record.state);
        loop {
            if task.status.terminal() {
                return Ok(task.clone());
            }
            match deadline {
                None => {
                    task = record
                        .ready
                        .wait(task)
                        .unwrap_or_else(|poisoned| poisoned.into_inner());
                }
                Some(deadline) => {
                    let now = Instant::now();
                    if now >= deadline {
                        return Err(DelegationError::execution(PraxoError::new(
                            "AGENT_SUBAGENT_TIMEOUT",
                            "delegation wait timed out",
                        )));
                    }
                    let (next, _) = record
                        .ready
                        .wait_timeout(task, deadline - now)
                        .unwrap_or_else(|poisoned| poisoned.into_inner());
                    task = next;
                }
            }
        }
    }

    pub fn shutdown(&self) {
        {
            let mut state = lock(&self.shared.state);
            state.closed = true;
            self.shared.cv.notify_all();
        }
        self.root.inner.node.cancel();
        let records: Vec<Arc<TaskRecord>> = lock(&self.shared.state)
            .tasks
            .values()
            .cloned()
            .collect();
        for record in records {
            if lock(&record.state).status == SubagentStatus::Queued {
                record.finish(SubagentStatus::Canceled, "", "");
            }
        }
        let _guard = lock(&self.shared.state);
        self.shared.cv.notify_all();
    }

    pub fn close(&self, timeout: Duration) -> bool {
        self.shutdown();
        self.wait_closed(timeout)
    }

    pub fn wait_closed(&self, timeout: Duration) -> bool {
        let deadline = Instant::now() + timeout;
        let mut state = lock(&self.shared.state);
        while state.active_workers > 0 {
            let now = Instant::now();
            if now >= deadline {
                return false;
            }
            let (next, _) = self
                .shared
                .cv
                .wait_timeout(state, deadline - now)
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            state = next;
        }
        true
    }

    pub fn node_for(&self, handle: &Handle) -> Result<Node, DelegationError> {
        if !self.owns(handle) {
            return Err(DelegationError::parent());
        }
        Ok(handle.inner.node.clone())
    }
}

impl Drop for DelegationManager {
    fn drop(&mut self) {
        self.shutdown();
    }
}

fn worker_loop(shared: Arc<ManagerShared>) {
    loop {
        let record = {
            let mut state = lock(&shared.state);
            while state.queue.is_empty() && !state.closed {
                state = shared
                    .cv
                    .wait(state)
                    .unwrap_or_else(|poisoned| poisoned.into_inner());
            }
            if state.closed {
                state.active_workers -= 1;
                shared.cv.notify_all();
                return;
            }
            state.queue.pop_front().unwrap()
        };

        if let Some(hook) = &shared.before_claim {
            hook();
        }

        let closed = lock(&shared.state).closed;
        {
            let mut task = lock(&record.state);
            if closed || task.status != SubagentStatus::Queued || record.node.is_canceled() {
                task.status = if task.status == SubagentStatus::Queued {
                    SubagentStatus::Canceled
                } else {
                    task.status
                };
                task.updated_at = SystemTime::now();
                drop(task);
                record.ready.notify_all();
                continue;
            }
            task.status = SubagentStatus::Running;
            task.updated_at = SystemTime::now();
            drop(task);
            record.ready.notify_all();
        }

        let result: PraxoResult<SubagentResult> = match &shared.runner {
            Some(runner) => runner.run(
                &SubagentRequest::new(&record.parent_id, "candidate", &record.prompt)
                    .mode(SubagentMode::Isolated),
            ),
            None => record
                .node
                .run(&Session::new(record.handle.id()), &record.prompt)
                .map(|res| SubagentResult {
                    task_id: record.handle.id().to_string(),
                    agent_id: "candidate".to_string(),
                    output: res.output,
                    usage: Some(res.usage),
                }),
        };

        let closed = lock(&shared.state).closed;
        if closed || record.node.is_canceled() {
            record.finish(SubagentStatus::Canceled, "", "");
        } else {
            match result {
                Ok(res) => {
                    record.finish(SubagentStatus::Completed, &res.output, "");
                }
                Err(error) => {
                    record.finish(SubagentStatus::Failed, "", &error.to_string());
                }
            }
        }
    }
}

pub(crate) fn _kind_marker(_: DelegationErrorKind) {}
