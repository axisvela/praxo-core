use std::collections::{BTreeMap, BTreeSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde_json::{Map, Value};

use crate::agent::{Agent, AgentOptions, CancellationToken, RunResult, Session, ToolScope, ToolScopeMode};
use crate::errors::{PraxoError, Result as PraxoResult};
use crate::model::{Model, Request, Response};
use crate::policy::{Action, Hook};
use crate::tool::{Registry, Tool};

use super::error::{DelegationError, DelegationErrorKind};
use super::input::Limits;
use super::ledger::{Ledger, UNIT_MODEL, UNIT_TOOL};
use super::prepared::{PreparedCall, Reservation};
use super::runner::{run_node_agent, BudgetModel, BudgetTool, NodePolicyHook};

pub(crate) struct NodeInner {
    pub id: String,
    pub ledger: Arc<Ledger>,
    pub parent: Option<Arc<NodeInner>>,
    pub depth: u64,
    pub scope: BTreeMap<String, Arc<dyn Tool>>,
    pub delegable: BTreeSet<String>,
    pub ceiling: BTreeSet<String>,
    pub denied: BTreeSet<String>,
    pub policy_error: bool,
    pub policies: Vec<Arc<dyn Hook>>,
    pub model: Arc<dyn Model>,
    pub max_steps: usize,
    pub cancelled: AtomicBool,
    pub cancellation: CancellationToken,
}

impl NodeInner {
    pub fn is_canceled(&self) -> bool {
        if self.cancelled.load(Ordering::SeqCst) {
            return true;
        }
        let mut current = self.parent.clone();
        while let Some(node) = current {
            if node.cancelled.load(Ordering::SeqCst) {
                return true;
            }
            current = node.parent.clone();
        }
        false
    }
}

#[derive(Clone)]
pub struct Node {
    pub(crate) inner: Arc<NodeInner>,
}

#[derive(Debug, Clone)]
pub struct RootOptions {
    pub limits: Limits,
    pub delegable: Vec<String>,
    pub ceiling: Vec<String>,
    pub denied_tools: Vec<String>,
    pub policy_error: bool,
    pub max_steps: usize,
}

impl RootOptions {
    pub fn new(limits: Limits) -> Self {
        Self {
            limits,
            delegable: Vec::new(),
            ceiling: Vec::new(),
            denied_tools: Vec::new(),
            policy_error: false,
            max_steps: 8,
        }
    }
}

impl Node {
    pub fn new_root(
        model: Arc<dyn Model>,
        tools: Vec<Arc<dyn Tool>>,
        options: RootOptions,
        policy: Option<Arc<dyn Hook>>,
    ) -> Result<Self, DelegationError> {
        options.limits.validate()?;
        if options.max_steps == 0 {
            return Err(DelegationError::input());
        }
        let mut scope = BTreeMap::new();
        for tool in tools {
            let name = tool.name().to_string();
            if name.is_empty() || scope.contains_key(&name) {
                return Err(DelegationError::scope("invalid or duplicate tool"));
            }
            scope.insert(name, tool);
        }
        let delegable: BTreeSet<String> = options.delegable.into_iter().collect();
        for name in &delegable {
            if !scope.contains_key(name) {
                return Err(DelegationError::scope("delegable tool missing from frozen scope"));
            }
        }
        let ceiling: BTreeSet<String> = options.ceiling.into_iter().collect();
        let ledger = Ledger::new(options.limits)?;
        let policies = policy.into_iter().collect();
        Ok(Self {
            inner: Arc::new(NodeInner {
                id: "root".to_string(),
                ledger,
                parent: None,
                depth: 0,
                scope,
                delegable,
                ceiling,
                denied: options.denied_tools.into_iter().collect(),
                policy_error: options.policy_error,
                policies,
                model,
                max_steps: options.max_steps,
                cancelled: AtomicBool::new(false),
                cancellation: CancellationToken::new(),
            }),
        })
    }

    pub fn id(&self) -> &str {
        &self.inner.id
    }

    pub fn depth(&self) -> u64 {
        self.inner.depth
    }

    pub fn limits(&self) -> Limits {
        self.inner.ledger.limits()
    }

    pub fn tool_names(&self) -> Vec<String> {
        self.inner.scope.keys().cloned().collect()
    }

    pub fn usage(&self) -> [u64; 3] {
        self.inner.ledger.usage()
    }

    pub fn is_canceled(&self) -> bool {
        self.inner.is_canceled()
    }

    pub fn cancellation_token(&self) -> CancellationToken {
        self.inner.cancellation.clone()
    }

    pub fn cancel(&self) {
        self.inner.cancelled.store(true, Ordering::SeqCst);
        self.inner.cancellation.cancel();
        self.inner.ledger.release_canceled();
    }

    pub fn child(
        &self,
        scope: &[String],
        additional_policy: Option<Arc<dyn Hook>>,
    ) -> Result<Node, DelegationError> {
        self.child_with_denied(scope, &[], additional_policy)
    }

    pub fn child_with_denied(
        &self,
        scope: &[String],
        additional_denied: &[String],
        additional_policy: Option<Arc<dyn Hook>>,
    ) -> Result<Node, DelegationError> {
        self.child_named(scope, additional_denied, additional_policy, String::new())
    }

    pub fn child_named(
        &self,
        scope: &[String],
        additional_denied: &[String],
        additional_policy: Option<Arc<dyn Hook>>,
        id: String,
    ) -> Result<Node, DelegationError> {
        if self.is_canceled() {
            return Err(DelegationError::cancelled());
        }
        if self.depth() + 1 > self.limits().max_depth {
            return Err(DelegationError::depth());
        }
        let mut child_scope = BTreeMap::new();
        for name in scope {
            if !self.inner.delegable.contains(name)
                || !self.inner.ceiling.contains(name)
                || !self.inner.scope.contains_key(name)
            {
                return Err(DelegationError::scope("child tool exceeds delegable scope"));
            }
            child_scope.insert(name.clone(), self.inner.scope[name].clone());
        }
        self.inner.ledger.admit_child(&self.inner)?;
        let child_delegable: BTreeSet<String> = scope.iter().cloned().collect();
        let mut denied = self.inner.denied.clone();
        denied.extend(additional_denied.iter().cloned());
        let mut policies = self.inner.policies.clone();
        if let Some(hook) = additional_policy {
            policies.push(hook);
        }
        let token = CancellationToken::new();
        if self.is_canceled() {
            token.cancel();
        }
        let id = if id.is_empty() {
            format!("node-{}", self.usage()[0])
        } else {
            id
        };
        Ok(Node {
            inner: Arc::new(NodeInner {
                id,
                ledger: self.inner.ledger.clone(),
                parent: Some(self.inner.clone()),
                depth: self.depth() + 1,
                scope: child_scope,
                delegable: child_delegable,
                ceiling: self.inner.ceiling.clone(),
                denied,
                policy_error: self.inner.policy_error,
                policies,
                model: self.inner.model.clone(),
                max_steps: self.inner.max_steps,
                cancelled: AtomicBool::new(false),
                cancellation: token,
            }),
        })
    }

    pub fn authorize(&self, action: &Action) -> Result<(), DelegationError> {
        if self.is_canceled() {
            return Err(DelegationError::cancelled());
        }
        if action.kind == "tool.invoke" {
            let name = action.tool_name.as_deref().unwrap_or_default();
            if !self.inner.scope.contains_key(name) {
                return Err(DelegationError::scope("tool is outside frozen delegation scope"));
            }
            if self.inner.policy_error {
                return Err(DelegationError::new(
                    DelegationErrorKind::PolicyError,
                    "delegation policy backend error",
                ));
            }
            if self.inner.denied.contains(name) {
                return Err(DelegationError::policy_denied());
            }
        } else if self.inner.policy_error {
            return Err(DelegationError::new(
                DelegationErrorKind::PolicyError,
                "delegation policy backend error",
            ));
        }
        for hook in &self.inner.policies {
            let owned = Action {
                kind: action.kind.clone(),
                session_id: action.session_id.clone(),
                tool_name: action.tool_name.clone(),
                arguments: action.arguments.clone(),
            };
            let decision = hook
                .authorize(&owned)
                .map_err(DelegationError::policy_error)?;
            if !decision.allowed {
                return Err(DelegationError::policy_denied());
            }
        }
        Ok(())
    }

    pub fn prepare_model(&self, request: Request) -> Result<PreparedCall<Response>, DelegationError> {
        self.prepare_model_with_session(request, "")
    }

    pub fn prepare_model_with_session(
        &self,
        request: Request,
        session_id: &str,
    ) -> Result<PreparedCall<Response>, DelegationError> {
        self.authorize(&Action {
            kind: "model.generate".to_string(),
            session_id: session_id.to_string(),
            tool_name: None,
            arguments: None,
        })?;
        let id = self.inner.ledger.reserve(&self.inner, UNIT_MODEL)?;
        let model = self.inner.model.clone();
        Ok(PreparedCall::new(
            Reservation::new(self.inner.ledger.clone(), id),
            None,
            Box::new(move || model.generate(&request).map_err(DelegationError::execution)),
        ))
    }

    pub fn prepare_tool(
        &self,
        name: &str,
        arguments: Option<Map<String, Value>>,
        session_id: &str,
    ) -> Result<PreparedCall<Value>, DelegationError> {
        if self.is_canceled() {
            return Err(DelegationError::cancelled());
        }
        let owned_args = arguments.unwrap_or_default();
        if !self.inner.scope.contains_key(name) {
            return Err(DelegationError::scope("tool is outside frozen delegation scope"));
        }
        let node = self.clone();
        let tool_name = name.to_string();
        let auth_args = owned_args.clone();
        let sid = session_id.to_string();
        let authorize: Arc<dyn Fn() -> Result<(), DelegationError> + Send + Sync> =
            Arc::new(move || {
                node.authorize(&Action {
                    kind: "tool.invoke".to_string(),
                    session_id: sid.clone(),
                    tool_name: Some(tool_name.clone()),
                    arguments: Some(auth_args.clone()),
                })
            });
        authorize()?;
        let id = self.inner.ledger.reserve(&self.inner, UNIT_TOOL)?;
        let tool = self.inner.scope[name].clone();
        Ok(PreparedCall::new(
            Reservation::new(self.inner.ledger.clone(), id),
            Some(authorize),
            Box::new(move || tool.invoke(&owned_args).map_err(DelegationError::execution)),
        ))
    }

    pub fn run(&self, session: &Session, prompt: &str) -> PraxoResult<RunResult> {
        run_node_agent(self, session, prompt, self.inner.max_steps)
    }
}

pub(crate) fn build_agent_for_node(
    node: &Node,
    session: &Session,
) -> PraxoResult<Agent> {
    let mut registry = Registry::new();
    for (name, inner_tool) in &node.inner.scope {
        registry.register(Arc::new(BudgetTool {
            inner: inner_tool.clone(),
            node: node.clone(),
            name: name.clone(),
            description: inner_tool.description().to_string(),
            session_id: session.id.clone(),
        }));
    }
    let scope = if node.inner.scope.is_empty() {
        ToolScope {
            mode: ToolScopeMode::None,
            names: Vec::new(),
        }
    } else {
        ToolScope {
            mode: ToolScopeMode::Named,
            names: node.inner.scope.keys().cloned().collect(),
        }
    };
    let mut options = AgentOptions::new(Arc::new(BudgetModel {
        node: node.clone(),
        session_id: session.id.clone(),
    }));
    options.tools = Some(Arc::new(registry));
    options.policy = Some(Arc::new(NodePolicyHook { node: node.clone() }));
    options.scope = Some(scope);
    options.allow_no_policy = false;
    options.max_steps = node.inner.max_steps;
    options.cancellation = Some(node.cancellation_token());
    Agent::new(options)
}
