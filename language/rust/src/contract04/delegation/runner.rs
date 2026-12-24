use std::sync::Arc;

use serde_json::{Map, Value};

use crate::agent::{RunResult, Session};
use crate::errors::{PraxoError, Result};
use crate::model::{Model, Request, Response};
use crate::policy::{Action, Decision, Hook};
use crate::tool::Tool;

use super::error::DelegationErrorKind;
use super::node::{build_agent_for_node, Node};

pub(crate) struct BudgetModel {
    pub node: Node,
    pub session_id: String,
}

impl Model for BudgetModel {
    fn generate(&self, request: &Request) -> Result<Response> {
        let call = self
            .node
            .prepare_model_with_session(request.clone(), &self.session_id)
            .map_err(|error| error.to_praxo())?;
        call.dispatch().map_err(|error| error.to_praxo())
    }
}

pub(crate) struct BudgetTool {
    pub inner: Arc<dyn Tool>,
    pub node: Node,
    pub name: String,
    pub description: String,
    pub session_id: String,
}

impl Tool for BudgetTool {
    fn name(&self) -> &str {
        &self.name
    }

    fn description(&self) -> &str {
        &self.description
    }

    fn invoke(&self, args: &Map<String, Value>) -> Result<Value> {
        let call = self
            .node
            .prepare_tool(&self.name, Some(args.clone()), &self.session_id)
            .map_err(|error| error.to_praxo())?;
        call.dispatch().map_err(|error| error.to_praxo())
    }
}

pub(crate) struct NodePolicyHook {
    pub node: Node,
}

impl Hook for NodePolicyHook {
    fn authorize(&self, action: &Action) -> Result<Decision> {
        match self.node.authorize(action) {
            Ok(()) => Ok(Decision::allow("delegation policy allowed")),
            Err(error) if error.kind == DelegationErrorKind::PolicyDenied => {
                Ok(Decision::deny("delegation policy denied"))
            }
            Err(error) => Err(error.to_praxo()),
        }
    }
}

pub(crate) fn run_node_agent(
    node: &Node,
    session: &Session,
    prompt: &str,
    _max_steps: usize,
) -> Result<RunResult> {
    if node.is_canceled() {
        return Err(PraxoError::new("AGENT_CANCELLED", "delegation node is canceled"));
    }
    let agent = build_agent_for_node(node, session)?;
    agent.run(session, prompt)
}
